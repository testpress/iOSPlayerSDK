//
//  TPStreamPlayerUIKitView.swift
//  TPStreamsSDK
//
//  Created by Testpress on 20/07/23.
//

import Foundation
import UIKit
import CoreMedia


public class TPStreamPlayerViewController: UIViewController {
    public var player: TPAVPlayer?{
        didSet {
            if let obs = playerTimeObserver, let oldPlayer = oldValue {
                oldPlayer.removeTimeObserver(obs)
                playerTimeObserver = nil
            }
            guard let player = player else {
                playerTimeControlObservation = nil
                updateWatermarkPlaybackState(isPlaying: false)
                return
            }
            if isViewLoaded {
                handlePlayerInitializationError()
            }
            setupPlayerStatusObserver(for: player)
            setupPlayerTimeControlObserver(for: player)
            setupPlayerTimeObserver()
            showLiveStreamNotice()
            player.onError = showError
        }
    }
    private var playerStatusObservation: NSKeyValueObservation?
    private var playerTimeControlObservation: NSKeyValueObservation?
    private var playerTimeObserver: Any?
    
    public var activeSubtitleTrack: SubtitleTrack? {
        didSet {
            guard activeSubtitleTrack != oldValue else { return }
            subtitleView.setTrack(activeSubtitleTrack)
            if isViewLoaded {
                controlsView.selectedSubtitleTrack = activeSubtitleTrack
                textWatermarkOverlayView.setReservedBottomHeight(subtitleReservedHeight)
            }
            delegate?.onSubtitleStateChanged(enabled: activeSubtitleTrack != nil, language: activeSubtitleTrack?.language)
        }
    }

    /// Height of the bottom band reserved for subtitles, when captions are enabled
    /// and a track is selected. Otherwise no space is reserved.
    private var subtitleReservedHeight: CGFloat {
        config.enableCaptions && activeSubtitleTrack != nil ? SubtitleView.reservedBottomBandHeight : 0
    }
    
    public var delegate: TPStreamPlayerViewControllerDelegate?
    public var autoFullScreenOnRotate = true
    public var config = TPStreamPlayerConfiguration(){
        didSet {
            controlsView.playerConfig = config
            textWatermarkOverlayView.setWatermarks(config.watermarks.compactMap { $0 as? TextWatermarkConfig })
            imageWatermarkOverlayView.setImageWatermarks(config.watermarks.compactMap { $0 as? ImageWatermarkConfig })
        }
    }
    private var controlsVisibilityTimer: Timer?
    private weak var fullScreenViewController: TPStreamFullScreenViewController?
    private var orientationObserver: Any?
    private var lastDeviceOrientation: UIDeviceOrientation = .unknown
    private var isPresentingFullScreen = false
    private var isManualFullScreen = false
    public private(set) var isFullScreen: Bool = false {
        didSet {
            controlsView.isFullScreen = isFullScreen
            subtitleView.isFullScreen = isFullScreen
            setNeedsStatusBarAppearanceUpdate()
        }
    }
    override public var prefersStatusBarHidden: Bool {
        return isFullScreen
    }
    
    private lazy var videoView: TPVideoPlayerUIView = {
        let view = TPVideoPlayerUIView(frame: view.frame)
        view.backgroundColor = .black
        view.player = player
        view.onVideoRectChanged = { [weak self] rect in
            self?.textWatermarkOverlayView.setWatermarkContentRect(rect)
            self?.imageWatermarkOverlayView.setWatermarkContentRect(rect)
        }
        return view
    }()
    
    private lazy var controlsView: PlayerControlsUIView = {
        guard let view = bundle.loadNibNamed("PlayerControls", owner: nil, options: nil)?.first as? PlayerControlsUIView else {
            fatalError("Could not load PlayerControls view from nib.")
        }
        view.player = TPStreamPlayer(player: self.player!, userId: config.userId)
        view.playerConfig = config
        view.frame = view.bounds
        view.isHidden = true
        view.fullScreenToggleDelegate = self
        view.controlsDelegate = self
        view.parentViewController = self
        view.onSubtitleTrackSelected = { [weak self] track in
            self?.activeSubtitleTrack = track
        }
        return view
    }()
    
    private lazy var subtitleView: SubtitleView = {
        let view = SubtitleView(frame: .zero)
        return view
    }()
    
    private lazy var textWatermarkOverlayView = TextWatermarkOverlayView(frame: .zero)
    private lazy var imageWatermarkOverlayView = ImageWatermarkOverlayView(frame: .zero)
    
    private lazy var noticeView: UIView = {
        let view = UIView(frame: view.frame)
        view.isHidden = true
        view.backgroundColor = UIColor.black
        view.addSubview(noticeMessageLabel)
        return view
    }()
    
    private lazy var containerView: UIView = {
        let view = UIView(frame: view.bounds)
        view.backgroundColor = .black
        view.addSubview(videoView)
        view.addSubview(textWatermarkOverlayView)
        view.addSubview(imageWatermarkOverlayView)
        view.addSubview(subtitleView)
        view.addSubview(controlsView)
        view.addSubview(noticeView)
        view.bringSubviewToFront(controlsView)
        return view
    }()
    
    private lazy var noticeMessageLabel: UILabel = {
        let messageLabel = UILabel(frame: view.frame)
        messageLabel.textAlignment = .center
        messageLabel.textColor = .white
        messageLabel.numberOfLines = 4
        return messageLabel
    }()
    
    deinit {
        if let observer = orientationObserver {
            NotificationCenter.default.removeObserver(observer)
            orientationObserver = nil
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
        }
        if let fullScreenVC = fullScreenViewController {
            fullScreenVC.onDismiss = nil
            let dismisser = fullScreenVC.presentingViewController ?? fullScreenVC
            dismisser.dismiss(animated: false)
        }
        playerStatusObservation = nil
        playerTimeControlObservation = nil
        if let observer = playerTimeObserver, let player = player {
            player.removeTimeObserver(observer)
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(containerView)
        
        setupTapGesture()
        setupOrientationObserver()
        handlePlayerInitializationError()
        controlsView.selectedSubtitleTrack = activeSubtitleTrack
    }
    
    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if config.startInFullscreen && !isFullScreen {
            enterFullScreen()
        }
    }
    
    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let isDisappearing = isMovingFromParent || isBeingDismissed || navigationController?.isBeingDismissed == true
        guard isFullScreen, !isPresentingFullScreen, isDisappearing else { return }
        exitFullScreen()
    }
    
    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutContainerSubviews()
    }

    private func layoutContainerSubviews() {
        containerView.frame = containerView.superview!.bounds
        videoView.frame = containerView.bounds
        subtitleView.frame = containerView.bounds
        textWatermarkOverlayView.frame = containerView.bounds
        textWatermarkOverlayView.setWatermarkContentRect(videoView.videoRect)
        textWatermarkOverlayView.setReservedBottomHeight(subtitleReservedHeight)
        imageWatermarkOverlayView.frame = containerView.bounds
        imageWatermarkOverlayView.setWatermarkContentRect(videoView.videoRect)
        controlsView.frame = containerView.bounds
        noticeView.frame = containerView.bounds
        noticeMessageLabel.frame = noticeView.bounds
    }
    
    public override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.layoutContainerSubviews()
        })
    }

    private func setupOrientationObserver() {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        orientationObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleDeviceOrientationChange()
        }
    }

    private func handleDeviceOrientationChange() {
        guard autoFullScreenOnRotate else { return }
        let isVisible = isFullScreen ? (fullScreenViewController?.view.window != nil) : (isViewLoaded && view.window != nil)
        guard isVisible else { return }

        let currentOrientation = UIDevice.current.orientation
        guard currentOrientation == .portrait || currentOrientation == .landscapeLeft || currentOrientation == .landscapeRight else { return }
        guard currentOrientation != lastDeviceOrientation else { return }
        lastDeviceOrientation = currentOrientation
        
        switch currentOrientation {
        case .landscapeLeft, .landscapeRight:
            if isFullScreen {
                isManualFullScreen = false
            } else if !isManualFullScreen {
                enterFullScreen()
            }
        case .portrait:
            if isFullScreen && !isManualFullScreen {
                exitFullScreen()
            } else if !isFullScreen {
                isManualFullScreen = false
            }
        default:
            break
        }
    }
    
    private func setupPlayerStatusObserver(for player: TPAVPlayer) {
        playerStatusObservation = player.observe(\.initializationStatus, options: [.new]) { [weak self] (_, change) in
            guard let self = self else { return }

            if let status = change.newValue {
                switch status {
                case "error":
                    let errorInfo = self.player!.initializationErrorContext!
                    self.showError(error: errorInfo.error, sentryIssueId: errorInfo.sentryIssueId)
                case "ready":
                    self.noticeView.isHidden = true
                    self.showLiveStreamNotice()
                    if self.config.autoSelectFirstSubtitle,
                       self.activeSubtitleTrack == nil,
                       let firstTrack = self.player?.asset?.video?.tracks.first {
                        self.activeSubtitleTrack = firstTrack
                    }
                default:
                    break
                }
            }
        }
    }
    
    private func setupPlayerTimeControlObserver(for player: TPAVPlayer) {
        playerTimeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.player === player else { return }
                self.updateWatermarkPlaybackState(isPlaying: player.timeControlStatus == .playing)
            }
        }
        updateWatermarkPlaybackState(isPlaying: player.timeControlStatus == .playing)
    }

    private func updateWatermarkPlaybackState(isPlaying: Bool) {
        if isPlaying {
            textWatermarkOverlayView.resumeWatermarks()
        } else {
            textWatermarkOverlayView.pauseWatermarks()
        }
        imageWatermarkOverlayView.setPlaying(isPlaying)
    }

    private func setupPlayerTimeObserver() {
        let interval = CMTime(seconds: 0.1, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
        playerTimeObserver = player?.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            self?.subtitleView.updateSubtitle(at: CMTimeGetSeconds(time))
        }
    }
    
    private func showLiveStreamNotice(){
        guard let player = player,
                  let liveStream = player.asset?.liveStream,
                  let noticeMessage = liveStream.noticeMessage else {
                return
            }
        
        if liveStream.transcodeRecordedVideo && player.asset?.video != nil {
            return
        }
        
        showNotice(withMessage: noticeMessage)
    }
    
    private func setupTapGesture() {
        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(toggleControlsVisibility))
        containerView.addGestureRecognizer(tapGesture)
    }
    
    @objc private func toggleControlsVisibility() {
        controlsView.isHidden = !controlsView.isHidden
        imageWatermarkOverlayView.setControlsVisible(!controlsView.isHidden)
        
        // Hide controls view after 10 seconds
        if !controlsView.isHidden {
            controlsVisibilityTimer?.invalidate()
            controlsVisibilityTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in
                self?.controlsView.isHidden = true
                self?.imageWatermarkOverlayView.setControlsVisible(false)
            }
        }
    }
    
    private func handlePlayerInitializationError() {
        guard let player = player, let errorContext = player.initializationErrorContext else { return }
        
        showError(error: errorContext.error, sentryIssueId: errorContext.sentryIssueId)
    }
    
    private func showError(error: Error, sentryIssueId: String?) {
        var message: String
        if let tpStreamPlayerError = error as? TPStreamPlayerError {
            message = "\(tpStreamPlayerError.message)\nError code: \(tpStreamPlayerError.code)"
        } else {
            message = error.localizedDescription
        }
        
        if let sentryIssueId = sentryIssueId {
            message += "\nPlayerId: \(sentryIssueId)"
        }
        
        showNotice(withMessage: message)
    }
    
    private func showNotice(withMessage message: String){
        noticeView.isHidden = false
        containerView.bringSubviewToFront(noticeView)
        noticeMessageLabel.text = message
    }
}


extension TPStreamPlayerViewController: FullScreenToggleDelegate, PlayerControlsDelegate {
    private var currentWindowScene: UIWindowScene? {
        if let scene = view.window?.windowScene {
            return scene
        }
        return UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.first as? UIWindowScene
    }

    private var topMostViewController: UIViewController? {
        let root = view.window?.rootViewController
            ?? currentWindowScene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
            ?? self.parent
            ?? self
        var top: UIViewController = root
        while let presented = top.presentedViewController {
            top = presented
        }
        return top
    }

    public func enterFullScreen() {
        enterFullScreen(retryCount: 0)
    }

    private func enterFullScreen(retryCount: Int) {
        guard !isFullScreen, !isPresentingFullScreen else { return }
        guard let presenter = topMostViewController, presenter.view.window != nil else { return }
        if presenter.isBeingPresented || presenter.isBeingDismissed {
            guard retryCount < 3 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.enterFullScreen(retryCount: retryCount + 1)
            }
            return
        }

        if !UIDevice.current.orientation.isLandscape {
            isManualFullScreen = true
        }

        lastDeviceOrientation = UIDevice.current.orientation
        delegate?.willEnterFullScreenMode()

        let fullScreenVC = makeFullScreenViewController()
        self.fullScreenViewController = fullScreenVC
        embedContainerView(in: fullScreenVC)
        presentFullScreen(on: presenter, fullScreenVC: fullScreenVC)
    }

    private func makeFullScreenViewController() -> TPStreamFullScreenViewController {
        let fullScreenVC = TPStreamFullScreenViewController()
        fullScreenVC.modalPresentationStyle = .fullScreen
        fullScreenVC.targetOrientation = targetLandscapeOrientation(for: UIDevice.current.orientation)
        fullScreenVC.onLayout = { [weak self] in
            self?.layoutContainerSubviews()
        }
        fullScreenVC.onDismiss = { [weak self] in
            guard let self = self, self.isFullScreen else { return }
            self.prepareForExitFullScreen()
            self.changeOrientation(orientation: .portrait, animated: false)
            self.cleanupFullScreenHierarchy()
        }
        return fullScreenVC
    }

    private func embedContainerView(in fullScreenVC: TPStreamFullScreenViewController) {
        containerView.removeFromSuperview()
        fullScreenVC.view.addSubview(containerView)
        containerView.frame = fullScreenVC.view.bounds
        containerView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controlsView.parentViewController = fullScreenVC
    }

    private func presentFullScreen(on presenter: UIViewController, fullScreenVC: TPStreamFullScreenViewController) {
        isPresentingFullScreen = true
        presenter.present(fullScreenVC, animated: false) { [weak self] in
            guard let self = self else { return }
            self.isPresentingFullScreen = false
            self.isFullScreen = true
            if let scene = self.currentWindowScene, scene.interfaceOrientation.isPortrait {
                self.changeOrientation(orientation: fullScreenVC.targetOrientation)
            }
            self.layoutContainerSubviews()
            self.delegate?.didEnterFullScreenMode()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.rollbackFullScreenPresentationStateIfNeeded()
        }
    }

    private func rollbackFullScreenPresentationStateIfNeeded() {
        guard isPresentingFullScreen,
              fullScreenViewController?.presentingViewController == nil,
              fullScreenViewController?.isBeingPresented != true else { return }
        isPresentingFullScreen = false
        containerView.removeFromSuperview()
        view.addSubview(containerView)
        containerView.frame = view.bounds
        controlsView.parentViewController = self
        fullScreenViewController = nil
        layoutContainerSubviews()
    }

    private func targetLandscapeOrientation(for deviceOrientation: UIDeviceOrientation) -> UIInterfaceOrientationMask {
        switch deviceOrientation {
        case .landscapeLeft:
            return .landscapeRight
        case .landscapeRight:
            return .landscapeLeft
        default:
            return .landscapeRight
        }
    }

    public func exitFullScreen() {
        guard isFullScreen else { return }

        prepareForExitFullScreen()

        guard let fullScreenVC = self.fullScreenViewController else {
            changeOrientation(orientation: .portrait, animated: false)
            cleanupFullScreenHierarchy()
            return
        }

        fullScreenVC.onDismiss = nil
        fullScreenVC.presentedViewController?.dismiss(animated: false)

        let dismisser = fullScreenVC.presentingViewController ?? fullScreenVC
        UIView.performWithoutAnimation {
            dismisser.dismiss(animated: false) { [weak self] in
                guard let self = self else { return }
                self.changeOrientation(orientation: .portrait, animated: false)
                self.cleanupFullScreenHierarchy()
            }
        }
    }

    private func prepareForExitFullScreen() {
        if UIDevice.current.orientation.isLandscape {
            isManualFullScreen = true
        }
        lastDeviceOrientation = UIDevice.current.orientation
        delegate?.willExitFullScreenMode()
    }

    private func cleanupFullScreenHierarchy() {
        guard isFullScreen else { return }
        containerView.removeFromSuperview()
        view.addSubview(containerView)
        containerView.frame = view.bounds
        containerView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controlsView.parentViewController = self
        fullScreenViewController = nil
        isFullScreen = false
        layoutContainerSubviews()
        DispatchQueue.main.async { [weak self] in
            self?.delegate?.didExitFullScreenMode()
        }
    }

    func changeOrientation(orientation: UIInterfaceOrientationMask, animated: Bool = true) {
        guard #available(iOS 16.0, *) else {
            UIDevice.current.setValue(orientation.toUIInterfaceOrientation.rawValue, forKey: "orientation")
            UIViewController.attemptRotationToDeviceOrientation()
            return
        }

        guard let scene = currentWindowScene else { return }
        let updateGeometry = {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { error in
                print("[TPStreamsSDK] requestGeometryUpdate failed: \(error.localizedDescription)")
            }
        }

        if animated {
            updateGeometry()
        } else {
            UIView.performWithoutAnimation {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                updateGeometry()
                CATransaction.commit()
            }
        }
    }

    func didTapReplay() {
        controlsView.player?.replay()
        delegate?.didTapReplay()
    }
}

public protocol TPStreamPlayerViewControllerDelegate {
    func willEnterFullScreenMode()
    func didEnterFullScreenMode()
    func willExitFullScreenMode()
    func didExitFullScreenMode()
    func didTapReplay()
    func onSubtitleStateChanged(enabled: Bool, language: String?)
}

public extension TPStreamPlayerViewControllerDelegate {
    func didTapReplay() {}
    func onSubtitleStateChanged(enabled: Bool, language: String?) {}
}
