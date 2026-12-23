import AppKit
import AVFoundation
import Foundation
import ScreenSaver
import WebKit

/// Native macOS Screen Saver & Lock Screen renderer for Wall-E.
/// Installed at `~/Library/Screen Savers/Wall-E.saver` and synced automatically by Wall-E
/// whenever "Play on Lock Screen" is enabled.
@objc(WallEScreenSaverView)
final class WallEScreenSaverView: ScreenSaverView {
    private struct LockScreenConfig: Decodable {
        let type: String            // "video", "web", "scene"
        let entryFile: String
        let playbackRate: Double
        let randomStart: Bool
        let wallpaperName: String?
    }

    private var queuePlayer: AVQueuePlayer?
    private var playerLayer: AVPlayerLayer?
    private var playerLooper: AVPlayerLooper?
    private var webView: WKWebView?
    private var schemeHandler: SaverSchemeHandler?
    private var webNavDelegate: SaverWebDelegate?
    private var hasLoadedContent = false
    private var stopObserver: NSObjectProtocol?

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        animationTimeInterval = 1.0 / 30.0

        // Clean up reliably when macOS stops the screen saver / unlocks
        stopObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screensaver.willstop"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.teardownRenderers()
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer?.frame = bounds
        CATransaction.commit()
        webView?.frame = bounds
    }

    override func startAnimation() {
        super.startAnimation()
        if !hasLoadedContent {
            loadSyncedWallpaper()
        } else {
            queuePlayer?.play()
            webView?.evaluateJavaScript("window.__setWallpaperPaused && window.__setWallpaperPaused(false);", completionHandler: nil)
        }
    }

    override func stopAnimation() {
        super.stopAnimation()
        queuePlayer?.pause()
        webView?.evaluateJavaScript("window.__setWallpaperPaused && window.__setWallpaperPaused(true);", completionHandler: nil)
    }

    override var hasConfigureSheet: Bool { false }

    deinit {
        if let stopObserver {
            DistributedNotificationCenter.default().removeObserver(stopObserver)
        }
        teardownRenderers()
    }

    // MARK: - Load Synced Wallpaper From Bundle Resources

    private func loadSyncedWallpaper() {
        teardownRenderers()

        let saverBundle = Bundle(for: WallEScreenSaverView.self)
        guard let resourcesURL = saverBundle.resourceURL else { return }

        let activeDir = resourcesURL.appendingPathComponent("ActiveLockScreen", isDirectory: true)
        let configURL = activeDir.appendingPathComponent("config.json")
        let contentDir = activeDir.appendingPathComponent("content", isDirectory: true)

        guard FileManager.default.fileExists(atPath: configURL.path),
              let data = try? Data(contentsOf: configURL),
              let config = try? JSONDecoder().decode(LockScreenConfig.self, from: data) else {
            // Fallback to bundled DefaultScene if no wallpaper has been synced yet
            let fallbackScene = resourcesURL.appendingPathComponent("DefaultScene", isDirectory: true)
            if FileManager.default.fileExists(atPath: fallbackScene.path) {
                loadWebScene(directory: fallbackScene, entryFile: "index.html", playbackRate: 1.0, randomStart: false, propsJSON: nil)
                hasLoadedContent = true
            }
            return
        }

        if config.type == "video" {
            let videoURL = contentDir.appendingPathComponent(config.entryFile)
            if FileManager.default.fileExists(atPath: videoURL.path) {
                loadVideo(url: videoURL, playbackRate: config.playbackRate, randomStart: config.randomStart)
                hasLoadedContent = true
            }
        } else {
            let propsURL = activeDir.appendingPathComponent("properties.json")
            let propsJSON = try? String(contentsOf: propsURL, encoding: .utf8)
            loadWebScene(
                directory: contentDir,
                entryFile: config.entryFile,
                playbackRate: config.playbackRate,
                randomStart: config.randomStart,
                propsJSON: propsJSON
            )
            hasLoadedContent = true
        }
    }

    private func loadVideo(url: URL, playbackRate: Double, randomStart: Bool) {
        let player = AVQueuePlayer()
        player.actionAtItemEnd = .none
        player.isMuted = true
        player.volume = 0

        let asset = AVURLAsset(url: url)
        let template = AVPlayerItem(asset: asset)
        let looper = AVPlayerLooper(player: player, templateItem: template)

        let pLayer = AVPlayerLayer(player: player)
        pLayer.videoGravity = .resizeAspectFill
        pLayer.backgroundColor = NSColor.black.cgColor
        pLayer.frame = bounds
        pLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(pLayer)

        self.queuePlayer = player
        self.playerLayer = pLayer
        self.playerLooper = looper

        let rate = Float(max(0.5, min(2.0, playbackRate)))
        player.playImmediately(atRate: rate)

        if randomStart {
            Task { @MainActor [weak self, weak player] in
                guard let self, let player, self.queuePlayer === player else { return }
                if let dur = try? await asset.load(.duration), dur.seconds.isFinite, dur.seconds > 2.0 {
                    let target = Double.random(in: (dur.seconds * 0.05)...(dur.seconds * 0.88))
                    let cm = CMTime(seconds: target, preferredTimescale: 600)
                    await player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
                    player.playImmediately(atRate: rate)
                }
            }
        }
    }

    private func loadWebScene(
        directory: URL,
        entryFile: String,
        playbackRate: Double,
        randomStart: Bool,
        propsJSON: String?
    ) {
        let handler = SaverSchemeHandler(rootDirectory: directory, defaultEntry: entryFile)
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(handler, forURLScheme: "wallpaper")
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")

        let bridge = WKUserScript(
            source: Self.saverBridgeJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(bridge)

        let wv = WKWebView(frame: bounds, configuration: config)
        wv.setValue(false, forKey: "drawsBackground")
        wv.autoresizingMask = [.width, .height]

        let delegate = SaverWebDelegate(
            playbackRate: playbackRate,
            randomStart: randomStart,
            propsJSON: propsJSON
        )
        wv.navigationDelegate = delegate
        addSubview(wv)

        self.schemeHandler = handler
        self.webNavDelegate = delegate
        self.webView = wv

        let clean = entryFile.hasPrefix("/") ? String(entryFile.dropFirst()) : entryFile
        let encoded = clean
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")

        if let url = URL(string: "wallpaper://local/\(encoded)") {
            wv.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        }
    }

    private func teardownRenderers() {
        hasLoadedContent = false
        queuePlayer?.pause()
        playerLooper?.disableLooping()
        playerLooper = nil
        queuePlayer?.removeAllItems()
        queuePlayer = nil
        playerLayer?.removeFromSuperlayer()
        playerLayer = nil

        webView?.stopLoading()
        webView?.removeFromSuperview()
        webView = nil
        schemeHandler = nil
        webNavDelegate = nil
    }

    private static let saverBridgeJS: String = """
    (function() {
        'use strict';
        window.wallpaperCursor = { x: 0, y: 0, nx: 0, ny: 0 };
        window.__wallpaperPaused = false;
        window.__wallEUserProperties = {};

        var _listener = null;
        Object.defineProperty(window, 'wallpaperPropertyListener', {
            configurable: true,
            enumerable: true,
            get: function() { return _listener; },
            set: function(l) {
                _listener = l;
                if (l) {
                    setTimeout(function() {
                        try { if (l.applyGeneralProperties) l.applyGeneralProperties({ fps: 60 }); } catch(_) {}
                        try {
                            if (l.applyUserProperties && Object.keys(window.__wallEUserProperties).length > 0) {
                                l.applyUserProperties(window.__wallEUserProperties);
                            }
                        } catch(_) {}
                        try { if (l.setPaused) l.setPaused(Boolean(window.__wallpaperPaused)); } catch(_) {}
                    }, 0);
                }
            }
        });

        window.wallpaperRegisterAudioListener = function(cb) {
            if (typeof cb === 'function') {
                try { cb(new Array(128).fill(0)); } catch(_) {}
            }
        };

        window.__applyWallpaperProperties = function(props) {
            if (!props || typeof props !== 'object') return;
            Object.assign(window.__wallEUserProperties, props);
            try { if (_listener && _listener.applyUserProperties) _listener.applyUserProperties(props); } catch(_) {}
        };

        window.__setWallpaperPaused = function(paused) {
            var next = Boolean(paused);
            window.__wallpaperPaused = next;
            try {
                document.querySelectorAll('video, audio').forEach(function(m) {
                    m.muted = true;
                    if (next) m.pause(); else { var p = m.play(); if (p && p.catch) p.catch(function(){}); }
                });
            } catch(_) {}
            try { if (_listener && _listener.setPaused) _listener.setPaused(next); } catch(_) {}
            try { window.dispatchEvent(new CustomEvent('wallpaper:pause', { detail: { paused: next } })); } catch(_) {}
        };

        window.__setWallpaperPlaybackRate = function(rate) {
            try {
                var r = Math.max(0.5, Math.min(2.0, Number(rate) || 1.0));
                document.querySelectorAll('video, audio').forEach(function(m) {
                    m.muted = true;
                    m.playbackRate = r;
                });
            } catch(_) {}
        };

        window.__seekWallpaperVideoRandom = function() {
            try {
                document.querySelectorAll('video').forEach(function(v) {
                    var jump = function() {
                        if (v.duration && isFinite(v.duration) && v.duration > 2) {
                            v.currentTime = v.duration * (0.05 + Math.random() * 0.83);
                        }
                    };
                    if (v.readyState >= 1) jump();
                    else v.addEventListener('loadedmetadata', jump, { once: true });
                });
            } catch(_) {}
        };
    })();
    """
}

// MARK: - WebKit Navigation Delegate for Lock Screen

private final class SaverWebDelegate: NSObject, WKNavigationDelegate {
    let playbackRate: Double
    let randomStart: Bool
    let propsJSON: String?

    init(playbackRate: Double, randomStart: Bool, propsJSON: String?) {
        self.playbackRate = playbackRate
        self.randomStart = randomStart
        self.propsJSON = propsJSON
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript(
            String(format: "window.__setWallpaperPlaybackRate && window.__setWallpaperPlaybackRate(%.3f);", playbackRate),
            completionHandler: nil
        )
        if randomStart {
            webView.evaluateJavaScript(
                "window.__seekWallpaperVideoRandom && window.__seekWallpaperVideoRandom();",
                completionHandler: nil
            )
        }
        if let propsJSON, !propsJSON.isEmpty {
            webView.evaluateJavaScript(
                "window.__applyWallpaperProperties && window.__applyWallpaperProperties(\(propsJSON));",
                completionHandler: nil
            )
        }
        webView.evaluateJavaScript(
            "window.__setWallpaperPaused && window.__setWallpaperPaused(false);",
            completionHandler: nil
        )
    }
}

// MARK: - Local Custom Scheme Handler for Lock Screen Web/Scene Wallpapers

private final class SaverSchemeHandler: NSObject, WKURLSchemeHandler {
    private let rootDirectory: URL
    private let defaultEntry: String
    private let lock = NSLock()
    private var stopped: Set<ObjectIdentifier> = []

    init(rootDirectory: URL, defaultEntry: String) {
        self.rootDirectory = rootDirectory.standardizedFileURL
        self.defaultEntry = defaultEntry
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        lock.lock(); stopped.remove(taskID); lock.unlock()

        guard let url = urlSchemeTask.request.url else { return }
        var rel = url.path
        if rel.hasPrefix("/") { rel.removeFirst() }
        if rel.isEmpty { rel = defaultEntry }
        let decoded = rel.removingPercentEncoding ?? rel

        let candidate = rootDirectory.appendingPathComponent(decoded).standardizedFileURL
        let rootPrefix = rootDirectory.path.hasSuffix("/") ? rootDirectory.path : rootDirectory.path + "/"
        guard candidate.path.hasPrefix(rootPrefix) || candidate.path == rootDirectory.path,
              let data = try? Data(contentsOf: candidate, options: .mappedIfSafe) else {
            if let resp = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: ["Access-Control-Allow-Origin": "*"]) {
                finish(urlSchemeTask, id: taskID, response: resp, data: Data())
            }
            return
        }

        let headers: [String: String] = [
            "Content-Type": Self.mimeType(for: candidate.pathExtension.lowercased()),
            "Content-Length": String(data.count),
            "Access-Control-Allow-Origin": "*",
            "Cache-Control": "no-cache"
        ]
        if let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) {
            finish(urlSchemeTask, id: taskID, response: resp, data: data)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        lock.lock(); stopped.insert(taskID); lock.unlock()
    }

    private func finish(_ task: WKURLSchemeTask, id: ObjectIdentifier, response: HTTPURLResponse, data: Data) {
        lock.lock(); let isStopped = stopped.contains(id); lock.unlock()
        guard !isStopped else { return }
        task.didReceive(response)
        if !data.isEmpty { task.didReceive(data) }
        task.didFinish()
    }

    private static func mimeType(for ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "wasm": return "application/wasm"
        case "glb": return "model/gltf-binary"
        case "gltf": return "model/gltf+json"
        case "glsl": return "text/plain; charset=utf-8"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "svg": return "image/svg+xml"
        case "mp4", "m4v": return "video/mp4"
        case "webm": return "video/webm"
        default: return "application/octet-stream"
        }
    }
}
