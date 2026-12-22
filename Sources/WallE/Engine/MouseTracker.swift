import AppKit
import QuartzCore

@MainActor
final class MouseTracker {
    typealias CursorCallback = (_ displayID: String, _ x: Double, _ y: Double, _ nx: Double, _ ny: Double) -> Void

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var lastDispatchTime: CFTimeInterval = 0
    private let minInterval: CFTimeInterval = 1.0 / 60.0
    private var callback: CursorCallback?

    var isRunning: Bool {
        globalMonitor != nil || localMonitor != nil
    }

    func start(onMove: @escaping CursorCallback) {
        callback = onMove
        guard !isRunning else { return }

        let mask: NSEvent.EventTypeMask = [
            .mouseMoved,
            .leftMouseDragged,
            .rightMouseDragged,
            .otherMouseDragged
        ]

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handlePointerEvent()
            }
        }

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handlePointerEvent()
            }
            return event
        }
    }

    func stop() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        callback = nil
    }

    private func handlePointerEvent() {
        let now = CACurrentMediaTime()
        guard now - lastDispatchTime >= minInterval else { return }
        lastDispatchTime = now

        let point = NSEvent.mouseLocation

        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main,
              let displayInfo = DisplayInfo.from(screen: screen) else {
            return
        }

        let frame = screen.frame
        guard frame.width > 0, frame.height > 0 else { return }

        let localX = Double(point.x - frame.origin.x)
        let localY = Double(frame.height - (point.y - frame.origin.y))

        let clampedX = max(0.0, min(Double(frame.width), localX))
        let clampedY = max(0.0, min(Double(frame.height), localY))

        let nx = max(-1.0, min(1.0, (clampedX / Double(frame.width)) * 2.0 - 1.0))
        let ny = max(-1.0, min(1.0, -((clampedY / Double(frame.height)) * 2.0 - 1.0)))

        callback?(displayInfo.id, clampedX, clampedY, nx, ny)
    }
}
