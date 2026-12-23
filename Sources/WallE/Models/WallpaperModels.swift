import AppKit
import CoreGraphics
import Foundation
import SwiftUI

enum WallpaperType: String, Codable, CaseIterable, Hashable {
    case video
    case web
    case scene

    var badgeLabel: String {
        switch self {
        case .video: return "VIDEO"
        case .web: return "WEB"
        case .scene: return "SCENE"
        }
    }

    var systemIcon: String {
        switch self {
        case .video: return "film"
        case .web: return "sparkles"
        case .scene: return "wand.and.stars"
        }
    }
}

// MARK: - Wallpaper Engine project.json Property Models

enum WallpaperPropertyKind: String, Codable, Hashable {
    case slider
    case bool
    case color
    case combo
    case textinput
    case file
    case text
}

enum WallpaperPropertyValue: Codable, Hashable {
    case bool(Bool)
    case number(Double)
    case string(String)

    var boolValue: Bool {
        switch self {
        case .bool(let b): return b
        case .number(let n): return n != 0
        case .string(let s):
            let lowered = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return lowered == "true" || lowered == "1" || lowered == "yes"
        }
    }

    var numberValue: Double {
        switch self {
        case .number(let n): return n
        case .bool(let b): return b ? 1.0 : 0.0
        case .string(let s): return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0.0
        }
    }

    var stringValue: String {
        switch self {
        case .string(let s): return s
        case .bool(let b): return b ? "true" : "false"
        case .number(let n):
            if n.rounded() == n {
                return String(Int(n))
            }
            return String(n)
        }
    }

    /// JSON-compatible value for Wallpaper Engine's `applyUserProperties({ key: { value: ... } })`.
    var jsonObject: Any {
        switch self {
        case .bool(let b): return b
        case .number(let n): return n
        case .string(let s): return s
        }
    }

    /// Parse Wallpaper Engine `"r g b"` normalized 0...1 string into SwiftUI Color.
    var colorValue: Color {
        let parts = stringValue
            .split(whereSeparator: { $0 == " " || $0 == "," })
            .compactMap { Double($0) }
        guard parts.count >= 3 else { return Color(red: 0.3, green: 0.55, blue: 1.0) }
        let r = max(0, min(1, parts[0] > 1.0 ? parts[0] / 255.0 : parts[0]))
        let g = max(0, min(1, parts[1] > 1.0 ? parts[1] / 255.0 : parts[1]))
        let b = max(0, min(1, parts[2] > 1.0 ? parts[2] / 255.0 : parts[2]))
        return Color(red: r, green: g, blue: b)
    }

    static func from(color: Color) -> WallpaperPropertyValue {
        let nsColor = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(srgbRed: 0.3, green: 0.55, blue: 1.0, alpha: 1.0)
        let r = max(0.0, min(1.0, Double(nsColor.redComponent)))
        let g = max(0.0, min(1.0, Double(nsColor.greenComponent)))
        let b = max(0.0, min(1.0, Double(nsColor.blueComponent)))
        return .string(String(format: "%.3f %.3f %.3f", r, g, b))
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? container.decode(Double.self) {
            self = .number(n)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else {
            self = .string("")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .bool(let b): try container.encode(b)
        case .number(let n): try container.encode(n)
        case .string(let s): try container.encode(s)
        }
    }
}

struct WallpaperComboOption: Codable, Hashable, Identifiable {
    var label: String
    var value: String
    var id: String { "\(value)-\(label)" }
}

struct WallpaperPropertyDefinition: Codable, Hashable, Identifiable {
    let key: String
    var label: String
    var kind: WallpaperPropertyKind
    var order: Int
    var defaultValue: WallpaperPropertyValue
    var min: Double?
    var max: Double?
    var step: Double?
    var precision: Int?
    var options: [WallpaperComboOption]
    var condition: String?

    var id: String { key }
}

// MARK: - Core Wallpaper & Display Models

struct WallpaperItem: Identifiable, Codable, Hashable {
    static let bundledDefaultID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let bundledRelativeSentinel = "__BUNDLED_DEFAULT_SCENE__"

    let id: UUID
    var name: String
    var type: WallpaperType
    /// Relative to ~/Library/Application Support/Wall-E/Wallpapers/, or bundledRelativeSentinel
    var relativePath: String
    /// For `.web`, relative entry HTML file inside the scene folder (e.g. "index.html").
    /// For `.video`, the filename inside the item's folder.
    var entryFile: String
    /// Relative to ~/Library/Application Support/Wall-E/Thumbnails/
    var thumbnailRelativePath: String?
    var isBundled: Bool
    var dateAdded: Date
    /// Optional description parsed from Wallpaper Engine `project.json`
    var projectDescription: String?
    /// Configurable properties parsed from Wallpaper Engine `project.json`
    var properties: [WallpaperPropertyDefinition]
    /// User-overridden property values keyed by `WallpaperPropertyDefinition.key`
    var userPropertyValues: [String: WallpaperPropertyValue]

    var hasConfigurableProperties: Bool {
        properties.contains { $0.kind != .text }
    }

    func effectiveValue(for prop: WallpaperPropertyDefinition) -> WallpaperPropertyValue {
        userPropertyValues[prop.key] ?? prop.defaultValue
    }

    func resolvedPropertiesPayload() -> [String: Any] {
        var result: [String: Any] = [:]
        for prop in properties where prop.kind != .text {
            let val = effectiveValue(for: prop)
            result[prop.key] = ["value": val.jsonObject]
        }
        return result
    }

    static var bundledDefault: WallpaperItem {
        WallpaperItem(
            id: bundledDefaultID,
            name: "Cosmic Nebula",
            type: .web,
            relativePath: bundledRelativeSentinel,
            entryFile: "index.html",
            thumbnailRelativePath: "\(bundledDefaultID.uuidString).jpg",
            isBundled: true,
            dateAdded: Date(timeIntervalSince1970: 0),
            projectDescription: "Interactive 3D cosmic nebula & swirling particle field.",
            properties: [],
            userPropertyValues: [:]
        )
    }

    enum CodingKeys: String, CodingKey {
        case id, name, type, relativePath, entryFile, thumbnailRelativePath, isBundled, dateAdded
        case projectDescription, properties, userPropertyValues
    }

    init(
        id: UUID,
        name: String,
        type: WallpaperType,
        relativePath: String,
        entryFile: String,
        thumbnailRelativePath: String?,
        isBundled: Bool,
        dateAdded: Date,
        projectDescription: String? = nil,
        properties: [WallpaperPropertyDefinition] = [],
        userPropertyValues: [String: WallpaperPropertyValue] = [:]
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.relativePath = relativePath
        self.entryFile = entryFile
        self.thumbnailRelativePath = thumbnailRelativePath
        self.isBundled = isBundled
        self.dateAdded = dateAdded
        self.projectDescription = projectDescription
        self.properties = properties
        self.userPropertyValues = userPropertyValues
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        type = try c.decode(WallpaperType.self, forKey: .type)
        relativePath = try c.decode(String.self, forKey: .relativePath)
        entryFile = try c.decode(String.self, forKey: .entryFile)
        thumbnailRelativePath = try c.decodeIfPresent(String.self, forKey: .thumbnailRelativePath)
        isBundled = try c.decode(Bool.self, forKey: .isBundled)
        dateAdded = try c.decode(Date.self, forKey: .dateAdded)
        projectDescription = try c.decodeIfPresent(String.self, forKey: .projectDescription)
        properties = try c.decodeIfPresent([WallpaperPropertyDefinition].self, forKey: .properties) ?? []
        userPropertyValues = try c.decodeIfPresent([String: WallpaperPropertyValue].self, forKey: .userPropertyValues) ?? [:]
    }
}

struct DisplayInfo: Identifiable, Hashable {
    let id: String
    let displayID: CGDirectDisplayID
    let name: String
    let frame: CGRect
    let backingScaleFactor: CGFloat

    var resolutionLabel: String {
        "\(Int(frame.width))×\(Int(frame.height))"
    }

    @MainActor
    static func from(screen: NSScreen) -> DisplayInfo? {
        guard let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        let cgID = CGDirectDisplayID(screenNumber.uint32Value)
        return DisplayInfo(
            id: String(cgID),
            displayID: cgID,
            name: screen.localizedName,
            frame: screen.frame,
            backingScaleFactor: screen.backingScaleFactor
        )
    }
}

enum LibrarySortOrder: String, Codable, CaseIterable, Identifiable {
    case dateAddedDesc = "Newest First"
    case dateAddedAsc = "Oldest First"
    case nameAsc = "Name (A–Z)"
    case nameDesc = "Name (Z–A)"
    case type = "Type"

    var id: String { rawValue }
}

struct AppSettings: Codable, Equatable {
    var globalWallpaperID: UUID?
    /// Maps DisplayInfo.id -> WallpaperItem.id for per-display overrides
    var perDisplayWallpaperIDs: [String: UUID]
    var isMuted: Bool
    var volume: Double
    var playbackRate: Double
    var isMouseTrackingEnabled: Bool
    var isSmartPauseEnabled: Bool
    var isManuallyPaused: Bool
    var sortOrder: LibrarySortOrder
    var isVideoRandomStartEnabled: Bool
    var isLockScreenEnabled: Bool

    static var `default`: AppSettings {
        AppSettings(
            globalWallpaperID: WallpaperItem.bundledDefaultID,
            perDisplayWallpaperIDs: [:],
            isMuted: true,
            volume: 0.7,
            playbackRate: 1.0,
            isMouseTrackingEnabled: true,
            isSmartPauseEnabled: true,
            isManuallyPaused: false,
            sortOrder: .dateAddedDesc,
            isVideoRandomStartEnabled: false,
            isLockScreenEnabled: false
        )
    }

    enum CodingKeys: String, CodingKey {
        case globalWallpaperID, perDisplayWallpaperIDs, isMuted, volume, playbackRate
        case isMouseTrackingEnabled, isSmartPauseEnabled, isManuallyPaused, sortOrder
        case isVideoRandomStartEnabled, isLockScreenEnabled
    }

    init(
        globalWallpaperID: UUID?,
        perDisplayWallpaperIDs: [String: UUID],
        isMuted: Bool,
        volume: Double,
        playbackRate: Double,
        isMouseTrackingEnabled: Bool,
        isSmartPauseEnabled: Bool,
        isManuallyPaused: Bool,
        sortOrder: LibrarySortOrder = .dateAddedDesc,
        isVideoRandomStartEnabled: Bool = false,
        isLockScreenEnabled: Bool = false
    ) {
        self.globalWallpaperID = globalWallpaperID
        self.perDisplayWallpaperIDs = perDisplayWallpaperIDs
        self.isMuted = isMuted
        self.volume = volume
        self.playbackRate = playbackRate
        self.isMouseTrackingEnabled = isMouseTrackingEnabled
        self.isSmartPauseEnabled = isSmartPauseEnabled
        self.isManuallyPaused = isManuallyPaused
        self.sortOrder = sortOrder
        self.isVideoRandomStartEnabled = isVideoRandomStartEnabled
        self.isLockScreenEnabled = isLockScreenEnabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        globalWallpaperID = try c.decodeIfPresent(UUID.self, forKey: .globalWallpaperID)
        perDisplayWallpaperIDs = try c.decodeIfPresent([String: UUID].self, forKey: .perDisplayWallpaperIDs) ?? [:]
        isMuted = try c.decodeIfPresent(Bool.self, forKey: .isMuted) ?? true
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 0.7
        playbackRate = try c.decodeIfPresent(Double.self, forKey: .playbackRate) ?? 1.0
        isMouseTrackingEnabled = try c.decodeIfPresent(Bool.self, forKey: .isMouseTrackingEnabled) ?? true
        isSmartPauseEnabled = try c.decodeIfPresent(Bool.self, forKey: .isSmartPauseEnabled) ?? true
        isManuallyPaused = try c.decodeIfPresent(Bool.self, forKey: .isManuallyPaused) ?? false
        sortOrder = try c.decodeIfPresent(LibrarySortOrder.self, forKey: .sortOrder) ?? .dateAddedDesc
        isVideoRandomStartEnabled = try c.decodeIfPresent(Bool.self, forKey: .isVideoRandomStartEnabled) ?? false
        isLockScreenEnabled = try c.decodeIfPresent(Bool.self, forKey: .isLockScreenEnabled) ?? false
    }
}

enum LibraryFilter: String, CaseIterable, Identifiable {
    case all = "All Wallpapers"
    case scene = "Animated Scenes"
    case video = "Videos"
    case web = "Web & 3D"

    var id: String { rawValue }

    var systemIcon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .scene: return "wand.and.stars"
        case .video: return "film"
        case .web: return "sparkles"
        }
    }
}
