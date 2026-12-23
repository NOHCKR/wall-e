import AppKit
import Combine
import Foundation

@MainActor
final class WallpaperEngine: ObservableObject {
    static let shared = WallpaperEngine()

    @Published private(set) var wallpapers: [WallpaperItem] = []
    @Published private(set) var displays: [DisplayInfo] = []
    @Published var settings: AppSettings = .default
    @Published private(set) var smartPauseState: SmartPauseState = SmartPauseState()
    @Published var lastErrorMessage: String?
    @Published private(set) var thumbnailRevision: Int = 0
    @Published private(set) var isImporting: Bool = false
    @Published private(set) var importStatusText: String?
    @Published private(set) var isLaunchAtLoginEnabled: Bool = false

    let store = LibraryStore()

    @MainActor
    private final class DisplaySession {
        var displayInfo: DisplayInfo
        let window: WallpaperWindow
        var videoView: VideoRendererView?
        var webView: WebRendererView?
        var loadedWallpaperID: UUID?
        var isCurrentlyPaused: Bool = false

        init(displayInfo: DisplayInfo, window: WallpaperWindow) {
            self.displayInfo = displayInfo
            self.window = window
        }

        func clearRenderers() {
            videoView?.stopAndClear()
            videoView = nil
            webView?.teardown()
            webView = nil
            loadedWallpaperID = nil
        }
    }

    private var sessions: [String: DisplaySession] = [:]
    private let mouseTracker = MouseTracker()
    private let smartPauseMonitor = SmartPauseMonitor()
    private let launchAtLoginManager = LaunchAtLoginManager()
    private let lockScreenSyncManager = LockScreenSyncManager()
    private lazy var backdropSync = DesktopBackdropSync(appSupportDirectory: store.appSupportDirectory)
    private var screenObserver: NSObjectProtocol?
    private var hasStarted = false

    private init() {}

    // MARK: - Lifecycle

    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        wallpapers = store.loadWallpapers()
        settings = store.loadSettings()

        if settings.globalWallpaperID == nil || wallpaper(for: settings.globalWallpaperID) == nil {
            settings.globalWallpaperID = WallpaperItem.bundledDefaultID
            store.saveSettings(settings)
        }

        let validIDs = Set(wallpapers.map(\.id))
        settings.perDisplayWallpaperIDs = settings.perDisplayWallpaperIDs.filter { validIDs.contains($0.value) }
        store.saveSettings(settings)

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncDisplays()
            }
        }

        syncDisplays()
        configureMouseTracking()
        configureSmartPauseMonitor()
        generateMissingVideoThumbnails()
        syncStorageFolder()
        isLaunchAtLoginEnabled = launchAtLoginManager.isEnabled
        if settings.isLockScreenEnabled {
            syncActiveWallpaperToLockScreen(openSettingsIfNew: false)
        }
    }

    func shutdown() {
        mouseTracker.stop()
        smartPauseMonitor.stop()

        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }

        for session in sessions.values {
            session.clearRenderers()
            session.window.orderOut(nil)
            session.window.close()
        }
        sessions.removeAll()
        hasStarted = false
    }

    // MARK: - Display Management

    func syncDisplays() {
        let screens = NSScreen.screens
        var activeDisplayIDs = Set<String>()
        var updatedDisplays: [DisplayInfo] = []

        for screen in screens {
            guard let info = DisplayInfo.from(screen: screen) else { continue }
            activeDisplayIDs.insert(info.id)
            updatedDisplays.append(info)

            if let existing = sessions[info.id] {
                existing.displayInfo = info
                existing.window.updateFrame(for: screen)
            } else {
                let window = WallpaperWindow(screen: screen, displayID: info.id)
                window.orderFrontRegardless()
                let session = DisplaySession(displayInfo: info, window: window)
                sessions[info.id] = session
            }
        }

        let removedIDs = Set(sessions.keys).subtracting(activeDisplayIDs)
        for id in removedIDs {
            if let session = sessions.removeValue(forKey: id) {
                session.clearRenderers()
                session.window.orderOut(nil)
                session.window.close()
            }
        }

        displays = updatedDisplays
        applyWallpapersToAllDisplays(forceReload: false)
    }

    // MARK: - Computed Status

    var hasActiveVideoDisplay: Bool {
        displays.contains { display in
            guard let id = assignedWallpaperID(for: display.id),
                  let item = wallpaper(for: id) else { return false }
            return item.type == .video || item.entryFile == "_walle_webm_player.html"
        }
    }

    var activeWallpaperSummaryName: String {
        let activeIDs = Set(displays.compactMap { assignedWallpaperID(for: $0.id) })
        if activeIDs.count == 1, let onlyID = activeIDs.first, let item = wallpaper(for: onlyID) {
            return item.name
        } else if activeIDs.count > 1 {
            return "Multiple Wallpapers (\(activeIDs.count))"
        } else if let global = wallpaper(for: settings.globalWallpaperID) {
            return global.name
        }
        return "None"
    }

    var isEffectivelyPaused: Bool {
        if settings.isManuallyPaused { return true }
        guard settings.isSmartPauseEnabled else { return false }
        if smartPauseState.isGloballyPaused { return true }
        guard !displays.isEmpty else { return false }
        return displays.allSatisfy { smartPauseState.isDisplayPaused($0.id) }
    }

    var smartPauseStatusReason: String? {
        guard settings.isSmartPauseEnabled, !settings.isManuallyPaused else { return nil }
        return smartPauseState.primaryReason
    }

    func assignedWallpaperID(for displayID: String) -> UUID? {
        if let overrideID = settings.perDisplayWallpaperIDs[displayID],
           wallpaper(for: overrideID) != nil {
            return overrideID
        }
        if let globalID = settings.globalWallpaperID,
           wallpaper(for: globalID) != nil {
            return globalID
        }
        return wallpapers.first?.id
    }

    func wallpaper(for id: UUID?) -> WallpaperItem? {
        guard let id else { return nil }
        return wallpapers.first(where: { $0.id == id })
    }

    func isWallpaperActive(_ item: WallpaperItem, forDisplay targetDisplayID: String?) -> Bool {
        if let targetDisplayID {
            return assignedWallpaperID(for: targetDisplayID) == item.id
        } else {
            return settings.perDisplayWallpaperIDs.isEmpty && settings.globalWallpaperID == item.id
        }
    }

    // MARK: - Wallpaper Assignment & Rendering

    func assignWallpaper(_ item: WallpaperItem, toDisplay displayID: String?) {
        if let displayID {
            settings.perDisplayWallpaperIDs[displayID] = item.id
        } else {
            settings.globalWallpaperID = item.id
            settings.perDisplayWallpaperIDs.removeAll()
        }
        store.saveSettings(settings)
        applyWallpapersToAllDisplays(forceReload: false)
        if settings.isLockScreenEnabled {
            syncActiveWallpaperToLockScreen(openSettingsIfNew: false)
        }
    }

    func reloadAllScenes() {
        applyWallpapersToAllDisplays(forceReload: true)
    }

    private func applyWallpapersToAllDisplays(forceReload: Bool) {
        for (displayID, session) in sessions {
            guard let targetID = assignedWallpaperID(for: displayID),
                  let item = wallpaper(for: targetID) else {
                session.clearRenderers()
                continue
            }

            if !forceReload && session.loadedWallpaperID == item.id {
                applyPlaybackPauseState(for: displayID, session: session)
                continue
            }

            loadWallpaper(item, into: session)
        }
    }

    private func loadWallpaper(_ item: WallpaperItem, into session: DisplaySession) {
        guard let contentURL = store.resolveContentURL(for: item) else {
            lastErrorMessage = "Could not locate files for \"\(item.name)\"."
            return
        }

        let paused = shouldPauseDisplay(session.displayInfo.id)
        session.clearRenderers()
        session.loadedWallpaperID = item.id
        session.isCurrentlyPaused = paused

        switch item.type {
        case .video:
            let videoView = VideoRendererView(frame: NSRect(origin: .zero, size: session.window.frame.size))
            session.window.attachContentView(videoView)
            session.videoView = videoView
            videoView.load(
                url: contentURL,
                muted: settings.isMuted,
                volume: settings.volume,
                playbackRate: settings.playbackRate,
                paused: paused,
                randomStart: settings.isVideoRandomStartEnabled
            )

        case .web, .scene:
            if item.type == .scene {
                ScenePKGExtractor.refreshScenePlayerIfNeeded(in: contentURL)
            }
            let webView = WebRendererView(frame: NSRect(origin: .zero, size: session.window.frame.size))
            session.window.attachContentView(webView)
            session.webView = webView

            let needsThumbnail = store.resolveThumbnailURL(for: item) == nil
            let captureHandler: ((NSImage) -> Void)? = needsThumbnail ? { [weak self] image in
                Task { @MainActor [weak self] in
                    self?.saveCapturedThumbnail(image, for: item.id)
                }
            } : nil

            webView.load(
                sceneDirectory: contentURL,
                entryFile: item.entryFile,
                muted: settings.isMuted,
                volume: settings.volume,
                playbackRate: settings.playbackRate,
                paused: paused,
                randomVideoStart: settings.isVideoRandomStartEnabled,
                userProperties: item.resolvedPropertiesPayload(),
                onCaptureThumbnail: captureHandler
            )
        }

        session.window.orderFrontRegardless()

        // Sync macOS underlying desktop picture so the translucent top Menu Bar matches the live wallpaper
        let backdropSource = store.resolveThumbnailURL(for: item)
        backdropSync.syncMenuBarBackdrop(
            for: session.displayInfo.id,
            wallpaperID: item.id,
            sourceImageURL: backdropSource
        )
    }

    // MARK: - Live Wallpaper Engine Property Configuration

    func updatePropertyValue(
        _ value: WallpaperPropertyValue,
        forKey key: String,
        wallpaperID: UUID
    ) {
        guard let idx = wallpapers.firstIndex(where: { $0.id == wallpaperID }) else { return }
        wallpapers[idx].userPropertyValues[key] = value
        store.saveWallpapers(wallpapers)

        let delta: [String: Any] = [key: ["value": value.jsonObject]]
        for session in sessions.values where session.loadedWallpaperID == wallpaperID {
            session.webView?.applyUserProperties(delta)
        }
        if settings.isLockScreenEnabled && primaryActiveWallpaper()?.id == wallpaperID {
            syncActiveWallpaperToLockScreen(openSettingsIfNew: false)
        }
    }

    func pickPropertyFile(forKey key: String, wallpaperID: UUID, sourceURL: URL) {
        guard let item = wallpaper(for: wallpaperID) else { return }
        if let relPath = store.importPropertyAsset(from: sourceURL, for: item, propertyKey: key) {
            updatePropertyValue(.string(relPath), forKey: key, wallpaperID: wallpaperID)
        }
    }

    func resetPropertiesToDefaults(for wallpaperID: UUID) {
        guard let idx = wallpapers.firstIndex(where: { $0.id == wallpaperID }) else { return }
        wallpapers[idx].userPropertyValues.removeAll()
        store.saveWallpapers(wallpapers)

        let fullPayload = wallpapers[idx].resolvedPropertiesPayload()
        for session in sessions.values where session.loadedWallpaperID == wallpaperID {
            session.webView?.applyUserProperties(fullPayload)
        }
    }

    // MARK: - Playback & Settings Controls

    func toggleManualPlayPause() {
        settings.isManuallyPaused.toggle()
        store.saveSettings(settings)
        updateAllPauseStates()
    }

    func toggleMute() {
        settings.isMuted.toggle()
        store.saveSettings(settings)
        for session in sessions.values {
            session.videoView?.setMuted(settings.isMuted)
            session.webView?.setAudio(muted: settings.isMuted, volume: settings.volume)
        }
    }

    func setVolume(_ volume: Double) {
        let clamped = max(0.0, min(1.0, volume))
        settings.volume = clamped
        if clamped > 0 && settings.isMuted {
            settings.isMuted = false
        }
        store.saveSettings(settings)
        for session in sessions.values {
            session.videoView?.setMuted(settings.isMuted)
            session.videoView?.setVolume(clamped)
            session.webView?.setAudio(muted: settings.isMuted, volume: clamped)
        }
    }

    func setPlaybackRate(_ rate: Double) {
        let clamped = max(0.5, min(2.0, rate))
        settings.playbackRate = clamped
        store.saveSettings(settings)
        for session in sessions.values {
            session.videoView?.setPlaybackRate(clamped)
            session.webView?.setPlaybackRate(clamped)
        }
        if settings.isLockScreenEnabled {
            syncActiveWallpaperToLockScreen(openSettingsIfNew: false)
        }
    }

    func toggleMouseTracking() {
        settings.isMouseTrackingEnabled.toggle()
        store.saveSettings(settings)
        configureMouseTracking()
    }

    func toggleSmartPause() {
        settings.isSmartPauseEnabled.toggle()
        store.saveSettings(settings)
        updateAllPauseStates()
    }

    func setSortOrder(_ order: LibrarySortOrder) {
        settings.sortOrder = order
        store.saveSettings(settings)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let result = launchAtLoginManager.setEnabled(enabled)
        isLaunchAtLoginEnabled = launchAtLoginManager.isEnabled
        if !result.success, let msg = result.errorMessage {
            lastErrorMessage = msg
        }
    }

    func toggleLaunchAtLogin() {
        setLaunchAtLogin(!isLaunchAtLoginEnabled)
    }

    func toggleVideoRandomStart() {
        settings.isVideoRandomStartEnabled.toggle()
        store.saveSettings(settings)
    }

    func setVideoRandomStart(_ enabled: Bool) {
        settings.isVideoRandomStartEnabled = enabled
        store.saveSettings(settings)
        if settings.isLockScreenEnabled {
            syncActiveWallpaperToLockScreen(openSettingsIfNew: false)
        }
    }

    // MARK: - Lock Screen Live Wallpaper Sync (Wall-E.saver)

    func setLockScreenEnabled(_ enabled: Bool) {
        settings.isLockScreenEnabled = enabled
        store.saveSettings(settings)
        if enabled {
            syncActiveWallpaperToLockScreen(openSettingsIfNew: true)
        } else {
            lockScreenSyncManager.disable()
        }
    }

    func openLockScreenSettings() {
        lockScreenSyncManager.openSystemScreenSaverSettings()
    }

    private func primaryActiveWallpaper() -> WallpaperItem? {
        if let firstDisplay = displays.first,
           let assigned = assignedWallpaperID(for: firstDisplay.id),
           let item = wallpaper(for: assigned) {
            return item
        }
        return wallpaper(for: settings.globalWallpaperID) ?? wallpapers.first
    }

    private func syncActiveWallpaperToLockScreen(openSettingsIfNew: Bool) {
        guard let item = primaryActiveWallpaper(),
              let contentURL = store.resolveContentURL(for: item) else { return }

        lockScreenSyncManager.syncWallpaper(
            item: item,
            contentURL: contentURL,
            playbackRate: settings.playbackRate,
            randomStart: settings.isVideoRandomStartEnabled,
            openSettingsIfNewlyInstalled: openSettingsIfNew
        )
    }

    /// Jumps active video wallpapers immediately to a random timestamp (5%–88% of duration).
    func shuffleVideoTimestamp(forDisplay displayID: String? = nil) {
        for (id, session) in sessions {
            if let displayID, id != displayID { continue }
            session.videoView?.seekToRandomTimestamp()
            session.webView?.seekVideoToRandomTimestamp()
        }
    }

    // MARK: - Storage Folder Management

    func openStorageFolder() {
        NSWorkspace.shared.open(store.wallpapersDirectory)
    }

    /// Opens the specific wallpaper's local directory in Finder (for folders, opens directly inside
    /// so you can browse all local assets; for videos, opens its folder with the file selected).
    func browseLocalFiles(for item: WallpaperItem) {
        guard let url = store.resolveContentURL(for: item) else {
            openStorageFolder()
            return
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func revealInFinder(_ item: WallpaperItem) {
        browseLocalFiles(for: item)
    }

    func syncStorageFolder() {
        isImporting = true
        importStatusText = "Syncing storage folder…"

        Task { @MainActor [weak self] in
            guard let self else { return }
            await Task.yield()

            let (updated, newlyDiscovered) = self.store.syncWithStorageFolder(existing: self.wallpapers)
            self.wallpapers = updated
            self.store.saveWallpapers(self.wallpapers)

            // Re-validate active wallpaper references in case the user deleted an active one in Finder
            let validIDs = Set(self.wallpapers.map(\.id))
            var settingsChanged = false
            if let g = self.settings.globalWallpaperID, !validIDs.contains(g) {
                self.settings.globalWallpaperID = WallpaperItem.bundledDefaultID
                settingsChanged = true
            }
            for (dID, wID) in self.settings.perDisplayWallpaperIDs where !validIDs.contains(wID) {
                self.settings.perDisplayWallpaperIDs.removeValue(forKey: dID)
                settingsChanged = true
            }
            if settingsChanged {
                self.store.saveSettings(self.settings)
                self.applyWallpapersToAllDisplays(forceReload: false)
            }

            self.isImporting = false
            self.importStatusText = nil

            for item in newlyDiscovered where item.type == .video && self.store.resolveThumbnailURL(for: item) == nil {
                Task { [weak self] in
                    guard let self else { return }
                    if let thumb = await self.store.generateVideoThumbnail(for: item) {
                        self.updateThumbnailPath(thumb, for: item.id)
                    }
                }
            }
        }
    }

    // MARK: - Mouse Tracking & Smart Pause Integration

    private func configureMouseTracking() {
        if settings.isMouseTrackingEnabled {
            mouseTracker.start { [weak self] displayID, x, y, nx, ny in
                guard let self, let session = self.sessions[displayID] else { return }
                guard !session.isCurrentlyPaused else { return }
                session.webView?.updateCursor(x: x, y: y, nx: nx, ny: ny)
            }
        } else {
            mouseTracker.stop()
        }
    }

    private func configureSmartPauseMonitor() {
        smartPauseMonitor.start { [weak self] newState in
            guard let self else { return }
            self.smartPauseState = newState
            self.updateAllPauseStates()
        }
    }

    private func shouldPauseDisplay(_ displayID: String) -> Bool {
        if settings.isManuallyPaused {
            return true
        }
        if settings.isSmartPauseEnabled && smartPauseState.isDisplayPaused(displayID) {
            return true
        }
        return false
    }

    private func updateAllPauseStates() {
        for (displayID, session) in sessions {
            applyPlaybackPauseState(for: displayID, session: session)
        }
    }

    private func applyPlaybackPauseState(for displayID: String, session: DisplaySession) {
        let shouldPause = shouldPauseDisplay(displayID)
        if session.isCurrentlyPaused != shouldPause {
            session.isCurrentlyPaused = shouldPause
            session.videoView?.setPaused(shouldPause)
            session.webView?.setPaused(shouldPause)
        }
    }

    // MARK: - Library Import / Delete / Thumbnails

    func importURLsAsync(
        _ urls: [URL],
        autoAssignDisplayID: String? = nil,
        onCompleted: (([WallpaperItem]) -> Void)? = nil
    ) {
        lastErrorMessage = nil
        let candidates = store.expandImportCandidates(from: urls)
        guard !candidates.isEmpty else { return }

        isImporting = true
        importStatusText = candidates.count == 1
            ? "Importing \(candidates[0].lastPathComponent)…"
            : "Importing 1 of \(candidates.count) wallpapers…"

        Task { @MainActor [weak self] in
            guard let self else { return }
            var newlyImported: [WallpaperItem] = []

            for (index, url) in candidates.enumerated() {
                self.importStatusText = candidates.count == 1
                    ? "Unpacking \(url.lastPathComponent)…"
                    : "Importing \(index + 1) of \(candidates.count)…"
                // Yield briefly so the glass progress pill animates smoothly between heavy .pkg unpacks
                await Task.yield()

                do {
                    let item = try self.store.importWallpaper(from: url)
                    self.wallpapers.append(item)
                    newlyImported.append(item)
                    self.store.saveWallpapers(self.wallpapers)
                } catch {
                    self.lastErrorMessage = error.localizedDescription
                }
            }

            self.isImporting = false
            self.importStatusText = nil

            for item in newlyImported where item.type == .video && self.store.resolveThumbnailURL(for: item) == nil {
                Task { [weak self] in
                    guard let self else { return }
                    if let thumbName = await self.store.generateVideoThumbnail(for: item) {
                        self.updateThumbnailPath(thumbName, for: item.id)
                    }
                }
            }

            if let first = newlyImported.first, autoAssignDisplayID != nil {
                self.assignWallpaper(first, toDisplay: autoAssignDisplayID)
            }

            onCompleted?(newlyImported)
        }
    }

    func deleteWallpaper(_ item: WallpaperItem) {
        guard !item.isBundled else { return }

        store.deleteFiles(for: item)
        wallpapers.removeAll { $0.id == item.id }
        store.saveWallpapers(wallpapers)

        var settingsChanged = false
        if settings.globalWallpaperID == item.id {
            settings.globalWallpaperID = WallpaperItem.bundledDefaultID
            settingsChanged = true
        }
        for (dispID, wallID) in settings.perDisplayWallpaperIDs where wallID == item.id {
            settings.perDisplayWallpaperIDs.removeValue(forKey: dispID)
            settingsChanged = true
        }
        if settingsChanged {
            store.saveSettings(settings)
            applyWallpapersToAllDisplays(forceReload: false)
        }
    }

    func thumbnailImage(for item: WallpaperItem) -> NSImage? {
        guard let url = store.resolveThumbnailURL(for: item) else { return nil }
        return NSImage(contentsOf: url)
    }

    private func saveCapturedThumbnail(_ image: NSImage, for itemID: UUID) {
        if let thumbFile = store.saveThumbnail(image: image, for: itemID) {
            updateThumbnailPath(thumbFile, for: itemID)
        }
    }

    private func updateThumbnailPath(_ thumbFile: String, for itemID: UUID) {
        if let idx = wallpapers.firstIndex(where: { $0.id == itemID }) {
            wallpapers[idx].thumbnailRelativePath = thumbFile
            store.saveWallpapers(wallpapers)
            thumbnailRevision += 1

            let updatedItem = wallpapers[idx]
            if let thumbURL = store.resolveThumbnailURL(for: updatedItem) {
                for (displayID, session) in sessions where session.loadedWallpaperID == itemID {
                    backdropSync.syncMenuBarBackdrop(
                        for: displayID,
                        wallpaperID: itemID,
                        sourceImageURL: thumbURL
                    )
                }
            }
        }
    }

    private func generateMissingVideoThumbnails() {
        let missing = wallpapers.filter { $0.type == .video && store.resolveThumbnailURL(for: $0) == nil }
        for item in missing {
            Task { [weak self] in
                guard let self else { return }
                if let thumbFile = await self.store.generateVideoThumbnail(for: item) {
                    self.updateThumbnailPath(thumbFile, for: item.id)
                }
            }
        }
    }
}
