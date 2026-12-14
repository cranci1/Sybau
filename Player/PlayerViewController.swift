//
//  PlayerViewController.swift
//  Sybau
//

import UIKit
import SwiftUI
import AVFoundation
import AVKit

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
    
    private let centerPlayPauseButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 44, weight: .semibold)
        b.setImage(UIImage(systemName: "play.fill", withConfiguration: cfg), for: .normal)
        b.tintColor = .white
        b.backgroundColor = .clear
        return b
    }()
    
    private let loadingIndicator: UIActivityIndicatorView = {
        let v = UIActivityIndicatorView(style: .large)
        v.translatesAutoresizingMaskIntoConstraints = false
        v.hidesWhenStopped = true
        v.color = .white
        v.alpha = 0.0
        return v
    }()
    
    private let controlsOverlayView: UIView = {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.backgroundColor = .clear
        v.alpha = 0.0
        v.isUserInteractionEnabled = false
        return v
    }()
    
    private lazy var errorBanner: UIView = {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.85, green: 0.15, blue: 0.15, alpha: 0.95)
            : UIColor(red: 0.90, green: 0.17, blue: 0.17, alpha: 0.98)
        }
        container.layer.cornerRadius = 10
        container.clipsToBounds = true
        container.alpha = 0.0
        
        let icon = UIImageView(image: UIImage(systemName: "exclamationmark.triangle.fill"))
        icon.tintColor = .white
        icon.translatesAutoresizingMaskIntoConstraints = false
        
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.textColor = .white
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.numberOfLines = 2
        label.tag = 101
        
        let btn = UIButton(type: .system)
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.setTitle("View Logs", for: .normal)
        btn.setTitleColor(.white, for: .normal)
        btn.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        btn.backgroundColor = UIColor(white: 1.0, alpha: 0.12)
        btn.layer.cornerRadius = 6
        
        if #available(iOS 15.0, tvOS 15.0, *) {
            var config = UIButton.Configuration.plain()
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
            btn.configuration = config
        }
        btn.addTarget(self, action: #selector(viewLogsTapped), for: .touchUpInside)
        
        container.addSubview(icon)
        container.addSubview(label)
        container.addSubview(btn)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10),
            icon.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 20),
            icon.heightAnchor.constraint(equalToConstant: 20),
            
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            
            btn.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 12),
            btn.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
            btn.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        return container
    }()
    
    private let closeButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        b.setImage(UIImage(systemName: "xmark", withConfiguration: cfg), for: .normal)
        b.tintColor = .white
        b.alpha = 0.0
        return b
    }()
    
    private let pipButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        b.setImage(UIImage(systemName: "pip.enter", withConfiguration: cfg), for: .normal)
        b.tintColor = .white
        b.alpha = 0.0
        return b
    }()
    
    private let volumeContainer: UIView = {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.backgroundColor = .clear
        return v
    }()
    private var volumeHostingController: UIHostingController<AnyView>?
    
    private let skipBackwardButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 36, weight: .semibold)
        b.setImage(UIImage(systemName: "gobackward.10", withConfiguration: cfg), for: .normal)
        b.tintColor = .white
        b.backgroundColor = .clear
        b.layer.cornerRadius = 22
        b.alpha = 0.0
        return b
    }()
    
    private let skipForwardButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 36, weight: .semibold)
        b.setImage(UIImage(systemName: "goforward.10", withConfiguration: cfg), for: .normal)
        b.tintColor = .white
        b.backgroundColor = .clear
        b.layer.cornerRadius = 22
        b.alpha = 0.0
        return b
    }()
    
    private let speedIndicatorLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.textColor = .white
        l.font = .systemFont(ofSize: 16, weight: .semibold)
        l.textAlignment = .center
        l.backgroundColor = UIColor(white: 0.2, alpha: 0.8)
        l.layer.cornerRadius = 20
        l.clipsToBounds = true
        l.alpha = 0.0
        return l
    }()
    
    private let subtitleButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        b.setImage(UIImage(systemName: "captions.bubble", withConfiguration: cfg), for: .normal)
        b.tintColor = .white
        b.alpha = 0.0
        b.isHidden = true
        b.showsMenuAsPrimaryAction = true
        return b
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
    
    private let subtitleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.textColor = UIColor.white.withAlphaComponent(0.8)
        l.font = .systemFont(ofSize: 14, weight: .medium)
        l.numberOfLines = 1
        l.alpha = 0.0
        return l
    }()
    
    private let titleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.textColor = .white
        l.font = .systemFont(ofSize: 20, weight: .bold)
        l.numberOfLines = 1
        l.alpha = 0.0
        return l
    }()
    
    private let moreButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        b.setImage(UIImage(systemName: "ellipsis.circle", withConfiguration: cfg), for: .normal)
        b.tintColor = .white
        b.alpha = 0.0
        return b
    }()
    
    private let progressContainer: UIView = {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.backgroundColor = .clear
        return v
    }()
    
    private var progressHostingController: UIHostingController<AnyView>?
    private var lastHostedDuration: Double = 0
    
    class ProgressModel: ObservableObject {
        @Published var position: Double = 0
        @Published var duration: Double = 1
        @Published var highlights: [ProgressHighlight] = []
    }
    private var progressModel = ProgressModel()
    
    // MARK: - Renderer & state
    
    private lazy var renderer: MPVRenderer = {
        let r = MPVRenderer(primaryDisplayLayer: primaryRenderView.displayLayer)
        r.delegate = self
        return r
    }()
    
    private var initialURL: URL?
    private var isSeeking = false
    public var mediaInfo: MediaInfo?
    private var cachedDuration: Double = 0
    private var cachedPosition: Double = 0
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
    private var embeddedSubtitleTracks: [SubtitleTrackInfo] = []
    private var currentSubtitleSource: SubtitleSource?
    private var audioTracks: [AudioTrackInfo] = []
    private var currentAudioTrackID: Int?
    private var lastUIUpdateTime: TimeInterval = 0
    private var lastProgressPersistTime: TimeInterval = 0
    private var lastHighlightDuration: Double = -1
    private weak var gradientLayer: CAGradientLayer?
    
    private var originalSpeed: Double = 1.0
    private var wasPlayingBeforeInterruption = false
    private var holdGesture: UILongPressGestureRecognizer?
    private var controlsHideWorkItem: DispatchWorkItem?
    private var controlsVisible = true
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
        setupHoldGesture()
        configureAudioSession()
        
        NotificationCenter.default.addObserver(self, selector: #selector(handleLoggerNotification(_:)), name: NSNotification.Name("LoggerNotification"), object: nil)
        
        do {
            try renderer.start()
        } catch {
            Logger.shared.log("Failed to start MPV renderer: \(error)", type: "Error")
            presentStartupErrorAlert(message: "Failed to start renderer: \(error)")
        }
        
        pipController = PiPController(metalLayer: primaryRenderView.displayLayer)
        pipController?.delegate = self
        pipButton.isHidden = !(pipController?.isPictureInPictureSupported ?? false)
        
        showControlsTemporarily()
        
        if let url = initialURL, let preset = initialPreset {
            load(url: url, preset: preset, headers: initialHeaders)
        }
        
        installProgressHostingControllerIfNeeded()
        installVolumeHostingControllerIfNeeded()
        
        NotificationCenter.default.addObserver(self, selector: #selector(appWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleAudioInterruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleAudioRouteChange(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
        subscribeToSubtitleSettings()
    }
    
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        view.bringSubviewToFront(errorBanner)
        UIApplication.shared.isIdleTimerDisabled = true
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
        UIApplication.shared.isIdleTimerDisabled = false
#if !os(tvOS)
        setNeedsStatusBarAppearanceUpdate()
#endif
    }
    
    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let gradient = gradientLayer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = controlsOverlayView.bounds
        CATransaction.commit()
    }
    
    deinit {
        pipController?.cancelPendingStart()
        renderer.stop()
        NotificationCenter.default.removeObserver(self)
        ProgressManager.shared.flushPendingSave()
        if Thread.isMainThread {
            UIApplication.shared.isIdleTimerDisabled = false
        } else {
            DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = false }
        }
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
        
        subtitleURLs = []
        embeddedSubtitleTracks = []
        audioTracks = []
        currentSubtitleSource = nil
        currentAudioTrackID = nil
        currentSubtitleIndex = 0
        activeSkipSegmentID = nil
        introDBSegments = []
        didFetchIntroDB = false
        progressModel.highlights = []
        progressModel.position = 0
        progressModel.duration = 1
        lastProgressPersistTime = 0
        lastHighlightDuration = -1
        lastUIUpdateTime = 0
        pendingSeekTime = nil
        pendingSubtitleURLs = nil
        cachedDuration = 0
        cachedPosition = 0
        subtitleButton.isHidden = true
        skipSegmentButton.isHidden = true
        skipSegmentButton.alpha = 0
        
        renderer.load(url: url, with: preset, headers: headers)
        if let info = mediaInfo {
            prepareSeekToLastPosition(for: info)
            updateMediaInfoUI(for: info)
        }
        if let subs = initialSubtitles, !subs.isEmpty {
            pendingSubtitleURLs = subs
        }
    }
    
    private func updateMediaInfoUI(for info: MediaInfo) {
        switch info {
        case .movie(_, let title):
            subtitleLabel.text = "Movie"
            titleLabel.text = title
        case .episode(_, let showTitle, let season, let episode):
            subtitleLabel.text = String(format: "S%d E%d", season, episode)
            titleLabel.text = showTitle ?? "Episode \(episode)"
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
        guard lastPlayedTime != 0 else { return }
        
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
        videoContainer.addSubview(primaryRenderView)
        view.addSubview(errorBanner)
        videoContainer.addSubview(controlsOverlayView)
        setupGradientOverlay()
        
        videoContainer.addSubview(loadingIndicator)
        videoContainer.addSubview(centerPlayPauseButton)
        videoContainer.addSubview(progressContainer)
        
        videoContainer.addSubview(closeButton)
        videoContainer.addSubview(pipButton)
        
        videoContainer.addSubview(volumeContainer)
        
        videoContainer.addSubview(skipBackwardButton)
        videoContainer.addSubview(skipForwardButton)
        videoContainer.addSubview(speedIndicatorLabel)
        videoContainer.addSubview(subtitleButton)
        videoContainer.addSubview(skipSegmentButton)
        
        videoContainer.addSubview(subtitleLabel)
        videoContainer.addSubview(titleLabel)
        videoContainer.addSubview(moreButton)
        
        NSLayoutConstraint.activate([
            videoContainer.topAnchor.constraint(equalTo: view.topAnchor),
            videoContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            videoContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            videoContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            
            primaryRenderView.topAnchor.constraint(equalTo: videoContainer.topAnchor),
            primaryRenderView.leadingAnchor.constraint(equalTo: videoContainer.leadingAnchor),
            primaryRenderView.trailingAnchor.constraint(equalTo: videoContainer.trailingAnchor),
            primaryRenderView.bottomAnchor.constraint(equalTo: videoContainer.bottomAnchor),
            
            controlsOverlayView.topAnchor.constraint(equalTo: videoContainer.topAnchor),
            controlsOverlayView.leadingAnchor.constraint(equalTo: videoContainer.leadingAnchor),
            controlsOverlayView.trailingAnchor.constraint(equalTo: videoContainer.trailingAnchor),
            controlsOverlayView.bottomAnchor.constraint(equalTo: videoContainer.bottomAnchor),
            
            errorBanner.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            errorBanner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            errorBanner.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.92),
            errorBanner.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            
            progressContainer.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            progressContainer.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            progressContainer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            progressContainer.heightAnchor.constraint(equalToConstant: 46),
            
            closeButton.leadingAnchor.constraint(equalTo: progressContainer.leadingAnchor, constant: 4),
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            closeButton.widthAnchor.constraint(equalToConstant: 36),
            closeButton.heightAnchor.constraint(equalToConstant: 36),
            
            pipButton.leadingAnchor.constraint(equalTo: closeButton.trailingAnchor, constant: 12),
            pipButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            pipButton.widthAnchor.constraint(equalToConstant: 36),
            pipButton.heightAnchor.constraint(equalToConstant: 36),
            
            volumeContainer.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            volumeContainer.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            volumeContainer.widthAnchor.constraint(equalToConstant: 130),
            volumeContainer.heightAnchor.constraint(equalToConstant: 20),
            
            centerPlayPauseButton.centerXAnchor.constraint(equalTo: videoContainer.centerXAnchor),
            centerPlayPauseButton.centerYAnchor.constraint(equalTo: videoContainer.centerYAnchor),
            centerPlayPauseButton.widthAnchor.constraint(equalToConstant: 56),
            centerPlayPauseButton.heightAnchor.constraint(equalToConstant: 56),
            
            loadingIndicator.centerXAnchor.constraint(equalTo: centerPlayPauseButton.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: centerPlayPauseButton.centerYAnchor),
            
            skipBackwardButton.centerYAnchor.constraint(equalTo: centerPlayPauseButton.centerYAnchor),
            skipBackwardButton.trailingAnchor.constraint(equalTo: centerPlayPauseButton.leadingAnchor, constant: -24),
            skipBackwardButton.widthAnchor.constraint(equalToConstant: 44),
            skipBackwardButton.heightAnchor.constraint(equalToConstant: 44),
            
            skipForwardButton.centerYAnchor.constraint(equalTo: centerPlayPauseButton.centerYAnchor),
            skipForwardButton.leadingAnchor.constraint(equalTo: centerPlayPauseButton.trailingAnchor, constant: 24),
            skipForwardButton.widthAnchor.constraint(equalToConstant: 44),
            skipForwardButton.heightAnchor.constraint(equalToConstant: 44),
            
            speedIndicatorLabel.topAnchor.constraint(equalTo: videoContainer.safeAreaLayoutGuide.topAnchor, constant: 20),
            speedIndicatorLabel.centerXAnchor.constraint(equalTo: videoContainer.centerXAnchor),
            speedIndicatorLabel.widthAnchor.constraint(equalToConstant: 100),
            speedIndicatorLabel.heightAnchor.constraint(equalToConstant: 40),
            
            titleLabel.leadingAnchor.constraint(equalTo: progressContainer.leadingAnchor),
            titleLabel.bottomAnchor.constraint(equalTo: progressContainer.topAnchor, constant: -14),
            
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.bottomAnchor.constraint(equalTo: titleLabel.topAnchor, constant: -2),
            
            moreButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            moreButton.trailingAnchor.constraint(equalTo: progressContainer.trailingAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: 32),
            moreButton.heightAnchor.constraint(equalToConstant: 32),
            
            subtitleButton.trailingAnchor.constraint(equalTo: moreButton.leadingAnchor, constant: -8),
            subtitleButton.centerYAnchor.constraint(equalTo: moreButton.centerYAnchor),
            subtitleButton.widthAnchor.constraint(equalToConstant: 32),
            subtitleButton.heightAnchor.constraint(equalToConstant: 32),
            
            skipSegmentButton.trailingAnchor.constraint(equalTo: progressContainer.trailingAnchor),
            skipSegmentButton.bottomAnchor.constraint(equalTo: progressContainer.topAnchor, constant: -14),
            skipSegmentButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
        ])
    }
    
    private func setupGradientOverlay() {
        let gradientLayer = CAGradientLayer()
        gradientLayer.name = "gradientLayer"
        gradientLayer.colors = [
            UIColor.black.withAlphaComponent(0.5).cgColor,
            UIColor.black.withAlphaComponent(0.5).cgColor
        ]
        gradientLayer.locations = [0.0, 1.0]
        controlsOverlayView.layer.insertSublayer(gradientLayer, at: 0)
        self.gradientLayer = gradientLayer
    }
    
    private func setupActions() {
        centerPlayPauseButton.addTarget(self, action: #selector(centerPlayPauseTapped), for: .touchUpInside)
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        pipButton.addTarget(self, action: #selector(pipTapped), for: .touchUpInside)
        skipBackwardButton.addTarget(self, action: #selector(skipBackwardTapped), for: .touchUpInside)
        skipForwardButton.addTarget(self, action: #selector(skipForwardTapped), for: .touchUpInside)
        skipSegmentButton.addTarget(self, action: #selector(skipSegmentTapped), for: .touchUpInside)
        updateSkipButtonIcons()
        
        setupMoreButtonMenu()
        
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(containerDoubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false
        videoContainer.addGestureRecognizer(doubleTap)
        
        let tap = UITapGestureRecognizer(target: self, action: #selector(containerTapped))
        tap.require(toFail: doubleTap)
        tap.cancelsTouchesInView = false
        videoContainer.addGestureRecognizer(tap)
        
        centerPlayPauseButton.accessibilityLabel = "Play"
        closeButton.accessibilityLabel = "Close player"
        pipButton.accessibilityLabel = "Picture in Picture"
        subtitleButton.accessibilityLabel = "Subtitles"
        moreButton.accessibilityLabel = "More options"
        centerPlayPauseButton.accessibilityHint = "Toggles playback"
    }
    
    private func setupHoldGesture() {
        holdGesture = UILongPressGestureRecognizer(target: self, action: #selector(handleHoldGesture(_:)))
        holdGesture?.minimumPressDuration = 0.5
        if let g = holdGesture { videoContainer.addGestureRecognizer(g) }
    }
    
    private func setupMoreButtonMenu() {
        let currentSpeed = renderer.getSpeed()
        let speedOptions = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
        let speedActions = speedOptions.map { speed in
            UIAction(title: "\(speed)x", state: currentSpeed == speed ? .on : .off) { [weak self] _ in
                self?.renderer.setSpeed(speed)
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
        
        moreButton.menu = UIMenu(children: children)
        moreButton.showsMenuAsPrimaryAction = true
    }
    
    private func installVolumeHostingControllerIfNeeded() {
        guard volumeHostingController == nil else { return }
        
        struct VolumeHostView: View {
            var onVolumeChanged: (Float) -> Void
            @State private var volume: Float = 1.0
            
            var body: some View {
                HStack(spacing: 8) {
                    MusicProgressSlider(
                        value: Binding(get: { Double(volume) }, set: { newValue in
                            volume = Float(newValue)
                            onVolumeChanged(volume)
                        }),
                        inRange: 0...1.0,
                        activeFillColor: .white,
                        fillColor: .white,
                        textColor: .clear,
                        height: 6,
                        highlights: [],
                        showsTimeLabels: false,
                        onEditingChanged: { _ in }
                    )
                    .frame(width: 96, height: 20)
                    .accessibilityLabel("Volume")
                    
                    Image(systemName: volume <= 0 ? "speaker.slash.fill" : (volume < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 18)
                }
            }
        }
        
        let host = UIHostingController(rootView: AnyView(
            VolumeHostView(onVolumeChanged: { [weak self] volume in
                self?.renderer.setVolume(volume)
            })
        ))
        volumeHostingController = host
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        volumeContainer.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: volumeContainer.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: volumeContainer.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: volumeContainer.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: volumeContainer.trailingAnchor),
        ])
        host.didMove(toParent: self)
    }
    
    private func installProgressHostingControllerIfNeeded() {
        guard progressHostingController == nil else { return }
        
        struct ProgressHostView: View {
            @ObservedObject var model: ProgressModel
            var onEditingChanged: (Bool) -> Void
            
            var body: some View {
                VStack(spacing: 6) {
                    MusicProgressSlider(
                        value: Binding(get: { model.position }, set: { model.position = $0 }),
                        inRange: 0...max(model.duration, 1.0),
                        activeFillColor: .white,
                        fillColor: .white,
                        textColor: .clear,
                        height: 9,
                        highlights: model.highlights,
                        showsTimeLabels: false,
                        onEditingChanged: onEditingChanged
                    )
                    HStack {
                        Text(timeString(from: model.position))
                        Spacer()
                        Text("-" + timeString(from: max(model.duration, 1) - model.position))
                    }
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.7))
                    .monospacedDigit()
                }
            }
            
            private func timeString(from value: Double) -> String {
                let seconds = Double(value)
                guard seconds.isFinite, seconds > 0 else { return "00:00" }
                let total = Int(round(seconds))
                let s = total % 60
                let m = (total / 60) % 60
                let h = total / 3600
                if h > 0 {
                    return String(format: "%d:%02d:%02d", h, m, s)
                } else {
                    return String(format: "%02d:%02d", m, s)
                }
            }
        }
        
        let host = UIHostingController(rootView: AnyView(
            ProgressHostView(model: progressModel) { [weak self] editing in
                guard let self else { return }
                self.isSeeking = editing
                if editing {
                    self.controlsHideWorkItem?.cancel()
                    self.showControlsIfNeeded()
                } else {
                    self.renderer.seek(to: max(0, self.progressModel.position))
                    self.showControlsTemporarily()
                }
            }
        ))
        progressHostingController = host
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        host.view.isOpaque = false
        progressContainer.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: progressContainer.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: progressContainer.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: progressContainer.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: progressContainer.trailingAnchor),
        ])
        host.didMove(toParent: self)
    }
    
    @objc private func handleHoldGesture(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:   beginHoldSpeed()
        case .ended, .cancelled: endHoldSpeed()
        default: break
        }
    }
    
    private func beginHoldSpeed() {
        originalSpeed = renderer.getSpeed()
        let pref = UserDefaults.standard.float(forKey: "holdSpeedPlayer")
        let target = pref > 0 ? Double(pref) : 2.0
        renderer.setSpeed(target)
#if !os(tvOS)
        holdHaptic.impactOccurred()
#endif
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.speedIndicatorLabel.text = String(format: "%.1fx", target)
            UIView.animate(withDuration: 0.2) { self.speedIndicatorLabel.alpha = 1.0 }
        }
    }
    
    private func endHoldSpeed() {
        renderer.setSpeed(originalSpeed)
        DispatchQueue.main.async { [weak self] in
            UIView.animate(withDuration: 0.2) { self?.speedIndicatorLabel.alpha = 0.0 }
        }
    }
    
    // MARK: - Playback controls
    
    @objc private func playPauseTapped() {
        if renderer.isPausedState {
            renderer.play()
            updatePlayPauseButton(isPaused: false)
        } else {
            renderer.pausePlayback()
            updatePlayPauseButton(isPaused: true)
        }
    }
    
    @objc private func centerPlayPauseTapped() { playPauseTapped() }
    
    private var skipInterval: Double {
        let stored = UserDefaults.standard.double(forKey: "skipIntervalSeconds")
        return stored > 0 ? stored : 15.0
    }
    
    private static let availableSkipSymbolValues: Set<Int> = [5, 10, 15, 30, 45, 60, 75, 90]
    
    private func updateSkipButtonIcons() {
        let interval = Int(skipInterval)
        let suffix = Self.availableSkipSymbolValues.contains(interval) ? ".\(interval)" : ""
        let cfg = UIImage.SymbolConfiguration(pointSize: 32, weight: .semibold)
        skipBackwardButton.setImage(UIImage(systemName: "gobackward\(suffix)", withConfiguration: cfg), for: .normal)
        skipForwardButton.setImage(UIImage(systemName: "goforward\(suffix)", withConfiguration: cfg), for: .normal)
        skipBackwardButton.accessibilityLabel = "Skip back \(interval) seconds"
        skipForwardButton.accessibilityLabel = "Skip forward \(interval) seconds"
    }
    
    @objc private func skipBackwardTapped() {
        renderer.seek(by: -skipInterval)
        animateButtonTap(skipBackwardButton)
#if !os(tvOS)
        skipHaptic.impactOccurred()
#endif
        showControlsTemporarily()
    }
    
    @objc private func skipForwardTapped() {
        renderer.seek(by: skipInterval)
        animateButtonTap(skipForwardButton)
#if !os(tvOS)
        skipHaptic.impactOccurred()
#endif
        showControlsTemporarily()
    }
    
    private func animateButtonTap(_ button: UIButton) {
        UIView.animate(withDuration: 0.1, delay: 0, options: .curveEaseOut) {
            button.transform = CGAffineTransform(scaleX: 1.2, y: 1.2)
        } completion: { _ in
            UIView.animate(withDuration: 0.15, delay: 0, options: .curveEaseIn) {
                button.transform = .identity
            }
        }
    }
    
    private func updatePlayPauseButton(isPaused: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let cfg = UIImage.SymbolConfiguration(pointSize: 40, weight: .bold)
            let name = isPaused ? "play.fill" : "pause.fill"
            
            self.centerPlayPauseButton.setImage(UIImage(systemName: name, withConfiguration: cfg), for: .normal)
            self.centerPlayPauseButton.accessibilityLabel = isPaused ? "Play" : "Pause"
            
            if !self.centerPlayPauseButton.isHidden {
                UIView.animate(withDuration: 0.2, delay: 0, options: .curveEaseInOut) {
                    self.centerPlayPauseButton.transform = CGAffineTransform(scaleX: 1.1, y: 1.1)
                } completion: { _ in
                    UIView.animate(withDuration: 0.15) {
                        self.centerPlayPauseButton.transform = .identity
                    }
                }
            }
            self.showControlsTemporarily()
        }
    }
    
    @objc private func containerTapped() {
        controlsVisible ? hideControls(force: true) : showControlsTemporarily()
    }
    
    @objc private func containerDoubleTapped(_ gesture: UITapGestureRecognizer) {
        let isForward = gesture.location(in: videoContainer).x >= videoContainer.bounds.midX
        let interval = skipInterval
        renderer.seek(by: isForward ? interval : -interval)
        showControlsTemporarily()
#if !os(tvOS)
        skipHaptic.impactOccurred()
#endif
        animateButtonTap(isForward ? skipForwardButton : skipBackwardButton)
    }
    
    private func showControlsIfNeeded() {
        guard !controlsVisible else { return }
        controlsVisible = true
        syncProgressModelWithCachedPosition()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            UIView.animate(withDuration: 0.25, delay: 0, options: .curveEaseOut) {
                self.setControlsAlpha(1.0)
            }
        }
    }
    
    private func showControlsTemporarily() {
        controlsHideWorkItem?.cancel()
        controlsVisible = true
        syncProgressModelWithCachedPosition()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            UIView.animate(withDuration: 0.25, delay: 0, options: .curveEaseOut) {
                self.setControlsAlpha(1.0)
            }
        }
        let work = DispatchWorkItem { [weak self] in self?.hideControls() }
        controlsHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: work)
    }
    
    private func syncProgressModelWithCachedPosition() {
        guard !isSeeking, cachedPosition.isFinite, cachedPosition >= 0 else { return }
        if progressModel.position != cachedPosition {
            progressModel.position = cachedPosition
        }
    }
    
    private func hideControls(force: Bool = false) {
        controlsHideWorkItem?.cancel()
        guard force || (!isSeeking && !renderer.isPausedState && !renderer.isLoadingState) else { return }
        controlsVisible = false
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            UIView.animate(withDuration: 0.25, delay: 0, options: .curveEaseIn) {
                self.setControlsAlpha(0.0)
            }
        }
    }
    
    private func setControlsAlpha(_ alpha: CGFloat) {
        let interactive = alpha > 0.01
        let controls: [UIView] = [
            centerPlayPauseButton,
            progressContainer,
            closeButton,
            pipButton,
            volumeContainer,
            skipBackwardButton,
            skipForwardButton,
            subtitleLabel,
            titleLabel,
            moreButton
        ]
        
        for control in controls {
            control.alpha = alpha
            control.isUserInteractionEnabled = interactive
        }
        controlsOverlayView.alpha = alpha
        
        if !subtitleButton.isHidden {
            subtitleButton.alpha = alpha
            subtitleButton.isUserInteractionEnabled = interactive
        }
    }
    
    @objc private func closeTapped() {
        persistProgress(position: cachedPosition, duration: cachedDuration, force: true)
        pipController?.cancelPendingStart()
        pipController?.delegate = nil
        if pipController?.isPictureInPictureActive == true { pipController?.stopPictureInPicture() }
        renderer.stop()
        ProgressManager.shared.flushPendingSave()
        deactivateAudioSession()
        if presentingViewController != nil {
            dismiss(animated: true)
        } else {
            view.window?.rootViewController?.dismiss(animated: true)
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
        guard let segment = currentActiveSegment(at: cachedPosition) else { return }
        guard let target = resolvedEnd(for: segment, duration: cachedDuration) else { return }
        renderer.seek(to: max(0, target))
        showControlsTemporarily()
    }
    
    private func updatePosition(_ position: Double, duration: Double) {
        self.cachedDuration = duration
        self.cachedPosition = position
        
        let now = CACurrentMediaTime()
        if now - lastUIUpdateTime > 0.1 {
            lastUIUpdateTime = now
            
            if duration > 0 {
                self.installProgressHostingControllerIfNeeded()
                self.updateProgressHighlights(duration: duration)
            }
            
            if controlsVisible, !isSeeking, self.progressModel.position != position {
                self.progressModel.position = position
            }
            
            let clampedDuration = max(duration, 1.0)
            if self.progressModel.duration != clampedDuration {
                self.progressModel.duration = clampedDuration
            }
            self.updateActiveSkipSegment(at: position, duration: duration)
            
            if !self.didFetchIntroDB, duration.isFinite, duration > 0, let info = self.mediaInfo {
                self.didFetchIntroDB = true
                self.fetchIntroDBSegments(for: info, durationMs: Int((duration * 1000).rounded()))
            }
            
            if self.pipController?.isPictureInPictureActive == true {
                self.pipController?.invalidatePlaybackState()
            }
        }
        
        persistProgress(position: position, duration: duration)
    }
    
    private func persistProgress(position: Double, duration: Double, force: Bool = false) {
        guard position.isFinite, position >= 0,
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
        IntroDBService.shared.fetchSegments(for: info, durationMs: durationMs) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let segments):
                DispatchQueue.main.async {
                    self.introDBSegments = segments
                    self.lastHighlightDuration = -1
                    self.updateProgressHighlights(duration: self.cachedDuration)
                    self.updateActiveSkipSegment(at: self.cachedPosition, duration: self.cachedDuration)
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
        
        let highlights = IntroDBService.shared.highlights(for: introDBSegments, duration: duration)
        progressModel.highlights = highlights.map {
            ProgressHighlight(start: $0.start, end: $0.end, color: Color($0.color), label: $0.label)
        }
    }
    
    private func currentActiveSegment(at position: Double, duration: Double? = nil) -> IntroDBSegment? {
        IntroDBService.shared.activeSegment(at: position, in: introDBSegments, duration: duration ?? cachedDuration)
    }
    
    private func updateActiveSkipSegment(at position: Double, duration: Double) {
        if introDBSegments.isEmpty && activeSkipSegmentID == nil { return }
        
        let active = currentActiveSegment(at: position, duration: duration)
        let newID = active?.id
        guard newID != activeSkipSegmentID else { return }
        activeSkipSegmentID = newID
        if let active { showSkipButton(for: active) } else { hideSkipButton() }
    }
    
    private func showSkipButton(for segment: IntroDBSegment) {
        skipSegmentButton.setTitle("Skip \(segment.db.title)", for: .normal)
        skipSegmentButton.backgroundColor = segment.db.uiColor.withAlphaComponent(0.55)
        skipSegmentButton.isUserInteractionEnabled = true
        guard skipSegmentButton.isHidden || skipSegmentButton.alpha < 1 else { return }
        skipSegmentButton.isHidden = false
        UIView.animate(withDuration: 0.2) { self.skipSegmentButton.alpha = 1.0 }
    }
    
    private func hideSkipButton() {
        guard !skipSegmentButton.isHidden else { return }
        UIView.animate(withDuration: 0.2, animations: {
            self.skipSegmentButton.alpha = 0.0
        }, completion: { _ in
            self.skipSegmentButton.isHidden = true
            self.skipSegmentButton.isUserInteractionEnabled = false
        })
    }
    
    private func resolvedEnd(for segment: IntroDBSegment, duration: Double) -> Double? {
        segment.resolvedEnd(duration: duration)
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
            self.currentSubtitleSource = nil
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
        subtitleButton.menu = UIMenu(title: "Subtitles", children: [trackMenu, appearanceMenu])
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
        let cfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        let name = subtitleIsVisible ? "captions.bubble.fill" : "captions.bubble"
        subtitleButton.setImage(UIImage(systemName: name, withConfiguration: cfg), for: .normal)
    }
    
    private func loadSubtitles(_ urls: [String]) {
        subtitleURLs = urls
        guard !urls.isEmpty else { return }
        subtitleButton.isHidden = false
        currentSubtitleIndex = 0
        currentSubtitleSource = .external(0)
        UserDefaults.standard.set(true, forKey: "subtitles_isVisible")
        renderer.applySubtitleStyle(currentSubtitleStyle())
        renderer.setSubtitleVisible(true)
        loadCurrentSubtitle()
        updateSubtitleButtonAppearance()
        updateSubtitleMenu()
    }
    
    private func loadCurrentSubtitle() {
        guard currentSubtitleIndex < subtitleURLs.count else { return }
        let urlString = subtitleURLs[currentSubtitleIndex]
        renderer.clearCurrentSubtitleTrack()
        renderer.addSubtitleTrack(urlString: urlString)
        renderer.setSubtitleVisible(subtitleIsVisible)
        Logger.shared.log("Loading subtitle: \(urlString)", type: "Info")
    }
    
    private var subtitleIsVisible: Bool {
        UserDefaults.standard.bool(forKey: "subtitles_isVisible")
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
    
    private func presentStartupErrorAlert(message: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let ac = UIAlertController(title: "Playback Error", message: message, preferredStyle: .alert)
            ac.addAction(UIAlertAction(title: "OK", style: .default))
            ac.addAction(UIAlertAction(title: "View Logs", style: .default) { [weak self] _ in
                self?.viewLogsTapped()
            })
            if self.presentedViewController == nil {
                self.present(ac, animated: true)
            }
        }
    }
    
    private func showTransientErrorBanner(_ message: String, duration: TimeInterval = 4.0) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.showErrorBanner(message)
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(self.hideErrorBanner), object: nil)
            self.perform(#selector(self.hideErrorBanner), with: nil, afterDelay: duration)
        }
    }
    
    @objc private func hideErrorBanner() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            UIView.animate(withDuration: 0.25) {
                self.errorBanner.alpha = 0.0
            } completion: { _ in
                self.errorBanner.transform = .identity
            }
        }
    }
    
    @objc private func handleLoggerNotification(_ note: Notification) {
        guard let info = note.userInfo,
              let message = info["message"] as? String,
              let type = info["type"] as? String else { return }
        
        guard type.lowercased() == "error" else { return }
        showTransientErrorBanner(message)
    }
    
    private func showErrorBanner(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard let label = self.errorBanner.viewWithTag(101) as? UILabel else { return }
            label.text = message
            
            self.errorBanner.transform = .identity
            self.view.bringSubviewToFront(self.errorBanner)
            UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0.6, options: .curveEaseOut) {
                self.errorBanner.alpha = 1.0
                self.errorBanner.transform = CGAffineTransform(translationX: 0, y: 4)
            }
        }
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
            persistProgress(position: cachedPosition, duration: cachedDuration, force: true)
        }
    }
    func renderer(_ renderer: MPVRenderer, didChangeLoading isLoading: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if isLoading {
                self.centerPlayPauseButton.isHidden = true
                self.loadingIndicator.alpha = 1.0
                self.loadingIndicator.startAnimating()
            } else {
                self.loadingIndicator.stopAnimating()
                self.loadingIndicator.alpha = 0.0
                self.centerPlayPauseButton.isHidden = false
                self.updatePlayPauseButton(isPaused: self.renderer.isPausedState)
            }
        }
    }
    func renderer(_ renderer: MPVRenderer, didBecomeReadyToSeek: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderer.applySubtitleStyle(self.currentSubtitleStyle())
            self.renderer.setSubtitleVisible(self.subtitleIsVisible)
            
            self.updatePlayPauseButton(isPaused: self.renderer.isPausedState)
            
            if let t = self.pendingSeekTime {
                self.renderer.seek(to: t)
                Logger.shared.log("Resumed from \(Int(t))s", type: "Progress")
                self.pendingSeekTime = nil
            }
            if let subs = self.pendingSubtitleURLs {
                self.pendingSubtitleURLs = nil
                self.loadSubtitles(subs)
            }
            self.setupMoreButtonMenu()
        }
    }
    func renderer(_ renderer: MPVRenderer, didFailWith message: String) {
        showTransientErrorBanner("Playback error: \(message)", duration: 6.0)
    }
    func renderer(_ renderer: MPVRenderer, didUpdateSubtitleTracks tracks: [SubtitleTrackInfo]) {
        embeddedSubtitleTracks = tracks
        
        if currentSubtitleSource == nil, pendingSubtitleURLs == nil,
           let autoSelected = tracks.first(where: { $0.isSelected && !$0.isExternal }) {
            currentSubtitleSource = .embedded(autoSelected.id)
        }
        
        if !tracks.isEmpty {
            subtitleButton.isHidden = false
        }
        updateSubtitleButtonAppearance()
        updateSubtitleMenu()
    }
    
    func renderer(_ renderer: MPVRenderer, didUpdateAudioTracks tracks: [AudioTrackInfo]) {
        audioTracks = tracks
        if currentAudioTrackID == nil, let selected = tracks.first(where: { $0.isSelected }) {
            currentAudioTrackID = selected.id
        }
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
        let target = max(0, cachedPosition + CMTimeGetSeconds(interval))
        renderer.seek(to: target)
        completion()
    }
    
    public func pipControllerIsPlaying(_ c: PiPController) -> Bool { !renderer.isPausedState }
    
    public func pipControllerDuration(_ c: PiPController) -> Double { cachedDuration }
    
    public func pipControllerCurrentTime(_ c: PiPController) -> Double { cachedPosition }
    
    @objc private func appWillResignActive() {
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
