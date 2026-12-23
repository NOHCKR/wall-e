import AppKit
import Foundation

/// Installs and syncs the native `Wall-E.saver` Screen Saver & Lock Screen bundle
/// (`~/Library/Screen Savers/Wall-E.saver`) with the user's active wallpaper so macOS
/// plays Wall-E's live video, Three.js, or Workshop scene directly on the Lock Screen.
@MainActor
final class LockScreenSyncManager {
    private let fileManager = FileManager.default

    var screenSaversDirectory: URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Screen Savers", isDirectory: true)
    }

    var installedSaverURL: URL {
        screenSaversDirectory.appendingPathComponent("Wall-E.saver", isDirectory: true)
    }

    var isSaverInstalled: Bool {
        fileManager.fileExists(atPath: installedSaverURL.path)
    }

    private func resolveBundledSaverURL() -> URL? {
        if let resURL = Bundle.main.resourceURL {
            let candidate = resURL.appendingPathComponent("Wall-E.saver", isDirectory: true)
            if fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        let cwdCandidate = URL(fileURLWithPath: fileManager.currentDirectoryPath)
            .appendingPathComponent("Wall-E.saver", isDirectory: true)
        if fileManager.fileExists(atPath: cwdCandidate.path) {
            return cwdCandidate
        }
        return nil
    }

    /// Installs `Wall-E.saver` if needed and syncs `item` into its `ActiveLockScreen/` payload.
    /// Runs heavy copy/codesign off the main thread so the UI stays 60fps responsive.
    func syncWallpaper(
        item: WallpaperItem,
        contentURL: URL,
        playbackRate: Double,
        randomStart: Bool,
        openSettingsIfNewlyInstalled: Bool = false
    ) {
        guard let bundledSaver = resolveBundledSaverURL() else { return }

        let targetSaverDir = installedSaverURL
        let screenSaversDir = screenSaversDirectory
        let wasAlreadyInstalled = isSaverInstalled
        let itemTypeRaw = item.type.rawValue
        let itemEntry = item.entryFile
        let itemName = item.name

        var propsData: Data? = nil
        let payload = item.resolvedPropertiesPayload()
        if !payload.isEmpty {
            propsData = try? JSONSerialization.data(withJSONObject: payload, options: [])
        }

        Task.detached(priority: .utility) {
            let fm = FileManager.default
            do {
                try fm.createDirectory(at: screenSaversDir, withIntermediateDirectories: true)

                // Install or refresh the .saver executable & plist if not installed yet
                if !fm.fileExists(atPath: targetSaverDir.path) {
                    try fm.copyItem(at: bundledSaver, to: targetSaverDir)
                } else {
                    // Refresh Mach-O binary & Info.plist in case Wall-E.app was updated
                    let srcBin = bundledSaver.appendingPathComponent("Contents/MacOS/Wall-E")
                    let dstBin = targetSaverDir.appendingPathComponent("Contents/MacOS/Wall-E")
                    if fm.fileExists(atPath: srcBin.path) {
                        try? fm.removeItem(at: dstBin)
                        try? fm.copyItem(at: srcBin, to: dstBin)
                    }
                    let srcPlist = bundledSaver.appendingPathComponent("Contents/Info.plist")
                    let dstPlist = targetSaverDir.appendingPathComponent("Contents/Info.plist")
                    if fm.fileExists(atPath: srcPlist.path) {
                        try? fm.removeItem(at: dstPlist)
                        try? fm.copyItem(at: srcPlist, to: dstPlist)
                    }
                }

                // Populate ActiveLockScreen/ inside Wall-E.saver/Contents/Resources/
                let resourcesDir = targetSaverDir.appendingPathComponent("Contents/Resources", isDirectory: true)
                let activeDir = resourcesDir.appendingPathComponent("ActiveLockScreen", isDirectory: true)
                let contentDestDir = activeDir.appendingPathComponent("content", isDirectory: true)

                try? fm.removeItem(at: activeDir)
                try fm.createDirectory(at: activeDir, withIntermediateDirectories: true)

                if itemTypeRaw == "video" {
                    try fm.createDirectory(at: contentDestDir, withIntermediateDirectories: true)
                    let destVideo = contentDestDir.appendingPathComponent(itemEntry)
                    try fm.copyItem(at: contentURL, to: destVideo)
                } else {
                    try fm.copyItem(at: contentURL, to: contentDestDir)
                }

                let config: [String: Any] = [
                    "type": itemTypeRaw,
                    "entryFile": itemEntry,
                    "playbackRate": playbackRate,
                    "randomStart": randomStart,
                    "wallpaperName": itemName
                ]
                let configData = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted])
                try configData.write(to: activeDir.appendingPathComponent("config.json"), options: .atomic)

                if let propsData {
                    try propsData.write(to: activeDir.appendingPathComponent("properties.json"), options: .atomic)
                }

                // Re-sign ad-hoc so macOS legacyScreenSaver accepts the updated bundle resources
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                proc.arguments = ["--force", "--deep", "--sign", "-", targetSaverDir.path]
                proc.standardOutput = Pipe()
                proc.standardError = Pipe()
                try? proc.run()
                proc.waitUntilExit()

                if openSettingsIfNewlyInstalled && !wasAlreadyInstalled {
                    await MainActor.run {
                        self.openSystemScreenSaverSettings()
                    }
                }
            } catch {
                // Keep desktop engine unaffected if lock screen sync fails
            }
        }
    }

    func disable() {
        if fileManager.fileExists(atPath: installedSaverURL.path) {
            try? fileManager.removeItem(at: installedSaverURL)
        }
    }

    func openSystemScreenSaverSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
