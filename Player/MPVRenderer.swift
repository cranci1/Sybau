//
//  MPVRenderer.swift
//  Sybau
//

import UIKit
import Libmpv
import CoreMedia
import QuartzCore
import AVFoundation

protocol MPVRendererDelegate: AnyObject {
    func renderer(_ renderer: MPVRenderer, didUpdatePosition position: Double, duration: Double)
    func renderer(_ renderer: MPVRenderer, didChangePause isPaused: Bool)
    func renderer(_ renderer: MPVRenderer, didChangeLoading isLoading: Bool)
    func renderer(_ renderer: MPVRenderer, didLoadWithDuration duration: Double, seekable: Bool)
    func renderer(_ renderer: MPVRenderer, didChangeSeekable seekable: Bool)
    func renderer(_ renderer: MPVRenderer, didUpdateChapters chapters: [PlaybackChapter])
    func renderer(_ renderer: MPVRenderer, didUpdateBuffer ranges: [ClosedRange<Double>])
    func rendererDidReachEnd(_ renderer: MPVRenderer)
    func rendererSeekFailed(_ renderer: MPVRenderer)
    func rendererSubtitleFailed(_ renderer: MPVRenderer)
    func renderer(_ renderer: MPVRenderer, didUpdateSubtitleTracks tracks: [MediaTrack])
    func renderer(_ renderer: MPVRenderer, didUpdateAudioTracks tracks: [MediaTrack])
    func renderer(_ renderer: MPVRenderer, didFailWith message: String)
}

extension MPVRendererDelegate {
    func renderer(_ renderer: MPVRenderer, didFailWith message: String) {}
}

struct MediaTrack: Equatable {
    let id: Int
    let title: String?
    let lang: String?
    let codec: String?
    let externalFilename: String?
    let isExternal: Bool
    let isSelected: Bool
    
    var displayName: String {
        var parts: [String] = []
        if let lang, !lang.isEmpty, lang != "und" {
            parts.append(Locale.current.localizedString(forLanguageCode: lang) ?? lang.uppercased())
        }
        if let title, !title.isEmpty, parts.first?.localizedCaseInsensitiveCompare(title) != .orderedSame {
            parts.append(title)
        }
        if parts.isEmpty { parts.append("Track \(id)") }
        if let codec, !codec.isEmpty { parts.append(codec.uppercased()) }
        return parts.joined(separator: " · ")
    }
}

struct SubtitleStyle {
    let foregroundColor: UIColor
    let strokeColor: UIColor
    let strokeWidth: CGFloat
    let fontSize: CGFloat
    let isVisible: Bool
    
    static let `default` = SubtitleStyle(
        foregroundColor: .white,
        strokeColor: .black,
        strokeWidth: 1.0,
        fontSize: 18.0,
        isVisible: false
    )
}

final class MPVRenderer {
    enum RendererError: Error {
        case shuttingDown
        case mpvCreationFailed
        case mpvInitialization(Int32)
    }
    
    private let coreQueue = DispatchQueue(label: "mpv.core", qos: .userInitiated)
    private let eventQueue = DispatchQueue(label: "mpv.events", qos: .userInitiated)
    private let coreQueueKey = DispatchSpecificKey<Void>()
    private let stateLock = NSLock()
    
    private var mpv: OpaquePointer?
    private weak var metalLayer: CAMetalLayer?
    private var refit: DispatchWorkItem?
    private var aspectToggle = false
    private enum CommandID: UInt64 { case other, load, seek, subtitle }
    private var lastBuffer: [ClosedRange<Double>] = [] // eventQueue only
    
    private var _isPaused = true
    private var _isLoading = false
    private var _isBuffering = false
    private var _isRunning = false
    private var _isStopping = false
    private var _cachedPosition: Double = 0
    private var _cachedDuration: Double = 0
    private var _cachedSpeed: Double = 1.0
    private var _cachedVolumePercent: Int = -1
    private var lastReportedPosition: Double = -1
    private var lastPositionReportTime: CFTimeInterval = 0
    
    weak var delegate: MPVRendererDelegate?
    
    // MARK: - Init / deinit
    
    init(primaryDisplayLayer: CAMetalLayer) {
        self.metalLayer = primaryDisplayLayer
        coreQueue.setSpecific(key: coreQueueKey, value: ())
    }
    
    deinit { stop() }
    
    var isPausedState: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isPaused
    }
    
    var isLoadingState: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isLoading || _isBuffering
    }
    
    var isRunningState: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isRunning
    }
    
    private func setIsPaused(_ value: Bool) {
        stateLock.lock()
        _isPaused = value
        stateLock.unlock()
    }
    
    private func setIsLoading(_ value: Bool) {
        stateLock.lock()
        _isLoading = value
        stateLock.unlock()
    }
    
    private func setIsBuffering(_ value: Bool) {
        stateLock.lock()
        _isBuffering = value
        stateLock.unlock()
    }
    
    private func setCachedPosition(_ position: Double, duration: Double? = nil) {
        stateLock.lock()
        _cachedPosition = max(0, position)
        if let duration { _cachedDuration = max(0, duration) }
        stateLock.unlock()
    }
    
    private func setCachedSpeed(_ speed: Double) {
        stateLock.lock()
        _cachedSpeed = speed
        stateLock.unlock()
    }
    
    private func cachedPlaybackState() -> (position: Double, duration: Double) {
        stateLock.lock()
        defer { stateLock.unlock() }
        return (_cachedPosition, _cachedDuration)
    }
    
    private func resetPositionThrottle() {
        stateLock.lock()
        lastReportedPosition = -1
        lastPositionReportTime = 0
        stateLock.unlock()
    }
    
    // MARK: - Lifecycle
    
    func start() throws {
        try performOnCore {
            guard !isRunningState, mpv == nil else { return }
            stateLock.lock()
            let stopping = _isStopping
            stateLock.unlock()
            guard !stopping else { throw RendererError.shuttingDown }
            guard metalLayer != nil else {
                throw RendererError.mpvInitialization(-1)
            }
            
            guard let handle = mpv_create() else {
                throw RendererError.mpvCreationFailed
            }
            mpv = handle
            
            configureOptions(handle)
            
            let initStatus = mpv_initialize(handle)
            guard initStatus >= 0 else {
                mpv_destroy(handle)
                mpv = nil
                throw RendererError.mpvInitialization(initStatus)
            }
            
            requestLogMessages(handle)
            observeProperties(handle)
            
            stateLock.lock()
            _isRunning = true
            stateLock.unlock()
            
            (metalLayer as? MetalLayer)?.onResize = { [weak self] in
                DispatchQueue.main.async { self?.layerResize() }
            }
            
            startEventLoop(handle: handle)
        }
        
        DispatchQueue.main.async { [weak self] in self?.layerResize() }
    }
    
    func stop() {
        stateLock.lock()
        guard _isRunning, !_isStopping else {
            stateLock.unlock()
            return
        }
        _isRunning = false
        _isStopping = true
        stateLock.unlock()
        
        refit?.cancel()
        refit = nil
        (metalLayer as? MetalLayer)?.onResize = nil
        
        performOnCore {
            guard let handle = mpv else { return }
            mpv = nil
            mpv_wakeup(handle)
            eventQueue.async { [weak self, layer = metalLayer] in
                withExtendedLifetime(layer) { mpv_terminate_destroy(handle) }
                guard let self else { return }
                self.stateLock.lock()
                self._isStopping = false
                self._isPaused = true
                self._isLoading = false
                self._isBuffering = false
                self._cachedVolumePercent = -1
                self.stateLock.unlock()
            }
        }
    }
    
    private func startEventLoop(handle: OpaquePointer) {
        eventQueue.async { [weak self] in
            while self?.isRunningState == true {
                guard let eventPointer = mpv_wait_event(handle, -1) else { break }
                let event = eventPointer.pointee
                if event.event_id == MPV_EVENT_NONE { continue }
                
                guard let self else { break }
                autoreleasepool {
                    self.handleEvent(event, handle: handle)
                }
                if event.event_id == MPV_EVENT_SHUTDOWN { break }
            }
        }
    }
    
    // MARK: - Load
    
    func load(url: URL, with preset: PlayerPreset, headers: [String: String]? = nil) {
        resetPositionThrottle()
        stateLock.lock()
        _cachedPosition = 0
        _cachedDuration = 0
        _isBuffering = false
        stateLock.unlock()
        setIsLoading(true)
        notifyMain(didChangeLoading: true)
        
        performOnCoreAsync { [weak self] in
            guard let self, let handle = self.mpv else {
                self?.setIsLoading(false)
                self?.notifyMain(didChangeLoading: false)
                return
            }
            
            self.apply(commands: preset.commands, on: handle)
            self.updateHTTPHeaders(headers, on: handle)
            self.setPropertySync(handle, name: "pause", value: "no")
            
            let target = url.isFileURL ? url.path : url.absoluteString
            self.enqueue(handle, ["loadfile", target, "replace"], id: .load)
        }
    }
    
    func applyPreset(_ preset: PlayerPreset) {
        performOnCoreAsync { [weak self] in
            guard let self, let handle = self.mpv else { return }
            self.apply(commands: preset.commands, on: handle)
        }
    }
    
    // MARK: - Options / properties
    
    private func configureOptions(_ handle: OpaquePointer) {
        setOption(handle, name: "profile", value: "fast")
        setOption(handle, name: "hwdec", value: "videotoolbox,videotoolbox-copy")
        
        setOption(handle, name: "idle", value: "yes")
        setOption(handle, name: "keep-open", value: "yes")
        setOption(handle, name: "hr-seek", value: "yes")
        setOption(handle, name: "video-sync", value: "audio")
        setOption(handle, name: "interpolation", value: "no")
        setOption(handle, name: "demuxer-thread", value: "yes")
        setOption(handle, name: "audio-normalize-downmix", value: "yes")
        setOption(handle, name: "audio-client-name", value: "Sybau")
        
        setOption(handle, name: "sub-ass", value: "yes")
        setOption(handle, name: "subs-fallback", value: "yes")
        setOption(handle, name: "sub-ass-override", value: "yes")
        
        setOption(handle, name: "vd-lavc-dr", value: "yes")
        
        setOption(handle, name: "cache", value: "yes")
        setOption(handle, name: "cache-secs", value: "60")
        
        setOption(handle, name: "cache-pause-wait", value: "2")
        setOption(handle, name: "cache-on-disk", value: "no")
        setOption(handle, name: "demuxer-max-bytes", value: "64M")
        
        setOption(handle, name: "demuxer-max-back-bytes", value: "32M")
        setOption(handle, name: "demuxer-readahead-secs", value: "10")
        setOption(handle, name: "network-timeout", value: "20")
        
        setOption(handle, name: "audio-pitch-correction", value: "yes")
        
        setOption(handle, name: "terminal", value: "no")
        setOption(handle, name: "osc", value: "no")
        setOption(handle, name: "osd-level", value: "0")
        setOption(handle, name: "input-default-bindings", value: "no")
        setOption(handle, name: "input-vo-keyboard", value: "no")
        
        configureGPUVideoOutput(handle)
    }
    
    private func configureGPUVideoOutput(_ handle: OpaquePointer) {
        guard let metalLayer else { return }
        
        var windowID = Int64(Int(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque()))
        let widStatus = mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &windowID)
        if widStatus < 0 {
            Logger.shared.log("Failed to set wid (\(widStatus))", type: "Error")
        }
        
        setOption(handle, name: "vo", value: "gpu-next")
        setOption(handle, name: "gpu-api", value: "vulkan")
        setOption(handle, name: "gpu-context", value: "moltenvk")
    }
    
    private func setOption(_ handle: OpaquePointer, name: String, value: String) {
        let status = value.withCString { valuePointer in
            name.withCString { namePointer in
                mpv_set_option_string(handle, namePointer, valuePointer)
            }
        }
        if status < 0 {
            Logger.shared.log("Failed to set option \(name)=\(value) (\(status))", type: "Warn")
        }
    }
    
    @discardableResult
    private func setPropertySync(_ handle: OpaquePointer, name: String, value: String) -> Int32 {
        let status = value.withCString { valuePointer in
            name.withCString { namePointer in
                mpv_set_property_string(handle, namePointer, valuePointer)
            }
        }
        if status < 0 {
            Logger.shared.log("Failed to set \(name) (\(status))", type: "Warn")
        }
        return status
    }
    
    private func setProperty(name: String, value: String) {
        performOnCoreAsync { [weak self] in
            guard let self, let handle = self.mpv else { return }
            self.setPropertySync(handle, name: name, value: value)
        }
    }
    
    private func updateHTTPHeaders(_ headers: [String: String]?, on handle: OpaquePointer) {
        // mpv expects a string list. Keep commas in individual field values intact.
        let fields = (headers ?? [:]).compactMap { key, value -> String? in
            guard !key.isEmpty, !key.contains(":"), !key.contains(where: \.isNewline),
                  !value.contains(where: \.isNewline) else { return nil }
            return "\(key): \(value)"
        }
        let status = withCStringArray(fields) { values in
            var nodes = fields.indices.map { index in
                var node = mpv_node()
                node.format = MPV_FORMAT_STRING
                node.u.string = UnsafeMutablePointer(mutating: values?[index])
                return node
            }
            return nodes.withUnsafeMutableBufferPointer { buffer in
                var list = mpv_node_list(num: Int32(buffer.count), values: buffer.baseAddress, keys: nil)
                return withUnsafeMutablePointer(to: &list) { pointer in
                    var node = mpv_node()
                    node.format = MPV_FORMAT_NODE_ARRAY
                    node.u.list = pointer
                    return mpv_set_property(handle, "http-header-fields", MPV_FORMAT_NODE, &node)
                }
            }
        }
        if status < 0 { Logger.shared.log("Failed to set request headers (\(status))", type: "Warn") }
    }
    
    private func requestLogMessages(_ handle: OpaquePointer) {
        _ = "warn".withCString { level in
            mpv_request_log_messages(handle, level)
        }
    }
    
    private func observeProperties(_ handle: OpaquePointer) {
        let properties: [(String, mpv_format)] = [
            ("duration", MPV_FORMAT_DOUBLE),
            ("time-pos", MPV_FORMAT_DOUBLE),
            ("pause", MPV_FORMAT_FLAG),
            ("speed", MPV_FORMAT_DOUBLE),
            ("paused-for-cache", MPV_FORMAT_FLAG),
            ("seekable", MPV_FORMAT_FLAG),
            ("eof-reached", MPV_FORMAT_FLAG),
            ("chapter-list", MPV_FORMAT_NODE),
            ("demuxer-cache-state", MPV_FORMAT_NODE),
            ("track-list", MPV_FORMAT_NODE)
        ]
        
        for (name, format) in properties {
            _ = name.withCString { namePointer in
                mpv_observe_property(handle, 0, namePointer, format)
            }
        }
    }
    
    // MARK: - Video placement
    
    private func layerResize() {
        refit?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.placeOutput() }
        refit = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }
    
    private func placeOutput() {
        guard let layer = metalLayer else { return }
        let target = layer.drawableSize
        guard target.width > 1, target.height > 1 else { return }
        
        performOnCoreAsync { [weak self] in
            guard let self, let handle = self.mpv else { return }
            var width: Int64 = 0
            var height: Int64 = 0
            var aspect: Double = 0
            guard getProperty(handle: handle, name: "osd-dimensions/w", format: MPV_FORMAT_INT64, value: &width) >= 0,
                  getProperty(handle: handle, name: "osd-dimensions/h", format: MPV_FORMAT_INT64, value: &height) >= 0,
                  getProperty(handle: handle, name: "video-params/aspect", format: MPV_FORMAT_DOUBLE, value: &aspect) >= 0,
                  width > 0, height > 0, aspect > 0 else { return }
            
            guard abs(Double(width) - Double(target.width)) > 2 || abs(Double(height) - Double(target.height)) > 2 else { return }
            
            aspectToggle.toggle()
            setPropertySync(handle, name: "video-aspect-override", value: aspectToggle ? String(aspect * (1 + 1e-6)) : "no")
        }
    }
    
    // MARK: - Event handling
    
    private func handleEvent(_ event: mpv_event, handle: OpaquePointer) {
        switch event.event_id {
        case MPV_EVENT_VIDEO_RECONFIG:
            DispatchQueue.main.async { [weak self] in self?.layerResize() }
            
        case MPV_EVENT_FILE_LOADED:
            setIsLoading(false)
            setIsBuffering(false)
            resetPositionThrottle()
            lastBuffer = []
            let (subtitles, audio) = fetchTracks(handle)
            var duration = 0.0
            var seekable: Int32 = 0
            getProperty(handle: handle, name: "duration", format: MPV_FORMAT_DOUBLE, value: &duration)
            getProperty(handle: handle, name: "seekable", format: MPV_FORMAT_FLAG, value: &seekable)
            setCachedPosition(0, duration: duration.isFinite ? duration : 0)
            notifyMain { [weak self] in
                guard let self else { return }
                self.delegate?.renderer(self, didChangeLoading: false)
                self.delegate?.renderer(self, didUpdateSubtitleTracks: subtitles)
                self.delegate?.renderer(self, didUpdateAudioTracks: audio)
                self.delegate?.renderer(self, didLoadWithDuration: duration, seekable: seekable != 0)
            }
            
        case MPV_EVENT_COMMAND_REPLY:
            if event.error < 0, let id = CommandID(rawValue: event.reply_userdata) {
                handleCommandError(id, status: event.error)
            }
            
        case MPV_EVENT_PLAYBACK_RESTART:
            var time = 0.0
            if getProperty(handle: handle, name: "time-pos", format: MPV_FORMAT_DOUBLE, value: &time) >= 0,
               time.isFinite {
                resetPositionThrottle()
                reportPosition(time)
            }
            
        case MPV_EVENT_END_FILE:
            if let endFile = event.data?.assumingMemoryBound(to: mpv_event_end_file.self) {
                handleEndFile(reason: endFile.pointee.reason, error: endFile.pointee.error)
            }
            
        case MPV_EVENT_PROPERTY_CHANGE:
            if let property = event.data?.assumingMemoryBound(to: mpv_event_property.self).pointee,
               let namePointer = property.name {
                refreshProperty(named: String(cString: namePointer), property: property)
            }
            
        case MPV_EVENT_LOG_MESSAGE:
            if let logMessage = event.data?.assumingMemoryBound(to: mpv_event_log_message.self) {
                let component = String(cString: logMessage.pointee.prefix)
                let level = String(cString: logMessage.pointee.level)
                let text = String(cString: logMessage.pointee.text)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { break }
                
                switch level {
                case "error", "fatal":
                    Logger.shared.log("mpv[\(component)] \(text)", type: "Error")
                case "warn":
                    Logger.shared.log("mpv[\(component)] \(text)", type: "Warn")
                default:
                    break
                }
            }
            
        case MPV_EVENT_SHUTDOWN:
            Logger.shared.log("mpv shutdown", type: "Warn")
            
        default:
            break
        }
    }
    
    private func handleEndFile(reason: mpv_end_file_reason, error: Int32) {
        stateLock.lock()
        let wasBuffering = _isBuffering
        _isBuffering = false
        let isLoading = _isLoading
        stateLock.unlock()
        
        if reason == MPV_END_FILE_REASON_EOF {
            notifyMain { [weak self] in
                guard let self else { return }
                self.delegate?.renderer(self, didChangeSeekable: false)
                self.delegate?.rendererDidReachEnd(self)
            }
        }
        guard reason == MPV_END_FILE_REASON_ERROR else {
            if wasBuffering, !isLoading {
                notifyMain(didChangeLoading: false)
            }
            return
        }
        
        reportFailure(error)
    }
    
    private func handleCommandError(_ id: CommandID, status: Int32) {
        switch id {
        case .load:
            reportFailure(status)
        case .seek:
            notifyMain { [weak self] in
                guard let self else { return }
                self.delegate?.rendererSeekFailed(self)
            }
        case .subtitle:
            Logger.shared.log("Could not load subtitles", type: "Error")
            notifyMain { [weak self] in
                guard let self else { return }
                self.delegate?.rendererSubtitleFailed(self)
            }
        case .other:
            Logger.shared.log("mpv command failed (\(status))", type: "Warn")
        }
    }
    
    private func reportFailure(_ error: Int32) {
        let errorString = String(cString: mpv_error_string(error))
        Logger.shared.log("Playback failed: \(errorString)", type: "Error")
        setIsLoading(false)
        notifyMain { [weak self] in
            guard let self else { return }
            self.delegate?.renderer(self, didChangeLoading: false)
            self.delegate?.renderer(self, didFailWith: errorString)
        }
    }
    
    private func reportPosition(_ seconds: Double) {
        setCachedPosition(seconds)
        let state = cachedPlaybackState()
        notifyMain { [weak self] in
            guard let self else { return }
            self.delegate?.renderer(self, didUpdatePosition: state.position, duration: state.duration)
        }
    }
    
    private func refreshProperty(named name: String, property: mpv_event_property) {
        switch name {
        case "duration":
            guard let value = doubleValue(from: property), value.isFinite else { return }
            let position = cachedPlaybackState().position
            setCachedPosition(position, duration: value)
            notifyMain { [weak self] in
                guard let self else { return }
                let state = self.cachedPlaybackState()
                self.delegate?.renderer(self, didUpdatePosition: state.position, duration: state.duration)
            }
            
        case "time-pos":
            guard let value = doubleValue(from: property), value.isFinite else { return }
            
            let now = CACurrentMediaTime()
            
            stateLock.lock()
            let shouldReport = lastReportedPosition < 0
            || abs(value - lastReportedPosition) >= 1.0
            || now - lastPositionReportTime >= 0.2
            if shouldReport {
                lastReportedPosition = value
                lastPositionReportTime = now
            }
            stateLock.unlock()
            
            if shouldReport { reportPosition(value) }
            
        case "seekable":
            guard let value = flagValue(from: property) else { return }
            notifyMain { [weak self] in
                guard let self else { return }
                self.delegate?.renderer(self, didChangeSeekable: value)
            }
            
        case "eof-reached":
            guard flagValue(from: property) == true else { return }
            notifyMain { [weak self] in
                guard let self else { return }
                self.delegate?.rendererDidReachEnd(self)
            }
            
        case "chapter-list":
            let chapters = PlaybackChapter.parse(nodeArray(propertyNode(from: property)))
            notifyMain { [weak self] in
                guard let self else { return }
                self.delegate?.renderer(self, didUpdateChapters: chapters)
            }
            
        case "demuxer-cache-state":
            let entries = nodeArray(nodeField("seekable-ranges", in: propertyNode(from: property)))
            let ranges = PlaybackTimeline.bufferedRanges(entries)
            guard ranges != lastBuffer else { return }
            lastBuffer = ranges
            notifyMain { [weak self] in
                guard let self else { return }
                self.delegate?.renderer(self, didUpdateBuffer: ranges)
            }
            
        case "pause":
            guard let newPaused = flagValue(from: property) else { return }
            guard newPaused != isPausedState else { return }
            setIsPaused(newPaused)
            notifyMain { [weak self] in
                guard let self else { return }
                self.delegate?.renderer(self, didChangePause: newPaused)
            }
            
        case "speed":
            if let value = doubleValue(from: property) {
                setCachedSpeed(value)
            }
            
        case "paused-for-cache":
            guard let buffering = flagValue(from: property) else { return }
            stateLock.lock()
            let changed = _isBuffering != buffering
            if changed { _isBuffering = buffering }
            stateLock.unlock()
            guard changed else { return }
            notifyMain(didChangeLoading: isLoadingState)
            
        case "track-list":
            guard let node = propertyNode(from: property) else { return }
            let (subtitles, audio) = makeTracks(from: node)
            notifyMain { [weak self] in
                guard let self else { return }
                self.delegate?.renderer(self, didUpdateSubtitleTracks: subtitles)
                self.delegate?.renderer(self, didUpdateAudioTracks: audio)
            }
            
        default:
            break
        }
    }
    
    private func doubleValue(from property: mpv_event_property) -> Double? {
        guard property.format == MPV_FORMAT_DOUBLE, let data = property.data else { return nil }
        return data.assumingMemoryBound(to: Double.self).pointee
    }
    
    private func flagValue(from property: mpv_event_property) -> Bool? {
        guard property.format == MPV_FORMAT_FLAG, let data = property.data else { return nil }
        return data.assumingMemoryBound(to: Int32.self).pointee != 0
    }
    
    private func propertyNode(from property: mpv_event_property) -> mpv_node? {
        guard property.format == MPV_FORMAT_NODE, let data = property.data else { return nil }
        return data.assumingMemoryBound(to: mpv_node.self).pointee
    }
    
    // MARK: - Tracks
    
    private func fetchTracks(_ handle: OpaquePointer) -> (subtitles: [MediaTrack], audio: [MediaTrack]) {
        var node = mpv_node()
        let status = "track-list".withCString { namePointer in
            mpv_get_property(handle, namePointer, MPV_FORMAT_NODE, &node)
        }
        guard status >= 0 else { return ([], []) }
        defer { mpv_free_node_contents(&node) }
        return makeTracks(from: node)
    }
    
    private func makeTracks(from node: mpv_node) -> (subtitles: [MediaTrack], audio: [MediaTrack]) {
        guard node.format == MPV_FORMAT_NODE_ARRAY, let list = node.u.list else { return ([], []) }
        
        var subtitles: [MediaTrack] = []
        var audio: [MediaTrack] = []
        let count = Int(list.pointee.num)
        for index in 0..<count {
            let entry = nodeMapToDict(list.pointee.values[index])
            guard let rawID = entry["id"] as? Int64 else { continue }
            if (entry["albumart"] as? Bool) == true { continue }
            
            let id = Int(rawID)
            let title = entry["title"] as? String
            let lang = entry["lang"] as? String
            let codec = entry["codec"] as? String
            let isExternal = (entry["external"] as? Bool) ?? false
            let isSelected = (entry["selected"] as? Bool) ?? false
            
            let track = MediaTrack(id: id, title: title, lang: lang, codec: codec,
                                   externalFilename: entry["external-filename"] as? String,
                                   isExternal: isExternal, isSelected: isSelected)
            switch entry["type"] as? String {
            case "sub": subtitles.append(track)
            case "audio": audio.append(track)
            default:
                break
            }
        }
        return (subtitles, audio)
    }
    
    private func nodeField(_ key: String, in node: mpv_node?) -> mpv_node? {
        guard let node, node.format == MPV_FORMAT_NODE_MAP, let list = node.u.list?.pointee else { return nil }
        for index in 0..<Int(list.num) {
            if let name = list.keys[index], String(cString: name) == key { return list.values[index] }
        }
        return nil
    }
    
    private func nodeArray(_ node: mpv_node?) -> [[String: Any]] {
        guard let node, node.format == MPV_FORMAT_NODE_ARRAY, let list = node.u.list?.pointee else { return [] }
        return (0..<Int(list.num)).map { nodeMapToDict(list.values[$0]) }
    }
    
    private func nodeMapToDict(_ node: mpv_node) -> [String: Any] {
        guard node.format == MPV_FORMAT_NODE_MAP, let list = node.u.list else { return [:] }
        var result: [String: Any] = [:]
        let count = Int(list.pointee.num)
        for index in 0..<count {
            guard let keyPointer = list.pointee.keys[index] else { continue }
            let key = String(cString: keyPointer)
            let value = list.pointee.values[index]
            switch value.format {
            case MPV_FORMAT_STRING:
                if let string = value.u.string { result[key] = String(cString: string) }
            case MPV_FORMAT_INT64:
                result[key] = value.u.int64
            case MPV_FORMAT_FLAG:
                result[key] = value.u.flag != 0
            case MPV_FORMAT_DOUBLE:
                result[key] = value.u.double_
            default:
                break
            }
        }
        return result
    }
    
    @discardableResult
    private func getProperty<T>(handle: OpaquePointer, name: String, format: mpv_format, value: inout T) -> Int32 {
        name.withCString { namePointer in
            withUnsafeMutablePointer(to: &value) {
                mpv_get_property(handle, namePointer, format, $0)
            }
        }
    }
    
    private func apply(commands: [[String]], on handle: OpaquePointer) {
        for command in commands where !command.isEmpty {
            enqueue(handle, command)
        }
    }
    
    private func enqueue(_ handle: OpaquePointer, _ args: [String], id: CommandID = .other) {
        guard !args.isEmpty else { return }
        let status = withCStringArray(args) { mpv_command_async(handle, id.rawValue, $0) }
        if status < 0 { handleCommandError(id, status: status) }
    }
    
    private func command(_ args: [String], id: CommandID = .other) {
        guard !args.isEmpty else { return }
        performOnCoreAsync { [weak self] in
            guard let self, let handle = self.mpv else { return }
            self.enqueue(handle, args, id: id)
        }
    }
    
    @inline(__always)
    private func withCStringArray<R>(_ args: [String], body: (UnsafeMutablePointer<UnsafePointer<CChar>?>?) -> R) -> R {
        var cStrings = [UnsafeMutablePointer<CChar>?]()
        cStrings.reserveCapacity(args.count + 1)
        for string in args { cStrings.append(strdup(string)) }
        cStrings.append(nil)
        defer { for pointer in cStrings where pointer != nil { free(pointer) } }
        return cStrings.withUnsafeMutableBufferPointer { buffer in
            buffer.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: buffer.count) { rebound in
                body(UnsafeMutablePointer(mutating: rebound))
            }
        }
    }
    
    // MARK: - Queue helpers
    
    @discardableResult
    private func performOnCore<T>(_ block: () throws -> T) rethrows -> T {
        if DispatchQueue.getSpecific(key: coreQueueKey) != nil {
            return try block()
        }
        return try coreQueue.sync(execute: block)
    }
    
    private func performOnCoreAsync(_ block: @escaping () -> Void) {
        if DispatchQueue.getSpecific(key: coreQueueKey) != nil {
            block()
        } else {
            coreQueue.async(execute: block)
        }
    }
    
    private func notifyMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }
    
    private func notifyMain(didChangeLoading isLoading: Bool) {
        notifyMain { [weak self] in
            guard let self else { return }
            self.delegate?.renderer(self, didChangeLoading: isLoading)
        }
    }
    
    // MARK: - Playback controls
    
    func play() {
        setProperty(name: "pause", value: "no")
    }
    
    func pausePlayback() {
        setProperty(name: "pause", value: "yes")
    }
    
    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        resetPositionThrottle()
        command(["seek", String(max(0, seconds)), "absolute+exact"], id: .seek)
    }
    
    func setVideoFill(_ fill: Bool) {
        setProperty(name: "panscan", value: fill ? "1" : "0")
    }
    
    func setDelay(_ seconds: Double, forSubtitles: Bool) {
        guard seconds.isFinite else { return }
        setProperty(name: forSubtitles ? "sub-delay" : "audio-delay", value: String(seconds))
    }
    
    func setSpeed(_ speed: Double) {
        let clamped = max(0.1, min(speed, 100.0))
        setCachedSpeed(clamped)
        setProperty(name: "speed", value: String(clamped))
    }
    
    func getSpeed() -> Double {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _cachedSpeed
    }
    
    func setVideoEnabled(_ enabled: Bool) {
        setProperty(name: "vid", value: enabled ? "auto" : "no")
    }
    
    // MARK: - Subtitles
    
    func setSubtitleVisible(_ visible: Bool) {
        setProperty(name: "sub-visibility", value: visible ? "yes" : "no")
    }
    
    func selectSubtitleTrack(id: Int) {
        setProperty(name: "sid", value: String(id))
    }
    
    func disableSubtitleTrack() {
        setProperty(name: "sid", value: "no")
    }
    
    func selectAudioTrack(id: Int) {
        setProperty(name: "aid", value: String(id))
    }
    
    func disableAudioTrack() {
        setProperty(name: "aid", value: "no")
    }
    
    static func subtitlePath(_ string: String) -> String? {
        guard let url = URL(string: string) else { return nil }
        switch url.scheme?.lowercased() {
        case "http", "https": return url.host == nil ? nil : url.absoluteString
        case "file": return url.isFileURL ? url.path : nil
        default: return nil
        }
    }
    
    func addSubtitleTrack(urlString: String) {
        guard let path = Self.subtitlePath(urlString) else { return }
        command(["sub-add", path, "select"], id: .subtitle)
    }
    
    func applySubtitleStyle(_ style: SubtitleStyle) {
        setProperty(name: "sub-font-size", value: String(format: "%.2f", style.fontSize))
        setProperty(name: "sub-color", value: style.foregroundColor.mpvColorString)
        setProperty(name: "sub-border-color", value: style.strokeColor.mpvColorString)
        setProperty(name: "sub-border-size", value: String(format: "%.2f", max(style.strokeWidth, 0)))
    }
    
    // MARK: - Volume
    
    func setVolume(_ volume: Float) {
        let clamped = max(0, min(volume, 1))
        let percent = Int((clamped * 100).rounded())
        
        stateLock.lock()
        let changed = _cachedVolumePercent != percent
        if changed { _cachedVolumePercent = percent }
        stateLock.unlock()
        guard changed else { return }
        
        setProperty(name: "volume", value: String(percent))
    }
}

private extension UIColor {
    var mpvColorString: String {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return String(format: "%.3f/%.3f/%.3f/%.3f", red, green, blue, alpha)
    }
}
