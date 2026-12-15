//
//  PlayerViewController.swift
//  Sybau
//

import UIKit
import AVKit
import AVFoundation

#if os(tvOS)
import TVUIKit
#endif

public final class PlayerViewController: UIViewController {
    // MARK: - Video surface
    
    private let videoContainer: UIView = {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.backgroundColor = .black
        v.clipsToBounds = true
        return v
    }()
    
    private let primaryRenderView: VideoDisplayView = {
        let v = VideoDisplayView()
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()
    
    // MARK: - Controls
    
    private let controls = PlaybackControls(frame: .zero)
    private var timeline = PlaybackTimeline()
    private var ready = false
    private var fillingScreen = false
    private var subtitleDelay = 0.0
    private var audioDelay = 0.0
    private var feedbackWorkItem: DispatchWorkItem?
    private var loadID = UUID()
    
    private let feedback: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .monospacedDigitSystemFont(ofSize: 17 * PlaybackControls.scale, weight: .semibold)
        label.textColor = .white
        label.textAlignment = .center
        label.backgroundColor = UIColor(white: 0.07, alpha: 0.85)
        label.layer.cornerRadius = 16
        label.layer.cornerCurve = .continuous
        label.clipsToBounds = true
        label.alpha = 0
        return label
    }()
    
    private let failureMessage = UILabel()
    private let retryButton = UIButton(type: .system)
    private let failureView = UIStackView()
    
    private let loadingIndicator: UIActivityIndicatorView = {
        let v = UIActivityIndicatorView(style: .large)
        v.translatesAutoresizingMaskIntoConstraints = false
        v.hidesWhenStopped = true
        v.color = .white
        v.alpha = 0.0
        return v
    }()
    
    private let skipSegmentButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.setTitle("Skip", for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        b.backgroundColor = UIColor(white: 0.2, alpha: 0.55)
        b.layer.cornerRadius = 18
        b.layer.cornerCurve = .continuous
        
        if #available(iOS 15.0, tvOS 15.0, *) {
            var config = UIButton.Configuration.plain()
            config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
            b.configuration = config
        }
        b.alpha = 0.0
        b.isHidden = true
        return b
    }()
    
    // MARK: - Renderer & state
    
    private lazy var renderer: MPVRenderer = {
        let r = MPVRenderer(primaryDisplayLayer: primaryRenderView.displayLayer)
        r.delegate = self
        return r
    }()
    
    private var initialURL: URL?
    private var isSeeking = false
    public var mediaInfo: MediaInfo?
    private var cachedDuration: Double { timeline.duration }
    private var cachedPosition: Double { timeline.position }
    private var initialSubtitles: [String]?
    private var initialPreset: PlayerPreset?
    private var pipController: PiPController?
    private var initialHeaders: [String: String]?
    
    private enum SubtitleSource: Equatable {
        case embedded(Int)
        case external(Int)
    }
    
    private var subtitleURLs: [String] = []
    private var currentSubtitleIndex: Int = 0
    private var pendingSubtitleURLs: [String]?
    private var embeddedSubtitleTracks: [MediaTrack] = []
    private var externalTrackIDs: [Int: Int] = [:]
    private var currentSubtitleSource: SubtitleSource?
    private var audioTracks: [MediaTrack] = []
    private var currentAudioTrackID: Int?
    private var lastProgressPersistTime: TimeInterval = 0
    private var lastHighlightDuration: Double = -1
    
    private var originalSpeed: Double?
    private var wasPlayingBeforeInterruption = false
    private var controlsHideWorkItem: DispatchWorkItem?
    private var controlsVisible = true
    private var isAdjustingVolume = false
    private var idleTimerBeforePlayback: Bool?
    private var pendingSeekTime: Double?
    private var introDBSegments: [IntroDBSegment] = []
    private var didFetchIntroDB = false
    private var activeSkipSegmentID: String?
    private var videoDisabledForBackground = false
#if !os(tvOS)
    private let holdHaptic = UIImpactFeedbackGenerator(style: .medium)
    private let skipHaptic = UIImpactFeedbackGenerator(style: .light)
#endif
    
    // MARK: - View lifecycle
    
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
#if !os(tvOS)
        modalPresentationCapturesStatusBarAppearance = true
        holdHaptic.prepare()
        skipHaptic.prepare()
#endif
        setupLayout()
        setupActions()
        configureAudioSession()
        
        pipController = PiPController(metalLayer: primaryRenderView.displayLayer)
        pipController?.delegate = self
        controls.pip.isHidden = !(pipController?.isPictureInPictureSupported ?? false)
        
        showControlsTemporarily()
        
        if let url = initialURL, let preset = initialPreset {
            load(url: url, preset: preset, headers: initialHeaders)
        }
        
        NotificationCenter.default.addObserver(self, selector: #selector(appWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleAudioInterruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleAudioRouteChange(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(showControlsTemporarily), name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil)
        subscribeToSubtitleSettings()
    }
    
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        idleTimerBeforePlayback = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        becomeFirstResponder()
    }
    
#if !os(tvOS)
    public override var prefersStatusBarHidden: Bool { true }
    public override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    public override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        UserDefaults.standard.bool(forKey: "alwaysLandscape") ? .landscape : .all
    }
    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setNeedsStatusBarAppearanceUpdate()
    }
#endif
    
    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        endHoldSpeed()
        if let previous = idleTimerBeforePlayback {
            UIApplication.shared.isIdleTimerDisabled = previous
            idleTimerBeforePlayback = nil
        }
        resignFirstResponder()
#if !os(tvOS)
        setNeedsStatusBarAppearanceUpdate()
#endif
    }
    
    deinit {
        pipController?.cancelPendingStart()
        renderer.stop()
        NotificationCenter.default.removeObserver(self)
        ProgressManager.shared.flushPendingSave()
    }
    
    // MARK: - Audio session
    
    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
#if os(tvOS)
            let options: AVAudioSession.CategoryOptions = [.allowAirPlay]
#else
            let options: AVAudioSession.CategoryOptions = [.allowAirPlay, .allowBluetoothA2DP]
#endif
            try session.setCategory(.playback, mode: .moviePlayback, options: options)
            try session.setActive(true)
        } catch {
            Logger.shared.log("Failed to configure audio session: \(error.localizedDescription)", type: "Warn")
        }
    }
    
    private func deactivateAudioSession() {
        guard pipController?.isPictureInPictureActive != true else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    
    // MARK: - Public init
    
    public convenience init(url: URL, preset: PlayerPreset, headers: [String: String]? = nil, subtitles: [String]? = nil) {
        self.init(nibName: nil, bundle: nil)
        self.initialURL = url
        self.initialPreset = preset
        self.initialHeaders = headers
        self.initialSubtitles = subtitles
    }
    
    func load(url: URL, preset: PlayerPreset, headers: [String: String]? = nil) {
        pipController?.cancelPendingStart()
        
        loadID = UUID()
        initialURL = url
        initialPreset = preset
        initialHeaders = headers
        ready = false
        timeline = PlaybackTimeline()
        failureView.isHidden = true
        controls.transport.isHidden = false
        controls.timeline.highlights = []
        controls.metadata.isHidden = false
        controls.timeline.isHidden = false
        controls.title.text = preset.title.isEmpty ? url.deletingPathExtension().lastPathComponent : preset.title
        controls.detail.text = preset.stream?.note
        controls.setNeedsLayout()
        subtitleURLs = []
        embeddedSubtitleTracks = []
        externalTrackIDs = [:]
        audioTracks = []
        currentSubtitleSource = nil
        currentAudioTrackID = nil
        currentSubtitleIndex = 0
        activeSkipSegmentID = nil
        introDBSegments = []
        didFetchIntroDB = false
        lastProgressPersistTime = 0
        lastHighlightDuration = -1
        pendingSeekTime = nil
        pendingSubtitleURLs = nil
        controls.subtitles.isHidden = true
        skipSegmentButton.isHidden = true
        skipSegmentButton.alpha = 0
        
        if let info = mediaInfo {
            prepareSeekToLastPosition(for: info)
            updateMediaInfoUI(for: info)
        }
        if let subs = initialSubtitles, !subs.isEmpty {
            pendingSubtitleURLs = subs
        }
        updateSeekControls()
        setupMoreButtonMenu()
        do {
            try renderer.start()
            renderer.load(url: url, with: preset, headers: headers)
        } catch {
            Logger.shared.log("Failed to start MPV renderer: \(error)", type: "Error")
            showFailure("The video renderer could not start.")
        }
    }
    
    private func updateMediaInfoUI(for info: MediaInfo) {
        switch info {
        case .movie(_, let title):
            controls.detail.text = "Movie"
            controls.title.text = title
        case .episode(_, let showTitle, let season, let episode):
            controls.detail.text = String(format: "S%d E%d", season, episode)
            controls.title.text = showTitle ?? "Episode \(episode)"
        }
    }
    
    private func prepareSeekToLastPosition(for info: MediaInfo) {
        let lastPlayedTime: Double
        switch info {
        case .movie(let id, let title):
            lastPlayedTime = ProgressManager.shared.getMovieCurrentTime(movieId: id, title: title)
        case .episode(let showId, _, let season, let episode):
            lastPlayedTime = ProgressManager.shared.getEpisodeCurrentTime(showId: showId, seasonNumber: season, episodeNumber: episode)
        }
        guard lastPlayedTime.isFinite, lastPlayedTime > 0 else { return }
        
        let progress: Double
        switch info {
        case .movie(let id, let title):
            progress = ProgressManager.shared.getMovieProgress(movieId: id, title: title)
        case .episode(let showId, _, let season, let episode):
            progress = ProgressManager.shared.getEpisodeProgress(showId: showId, seasonNumber: season, episodeNumber: episode)
        }
        
        if progress < 0.95 { pendingSeekTime = lastPlayedTime }
    }
    
    private func setupLayout() {
        view.addSubview(videoContainer)
        for surface in [videoContainer, primaryRenderView, controls] {
            if surface !== videoContainer { videoContainer.addSubview(surface) }
            NSLayoutConstraint.activate([
                surface.topAnchor.constraint(equalTo: view.topAnchor),
                surface.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                surface.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                surface.trailingAnchor.constraint(equalTo: view.trailingAnchor)
            ])
        }
        
        [loadingIndicator, feedback, skipSegmentButton, failureView].forEach(videoContainer.addSubview)
        loadingIndicator.accessibilityLabel = "Buffering"
        let scale = PlaybackControls.scale
        let guide = view.safeAreaLayoutGuide
        failureView.translatesAutoresizingMaskIntoConstraints = false
        failureView.axis = .vertical
        failureView.spacing = 14 * scale
        failureView.alignment = .center
        failureView.isHidden = true
        failureMessage.numberOfLines = 2
        failureMessage.textAlignment = .center
        failureMessage.textColor = .white
        failureMessage.font = .systemFont(ofSize: 17 * scale, weight: .semibold)
        retryButton.configuration = .filled()
        retryButton.setTitle("Try Again", for: .normal)
        let logsButton = UIButton(type: .system)
        logsButton.setTitle("View Logs", for: .normal)
        logsButton.tintColor = .white
        logsButton.addTarget(self, action: #selector(viewLogsTapped), for: .primaryActionTriggered)
        let buttons = UIStackView(arrangedSubviews: [retryButton, logsButton])
        buttons.spacing = 24 * scale
        [failureMessage, buttons].forEach(failureView.addArrangedSubview)
        NSLayoutConstraint.activate([
            failureView.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            failureView.centerYAnchor.constraint(equalTo: guide.centerYAnchor),
            failureView.widthAnchor.constraint(lessThanOrEqualTo: guide.widthAnchor, multiplier: 0.88),
            loadingIndicator.centerXAnchor.constraint(equalTo: controls.play.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: controls.play.centerYAnchor),
            feedback.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            feedback.centerYAnchor.constraint(equalTo: guide.centerYAnchor),
            feedback.heightAnchor.constraint(equalToConstant: 48 * scale),
            feedback.widthAnchor.constraint(greaterThanOrEqualToConstant: 124 * scale),
            feedback.widthAnchor.constraint(lessThanOrEqualTo: guide.widthAnchor, multiplier: 0.9),
            skipSegmentButton.trailingAnchor.constraint(equalTo: controls.timeline.trailingAnchor),
            skipSegmentButton.topAnchor.constraint(equalTo: controls.header.bottomAnchor, constant: 12 * scale),
            skipSegmentButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44 * scale)
        ])
    }
    
    private func setupActions() {
        controls.play.addTarget(self, action: #selector(playPauseTapped), for: .primaryActionTriggered)
        controls.close.addTarget(self, action: #selector(closeTapped), for: .primaryActionTriggered)
        controls.pip.addTarget(self, action: #selector(pipTapped), for: .primaryActionTriggered)
        controls.backward.addTarget(self, action: #selector(skipBackwardTapped), for: .primaryActionTriggered)
        controls.forward.addTarget(self, action: #selector(skipForwardTapped), for: .primaryActionTriggered)
        controls.sizing.addTarget(self, action: #selector(toggleSizing), for: .primaryActionTriggered)
        retryButton.addTarget(self, action: #selector(retryTapped), for: .primaryActionTriggered)
        skipSegmentButton.addTarget(self, action: #selector(skipSegmentTapped), for: .primaryActionTriggered)
        controls.timeline.onSeek = { [weak self] in self?.seek(to: $0) }
        controls.timeline.onPreview = { [weak self] in self?.preview(at: $0) }
        updateSkipButtonIcons()
        setupMoreButtonMenu()
        
#if !os(tvOS)
        controls.mute.addTarget(self, action: #selector(toggleMute), for: .primaryActionTriggered)
        controls.volume.addTarget(self, action: #selector(volumeChanged), for: .valueChanged)
        controls.volume.addTarget(self, action: #selector(beginVolumeChange), for: .touchDown)
        controls.volume.addTarget(self, action: #selector(endVolumeChange), for: [.touchCancel, .touchUpInside, .touchUpOutside])
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(containerDoubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        let tap = UITapGestureRecognizer(target: self, action: #selector(containerTapped))
        tap.require(toFail: doubleTap)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleHoldGesture(_:)))
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        [tap, doubleTap, hold, pinch].forEach(primaryRenderView.addGestureRecognizer)
#endif
    }
    
    @objc private func toggleSizing() {
        fillingScreen.toggle()
        renderer.setVideoFill(fillingScreen)
        let symbol = fillingScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        let config = UIImage.SymbolConfiguration(pointSize: 18 * PlaybackControls.scale, weight: .semibold)
        controls.sizing.setImage(UIImage(systemName: symbol, withConfiguration: config), for: .normal)
        controls.sizing.accessibilityLabel = fillingScreen ? "Fit to screen" : "Fill screen"
        showControlsTemporarily()
    }
    
#if !os(tvOS)
    private var unmutedVolume: Float = 1
    
    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        guard gesture.state == .ended, gesture.scale > 1.1 || gesture.scale < 0.9 else { return }
        if (gesture.scale > 1) != fillingScreen { toggleSizing() }
    }
    
    @objc private func toggleMute() {
        controls.volume.value = controls.volume.value > 0 ? 0 : unmutedVolume
        volumeChanged()
        showControlsTemporarily()
    }
    
    @objc private func volumeChanged() {
        let volume = controls.volume.value
        if volume > 0 { unmutedVolume = volume }
        renderer.setVolume(volume)
        let symbol = volume == 0 ? "speaker.slash.fill" : volume < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill"
        controls.mute.setImage(UIImage(systemName: symbol), for: .normal)
        controls.mute.accessibilityLabel = volume == 0 ? "Unmute" : "Mute"
    }
    
    @objc private func beginVolumeChange() {
        isAdjustingVolume = true
        controlsHideWorkItem?.cancel()
    }
    
    @objc private func endVolumeChange() {
        isAdjustingVolume = false
        showControlsTemporarily()
    }
#endif
    
    private func setupMoreButtonMenu() {
        let currentSpeed = renderer.getSpeed()
        let speedOptions = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
        let speedActions = speedOptions.map { speed in
            UIAction(title: "\(speed.formatted())×", state: currentSpeed == speed ? .on : .off) { [weak self] _ in
                self?.renderer.setSpeed(speed)
                self?.showControlsTemporarily()
                self?.setupMoreButtonMenu()
            }
        }
        let speedMenu = UIMenu(title: "Playback Speed", image: UIImage(systemName: "speedometer"), children: speedActions)
        
        var children: [UIMenuElement] = [speedMenu]
        
        if audioTracks.count > 1 {
            let audioActions = audioTracks.map { track -> UIAction in
                let selected = currentAudioTrackID == track.id
                return UIAction(
                    title: track.displayName,
                    image: UIImage(systemName: "waveform"),
                    state: selected ? .on : .off
                ) { [weak self] _ in
                    guard let self else { return }
                    self.currentAudioTrackID = track.id
                    self.renderer.selectAudioTrack(id: track.id)
                    self.setupMoreButtonMenu()
                }
            }
            let audioMenu = UIMenu(title: "Audio Track", image: UIImage(systemName: "waveform"), children: audioActions)
            children.append(audioMenu)
        }
        
        if !audioTracks.isEmpty {
            children.append(timingMenu(forSubtitles: false))
        }
        if timeline.isSeekable {
            if !timeline.chapters.isEmpty {
                let chapters = UIDeferredMenuElement.uncached { [weak self] complete in
                    guard let self else { complete([]); return }
                    let current = self.timeline.chapter(at: self.timeline.displayPosition)
                    complete(self.timeline.chapters.map { chapter in
                        UIAction(title: "\(PlaybackTimeline.clock(chapter.time))   \(chapter.title)",
                                 state: chapter == current ? .on : .off) { [weak self] _ in
                            self?.seek(to: chapter.time)
                        }
                    })
                }
                children.append(UIMenu(title: "Chapters", image: UIImage(systemName: "list.bullet"), children: [chapters]))
            }
            children.append(UIAction(title: "Start Over", image: UIImage(systemName: "backward.end.fill")) { [weak self] _ in
                self?.seek(to: 0)
            })
        }
        children.append(UIAction(title: "View Logs", image: UIImage(systemName: "doc.text")) { [weak self] _ in
            self?.viewLogsTapped()
        })
        controls.more.menu = UIMenu(children: children)
    }
    
    @objc private func handleHoldGesture(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:   beginHoldSpeed()
        case .ended, .cancelled: endHoldSpeed()
        default: break
        }
    }
    
    private func beginHoldSpeed() {
        guard ready, !renderer.isPausedState, !timeline.hasEnded, !isSeeking, originalSpeed == nil else { return }
        originalSpeed = renderer.getSpeed()
        let pref = UserDefaults.standard.double(forKey: "holdSpeedPlayer")
        let target = (0.1...100).contains(pref) ? pref : 2
        renderer.setSpeed(target)
#if !os(tvOS)
        holdHaptic.impactOccurred()
#endif
        showFeedback("\(target.formatted())×")
    }
    
    private func endHoldSpeed() {
        guard let originalSpeed else { return }
        self.originalSpeed = nil
        renderer.setSpeed(originalSpeed)
        hideFeedback()
    }
    
    private func showFeedback(_ text: String) {
        feedbackWorkItem?.cancel()
        feedback.text = "   " + text + "   "
        feedback.alpha = 1
        controls.transport.alpha = 0
        loadingIndicator.alpha = 0
    }
    
    private func hideFeedback() {
        feedback.alpha = 0
        controls.transport.alpha = 1
        loadingIndicator.alpha = loadingIndicator.isAnimating ? 1 : 0
    }
    
    private func preview(at time: Double?) {
        isSeeking = time != nil
        guard let time else {
            hideFeedback()
            showControlsTemporarily()
            return
        }
        controlsHideWorkItem?.cancel()
        showFeedback(PlaybackTimeline.clock(time))
    }
    
    // MARK: - Playback controls
    
    @objc private func playPauseTapped() {
        if !failureView.isHidden { retryTapped(); return }
        guard ready else { return }
        if timeline.hasEnded {
            if timeline.isSeekable {
                seek(to: 0)
                renderer.play()
            } else {
                retryTapped()
            }
        } else if renderer.isPausedState {
            renderer.play()
        } else {
            renderer.pausePlayback()
        }
        showControlsTemporarily()
    }
    
    private func seek(to seconds: Double, reveal: Bool = true) {
        guard ready, let target = timeline.seek(to: seconds, now: CACurrentMediaTime()) else { return }
        renderer.seek(to: target)
        controls.timeline.update(timeline)
        updateActiveSkipSegment(at: target, duration: cachedDuration)
        updatePlayPauseButton(isPaused: renderer.isPausedState)
        if reveal { showControlsTemporarily() }
    }
    
    private func updateSeekControls() {
        let enabled = ready && timeline.isSeekable
        controls.backward.isEnabled = enabled
        controls.forward.isEnabled = enabled
        controls.timeline.update(timeline)
        if !enabled { hideSkipButton() }
    }
    
    private var skipInterval: Double {
        let stored = UserDefaults.standard.double(forKey: "skipIntervalSeconds")
        return stored.isFinite && stored > 0 && stored < Double(Int.max) ? stored : 15.0
    }
    
    private static let availableSkipSymbolValues: Set<Int> = [5, 10, 15, 30, 45, 60, 75, 90]
    
    private func updateSkipButtonIcons() {
        controls.timeline.step = skipInterval
        let interval = Int(skipInterval)
        let suffix = Self.availableSkipSymbolValues.contains(interval) && skipInterval == Double(interval) ? ".\(interval)" : ""
        let cfg = UIImage.SymbolConfiguration(pointSize: 27 * PlaybackControls.scale, weight: .semibold)
        func icon(_ name: String) -> UIImage? {
            UIImage(systemName: name + suffix, withConfiguration: cfg) ?? UIImage(systemName: name, withConfiguration: cfg)
        }
        controls.backward.setImage(icon("gobackward"), for: .normal)
        controls.forward.setImage(icon("goforward"), for: .normal)
        controls.backward.accessibilityLabel = "Skip back \(skipInterval.formatted()) seconds"
        controls.forward.accessibilityLabel = "Skip forward \(skipInterval.formatted()) seconds"
    }
    
    @objc private func skipBackwardTapped() { skip(forward: false) }
    @objc private func skipForwardTapped() { skip(forward: true) }
    
    private func skip(forward: Bool) {
        guard ready, timeline.isSeekable, !isSeeking else { return }
        seek(to: timeline.displayPosition + (forward ? skipInterval : -skipInterval))
#if !os(tvOS)
        skipHaptic.impactOccurred()
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let button = forward ? controls.forward : controls.backward
        button.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
        UIView.animate(withDuration: 0.2, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            button.transform = .identity
        }
#endif
    }
    
    private func updatePlayPauseButton(isPaused: Bool) {
        let cfg = UIImage.SymbolConfiguration(pointSize: 32 * PlaybackControls.scale, weight: .bold)
        let symbol = timeline.hasEnded ? "arrow.counterclockwise" : isPaused ? "play.fill" : "pause.fill"
        controls.play.setImage(UIImage(systemName: symbol, withConfiguration: cfg), for: .normal)
        controls.play.accessibilityLabel = timeline.hasEnded ? "Replay" : isPaused ? "Play" : "Pause"
    }
    
    @objc private func containerTapped() {
        controlsVisible ? hideControls(force: true) : showControlsTemporarily()
    }
    
    @objc private func containerDoubleTapped(_ gesture: UITapGestureRecognizer) {
        skip(forward: gesture.location(in: videoContainer).x >= videoContainer.bounds.midX)
    }
    
    @objc private func showControlsTemporarily() {
        controlsHideWorkItem?.cancel()
        if !controlsVisible {
            controlsVisible = true
            controls.timeline.update(timeline)
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.controls.alpha = 1
            }
#if os(tvOS)
            setNeedsFocusUpdate()
#endif
        }
        guard !isSeeking, !isAdjustingVolume, failureView.isHidden, !timeline.hasEnded,
              !renderer.isPausedState, !renderer.isLoadingState, !UIAccessibility.isVoiceOverRunning else { return }
        let work = DispatchWorkItem { [weak self] in self?.hideControls() }
        controlsHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }
    
    private func hideControls(force: Bool = false) {
        controlsHideWorkItem?.cancel()
        guard !isSeeking, !isAdjustingVolume, failureView.isHidden else { return }
        guard force || (!renderer.isPausedState && !renderer.isLoadingState && !timeline.hasEnded
                        && !UIAccessibility.isVoiceOverRunning) else { return }
        controlsVisible = false
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.controls.alpha = 0
        }
    }
    
    public override var canBecomeFirstResponder: Bool { true }
    
#if os(tvOS)
    public override var preferredFocusEnvironments: [UIFocusEnvironment] {
        if !failureView.isHidden { return [retryButton] }
        if controlsVisible { return [controls.play] }
        return super.preferredFocusEnvironments
    }
    
    public override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        if controlsVisible, context.nextFocusedView?.isDescendant(of: controls) == true {
            showControlsTemporarily()
        }
    }
    
    public override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard let press = presses.first else { return }
        switch press.type {
        case .playPause:
            playPauseTapped()
        case .menu where controlsVisible && failureView.isHidden:
            hideControls(force: true)
        case .menu:
            closeTapped()
        case .leftArrow where !controlsVisible:
            skipBackwardTapped()
        case .rightArrow where !controlsVisible:
            skipForwardTapped()
        case .select where !controlsVisible && skipSegmentButton.isHidden:
            showControlsTemporarily()
        default:
            showControlsTemporarily()
            super.pressesBegan(presses, with: event)
        }
    }
#else
    public override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(input: " ", modifierFlags: [], action: #selector(playPauseTapped)),
            UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [], action: #selector(skipBackwardTapped)),
            UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(skipForwardTapped)),
            UIKeyCommand(input: "m", modifierFlags: [], action: #selector(toggleMute)),
            UIKeyCommand(input: "f", modifierFlags: [], action: #selector(toggleSizing)),
            UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(closeTapped))
        ]
    }
#endif
    
    @objc private func closeTapped() {
        persistProgress(position: cachedPosition, duration: cachedDuration, force: true)
        pipController?.cancelPendingStart()
        pipController?.delegate = nil
        renderer.delegate = nil
        controlsHideWorkItem?.cancel()
        feedbackWorkItem?.cancel()
        if pipController?.isPictureInPictureActive == true { pipController?.stopPictureInPicture() }
        renderer.stop()
        ProgressManager.shared.flushPendingSave()
        deactivateAudioSession()
        if let navigationController, navigationController.topViewController === self,
           navigationController.viewControllers.first !== self {
            navigationController.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }
    
    @objc private func pipTapped() {
        guard let pip = pipController else { return }
        if pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
        } else {
            pip.startPictureInPicture()
        }
    }
    
    @objc private func skipSegmentTapped() {
        guard let segment = currentActiveSegment(at: timeline.displayPosition) else { return }
        guard let target = segment.resolvedEnd(duration: cachedDuration) else { return }
        seek(to: target)
    }
    
    private func updatePosition(_ position: Double, duration: Double) {
        guard ready, !timeline.hasEnded else { return }
        timeline.update(position: position, duration: duration, now: CACurrentMediaTime())
        updateProgressHighlights(duration: cachedDuration)
        if controlsVisible, !isSeeking { controls.timeline.update(timeline) }
        updateActiveSkipSegment(at: timeline.displayPosition, duration: cachedDuration)
        
        if !didFetchIntroDB, cachedDuration > 0, cachedDuration * 1000 < Double(Int.max), let info = mediaInfo {
            didFetchIntroDB = true
            fetchIntroDBSegments(for: info, durationMs: Int((cachedDuration * 1000).rounded()))
        }
        if pipController?.isPictureInPictureActive == true {
            pipController?.invalidatePlaybackState()
        }
        persistProgress(position: cachedPosition, duration: cachedDuration)
    }
    
    private func persistProgress(position: Double, duration: Double, force: Bool = false) {
        guard timeline.canSave, position.isFinite, position >= 0,
              duration.isFinite, duration > 0,
              let info = mediaInfo else { return }
        
        let now = CACurrentMediaTime()
        guard force || now - lastProgressPersistTime >= 5.0 else { return }
        lastProgressPersistTime = now
        
        switch info {
        case .movie(let id, let title):
            ProgressManager.shared.updateMovieProgress(
                movieId: id, title: title,
                currentTime: position, totalDuration: duration
            )
        case .episode(let showId, let showTitle, let season, let episode):
            ProgressManager.shared.updateEpisodeProgress(
                showId: showId, showTitle: showTitle,
                seasonNumber: season, episodeNumber: episode,
                currentTime: position, totalDuration: duration
            )
        }
    }
    
    private func fetchIntroDBSegments(for info: MediaInfo, durationMs: Int?) {
        let requestID = loadID
        IntroDBService.shared.fetchSegments(for: info, durationMs: durationMs) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let segments):
                DispatchQueue.main.async {
                    guard self.loadID == requestID else { return }
                    self.introDBSegments = segments
                    self.lastHighlightDuration = -1
                    self.updateProgressHighlights(duration: self.cachedDuration)
                    self.updateActiveSkipSegment(at: self.timeline.displayPosition, duration: self.cachedDuration)
                }
                Logger.shared.log("Loaded \(segments.count) IntroDB segments", type: "Info")
            case .failure(let error):
                Logger.shared.log("IntroDB request failed: \(error.localizedDescription)", type: "Warn")
            }
        }
    }
    
    private func updateProgressHighlights(duration: Double) {
        guard duration > 0 else { return }
        guard abs(duration - lastHighlightDuration) >= 1.0 else { return }
        lastHighlightDuration = duration
        
        controls.timeline.highlights = IntroDBService.shared.highlights(for: introDBSegments, duration: duration)
    }
    
    private func currentActiveSegment(at position: Double, duration: Double? = nil) -> IntroDBSegment? {
        IntroDBService.shared.activeSegment(at: position, in: introDBSegments, duration: duration ?? cachedDuration)
    }
    
    private func updateActiveSkipSegment(at position: Double, duration: Double) {
        guard ready, timeline.isSeekable, !timeline.hasEnded else { return }
        if introDBSegments.isEmpty && activeSkipSegmentID == nil { return }
        
        let active = currentActiveSegment(at: position, duration: duration)
        let newID = active?.id
        guard newID != activeSkipSegmentID else { return }
        activeSkipSegmentID = newID
        if let active { showSkipButton(for: active) } else { hideSkipButton() }
    }
    
    private func showSkipButton(for segment: IntroDBSegment) {
        skipSegmentButton.setTitle("Skip \(segment.db.title)", for: .normal)
        skipSegmentButton.backgroundColor = UIColor(white: 0.08, alpha: 0.88)
        skipSegmentButton.layer.borderWidth = 1.5
        skipSegmentButton.layer.borderColor = segment.db.uiColor.cgColor
        skipSegmentButton.isUserInteractionEnabled = true
        guard skipSegmentButton.isHidden || skipSegmentButton.alpha < 1 else { return }
        skipSegmentButton.isHidden = false
        UIView.animate(withDuration: 0.2) { self.skipSegmentButton.alpha = 1.0 }
    }
    
    private func hideSkipButton() {
        activeSkipSegmentID = nil
        guard !skipSegmentButton.isHidden else { return }
        UIView.animate(withDuration: 0.2, animations: {
            self.skipSegmentButton.alpha = 0.0
        }, completion: { _ in
            guard self.activeSkipSegmentID == nil else { return }
            self.skipSegmentButton.isHidden = true
            self.skipSegmentButton.isUserInteractionEnabled = false
        })
    }
    
    private func subscribeToSubtitleSettings() {
        NotificationCenter.default.addObserver(self, selector: #selector(userDefaultsDidChange), name: UserDefaults.didChangeNotification, object: nil)
    }
    
    @objc private func userDefaultsDidChange() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.userDefaultsDidChange() }
            return
        }
        renderer.applySubtitleStyle(currentSubtitleStyle())
        renderer.setSubtitleVisible(subtitleIsVisible)
        updateSubtitleButtonAppearance()
        updateSubtitleMenu()
        updateSkipButtonIcons()
    }
    
    private func updateSubtitleMenu() {
        let isVisible = subtitleIsVisible
        var actions: [UIAction] = []
        let disableAction = UIAction(
            title: "Disable Subtitles",
            image: UIImage(systemName: "xmark"),
            state: isVisible ? .off : .on
        ) { [weak self] _ in
            guard let self else { return }
            UserDefaults.standard.set(false, forKey: "subtitles_isVisible")
            self.renderer.setSubtitleVisible(false)
            self.updateSubtitleButtonAppearance()
            self.updateSubtitleMenu()
        }
        actions.append(disableAction)
        
        for track in embeddedSubtitleTracks {
            let selected = isVisible && currentSubtitleSource == .embedded(track.id)
            actions.append(UIAction(
                title: track.displayName,
                image: UIImage(systemName: "captions.bubble"),
                state: selected ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                self.currentSubtitleSource = .embedded(track.id)
                UserDefaults.standard.set(true, forKey: "subtitles_isVisible")
                self.renderer.selectSubtitleTrack(id: track.id)
                self.renderer.applySubtitleStyle(self.currentSubtitleStyle())
                self.renderer.setSubtitleVisible(true)
                self.updateSubtitleButtonAppearance()
                self.updateSubtitleMenu()
            })
        }
        
        for (i, _) in subtitleURLs.enumerated() {
            let selected = isVisible && currentSubtitleSource == .external(i)
            let title = embeddedSubtitleTracks.isEmpty ? "Subtitle \(i + 1)" : "External Subtitle \(i + 1)"
            actions.append(UIAction(
                title: title,
                image: UIImage(systemName: "captions.bubble"),
                state: selected ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                self.currentSubtitleIndex = i
                self.currentSubtitleSource = .external(i)
                UserDefaults.standard.set(true, forKey: "subtitles_isVisible")
                self.loadCurrentSubtitle()
                self.renderer.setSubtitleVisible(true)
                self.updateSubtitleButtonAppearance()
                self.updateSubtitleMenu()
            })
        }
        
        let trackMenu = UIMenu(title: "Select Track", image: UIImage(systemName: "list.bullet"), children: actions)
        let appearanceMenu = createAppearanceMenu()
        controls.subtitles.menu = UIMenu(title: "Subtitles", children: [
            trackMenu, timingMenu(forSubtitles: true), appearanceMenu
        ])
    }
    
    private func timingMenu(forSubtitles: Bool) -> UIMenu {
        let delay = forSubtitles ? subtitleDelay : audioDelay
        let step = forSubtitles ? 0.25 : 0.1
        let title = forSubtitles ? "Subtitle Timing" : "Audio Timing"
        let choices = [("Earlier", -step), ("Later", step), ("Reset", 0.0)]
        let actions = choices.map { name, change in
            let label = change == 0 ? name : String(format: "%@ by %.2f s", name, step)
            return UIAction(title: label) { [weak self] _ in
                guard let self else { return }
                let value = change == 0 ? 0 : ((delay + change) * 100).rounded() / 100
                self.renderer.setDelay(value, forSubtitles: forSubtitles)
                if forSubtitles {
                    self.subtitleDelay = value
                    self.updateSubtitleMenu()
                } else {
                    self.audioDelay = value
                    self.setupMoreButtonMenu()
                }
                self.showControlsTemporarily()
            }
        }
        return UIMenu(title: title + String(format: "  %+.2f s", delay),
                      image: UIImage(systemName: "clock"), children: actions)
    }
    
    private func createAppearanceMenu() -> UIMenu {
        let d = UserDefaults.standard
        func colorAction(title: String, color: UIColor, current: UIColor, key: String) -> UIAction {
            UIAction(title: title, state: current.isEqual(color) ? .on : .off) { [weak self] _ in
                if let data = try? NSKeyedArchiver.archivedData(withRootObject: color, requiringSecureCoding: false) {
                    d.set(data, forKey: key)
                }
                self?.updateCurrentSubtitleAppearance()
                self?.updateSubtitleMenu()
            }
        }
        
        let fg = subtitleUIColor(forKey: "subtitles_foregroundColor", default: .white)
        let fgMenu = UIMenu(title: "Text Color", image: UIImage(systemName: "paintpalette"), children: [
            colorAction(title: "White", color: .white, current: fg, key: "subtitles_foregroundColor"),
            colorAction(title: "Yellow", color: .yellow, current: fg, key: "subtitles_foregroundColor"),
            colorAction(title: "Cyan", color: .cyan, current: fg, key: "subtitles_foregroundColor"),
            colorAction(title: "Green", color: .green, current: fg, key: "subtitles_foregroundColor"),
            colorAction(title: "Magenta", color: .magenta, current: fg, key: "subtitles_foregroundColor")
        ])
        
        let sc = subtitleUIColor(forKey: "subtitles_strokeColor", default: .black)
        let scMenu = UIMenu(title: "Stroke Color", image: UIImage(systemName: "pencil.tip"), children: [
            colorAction(title: "Black", color: .black, current: sc, key: "subtitles_strokeColor"),
            colorAction(title: "Dark Gray", color: .darkGray, current: sc, key: "subtitles_strokeColor"),
            colorAction(title: "White", color: .white, current: sc, key: "subtitles_strokeColor"),
            colorAction(title: "None", color: .clear, current: sc, key: "subtitles_strokeColor")
        ])
        
        let currentWidth = storedDouble(forKey: "subtitles_strokeWidth", default: 1.0)
        func widthAction(_ name: String, _ w: Double) -> UIAction {
            UIAction(title: name, state: currentWidth == w ? .on : .off) { [weak self] _ in
                d.set(w, forKey: "subtitles_strokeWidth")
                self?.updateCurrentSubtitleAppearance()
                self?.updateSubtitleMenu()
            }
        }
        let swMenu = UIMenu(title: "Stroke Width", image: UIImage(systemName: "lineweight"), children: [
            widthAction("None", 0), widthAction("Thin", 0.5),
            widthAction("Normal", 1), widthAction("Medium", 1.5),
            widthAction("Thick", 2)
        ])
        
        let currentSize = storedDouble(forKey: "subtitles_fontSize", default: 38.0)
        func sizeAction(_ name: String, _ s: Double) -> UIAction {
            UIAction(title: name, state: currentSize == s ? .on : .off) { [weak self] _ in
                d.set(s, forKey: "subtitles_fontSize")
                self?.updateCurrentSubtitleAppearance()
                self?.updateSubtitleMenu()
            }
        }
        let fsMenu = UIMenu(title: "Font Size", image: UIImage(systemName: "textformat.size"), children: [
            sizeAction("Small", 34), sizeAction("Medium", 38),
            sizeAction("Large", 42), sizeAction("Extra Large", 46),
            sizeAction("Huge", 56), sizeAction("Extra Huge", 66)
        ])
        
        return UIMenu(title: "Appearance", image: UIImage(systemName: "paintbrush"), children: [fgMenu, scMenu, swMenu, fsMenu])
    }
    
    private func updateCurrentSubtitleAppearance() {
        renderer.applySubtitleStyle(currentSubtitleStyle())
        renderer.setSubtitleVisible(subtitleIsVisible)
    }
    
    private func updateSubtitleButtonAppearance() {
        let cfg = UIImage.SymbolConfiguration(pointSize: 18 * PlaybackControls.scale, weight: .semibold)
        let name = subtitleIsVisible ? "captions.bubble.fill" : "captions.bubble"
        controls.subtitles.setImage(UIImage(systemName: name, withConfiguration: cfg), for: .normal)
    }
    
    private func loadSubtitles(_ urls: [String]) {
        subtitleURLs = urls.filter { MPVRenderer.subtitlePath($0) != nil }
        guard !subtitleURLs.isEmpty else { return }
        controls.subtitles.isHidden = false
        currentSubtitleIndex = 0
        if subtitleIsVisible {
            currentSubtitleSource = .external(0)
            loadCurrentSubtitle()
        }
        updateSubtitleButtonAppearance()
        updateSubtitleMenu()
    }
    
    private func loadCurrentSubtitle() {
        guard subtitleURLs.indices.contains(currentSubtitleIndex) else { return }
        if let id = externalTrackIDs[currentSubtitleIndex] {
            renderer.selectSubtitleTrack(id: id)
        } else {
            renderer.addSubtitleTrack(urlString: subtitleURLs[currentSubtitleIndex])
        }
    }
    
    private var subtitleIsVisible: Bool {
        if UserDefaults.standard.object(forKey: "subtitles_isVisible") == nil {
            return initialSubtitles?.isEmpty == false
        }
        return UserDefaults.standard.bool(forKey: "subtitles_isVisible")
    }
    
    private func subtitleUIColor(forKey key: String, default fallback: UIColor) -> UIColor {
        guard let data = UserDefaults.standard.data(forKey: key),
              let color = try? NSKeyedUnarchiver.unarchivedObject(ofClass: UIColor.self, from: data) else {
            return fallback
        }
        return color
    }
    
    private func currentSubtitleStyle() -> SubtitleStyle {
        let strokeWidth = storedDouble(forKey: "subtitles_strokeWidth", default: 1.0)
        let fontSize = storedDouble(forKey: "subtitles_fontSize", default: 38.0)
        return SubtitleStyle(
            foregroundColor: subtitleUIColor(forKey: "subtitles_foregroundColor", default: .white),
            strokeColor: subtitleUIColor(forKey: "subtitles_strokeColor", default: .black),
            strokeWidth: CGFloat(strokeWidth),
            fontSize: CGFloat(fontSize),
            isVisible: subtitleIsVisible
        )
    }
    
    private func storedDouble(forKey key: String, default fallback: Double) -> Double {
        guard UserDefaults.standard.object(forKey: key) != nil else { return fallback }
        return UserDefaults.standard.double(forKey: key)
    }
    
    private func showFailure(_ message: String) {
        ready = false
        endHoldSpeed()
        hideFeedback()
        loadingIndicator.stopAnimating()
        hideSkipButton()
        failureMessage.text = "Playback failed\n" + message
        failureView.isHidden = false
        controls.transport.isHidden = true
        controls.metadata.isHidden = true
        controls.timeline.isHidden = true
        showControlsTemporarily()
        setNeedsFocusUpdate()
        UIAccessibility.post(notification: .screenChanged, argument: failureMessage)
    }
    
    @objc private func retryTapped() {
        guard !failureView.isHidden || timeline.hasEnded, let url = initialURL, let preset = initialPreset else { return }
        let position = timeline.hasEnded ? 0 : pendingSeekTime ?? timeline.displayPosition
        load(url: url, preset: preset, headers: initialHeaders)
        if position > 0 { pendingSeekTime = position }
        showControlsTemporarily()
    }
    
    @objc private func viewLogsTapped() {
        Task { @MainActor in
            let logs = await Logger.shared.getLogsAsync()
            let vc = UIViewController()
            let tv = UITextView()
            tv.translatesAutoresizingMaskIntoConstraints = false
#if !os(tvOS)
            vc.view.backgroundColor = UIColor.systemBackground
            tv.isEditable = false
#endif
            tv.text = logs
            tv.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            vc.view.addSubview(tv)
            NSLayoutConstraint.activate([
                tv.topAnchor.constraint(equalTo: vc.view.safeAreaLayoutGuide.topAnchor, constant: 12),
                tv.leadingAnchor.constraint(equalTo: vc.view.leadingAnchor, constant: 12),
                tv.trailingAnchor.constraint(equalTo: vc.view.trailingAnchor, constant: -12),
                tv.bottomAnchor.constraint(equalTo: vc.view.bottomAnchor, constant: -12),
            ])
            vc.navigationItem.title = "Logs"
            let nav = UINavigationController(rootViewController: vc)
#if !os(tvOS)
            nav.modalPresentationStyle = .pageSheet
#endif
            let close = UIBarButtonItem(title: "Close", style: .plain, target: self, action: #selector(dismissLogs))
            vc.navigationItem.rightBarButtonItem = close
            present(nav, animated: true)
        }
    }
    
    @objc private func dismissLogs() { dismiss(animated: true) }
}

// MARK: - MPVRendererDelegate
extension PlayerViewController: MPVRendererDelegate {
    func renderer(_ renderer: MPVRenderer, didUpdatePosition position: Double, duration: Double) {
        updatePosition(position, duration: duration)
    }
    func renderer(_ renderer: MPVRenderer, didChangePause isPaused: Bool) {
        updatePlayPauseButton(isPaused: isPaused)
        pipController?.invalidatePlaybackState()
        if isPaused {
            endHoldSpeed()
            persistProgress(position: cachedPosition, duration: cachedDuration, force: true)
        }
        showControlsTemporarily()
    }
    
    func renderer(_ renderer: MPVRenderer, didChangeLoading isLoading: Bool) {
        controls.play.alpha = isLoading ? 0 : 1
        controls.play.isEnabled = !isLoading
        if isLoading {
            loadingIndicator.alpha = isSeeking ? 0 : 1
            loadingIndicator.startAnimating()
            controlsHideWorkItem?.cancel()
        } else {
            loadingIndicator.stopAnimating()
            updatePlayPauseButton(isPaused: renderer.isPausedState)
            if controlsVisible { showControlsTemporarily() }
        }
    }
    
    func renderer(_ renderer: MPVRenderer, didLoadWithDuration duration: Double, seekable: Bool) {
        ready = true
        timeline.setSeekable(seekable)
        timeline.update(position: 0, duration: duration, now: CACurrentMediaTime())
        updateSeekControls()
        updateCurrentSubtitleAppearance()
        updatePlayPauseButton(isPaused: renderer.isPausedState)
        if let time = pendingSeekTime, duration <= 0 || time < duration {
            seek(to: time, reveal: false)
        }
        pendingSeekTime = nil
        if let subs = pendingSubtitleURLs {
            pendingSubtitleURLs = nil
            loadSubtitles(subs)
        }
        setupMoreButtonMenu()
    }
    
    func renderer(_ renderer: MPVRenderer, didChangeSeekable seekable: Bool) {
        guard ready, timeline.isSeekable != seekable else { return }
        timeline.setSeekable(seekable)
        updateSeekControls()
        setupMoreButtonMenu()
    }
    
    func renderer(_ renderer: MPVRenderer, didUpdateChapters chapters: [PlaybackChapter]) {
        guard timeline.chapters != chapters else { return }
        timeline.chapters = chapters
        controls.timeline.update(timeline)
        setupMoreButtonMenu()
    }
    
    func renderer(_ renderer: MPVRenderer, didUpdateBuffer ranges: [ClosedRange<Double>]) {
        timeline.buffered = ranges
        if controlsVisible, !isSeeking { controls.timeline.update(timeline) }
    }
    
    func rendererDidReachEnd(_ renderer: MPVRenderer) {
        guard ready, !timeline.hasEnded else { return }
        endHoldSpeed()
        timeline.finish()
        persistProgress(position: cachedPosition, duration: cachedDuration, force: true)
        controls.timeline.update(timeline)
        hideSkipButton()
        updatePlayPauseButton(isPaused: true)
        showControlsTemporarily()
    }
    
    func rendererSeekFailed(_ renderer: MPVRenderer) {
        timeline.seekFailed()
        controls.timeline.update(timeline)
        showNotice("Unable to seek")
    }
    
    func rendererSubtitleFailed(_ renderer: MPVRenderer) {
        currentSubtitleSource = embeddedSubtitleTracks.first(where: { $0.isSelected }).map { .embedded($0.id) }
        updateSubtitleMenu()
        showNotice("Couldn’t load subtitles")
    }
    
    private func showNotice(_ message: String) {
        guard !isSeeking, originalSpeed == nil, failureView.isHidden else { return }
        showFeedback(message)
        UIAccessibility.post(notification: .announcement, argument: message)
        let work = DispatchWorkItem { [weak self] in self?.hideFeedback() }
        feedbackWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }
    
    func renderer(_ renderer: MPVRenderer, didFailWith message: String) {
        showFailure(message)
    }
    
    func renderer(_ renderer: MPVRenderer, didUpdateSubtitleTracks tracks: [MediaTrack]) {
        externalTrackIDs = [:]
        embeddedSubtitleTracks = tracks.filter { track in
            guard track.isExternal, let path = track.externalFilename,
                  let index = subtitleURLs.firstIndex(where: { MPVRenderer.subtitlePath($0) == path }) else { return true }
            externalTrackIDs[index] = track.id
            if track.isSelected { currentSubtitleSource = .external(index) }
            return false
        }
        if let selected = embeddedSubtitleTracks.first(where: { $0.isSelected }) {
            currentSubtitleSource = .embedded(selected.id)
        }
        controls.subtitles.isHidden = embeddedSubtitleTracks.isEmpty && subtitleURLs.isEmpty
        updateSubtitleButtonAppearance()
        updateSubtitleMenu()
    }
    
    func renderer(_ renderer: MPVRenderer, didUpdateAudioTracks tracks: [MediaTrack]) {
        guard tracks != audioTracks else { return }
        audioTracks = tracks
        currentAudioTrackID = tracks.first(where: { $0.isSelected })?.id
        setupMoreButtonMenu()
    }
}

// MARK: - PiP Support
extension PlayerViewController: PiPControllerDelegate {
    public func pipControllerWillStart(_ c: PiPController) { }
    
    public func pipControllerDidStart(_ c: PiPController) { }
    
    public func pipControllerDidFailToStart(_ c: PiPController) {
        stopVideoIfBackgrounded()
    }
    
    public func pipControllerWillStop(_ c: PiPController) {}
    
    public func pipControllerDidStop(_ c: PiPController) {
        stopVideoIfBackgrounded()
    }
    
    public func pipController(_ c: PiPController, restoreUserInterfaceForStop handler: @escaping (Bool) -> Void) {
        if presentedViewController != nil {
            dismiss(animated: true) { handler(true) }
        } else {
            handler(true)
        }
    }
    
    public func pipControllerPlay(_ c: PiPController) {
        renderer.play()
    }
    
    public func pipControllerPause(_ c: PiPController) {
        renderer.pausePlayback()
    }
    
    public func pipController(_ c: PiPController, skipByInterval interval: CMTime, completion: @escaping () -> Void) {
        let target = max(0, timeline.displayPosition + CMTimeGetSeconds(interval))
        seek(to: target, reveal: false)
        completion()
    }
    
    public func pipControllerIsPlaying(_ c: PiPController) -> Bool { ready && !timeline.hasEnded && !renderer.isPausedState }
    
    public func pipControllerDuration(_ c: PiPController) -> Double { cachedDuration }
    
    public func pipControllerCurrentTime(_ c: PiPController) -> Double { cachedPosition }
    
    @objc private func appWillResignActive() {
        endHoldSpeed()
        persistProgress(position: cachedPosition, duration: cachedDuration, force: true)
        ProgressManager.shared.flushPendingSave()
    }
    
    @objc private func appDidEnterBackground() {
        persistProgress(position: cachedPosition, duration: cachedDuration, force: true)
        ProgressManager.shared.flushPendingSave()
        
        if let pip = pipController,
           pip.isPictureInPictureSupported,
           !pip.isPictureInPictureActive {
            pip.startPictureInPicture()
            return
        }
        
        if pipController?.isPictureInPictureActive != true {
            renderer.setVideoEnabled(false)
            videoDisabledForBackground = true
        }
    }
    
    @objc private func appDidBecomeActive() {
        pipController?.cancelPendingStart()
        if videoDisabledForBackground {
            videoDisabledForBackground = false
            renderer.setVideoEnabled(true)
        }
    }
    
    private func stopVideoIfBackgrounded() {
        guard UIApplication.shared.applicationState != .active,
              !videoDisabledForBackground else { return }
        renderer.setVideoEnabled(false)
        videoDisabledForBackground = true
    }
    
    @objc private func handleAudioRouteChange(_ note: Notification) {
        guard let rawReason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else { return }
        
        if reason == .oldDeviceUnavailable, !renderer.isPausedState {
            renderer.pausePlayback()
        }
    }
    
    @objc private func handleAudioInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
        
        switch type {
        case .began:
            wasPlayingBeforeInterruption = !renderer.isPausedState
            if wasPlayingBeforeInterruption {
                renderer.pausePlayback()
            }
            
        case .ended:
            let rawOptions = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            if wasPlayingBeforeInterruption, options.contains(.shouldResume) {
                try? AVAudioSession.sharedInstance().setActive(true)
                renderer.play()
            }
            wasPlayingBeforeInterruption = false
            
        @unknown default:
            break
        }
    }
}
