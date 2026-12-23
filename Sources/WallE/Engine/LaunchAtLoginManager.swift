import Foundation
import ServiceManagement

/// Manages starting Wall-E automatically when the user logs into macOS.
/// Uses Apple's native `SMAppService.mainApp` (macOS 13+) and falls back cleanly to a
/// user LaunchAgent plist (`~/Library/LaunchAgents/com.wall-e.app.plist`) if macOS
/// declines `SMAppService` registration for an ad-hoc signed bundle.
@MainActor
final class LaunchAtLoginManager {
    private let fileManager = FileManager.default
    private let agentLabel = "com.wall-e.app.loginitem"

    private var launchAgentsDirectory: URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LaunchAgents", isDirectory: true)
    }

    private var launchAgentPlistURL: URL {
        launchAgentsDirectory.appendingPathComponent("\(agentLabel).plist")
    }

    var isEnabled: Bool {
        if SMAppService.mainApp.status == .enabled {
            return true
        }
        return fileManager.fileExists(atPath: launchAgentPlistURL.path)
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) -> (success: Bool, errorMessage: String?) {
        if enabled {
            return enable()
        } else {
            disable()
            return (true, nil)
        }
    }

    private func enable() -> (success: Bool, errorMessage: String?) {
        // 1. Prefer native SMAppService.mainApp (shows cleanly in System Settings -> Login Items)
        do {
            try SMAppService.mainApp.register()
            if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
                // Ensure no duplicate LaunchAgent exists
                try? fileManager.removeItem(at: launchAgentPlistURL)
                return (true, nil)
            }
        } catch {
            // Fall through to user LaunchAgent plist for ad-hoc signed or non-/Applications bundles
        }

        // 2. Fallback: User LaunchAgent plist launching the current .app bundle via `/usr/bin/open`
        let bundlePath = Bundle.main.bundleURL.path
        let launchArgs: [String]
        if bundlePath.hasSuffix(".app") {
            launchArgs = ["/usr/bin/open", "-a", bundlePath]
        } else if let execPath = Bundle.main.executableURL?.path {
            launchArgs = [execPath]
        } else {
            return (false, "Could not determine Wall-E application path for Launch at Login.")
        }

        let plist: [String: Any] = [
            "Label": agentLabel,
            "ProgramArguments": launchArgs,
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive"
        ]

        do {
            try fileManager.createDirectory(at: launchAgentsDirectory, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: launchAgentPlistURL, options: .atomic)
            return (true, nil)
        } catch {
            return (false, "Failed to enable Launch at Login: \(error.localizedDescription)")
        }
    }

    private func disable() {
        try? SMAppService.mainApp.unregister()
        if fileManager.fileExists(atPath: launchAgentPlistURL.path) {
            try? fileManager.removeItem(at: launchAgentPlistURL)
        }
    }
}
