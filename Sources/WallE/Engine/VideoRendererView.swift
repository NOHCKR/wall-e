import AppKit
import AVFoundation

@MainActor
final class VideoRendererView: NSView {
    private let queuePlayer: AVQueuePlayer
    private let playerLayer: AVPlayerLayer
    private var playerLooper: AVPlayerLooper?

    private var currentURL: URL?
    private var isPausedState: Bool = false
    private var desiredVolume: Float = 0.7
    private var desiredMuted: Bool = true
    private var desiredPlaybackRate: Float = 1.0

    override init(frame frameRect: NSRect) {
        self.queuePlayer = AVQueuePlayer()
        self.playerLayer = AVPlayerLayer(player: queuePlayer)
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        self.queuePlayer = AVQueuePlayer()
        self.playerLayer = AVPlayerLayer(player: queuePlayer)
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        queuePlayer.actionAtItemEnd = .none
        queuePlayer.preventsDisplaySleepDuringVideoPlayback = false
        queuePlayer.isMuted = desiredMuted
        queuePlayer.volume = desiredVolume

        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.backgroundColor = NSColor.black.cgColor
        playerLayer.frame = bounds
        playerLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]

        layer?.addSublayer(playerLayer)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    func load(url: URL, muted: Bool, volume: Double, playbackRate: Double, paused: Bool) {
        stopAndClear()

        currentURL = url
        desiredMuted = muted
        desiredVolume = Float(max(0.0, min(1.0, volume)))
        desiredPlaybackRate = Float(max(0.5, min(2.0, playbackRate)))
        isPausedState = paused

        let asset = AVURLAsset(url: url)
        let templateItem = AVPlayerItem(asset: asset)
        templateItem.audioTimePitchAlgorithm = .timeDomain

        playerLooper = AVPlayerLooper(player: queuePlayer, templateItem: templateItem)
        queuePlayer.isMuted = desiredMuted
        queuePlayer.volume = desiredVolume

        if isPausedState {
            queuePlayer.pause()
        } else {
            queuePlayer.playImmediately(atRate: desiredPlaybackRate)
        }
    }

    func reload() {
        guard let url = currentURL else { return }
        load(
            url: url,
            muted: desiredMuted,
            volume: Double(desiredVolume),
            playbackRate: Double(desiredPlaybackRate),
            paused: isPausedState
        )
    }

    func setMuted(_ muted: Bool) {
        desiredMuted = muted
        queuePlayer.isMuted = muted
    }

    func setVolume(_ volume: Double) {
        desiredVolume = Float(max(0.0, min(1.0, volume)))
        queuePlayer.volume = desiredVolume
    }

    func setPlaybackRate(_ rate: Double) {
        desiredPlaybackRate = Float(max(0.5, min(2.0, rate)))
        if !isPausedState {
            queuePlayer.rate = desiredPlaybackRate
        }
    }

    func setPaused(_ paused: Bool) {
        isPausedState = paused
        if paused {
            queuePlayer.pause()
        } else {
            queuePlayer.playImmediately(atRate: desiredPlaybackRate)
        }
    }

    func stopAndClear() {
        queuePlayer.pause()
        playerLooper?.disableLooping()
        playerLooper = nil
        queuePlayer.removeAllItems()
    }

    deinit {
        queuePlayer.pause()
    }
}
