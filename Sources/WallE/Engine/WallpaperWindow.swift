import AppKit
import CoreGraphics

@MainActor
final class WallpaperWindow: NSWindow {
    let displayID: String

    init(screen: NSScreen, displayID: String) {
        self.displayID = displayID
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        configure(for: screen)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func configure(for screen: NSScreen) {
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        hasShadow = false
        isOpaque = true
        backgroundColor = .black
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none

        setFrame(screen.frame, display: true)
    }

    func updateFrame(for screen: NSScreen) {
        if frame != screen.frame {
            setFrame(screen.frame, display: true)
        }
    }

    func attachContentView(_ view: NSView) {
        view.frame = NSRect(origin: .zero, size: frame.size)
        view.autoresizingMask = [.width, .height]
        contentView = view
    }
}
