import AppKit
import AVFoundation
import Foundation

@MainActor
final class LibraryStore {
    private let fileManager = FileManager.default
    private let defaults = UserDefaults.standard

    private let wallpapersKey = "WallE.library.wallpapers.v1"
    private let settingsKey = "WallE.library.settings.v1"

    let appSupportDirectory: URL
    let wallpapersDirectory: URL
    let thumbnailsDirectory: URL

    init() {
        let baseSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.appSupportDirectory = baseSupport.appendingPathComponent("Wall-E", isDirectory: true)
        self.wallpapersDirectory = appSupportDirectory.appendingPathComponent("Wallpapers", isDirectory: true)
        self.thumbnailsDirectory = appSupportDirectory.appendingPathComponent("Thumbnails", isDirectory: true)

        createDirectoriesIfNeeded()
    }

    private func createDirectoriesIfNeeded() {
        for dir in [appSupportDirectory, wallpapersDirectory, thumbnailsDirectory] {
            if !fileManager.fileExists(atPath: dir.path) {
                try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            }
        }
    }

    // MARK: - Persistence

    func loadWallpapers() -> [WallpaperItem] {
        var loaded: [WallpaperItem] = []
        if let data = defaults.data(forKey: wallpapersKey),
           let decoded = try? JSONDecoder().decode([WallpaperItem].self, from: data) {
            loaded = decoded.filter { item in
                if item.isBundled { return true }
                guard let url = resolveContentURL(for: item) else { return false }
                return fileManager.fileExists(atPath: url.path)
            }
        }

        // Refresh bundled DefaultScene metadata & project.json properties while preserving user overrides
        var bundled = WallpaperItem.bundledDefault
        if let defaultDir = resolveBundledDefaultSceneURL(),
           let project = ProjectJSONParser.parse(in: defaultDir) {
            if let title = project.title { bundled.name = title }
            bundled.projectDescription = project.description
            if let entry = project.file { bundled.entryFile = entry }
            bundled.properties = project.properties
        }

        if let existingIdx = loaded.firstIndex(where: { $0.id == WallpaperItem.bundledDefaultID }) {
            let existing = loaded.remove(at: existingIdx)
            bundled.thumbnailRelativePath = existing.thumbnailRelativePath ?? bundled.thumbnailRelativePath
            bundled.userPropertyValues = existing.userPropertyValues
        }
        loaded.insert(bundled, at: 0)

        return loaded
    }

    func saveWallpapers(_ items: [WallpaperItem]) {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: wallpapersKey)
        }
    }

    func loadSettings() -> AppSettings {
        if let data = defaults.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            return decoded
        }
        return .default
    }

    func saveSettings(_ settings: AppSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: settingsKey)
        }
    }

    // MARK: - Path Resolution

    func resolveBundledDefaultSceneURL() -> URL? {
        if let resourceURL = Bundle.main.resourceURL {
            let candidate = resourceURL.appendingPathComponent("DefaultScene", isDirectory: true)
            if fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
        }

        let cwdCandidate = URL(fileURLWithPath: fileManager.currentDirectoryPath)
            .appendingPathComponent("DefaultScene", isDirectory: true)
        if fileManager.fileExists(atPath: cwdCandidate.path) {
            return cwdCandidate
        }

        let execDirCandidate = Bundle.main.executableURL?
            .deletingLastPathComponent()
            .appendingPathComponent("DefaultScene", isDirectory: true)
        if let execDirCandidate, fileManager.fileExists(atPath: execDirCandidate.path) {
            return execDirCandidate
        }

        return nil
    }

    /// Returns the video file URL for `.video`, or the scene root directory URL for `.web` / `.scene`.
    func resolveContentURL(for item: WallpaperItem) -> URL? {
        if item.isBundled || item.relativePath == WallpaperItem.bundledRelativeSentinel {
            return resolveBundledDefaultSceneURL()
        }

        let itemRoot = wallpapersDirectory.appendingPathComponent(item.relativePath, isDirectory: true)
        switch item.type {
        case .video:
            return itemRoot.appendingPathComponent(item.entryFile)
        case .web, .scene:
            return itemRoot
        }
    }

    func resolveThumbnailURL(for item: WallpaperItem) -> URL? {
        guard let rel = item.thumbnailRelativePath else { return nil }
        let url = thumbnailsDirectory.appendingPathComponent(rel)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - Importing (Files, Scene Folders, and Wallpaper Engine project.json Folders)

    enum ImportError: LocalizedError {
        case unsupportedFile(String)
        case unsupportedWallpaperEngineType(title: String, rawType: String)
        case missingEntryFile(String)
        case copyFailed(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedFile(let name):
                return "Unsupported file: \(name). Import .mp4, .mov, .webm, HTML/Three.js scenes, or Wallpaper Engine Workshop folders."
            case .unsupportedWallpaperEngineType(let title, let rawType):
                return "\"\(title)\" is a Windows-only \"\(rawType)\" application wallpaper (.exe) which cannot run on macOS."
            case .missingEntryFile(let name):
                return "Folder \"\(name)\" does not contain a runnable HTML, video, or scene.pkg file."
            case .copyFailed(let msg):
                return "Failed to import wallpaper: \(msg)"
            }
        }
    }

    /// Expands a Steam Workshop root folder (such as `431960`) into its individual wallpaper subfolders.
    func expandImportCandidates(from urls: [URL]) -> [URL] {
        var expanded: [URL] = []
        for rawURL in urls {
            let sourceURL = rawURL.lastPathComponent.lowercased() == "project.json"
                ? rawURL.deletingLastPathComponent()
                : rawURL

            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue,
               !fileManager.fileExists(atPath: sourceURL.appendingPathComponent("project.json").path),
               let children = try? fileManager.contentsOfDirectory(
                   at: sourceURL,
                   includingPropertiesForKeys: [.isDirectoryKey],
                   options: [.skipsHiddenFiles]
               ) {
                let projectSubfolders = children.filter { child in
                    var childIsDir: ObjCBool = false
                    return fileManager.fileExists(atPath: child.path, isDirectory: &childIsDir)
                        && childIsDir.boolValue
                        && fileManager.fileExists(atPath: child.appendingPathComponent("project.json").path)
                }.sorted { $0.lastPathComponent < $1.lastPathComponent }

                if !projectSubfolders.isEmpty {
                    expanded.append(contentsOf: projectSubfolders)
                    continue
                }
            }
            expanded.append(sourceURL)
        }
        return expanded
    }

    func importWallpaper(from rawSourceURL: URL) throws -> WallpaperItem {
        createDirectoriesIfNeeded()

        let accessing = rawSourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                rawSourceURL.stopAccessingSecurityScopedResource()
            }
        }

        // If the user selected or dropped a `project.json` directly, import its parent folder!
        let sourceURL: URL
        if rawSourceURL.lastPathComponent.lowercased() == "project.json" {
            sourceURL = rawSourceURL.deletingLastPathComponent()
        } else {
            sourceURL = rawSourceURL
        }

        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else {
            throw ImportError.copyFailed("File not found at \(sourceURL.lastPathComponent)")
        }

        let id = UUID()
        let baseLabel: String
        if isDir.boolValue {
            let effective = resolveNestedProjectRoot(in: sourceURL) ?? sourceURL
            let parsedTitle = ProjectJSONParser.parse(in: effective)?.title
            baseLabel = parsedTitle ?? effective.lastPathComponent
        } else {
            baseLabel = sourceURL.deletingPathExtension().lastPathComponent
        }
        let folderName = uniqueReadableFolderName(for: baseLabel)
        let destinationDir = wallpapersDirectory.appendingPathComponent(folderName, isDirectory: true)

        if isDir.boolValue {
            return try importFolder(from: sourceURL, id: id, folderName: folderName, destinationDir: destinationDir)
        } else {
            let ext = sourceURL.pathExtension.lowercased()
            if ext == "mp4" || ext == "mov" || ext == "m4v" {
                do {
                    try fileManager.createDirectory(at: destinationDir, withIntermediateDirectories: true)
                    let destFile = destinationDir.appendingPathComponent(sourceURL.lastPathComponent)
                    try fileManager.copyItem(at: sourceURL, to: destFile)
                } catch {
                    try? fileManager.removeItem(at: destinationDir)
                    throw ImportError.copyFailed(error.localizedDescription)
                }

                return WallpaperItem(
                    id: id,
                    name: sourceURL.deletingPathExtension().lastPathComponent,
                    type: .video,
                    relativePath: folderName,
                    entryFile: sourceURL.lastPathComponent,
                    thumbnailRelativePath: nil,
                    isBundled: false,
                    dateAdded: Date()
                )
            } else if ext == "webm" {
                do {
                    try fileManager.createDirectory(at: destinationDir, withIntermediateDirectories: true)
                    let destFile = destinationDir.appendingPathComponent(sourceURL.lastPathComponent)
                    try fileManager.copyItem(at: sourceURL, to: destFile)
                    try writeWebMPlayerHTML(in: destinationDir, videoRelativePath: sourceURL.lastPathComponent)
                } catch {
                    try? fileManager.removeItem(at: destinationDir)
                    throw ImportError.copyFailed(error.localizedDescription)
                }

                return WallpaperItem(
                    id: id,
                    name: sourceURL.deletingPathExtension().lastPathComponent,
                    type: .web,
                    relativePath: folderName,
                    entryFile: Self.webmWrapperFilename,
                    thumbnailRelativePath: nil,
                    isBundled: false,
                    dateAdded: Date(),
                    projectDescription: "WebM video wallpaper"
                )
            } else if ext == "html" || ext == "htm" {
                do {
                    try fileManager.createDirectory(at: destinationDir, withIntermediateDirectories: true)
                    let destFile = destinationDir.appendingPathComponent(sourceURL.lastPathComponent)
                    try fileManager.copyItem(at: sourceURL, to: destFile)
                } catch {
                    try? fileManager.removeItem(at: destinationDir)
                    throw ImportError.copyFailed(error.localizedDescription)
                }

                return WallpaperItem(
                    id: id,
                    name: sourceURL.deletingPathExtension().lastPathComponent,
                    type: .web,
                    relativePath: folderName,
                    entryFile: sourceURL.lastPathComponent,
                    thumbnailRelativePath: nil,
                    isBundled: false,
                    dateAdded: Date()
                )
            } else {
                throw ImportError.unsupportedFile(sourceURL.lastPathComponent)
            }
        }
    }

    private func importFolder(
        from sourceURL: URL,
        id: UUID,
        folderName: String,
        destinationDir: URL
    ) throws -> WallpaperItem {
        // Resolve root folder (in case a workshop zip extracted into one nested directory containing project.json)
        let effectiveSource = resolveNestedProjectRoot(in: sourceURL) ?? sourceURL
        let project = ProjectJSONParser.parse(in: effectiveSource)

        if let project {
            let displayName = project.title ?? effectiveSource.lastPathComponent

            // Windows .exe applications cannot run on macOS
            if project.rawType == "application" {
                throw ImportError.unsupportedWallpaperEngineType(title: displayName, rawType: project.rawType)
            }

            // Copy entire folder into Application Support/Wall-E/Wallpapers/<uuid>/
            do {
                try fileManager.copyItem(at: effectiveSource, to: destinationDir)
            } catch {
                throw ImportError.copyFailed(error.localizedDescription)
            }

            let thumbRel = extractPreviewThumbnail(in: destinationDir, preferredFile: project.preview, id: id)

            // Handle Wallpaper Engine Animated Scene (`scene.pkg` / `scene.json`)
            if project.rawType == "scene" || project.rawType == "preset" {
                let pkgCandidate = findPKGFile(in: destinationDir)
                if let pkgURL = pkgCandidate {
                    do {
                        let extracted = try ScenePKGExtractor.extractAndPrepare(pkgURL: pkgURL, into: destinationDir)
                        return WallpaperItem(
                            id: id,
                            name: displayName,
                            type: .scene,
                            relativePath: folderName,
                            entryFile: extracted.entryHTMLFilename,
                            thumbnailRelativePath: thumbRel,
                            isBundled: false,
                            dateAdded: Date(),
                            projectDescription: project.description,
                            properties: project.properties,
                            userPropertyValues: [:]
                        )
                    } catch {
                        try? fileManager.removeItem(at: destinationDir)
                        throw ImportError.copyFailed("Could not unpack \(displayName): \(error.localizedDescription)")
                    }
                } else {
                    try? fileManager.removeItem(at: destinationDir)
                    throw ImportError.missingEntryFile(displayName)
                }
            }

            // Handle Wallpaper Engine Video folder
            if project.rawType == "video" {
                let videoFile = project.file ?? findVideoEntryFile(in: destinationDir)
                guard let videoFile else {
                    try? fileManager.removeItem(at: destinationDir)
                    throw ImportError.missingEntryFile(displayName)
                }

                let ext = URL(fileURLWithPath: videoFile).pathExtension.lowercased()
                if ext == "webm" {
                    do {
                        try writeWebMPlayerHTML(in: destinationDir, videoRelativePath: videoFile)
                    } catch {
                        try? fileManager.removeItem(at: destinationDir)
                        throw ImportError.copyFailed(error.localizedDescription)
                    }
                    return WallpaperItem(
                        id: id,
                        name: displayName,
                        type: .web,
                        relativePath: folderName,
                        entryFile: Self.webmWrapperFilename,
                        thumbnailRelativePath: thumbRel,
                        isBundled: false,
                        dateAdded: Date(),
                        projectDescription: project.description,
                        properties: project.properties,
                        userPropertyValues: [:]
                    )
                }

                return WallpaperItem(
                    id: id,
                    name: displayName,
                    type: .video,
                    relativePath: folderName,
                    entryFile: videoFile,
                    thumbnailRelativePath: thumbRel,
                    isBundled: false,
                    dateAdded: Date(),
                    projectDescription: project.description,
                    properties: project.properties,
                    userPropertyValues: [:]
                )
            }

            // Wallpaper Engine Web folder
            let htmlEntry: String
            if let explicitFile = project.file,
               fileManager.fileExists(atPath: destinationDir.appendingPathComponent(explicitFile).path) {
                htmlEntry = explicitFile
            } else if let found = findHTMLEntryFile(in: destinationDir) {
                htmlEntry = found
            } else {
                try? fileManager.removeItem(at: destinationDir)
                throw ImportError.missingEntryFile(displayName)
            }

            return WallpaperItem(
                id: id,
                name: displayName,
                type: .web,
                relativePath: folderName,
                entryFile: htmlEntry,
                thumbnailRelativePath: thumbRel,
                isBundled: false,
                dateAdded: Date(),
                projectDescription: project.description,
                properties: project.properties,
                userPropertyValues: [:]
            )
        }

        // Standard HTML / Three.js scene folder without project.json
        guard let entryRelativePath = findHTMLEntryFile(in: effectiveSource) else {
            // Check if folder contains a video file directly
            if let videoFile = findVideoEntryFile(in: effectiveSource) {
                do {
                    try fileManager.copyItem(at: effectiveSource, to: destinationDir)
                } catch {
                    throw ImportError.copyFailed(error.localizedDescription)
                }
                let thumbRel = extractPreviewThumbnail(in: destinationDir, preferredFile: nil, id: id)
                return WallpaperItem(
                    id: id,
                    name: effectiveSource.lastPathComponent,
                    type: .video,
                    relativePath: folderName,
                    entryFile: videoFile,
                    thumbnailRelativePath: thumbRel,
                    isBundled: false,
                    dateAdded: Date()
                )
            }
            throw ImportError.missingEntryFile(effectiveSource.lastPathComponent)
        }

        do {
            try fileManager.copyItem(at: effectiveSource, to: destinationDir)
        } catch {
            throw ImportError.copyFailed(error.localizedDescription)
        }

        let thumbRel = extractPreviewThumbnail(in: destinationDir, preferredFile: nil, id: id)

        return WallpaperItem(
            id: id,
            name: effectiveSource.lastPathComponent,
            type: .web,
            relativePath: folderName,
            entryFile: entryRelativePath,
            thumbnailRelativePath: thumbRel,
            isBundled: false,
            dateAdded: Date()
        )
    }

    /// Copies a user-selected asset file (for Wallpaper Engine `"type": "file"` properties) into the scene folder
    /// so `wallpaper://local/...` can serve it with zero CORS issues.
    func importPropertyAsset(from sourceURL: URL, for item: WallpaperItem, propertyKey: String) -> String? {
        guard !item.isBundled, let sceneDir = resolveContentURL(for: item) else { return nil }
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessing { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let assetsDir = sceneDir.appendingPathComponent("_walle_user_assets", isDirectory: true)
        try? fileManager.createDirectory(at: assetsDir, withIntermediateDirectories: true)

        let sanitizedKey = propertyKey.replacingOccurrences(of: "[^a-zA-Z0-9_-]", with: "_", options: .regularExpression)
        let filename = "\(sanitizedKey)_\(sourceURL.lastPathComponent)"
        let dest = assetsDir.appendingPathComponent(filename)

        try? fileManager.removeItem(at: dest)
        do {
            try fileManager.copyItem(at: sourceURL, to: dest)
            return "_walle_user_assets/\(filename)"
        } catch {
            return nil
        }
    }

    /// Scans `~/Library/Application Support/Wall-E/Wallpapers/` so wallpapers manually pasted,
    /// moved, or deleted in Finder stay in sync with the in-app Library automatically.
    func syncWithStorageFolder(existing: [WallpaperItem]) -> (updated: [WallpaperItem], newlyDiscovered: [WallpaperItem]) {
        createDirectoriesIfNeeded()

        // 1. Keep bundled item + existing items whose files still exist on disk
        var kept: [WallpaperItem] = []
        var trackedFolderNames = Set<String>()

        for item in existing {
            if item.isBundled {
                kept.append(item)
                continue
            }
            if let url = resolveContentURL(for: item), fileManager.fileExists(atPath: url.path) {
                kept.append(item)
                trackedFolderNames.insert(item.relativePath)
            }
        }

        // 2. Discover any untracked files or folders the user dropped straight into Wallpapers/
        var newlyDiscovered: [WallpaperItem] = []
        guard let entries = try? fileManager.contentsOfDirectory(
            at: wallpapersDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return (kept, newlyDiscovered)
        }

        for entryURL in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = entryURL.lastPathComponent
            if trackedFolderNames.contains(name) { continue }

            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: entryURL.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue {
                // If user pasted a Workshop root folder (e.g. `431960`) directly into Wallpapers/,
                // expand and import its child folders cleanly and remove the temporary wrapper.
                let hasDirectProject = fileManager.fileExists(atPath: entryURL.appendingPathComponent("project.json").path)
                let expanded = expandImportCandidates(from: [entryURL])
                if !hasDirectProject && expanded.count >= 1 && expanded.first != entryURL {
                    for subURL in expanded {
                        if let imported = try? importWallpaper(from: subURL) {
                            kept.append(imported)
                            newlyDiscovered.append(imported)
                            trackedFolderNames.insert(imported.relativePath)
                        }
                    }
                    try? fileManager.removeItem(at: entryURL)
                    continue
                }

                // Register folder already residing inside Wallpapers/ in place (no duplicate copy!)
                if let registered = try? registerExistingFolderInPlace(at: entryURL) {
                    kept.append(registered)
                    newlyDiscovered.append(registered)
                    trackedFolderNames.insert(registered.relativePath)
                }
            } else {
                // Loose file dropped directly into Wallpapers/ (e.g. .mp4, .mov, .webm, .html)
                // -> import into its own clean folder and remove the loose duplicate at root.
                if let imported = try? importWallpaper(from: entryURL) {
                    kept.append(imported)
                    newlyDiscovered.append(imported)
                    trackedFolderNames.insert(imported.relativePath)
                    try? fileManager.removeItem(at: entryURL)
                }
            }
        }

        return (kept, newlyDiscovered)
    }

    private func registerExistingFolderInPlace(at folderURL: URL) throws -> WallpaperItem {
        let folderName = folderURL.lastPathComponent
        let id = UUID()
        let project = ProjectJSONParser.parse(in: folderURL)
        let thumbRel = extractPreviewThumbnail(in: folderURL, preferredFile: project?.preview, id: id)

        if let project {
            let displayName = project.title ?? folderName
            if project.rawType == "application" {
                throw ImportError.unsupportedWallpaperEngineType(title: displayName, rawType: project.rawType)
            }
            if project.rawType == "scene" || project.rawType == "preset" {
                if fileManager.fileExists(atPath: folderURL.appendingPathComponent(ScenePKGExtractor.playerFilename).path) {
                    ScenePKGExtractor.refreshScenePlayerIfNeeded(in: folderURL)
                    return WallpaperItem(
                        id: id,
                        name: displayName,
                        type: .scene,
                        relativePath: folderName,
                        entryFile: ScenePKGExtractor.playerFilename,
                        thumbnailRelativePath: thumbRel,
                        isBundled: false,
                        dateAdded: Date(),
                        projectDescription: project.description,
                        properties: project.properties,
                        userPropertyValues: [:]
                    )
                } else if let pkgURL = findPKGFile(in: folderURL) {
                    let extracted = try ScenePKGExtractor.extractAndPrepare(pkgURL: pkgURL, into: folderURL)
                    return WallpaperItem(
                        id: id,
                        name: displayName,
                        type: .scene,
                        relativePath: folderName,
                        entryFile: extracted.entryHTMLFilename,
                        thumbnailRelativePath: thumbRel,
                        isBundled: false,
                        dateAdded: Date(),
                        projectDescription: project.description,
                        properties: project.properties,
                        userPropertyValues: [:]
                    )
                }
            }
            if project.rawType == "video", let videoFile = project.file ?? findVideoEntryFile(in: folderURL) {
                let ext = URL(fileURLWithPath: videoFile).pathExtension.lowercased()
                if ext == "webm" {
                    try writeWebMPlayerHTML(in: folderURL, videoRelativePath: videoFile)
                    return WallpaperItem(
                        id: id, name: displayName, type: .web, relativePath: folderName,
                        entryFile: Self.webmWrapperFilename, thumbnailRelativePath: thumbRel,
                        isBundled: false, dateAdded: Date(),
                        projectDescription: project.description, properties: project.properties
                    )
                }
                return WallpaperItem(
                    id: id, name: displayName, type: .video, relativePath: folderName,
                    entryFile: videoFile, thumbnailRelativePath: thumbRel,
                    isBundled: false, dateAdded: Date(),
                    projectDescription: project.description, properties: project.properties
                )
            }
            if let entry = project.file ?? findHTMLEntryFile(in: folderURL) {
                return WallpaperItem(
                    id: id, name: displayName, type: .web, relativePath: folderName,
                    entryFile: entry, thumbnailRelativePath: thumbRel,
                    isBundled: false, dateAdded: Date(),
                    projectDescription: project.description, properties: project.properties
                )
            }
        }

        if let html = findHTMLEntryFile(in: folderURL) {
            return WallpaperItem(
                id: id, name: folderName, type: .web, relativePath: folderName,
                entryFile: html, thumbnailRelativePath: thumbRel,
                isBundled: false, dateAdded: Date()
            )
        }
        if let video = findVideoEntryFile(in: folderURL) {
            let ext = URL(fileURLWithPath: video).pathExtension.lowercased()
            if ext == "webm" {
                try writeWebMPlayerHTML(in: folderURL, videoRelativePath: video)
                return WallpaperItem(
                    id: id, name: folderName, type: .web, relativePath: folderName,
                    entryFile: Self.webmWrapperFilename, thumbnailRelativePath: thumbRel,
                    isBundled: false, dateAdded: Date()
                )
            }
            return WallpaperItem(
                id: id, name: folderName, type: .video, relativePath: folderName,
                entryFile: video, thumbnailRelativePath: thumbRel,
                isBundled: false, dateAdded: Date()
            )
        }
        throw ImportError.missingEntryFile(folderName)
    }

    private func uniqueReadableFolderName(for rawTitle: String) -> String {
        let cleaned = rawTitle
            .replacingOccurrences(of: "[/:\\\\*?\"<>|]", with: "-", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.isEmpty ? "Wallpaper" : String(cleaned.prefix(64))

        var candidate = base
        var counter = 2
        while fileManager.fileExists(atPath: wallpapersDirectory.appendingPathComponent(candidate).path) {
            candidate = "\(base) (\(counter))"
            counter += 1
        }
        return candidate
    }

    func deleteFiles(for item: WallpaperItem) {
        guard !item.isBundled else { return }
        let dir = wallpapersDirectory.appendingPathComponent(item.relativePath, isDirectory: true)
        try? fileManager.removeItem(at: dir)
        if let thumb = item.thumbnailRelativePath {
            let thumbURL = thumbnailsDirectory.appendingPathComponent(thumb)
            try? fileManager.removeItem(at: thumbURL)
        }
    }

    // MARK: - Thumbnail Generation

    func generateVideoThumbnail(for item: WallpaperItem) async -> String? {
        guard item.type == .video, let videoURL = resolveContentURL(for: item) else {
            return nil
        }

        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 360)

        let duration = (try? await asset.load(.duration)) ?? CMTime(seconds: 1, preferredTimescale: 600)
        let targetSeconds = min(max(duration.seconds * 0.15, 0.5), max(duration.seconds - 0.1, 0.0))
        let requestedTime = CMTime(seconds: targetSeconds, preferredTimescale: 600)

        do {
            let result = try await generator.image(at: requestedTime)
            let cgImage = result.image
            let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            return saveThumbnail(image: nsImage, for: item.id)
        } catch {
            if let fallback = try? await generator.image(at: .zero) {
                let nsImage = NSImage(cgImage: fallback.image, size: NSSize(width: fallback.image.width, height: fallback.image.height))
                return saveThumbnail(image: nsImage, for: item.id)
            }
            return nil
        }
    }

    @discardableResult
    func saveThumbnail(image: NSImage, for itemID: UUID) -> String? {
        createDirectoriesIfNeeded()
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let jpegData = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else {
            return nil
        }

        let fileName = "\(itemID.uuidString).jpg"
        let url = thumbnailsDirectory.appendingPathComponent(fileName)
        do {
            try jpegData.write(to: url, options: .atomic)
            return fileName
        } catch {
            return nil
        }
    }

    // MARK: - Helpers

    private static let webmWrapperFilename = "_walle_webm_player.html"

    private func writeWebMPlayerHTML(in folder: URL, videoRelativePath: String) throws {
        let encoded = videoRelativePath
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")

        let html = """
        <!DOCTYPE html>
        <html>
        <head>
          <meta charset="utf-8" />
          <style>
            html, body { margin: 0; padding: 0; width: 100%; height: 100%; overflow: hidden; background: #000; }
            video { width: 100vw; height: 100vh; object-fit: cover; display: block; }
          </style>
        </head>
        <body>
          <video id="v" src="\(encoded)" autoplay loop muted playsinline></video>
        </body>
        </html>
        """
        let dest = folder.appendingPathComponent(Self.webmWrapperFilename)
        try html.write(to: dest, atomically: true, encoding: .utf8)
    }

    private func resolveNestedProjectRoot(in folder: URL) -> URL? {
        let direct = folder.appendingPathComponent("project.json")
        if fileManager.fileExists(atPath: direct.path) {
            return folder
        }
        guard let children = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        for child in children {
            var isSubDir: ObjCBool = false
            if fileManager.fileExists(atPath: child.path, isDirectory: &isSubDir), isSubDir.boolValue {
                if fileManager.fileExists(atPath: child.appendingPathComponent("project.json").path) {
                    return child
                }
            }
        }
        return nil
    }

    private func extractPreviewThumbnail(in folder: URL, preferredFile: String?, id: UUID) -> String? {
        var candidates: [String] = []
        if let preferredFile, !preferredFile.isEmpty {
            candidates.append(preferredFile)
        }
        candidates.append(contentsOf: ["preview.jpg", "preview.jpeg", "preview.png", "preview.gif", "preview.webp", "thumbnail.jpg", "thumbnail.png"])

        for name in candidates {
            let url = folder.appendingPathComponent(name)
            if fileManager.fileExists(atPath: url.path),
               let img = NSImage(contentsOf: url) {
                return saveThumbnail(image: img, for: id)
            }
        }
        return nil
    }

    private func findHTMLEntryFile(in folder: URL) -> String? {
        let indexCandidate = folder.appendingPathComponent("index.html")
        if fileManager.fileExists(atPath: indexCandidate.path) {
            return "index.html"
        }

        guard let children = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        if let anyHTML = children.first(where: { ["html", "htm"].contains($0.pathExtension.lowercased()) }) {
            return anyHTML.lastPathComponent
        }

        for child in children {
            var isSubDir: ObjCBool = false
            if fileManager.fileExists(atPath: child.path, isDirectory: &isSubDir), isSubDir.boolValue {
                let nestedIndex = child.appendingPathComponent("index.html")
                if fileManager.fileExists(atPath: nestedIndex.path) {
                    return "\(child.lastPathComponent)/index.html"
                }
            }
        }

        return nil
    }

    private func findVideoEntryFile(in folder: URL) -> String? {
        guard let children = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        let videoExts: Set<String> = ["mp4", "mov", "m4v", "webm"]
        return children.first(where: { videoExts.contains($0.pathExtension.lowercased()) })?.lastPathComponent
    }

    private func findPKGFile(in folder: URL) -> URL? {
        let direct = folder.appendingPathComponent("scene.pkg")
        if fileManager.fileExists(atPath: direct.path) { return direct }
        guard let children = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        return children.first(where: { $0.pathExtension.lowercased() == "pkg" })
    }
}
