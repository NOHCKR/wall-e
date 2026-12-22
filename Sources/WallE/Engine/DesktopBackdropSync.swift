import AppKit
import Foundation

/// Syncs macOS's underlying static desktop wallpaper for each display to match Wall-E's active
/// live wallpaper so the translucent macOS top Menu Bar, Dock, Widgets, and Mission Control
/// always match the active wallpaper's exact colors and theme.
@MainActor
final class DesktopBackdropSync {
    private let syncDirectory: URL
    private var lastSyncedKeyByDisplay: [String: String] = [:]
    private var syncCounter: Int = 0

    init(appSupportDirectory: URL) {
        self.syncDirectory = appSupportDirectory.appendingPathComponent("DesktopSync", isDirectory: true)
        try? FileManager.default.createDirectory(at: syncDirectory, withIntermediateDirectories: true)
    }

    func syncMenuBarBackdrop(
        for displayID: String,
        wallpaperID: UUID,
        sourceImageURL: URL?,
        fallbackColor: NSColor = NSColor(srgbRed: 0.04, green: 0.05, blue: 0.08, alpha: 1.0)
    ) {
        guard let screen = NSScreen.screens.first(where: { DisplayInfo.from(screen: $0)?.id == displayID }) else {
            return
        }

        let imageSignature = sourceImageURL?.path ?? "solid"
        let syncKey = "\(wallpaperID.uuidString)|\(imageSignature)"
        if lastSyncedKeyByDisplay[displayID] == syncKey {
            return
        }

        let imageToWrite: NSImage
        if let sourceImageURL, let loaded = NSImage(contentsOf: sourceImageURL) {
            imageToWrite = loaded
        } else {
            imageToWrite = Self.makeSolidImage(color: fallbackColor, size: NSSize(width: 64, height: 64))
        }

        guard let tiff = imageToWrite.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let jpegData = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else {
            return
        }

        syncCounter += 1
        let fileName = "backdrop_\(displayID)_\(wallpaperID.uuidString)_\(syncCounter).jpg"
        let destURL = syncDirectory.appendingPathComponent(fileName)

        do {
            try FileManager.default.createDirectory(at: syncDirectory, withIntermediateDirectories: true)
            try jpegData.write(to: destURL, options: .atomic)

            let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
                .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                .allowClipping: true
            ]
            try NSWorkspace.shared.setDesktopImageURL(destURL, for: screen, options: options)
            lastSyncedKeyByDisplay[displayID] = syncKey

            cleanupOldSyncFiles(keepingPrefix: "backdrop_\(displayID)_", keepingFile: fileName)
        } catch {
            // Silently ignore if macOS desktop wallpaper permissions are temporarily unavailable
        }
    }

    private func cleanupOldSyncFiles(keepingPrefix: String, keepingFile: String) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: syncDirectory,
            includingPropertiesForKeys: nil
        ) else { return }

        for url in files {
            let name = url.lastPathComponent
            if name.hasPrefix(keepingPrefix) && name != keepingFile {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private static func makeSolidImage(color: NSColor, size: NSSize) -> NSImage {
        let img = NSImage(size: size)
        img.lockFocus()
        color.setFill()
        NSRect(origin: .zero, size: size).fill()
        img.unlockFocus()
        return img
    }
}
