import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var onRequestOpenLibrary: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        WallpaperEngine.shared.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        onRequestOpenLibrary?()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        WallpaperEngine.shared.shutdown()
    }
}

@main
struct WallEApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var engine = WallpaperEngine.shared
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        MenuBarExtra("Wall-E", systemImage: menuBarIconName) {
            menuBarContent
                .onAppear {
                    appDelegate.onRequestOpenLibrary = { openLibraryWindow() }
                }
        }

        Window("Wall-E Library", id: "library") {
            LibraryView(engine: engine)
                .onAppear {
                    appDelegate.onRequestOpenLibrary = { openLibraryWindow() }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1060, height: 680)
        .windowResizability(.contentMinSize)
    }

    private var menuBarIconName: String {
        if engine.isEffectivelyPaused {
            return "pause.rectangle"
        }
        return "sparkles.rectangle.stack"
    }

    @ViewBuilder
    private var menuBarContent: some View {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "3"
        Text("Wall-E v\(ver) (Build \(build))")
            .font(.headline)
        Text("Active: \(engine.activeWallpaperSummaryName)")

        if let reason = engine.smartPauseStatusReason {
            Text("Smart Paused (\(reason))")
        }

        Divider()

        Button(engine.settings.isManuallyPaused ? "Resume Wallpaper" : "Pause Wallpaper") {
            engine.toggleManualPlayPause()
        }
        .keyboardShortcut("p", modifiers: [.command])

        if engine.hasActiveVideoDisplay {
            Button("Jump Video to Random Timestamp") {
                engine.shuffleVideoTimestamp()
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
        }

        Toggle(
            "Random Video Start",
            isOn: Binding(
                get: { engine.settings.isVideoRandomStartEnabled },
                set: { engine.setVideoRandomStart($0) }
            )
        )

        Toggle(
            "Mute Audio",
            isOn: Binding(
                get: { engine.settings.isMuted },
                set: { _ in engine.toggleMute() }
            )
        )

        Toggle(
            "Mouse Tracking",
            isOn: Binding(
                get: { engine.settings.isMouseTrackingEnabled },
                set: { _ in engine.toggleMouseTracking() }
            )
        )

        Toggle(
            "Smart Pause",
            isOn: Binding(
                get: { engine.settings.isSmartPauseEnabled },
                set: { _ in engine.toggleSmartPause() }
            )
        )

        Toggle(
            "Launch at Login",
            isOn: Binding(
                get: { engine.isLaunchAtLoginEnabled },
                set: { engine.setLaunchAtLogin($0) }
            )
        )

        Toggle(
            "Play on Lock Screen",
            isOn: Binding(
                get: { engine.settings.isLockScreenEnabled },
                set: { engine.setLockScreenEnabled($0) }
            )
        )

        if engine.settings.isLockScreenEnabled {
            Button("Open Lock Screen / Screen Saver Settings…") {
                engine.openLockScreenSettings()
            }
        }

        Divider()

        Button("Open Library…") {
            openLibraryWindow()
        }
        .keyboardShortcut("l", modifiers: [.command])

        Button("Open Storage Folder…") {
            engine.openStorageFolder()
        }
        .keyboardShortcut("o", modifiers: [.command])

        Button("Sync Storage Folder") {
            engine.syncStorageFolder()
        }

        Button("Reload Scene") {
            engine.reloadAllScenes()
        }
        .keyboardShortcut("r", modifiers: [.command])

        Divider()

        Button("Quit Wall-E") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: [.command])
    }

    private func openLibraryWindow() {
        openWindow(id: "library")
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            for window in NSApp.windows where window.title == "Wall-E Library" {
                window.makeKeyAndOrderFront(nil)
            }
        }
    }
}
