import AppKit
import CoreGraphics
import Foundation

struct SmartPauseState: Equatable {
    var isScreenAsleep: Bool = false
    var isScreenLocked: Bool = false
    var isLowPowerMode: Bool = false
    var occludedDisplayIDs: Set<String> = []

    var isGloballyPaused: Bool {
        isScreenAsleep || isScreenLocked || isLowPowerMode
    }

    func isDisplayPaused(_ displayID: String) -> Bool {
        isGloballyPaused || occludedDisplayIDs.contains(displayID)
    }

    var primaryReason: String? {
        if isScreenLocked { return "Screen Locked" }
        if isScreenAsleep { return "Display Asleep" }
        if isLowPowerMode { return "Low Power Mode" }
        if !occludedDisplayIDs.isEmpty { return "App Covering Desktop" }
        return nil
    }
}

@MainActor
final class SmartPauseMonitor {
    private(set) var state = SmartPauseState()
    private var onChange: ((SmartPauseState) -> Void)?

    private var occlusionTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var defaultObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    private let ignoredOwnerNames: Set<String> = [
        "Window Server",
        "Dock",
        "Control Center",
        "Notification Center",
        "Wallpaper",
        "Spotlight",
        "SystemUIServer"
    ]

    func start(onChange: @escaping (SmartPauseState) -> Void) {
        self.onChange = onChange

        state.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled

        let wsCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            wsCenter.addObserver(
                forName: NSWorkspace.screensDidSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateState { $0.isScreenAsleep = true }
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(
                forName: NSWorkspace.screensDidWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateState { $0.isScreenAsleep = false }
                    self?.checkWindowOcclusion()
                }
            }
        )

        let distCenter = DistributedNotificationCenter.default()
        distributedObservers.append(
            distCenter.addObserver(
                forName: Notification.Name("com.apple.screenIsLocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateState { $0.isScreenLocked = true }
                }
            }
        )
        distributedObservers.append(
            distCenter.addObserver(
                forName: Notification.Name("com.apple.screenIsUnlocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateState { $0.isScreenLocked = false }
                    self?.checkWindowOcclusion()
                }
            }
        )

        defaultObservers.append(
            NotificationCenter.default.addObserver(
                forName: Notification.Name.NSProcessInfoPowerStateDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                    self?.updateState { $0.isLowPowerMode = lowPower }
                }
            }
        )

        occlusionTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkWindowOcclusion()
            }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        occlusionTimer = timer

        checkWindowOcclusion()
        onChange(state)
    }

    func stop() {
        occlusionTimer?.invalidate()
        occlusionTimer = nil

        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers { wsCenter.removeObserver(obs) }
        workspaceObservers.removeAll()

        let distCenter = DistributedNotificationCenter.default()
        for obs in distributedObservers { distCenter.removeObserver(obs) }
        distributedObservers.removeAll()

        for obs in defaultObservers { NotificationCenter.default.removeObserver(obs) }
        defaultObservers.removeAll()

        onChange = nil
    }

    func checkWindowOcclusion() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        let primaryScreen = screens.first(where: { $0.frame.origin == .zero }) ?? screens[0]
        let primaryHeight = primaryScreen.frame.height
        let ownPID = ProcessInfo.processInfo.processIdentifier

        guard let rawWindowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return
        }

        var appWindowRects: [CGRect] = []
        appWindowRects.reserveCapacity(rawWindowList.count)

        for info in rawWindowList {
            guard let pid = info[kCGWindowOwnerPID as String] as? Int32, pid != ownPID else {
                continue
            }

            let layer = (info[kCGWindowLayer as String] as? Int) ?? -1
            guard layer == 0 else { continue }

            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha >= 0.05 else { continue }

            if let ownerName = info[kCGWindowOwnerName as String] as? String,
               ignoredOwnerNames.contains(ownerName) {
                continue
            }

            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  rect.width >= 80,
                  rect.height >= 80 else {
                continue
            }

            appWindowRects.append(rect)
        }

        var occluded = Set<String>()

        for screen in screens {
            guard let displayInfo = DisplayInfo.from(screen: screen) else { continue }

            let quartzScreenRect = CGRect(
                x: screen.frame.origin.x,
                y: primaryHeight - (screen.frame.origin.y + screen.frame.height),
                width: screen.frame.width,
                height: screen.frame.height
            )

            let screenArea = Double(quartzScreenRect.width * quartzScreenRect.height)
            guard screenArea > 0 else { continue }

            var intersecting: [CGRect] = []
            var singleCoversThreshold = false

            for winRect in appWindowRects {
                let inter = winRect.intersection(quartzScreenRect)
                if inter.isNull || inter.isEmpty { continue }
                let interArea = Double(inter.width * inter.height)
                if interArea / screenArea >= 0.95 {
                    singleCoversThreshold = true
                    break
                }
                intersecting.append(inter)
            }

            if singleCoversThreshold {
                occluded.insert(displayInfo.id)
                continue
            }

            if !intersecting.isEmpty {
                let coveredArea = Self.unionArea(of: intersecting)
                if coveredArea / screenArea >= 0.95 {
                    occluded.insert(displayInfo.id)
                }
            }
        }

        updateState { $0.occludedDisplayIDs = occluded }
    }

    private func updateState(_ mutate: (inout SmartPauseState) -> Void) {
        var next = state
        mutate(&next)
        if next != state {
            state = next
            onChange?(state)
        }
    }

    private static func unionArea(of rects: [CGRect]) -> Double {
        guard !rects.isEmpty else { return 0 }

        var xs: [Double] = []
        xs.reserveCapacity(rects.count * 2)
        for r in rects {
            xs.append(Double(r.minX))
            xs.append(Double(r.maxX))
        }
        xs.sort()

        var uniqueXs: [Double] = []
        for x in xs {
            if let last = uniqueXs.last, abs(last - x) < 0.5 { continue }
            uniqueXs.append(x)
        }

        var totalArea = 0.0
        for i in 0..<(uniqueXs.count - 1) {
            let x1 = uniqueXs[i]
            let x2 = uniqueXs[i + 1]
            let width = x2 - x1
            guard width > 0 else { continue }

            let midX = (x1 + x2) * 0.5
            var yIntervals: [(Double, Double)] = []
            for r in rects {
                if Double(r.minX) <= midX && Double(r.maxX) >= midX {
                    yIntervals.append((Double(r.minY), Double(r.maxY)))
                }
            }
            guard !yIntervals.isEmpty else { continue }
            yIntervals.sort { $0.0 < $1.0 }

            var mergedHeight = 0.0
            var curStart = yIntervals[0].0
            var curEnd = yIntervals[0].1
            for j in 1..<yIntervals.count {
                let (s, e) = yIntervals[j]
                if s <= curEnd {
                    if e > curEnd { curEnd = e }
                } else {
                    mergedHeight += (curEnd - curStart)
                    curStart = s
                    curEnd = e
                }
            }
            mergedHeight += (curEnd - curStart)
            totalArea += width * mergedHeight
        }

        return totalArea
    }
}
