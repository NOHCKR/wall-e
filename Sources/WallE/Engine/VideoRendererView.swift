import AppKit
import AVFoundation

@MainActor
final class VideoRendererView: NSView {
    private let queuePlayer: AVQueuePlayer
    private let playerLayer: AVPlayerLayer
    private var playerLooper: AVPlayerLooper?

    private var currentURL: URL?
    private var currentAssetDuration: Double = 0
    private var isPausedState: Bool = false
    private var desiredVolume: Float = 0.7
    private var desiredMuted: Bool = true
    private var desiredPlaybackRate: Float = 1.0
    private var desiredRandomStart: Bool = false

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

    func load(
        url: URL,
        muted: Bool,
        volume: Double,
        playbackRate: Double,
        paused: Bool,
        randomStart: Bool = false
    ) {
        stopAndClear()

        currentURL = url
        currentAssetDuration = 0
        desiredMuted = muted
        desiredVolume = Float(max(0.0, min(1.0, volume)))
        desiredPlaybackRate = Float(max(0.5, min(2.0, playbackRate)))
        isPausedState = paused
        desiredRandomStart = randomStart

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

        // Load duration asynchronously so we can jump to a random timestamp seamlessly
        Task { @MainActor [weak self] in
            guard let self, self.currentURL == url else { return }
            if let dur = try? await asset.load(.duration), dur.seconds.isFinite, dur.seconds > 2.0 {
                self.currentAssetDuration = dur.seconds
                if self.desiredRandomStart {
                    self.seekToRandomTimestamp()
                }
            }
        }
    }

    func seekToRandomTimestamp() {
        let dur: Double
        if currentAssetDuration > 2.0 {
            dur = currentAssetDuration
        } else if let itemDur = queuePlayer.currentItem?.duration, itemDur.seconds.isFinite, itemDur.seconds > 2.0 {
            dur = itemDur.seconds
            currentAssetDuration = dur
        } else {
            return
        }

        // Pick a random timestamp between 5% and 88% of duration (avoiding black intros/outros)
        let minSec = dur * 0.05
        let maxSec = max(minSec + 0.5, dur * 0.88)
        let targetSec = Double.random(in: minSec...maxSec)
        let targetTime = CMTime(seconds: targetSec, preferredTimescale: 600)

        queuePlayer.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isPausedState else { return }
                self.queuePlayer.playImmediately(atRate: self.desiredPlaybackRate)
            }
        }
    }

    func reload() {
        guard let url = currentURL else { return }
        load(
            url: url,
            muted: desiredMuted,
            volume: Double(desiredVolume),
            playbackRate: Double(desiredPlaybackRate),
            paused: isPausedState,
            randomStart: desiredRandomStart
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
