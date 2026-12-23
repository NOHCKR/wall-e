import AppKit
import WebKit

@MainActor
final class WebRendererView: NSView, WKNavigationDelegate {
    private let schemeHandler = WallpaperSchemeHandler()
    private let webView: WKWebView

    private var isPageLoaded = false
    private var isPausedState = false
    private var desiredMuted = true
    private var desiredVolume = 0.7
    private var desiredPlaybackRate = 1.0
    private var desiredRandomVideoStart = false
    private var desiredUserProperties: [String: Any] = [:]
    private var currentSceneDirectory: URL?
    private var currentEntryFile: String = "index.html"
    private var pendingThumbnailCallback: ((NSImage) -> Void)?

    override init(frame frameRect: NSRect) {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(schemeHandler, forURLScheme: WallpaperSchemeHandler.scheme)
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")

        let bridgeScript = WKUserScript(
            source: Self.bridgeScriptSource,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(bridgeScript)

        self.webView = WKWebView(frame: frameRect, configuration: config)
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func commonInit() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.autoresizingMask = [.width, .height]
        webView.frame = bounds
        addSubview(webView)
    }

    override func layout() {
        super.layout()
        webView.frame = bounds
    }

    func load(
        sceneDirectory: URL,
        entryFile: String,
        muted: Bool,
        volume: Double,
        playbackRate: Double,
        paused: Bool,
        randomVideoStart: Bool = false,
        userProperties: [String: Any],
        onCaptureThumbnail: ((NSImage) -> Void)? = nil
    ) {
        currentSceneDirectory = sceneDirectory
        currentEntryFile = entryFile
        desiredMuted = muted
        desiredVolume = volume
        desiredPlaybackRate = playbackRate
        isPausedState = paused
        desiredRandomVideoStart = randomVideoStart
        desiredUserProperties = userProperties
        isPageLoaded = false
        pendingThumbnailCallback = onCaptureThumbnail

        schemeHandler.configure(rootDirectory: sceneDirectory, entryFile: entryFile)

        let cleanEntry = entryFile.hasPrefix("/") ? String(entryFile.dropFirst()) : entryFile
        let encodedEntry = cleanEntry
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")

        if let url = URL(string: "\(WallpaperSchemeHandler.scheme)://\(WallpaperSchemeHandler.host)/\(encodedEntry)") {
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            webView.load(request)
        }
    }

    func reload() {
        guard let dir = currentSceneDirectory else { return }
        load(
            sceneDirectory: dir,
            entryFile: currentEntryFile,
            muted: desiredMuted,
            volume: desiredVolume,
            playbackRate: desiredPlaybackRate,
            paused: isPausedState,
            userProperties: desiredUserProperties,
            onCaptureThumbnail: pendingThumbnailCallback
        )
    }

    func updateCursor(x: Double, y: Double, nx: Double, ny: Double) {
        guard isPageLoaded, !isPausedState else { return }
        let js = String(
            format: "window.__updateWallpaperCursor && window.__updateWallpaperCursor(%.2f, %.2f, %.5f, %.5f);",
            x, y, nx, ny
        )
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func setPaused(_ paused: Bool) {
        isPausedState = paused
        guard isPageLoaded else { return }
        let flag = paused ? "true" : "false"
        webView.evaluateJavaScript(
            "window.__setWallpaperPaused && window.__setWallpaperPaused(\(flag));",
            completionHandler: nil
        )
    }

    func setAudio(muted: Bool, volume: Double) {
        desiredMuted = muted
        desiredVolume = max(0.0, min(1.0, volume))
        guard isPageLoaded else { return }
        let mutedFlag = muted ? "true" : "false"
        let js = String(
            format: "window.__setWallpaperAudio && window.__setWallpaperAudio(%@, %.3f);",
            mutedFlag, desiredVolume
        )
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func setPlaybackRate(_ rate: Double) {
        desiredPlaybackRate = max(0.5, min(2.0, rate))
        guard isPageLoaded else { return }
        let js = String(
            format: "window.__setWallpaperPlaybackRate && window.__setWallpaperPlaybackRate(%.3f);",
            desiredPlaybackRate
        )
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func seekVideoToRandomTimestamp() {
        guard isPageLoaded else { return }
        webView.evaluateJavaScript(
            "window.__seekWallpaperVideoRandom && window.__seekWallpaperVideoRandom();",
            completionHandler: nil
        )
    }

    /// Sends a full or partial Wallpaper Engine `properties` dictionary (`{ key: { value: ... } }`)
    /// directly to `window.wallpaperPropertyListener.applyUserProperties(...)`.
    func applyUserProperties(_ properties: [String: Any], mergeIntoCache: Bool = true) {
        if mergeIntoCache {
            for (k, v) in properties {
                desiredUserProperties[k] = v
            }
        }
        guard isPageLoaded, !properties.isEmpty else { return }
        guard let jsonData = try? JSONSerialization.data(withJSONObject: properties, options: []),
              let jsonString = String(data: jsonData, encoding: .utf8) else {
            return
        }
        let js = "window.__applyWallpaperProperties && window.__applyWallpaperProperties(\(jsonString));"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func teardown() {
        pendingThumbnailCallback = nil
        isPageLoaded = false
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isPageLoaded = true
        setAudio(muted: desiredMuted, volume: desiredVolume)
        setPlaybackRate(desiredPlaybackRate)
        if desiredRandomVideoStart {
            seekVideoToRandomTimestamp()
        }
        if !desiredUserProperties.isEmpty {
            applyUserProperties(desiredUserProperties, mergeIntoCache: false)
        }
        setPaused(isPausedState)

        if let callback = pendingThumbnailCallback {
            pendingThumbnailCallback = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                guard let self, self.isPageLoaded else { return }
                let config = WKSnapshotConfiguration()
                config.snapshotWidth = 640
                self.webView.takeSnapshot(with: config) { image, _ in
                    if let image {
                        callback(image)
                    }
                }
            }
        }
    }

    // MARK: - Injected Bridge Script (Wall-E + Wallpaper Engine Compatibility)

    private static let bridgeScriptSource: String = """
    (function() {
        'use strict';

        if (window.__wallEBridgeInstalled) return;
        window.__wallEBridgeInstalled = true;

        window.wallpaperCursor = { x: 0, y: 0, nx: 0, ny: 0 };
        window.__wallpaperPaused = false;
        window.__wallEUserProperties = {};

        var pauseListeners = [];
        window.__onWallpaperPause = function(cb) {
            if (typeof cb === 'function') {
                pauseListeners.push(cb);
            }
        };

        // Wallpaper Engine `window.wallpaperPropertyListener` interceptor so scenes defining
        // the listener before OR after document load always receive saved properties cleanly.
        var _propertyListener = null;

        function deliverCachedToListener(listener) {
            if (!listener) return;
            try {
                if (typeof listener.applyGeneralProperties === 'function') {
                    listener.applyGeneralProperties({ fps: 60 });
                }
            } catch (_) {}

            try {
                if (typeof listener.applyUserProperties === 'function' &&
                    window.__wallEUserProperties &&
                    Object.keys(window.__wallEUserProperties).length > 0) {
                    listener.applyUserProperties(window.__wallEUserProperties);
                }
            } catch (_) {}

            try {
                if (typeof listener.setPaused === 'function') {
                    listener.setPaused(Boolean(window.__wallpaperPaused));
                }
            } catch (_) {}
        }

        try {
            Object.defineProperty(window, 'wallpaperPropertyListener', {
                configurable: true,
                enumerable: true,
                get: function() { return _propertyListener; },
                set: function(listener) {
                    _propertyListener = listener;
                    if (listener) {
                        setTimeout(function() { deliverCachedToListener(listener); }, 0);
                    }
                }
            });
        } catch (_) {}

        // Stub Wallpaper Engine audio listener registration so audio-reactive scenes do not crash
        window.__wallEAudioListeners = [];
        window.wallpaperRegisterAudioListener = function(cb) {
            if (typeof cb === 'function') {
                window.__wallEAudioListeners.push(cb);
                try {
                    var silent = new Array(128);
                    for (var i = 0; i < 128; i++) silent[i] = 0;
                    cb(silent);
                } catch (_) {}
            }
        };

        window.__applyWallpaperProperties = function(props) {
            if (!props || typeof props !== 'object') return;
            var keys = Object.keys(props);
            for (var i = 0; i < keys.length; i++) {
                window.__wallEUserProperties[keys[i]] = props[keys[i]];
            }
            if (_propertyListener && typeof _propertyListener.applyUserProperties === 'function') {
                try {
                    _propertyListener.applyUserProperties(props);
                } catch (_) {}
            }
            try {
                window.dispatchEvent(new CustomEvent('wallpaper:properties', { detail: props }));
            } catch (_) {}
        };

        window.__updateWallpaperCursor = function(x, y, nx, ny) {
            window.wallpaperCursor.x = x;
            window.wallpaperCursor.y = y;
            window.wallpaperCursor.nx = nx;
            window.wallpaperCursor.ny = ny;

            var target = null;
            try {
                target = document.elementFromPoint(x, y);
            } catch (_) {}
            if (!target) {
                target = document.querySelector('canvas') || document.body || document.documentElement || window;
            }

            var mouseInit = {
                bubbles: true,
                cancelable: true,
                view: window,
                clientX: x,
                clientY: y,
                screenX: x,
                screenY: y
            };

            try {
                target.dispatchEvent(new MouseEvent('mousemove', mouseInit));
            } catch (_) {}

            try {
                if (typeof PointerEvent === 'function') {
                    target.dispatchEvent(new PointerEvent('pointermove', {
                        bubbles: true,
                        cancelable: true,
                        view: window,
                        clientX: x,
                        clientY: y,
                        screenX: x,
                        screenY: y,
                        pointerId: 1,
                        pointerType: 'mouse',
                        isPrimary: true
                    }));
                }
            } catch (_) {}

            try {
                window.dispatchEvent(new CustomEvent('wallpaper:cursor', {
                    detail: { x: x, y: y, nx: nx, ny: ny }
                }));
            } catch (_) {}
        };

        window.__setWallpaperPaused = function(paused) {
            var next = Boolean(paused);
            window.__wallpaperPaused = next;

            try {
                var media = document.querySelectorAll('video, audio');
                for (var i = 0; i < media.length; i++) {
                    if (next) {
                        media[i].pause();
                    } else if (media[i].autoplay || media[i].loop) {
                        var p = media[i].play();
                        if (p && typeof p.catch === 'function') p.catch(function() {});
                    }
                }
            } catch (_) {}

            if (_propertyListener && typeof _propertyListener.setPaused === 'function') {
                try { _propertyListener.setPaused(next); } catch (_) {}
            }

            for (var j = 0; j < pauseListeners.length; j++) {
                try { pauseListeners[j](next); } catch (_) {}
            }

            try {
                window.dispatchEvent(new CustomEvent('wallpaper:pause', {
                    detail: { paused: next }
                }));
            } catch (_) {}
        };

        window.__setWallpaperAudio = function(muted, volume) {
            try {
                var media = document.querySelectorAll('video, audio');
                for (var i = 0; i < media.length; i++) {
                    media[i].muted = Boolean(muted);
                    media[i].volume = Math.max(0, Math.min(1, Number(volume) || 0));
                }
            } catch (_) {}
        };

        window.__setWallpaperPlaybackRate = function(rate) {
            try {
                var clamped = Math.max(0.5, Math.min(2.0, Number(rate) || 1.0));
                var media = document.querySelectorAll('video, audio');
                for (var i = 0; i < media.length; i++) {
                    media[i].playbackRate = clamped;
                }
            } catch (_) {}
        };

        window.__seekWallpaperVideoRandom = function() {
            try {
                var videos = document.querySelectorAll('video');
                for (var i = 0; i < videos.length; i++) {
                    (function(v) {
                        var jump = function() {
                            if (v.duration && isFinite(v.duration) && v.duration > 2) {
                                v.currentTime = v.duration * (0.05 + Math.random() * 0.83);
                            }
                        };
                        if (v.readyState >= 1) {
                            jump();
                        } else {
                            v.addEventListener('loadedmetadata', jump, { once: true });
                        }
                    })(videos[i]);
                }
            } catch (_) {}
        };
    })();
    """
}
