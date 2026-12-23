import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @ObservedObject var engine: WallpaperEngine

    /// `nil` means "All Displays", otherwise a specific `DisplayInfo.id`.
    @State private var selectedDisplayTarget: String? = nil
    @State private var selectedFilter: LibraryFilter = .all
    @State private var searchText: String = ""
    @State private var isDropTargeted: Bool = false
    @State private var isInspectorVisible: Bool = false
    @State private var inspectedWallpaperID: UUID? = nil
    @State private var isChangelogPopoverPresented: Bool = false

    private let gridColumns = [
        GridItem(.adaptive(minimum: 205, maximum: 280), spacing: 16)
    ]

    private var filteredWallpapers: [WallpaperItem] {
        let filtered = engine.wallpapers.filter { item in
            let matchesFilter: Bool
            switch selectedFilter {
            case .all: matchesFilter = true
            case .scene: matchesFilter = item.type == .scene
            case .video: matchesFilter = item.type == .video
            case .web: matchesFilter = item.type == .web
            }

            let matchesSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || item.name.localizedCaseInsensitiveContains(searchText)

            return matchesFilter && matchesSearch
        }

        switch engine.settings.sortOrder {
        case .dateAddedDesc:
            return filtered.sorted { lhs, rhs in
                if lhs.isBundled != rhs.isBundled { return !lhs.isBundled }
                if lhs.dateAdded != rhs.dateAdded { return lhs.dateAdded > rhs.dateAdded }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        case .dateAddedAsc:
            return filtered.sorted { lhs, rhs in
                if lhs.dateAdded != rhs.dateAdded { return lhs.dateAdded < rhs.dateAdded }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        case .nameAsc:
            return filtered.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .nameDesc:
            return filtered.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedDescending
            }
        case .type:
            let rank: (WallpaperType) -> Int = { t in
                switch t {
                case .scene: return 0
                case .video: return 1
                case .web: return 2
                }
            }
            return filtered.sorted { lhs, rhs in
                let r1 = rank(lhs.type), r2 = rank(rhs.type)
                if r1 != r2 { return r1 < r2 }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }
    }

    private var resolvedInspectedID: UUID? {
        if let inspectedWallpaperID, engine.wallpaper(for: inspectedWallpaperID) != nil {
            return inspectedWallpaperID
        }
        if let targetID = selectedDisplayTarget {
            return engine.assignedWallpaperID(for: targetID)
        }
        return engine.settings.globalWallpaperID ?? engine.wallpapers.first?.id
    }

    var body: some View {
        ZStack {
            VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow, state: .active)
                .ignoresSafeArea()

            Color.black.opacity(0.32)
                .ignoresSafeArea()

            GlassWindowAccessor()
                .frame(width: 0, height: 0)

            HStack(spacing: 0) {
                glassSidebar

                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 0.75)
                    .ignoresSafeArea()

                // Main minimalist gallery + floating bottom glass dock
                ZStack(alignment: .bottom) {
                    VStack(spacing: 0) {
                        minimalTopBar

                        Rectangle()
                            .fill(Color.white.opacity(0.06))
                            .frame(height: 0.75)

                        if let errorMsg = engine.lastErrorMessage {
                            errorBanner(errorMsg)
                                .padding(.top, 10)
                        }

                        libraryGrid
                    }

                    floatingControlDock
                        .padding(.bottom, 16)
                        .padding(.horizontal, 18)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

                if isInspectorVisible, let inspectID = resolvedInspectedID {
                    Rectangle()
                        .fill(Color.white.opacity(0.08))
                        .frame(width: 0.75)
                        .ignoresSafeArea()

                    WallpaperConfigInspectorView(
                        engine: engine,
                        wallpaperID: inspectID,
                        selectedDisplayTarget: selectedDisplayTarget,
                        onClose: {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                isInspectorVisible = false
                            }
                        }
                    )
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }

            if engine.isImporting {
                importingPillOverlay
            }

            if isDropTargeted {
                dropOverlay
            }
        }
        .preferredColorScheme(.dark)
        .frame(minWidth: 860, minHeight: 580)
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .onChange(of: engine.displays) { _, newDisplays in
            if let target = selectedDisplayTarget, !newDisplays.contains(where: { $0.id == target }) {
                selectedDisplayTarget = nil
            }
        }
    }

    // MARK: - Minimalist Glass Left Sidebar (Scrollable middle so nothing overlaps!)

    private var glassSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Pinned Brand Header (clear of macOS traffic lights)
            HStack(spacing: 10) {
                Group {
                    if let logoURL = Bundle.main.url(forResource: "logo", withExtension: "png"),
                       let logoImg = NSImage(contentsOf: logoURL) {
                        Image(nsImage: logoImg)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else if let appIcon = NSApp.applicationIconImage {
                        Image(nsImage: appIcon)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white.opacity(0.12))
                            Image(systemName: "sparkles")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                }
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(GlassHairlineBorder(cornerRadius: 8, isEmphasized: true))
                .shadow(color: .black.opacity(0.35), radius: 5, y: 2)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text("Wall-E")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                        Button {
                            isChangelogPopoverPresented.toggle()
                        } label: {
                            Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.0")")
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.62))
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(Color.white.opacity(0.09), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("View Changelog / What's New")
                        .popover(isPresented: $isChangelogPopoverPresented, arrowEdge: .trailing) {
                            changelogPopoverView
                        }
                    }
                    liveStatusPill
                }

                Spacer()
            }
            .padding(.top, 34)
            .padding(.bottom, 16)
            .padding(.horizontal, 16)

            // Scrollable Navigation + Displays (prevents any vertical collision on small heights)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        sidebarSectionLabel("LIBRARY")

                        ForEach(LibraryFilter.allCases) { filter in
                            let count = countForFilter(filter)
                            sidebarNavButton(
                                title: filter.rawValue,
                                icon: filter.systemIcon,
                                badge: "\(count)",
                                isSelected: selectedFilter == filter
                            ) {
                                selectedFilter = filter
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        sidebarSectionLabel("DISPLAYS")

                        sidebarNavButton(
                            title: "All Displays",
                            icon: "rectangle.on.rectangle",
                            badge: "\(engine.displays.count)",
                            isSelected: selectedDisplayTarget == nil
                        ) {
                            selectedDisplayTarget = nil
                        }

                        ForEach(Array(engine.displays.enumerated()), id: \.element.id) { index, display in
                            sidebarNavButton(
                                title: display.name.isEmpty ? "Display \(index + 1)" : display.name,
                                icon: "display",
                                badge: display.resolutionLabel,
                                isSelected: selectedDisplayTarget == display.id,
                                hasAccentDot: engine.settings.perDisplayWallpaperIDs[display.id] != nil
                            ) {
                                selectedDisplayTarget = display.id
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            .frame(maxHeight: .infinity)
            .clipped()

            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(height: 0.75)

            // Pinned Bottom Toggles & Storage / Import Buttons
            VStack(spacing: 9) {
                VStack(spacing: 7) {
                    sidebarToggleRow(
                        title: "Smart Pause",
                        icon: "leaf",
                        isOn: Binding(
                            get: { engine.settings.isSmartPauseEnabled },
                            set: { _ in engine.toggleSmartPause() }
                        )
                    )

                    sidebarToggleRow(
                        title: "Mouse Tracking",
                        icon: "cursorarrow.motionlines",
                        isOn: Binding(
                            get: { engine.settings.isMouseTrackingEnabled },
                            set: { _ in engine.toggleMouseTracking() }
                        )
                    )

                    sidebarToggleRow(
                        title: "Launch at Login",
                        icon: "power",
                        isOn: Binding(
                            get: { engine.isLaunchAtLoginEnabled },
                            set: { engine.setLaunchAtLogin($0) }
                        )
                    )

                    sidebarToggleRow(
                        title: "Play on Lock Screen",
                        icon: "lock.display",
                        isOn: Binding(
                            get: { engine.settings.isLockScreenEnabled },
                            set: { engine.setLockScreenEnabled($0) }
                        )
                    )
                }

                HStack(spacing: 6) {
                    Button(action: engine.openStorageFolder) {
                        HStack(spacing: 6) {
                            Image(systemName: "folder")
                                .font(.system(size: 11, weight: .medium))
                            Text("Storage Folder")
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white.opacity(0.86))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(GlassHairlineBorder(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .help("Open ~/Library/Application Support/Wall-E/Wallpapers/ in Finder")

                    Button(action: engine.syncStorageFolder) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.84))
                            .frame(width: 30, height: 29)
                            .background(Color.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(GlassHairlineBorder(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .help("Rescan Storage Folder for manually added or removed files")
                }

                Button(action: presentImportPanel) {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .bold))
                        Text("Import Wallpapers")
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Import .mp4/.mov/.webm, HTML/Three.js scenes, or Steam Workshop folders (including 431960)")
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 14)
        }
        .frame(width: 222)
        .background(Color.black.opacity(0.20))
    }

    private var appVersionString: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.0"
    }

    private var appBuildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "3"
    }

    private var appArchitectureLabel: String {
        #if arch(arm64)
        return "Universal (Running Native Apple Silicon)"
        #elseif arch(x86_64)
        return "Universal (Running Native Intel x86_64)"
        #else
        return "Universal macOS"
        #endif
    }

    private var changelogPopoverView: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Group {
                    if let logoURL = Bundle.main.url(forResource: "logo", withExtension: "png"),
                       let logoImg = NSImage(contentsOf: logoURL) {
                        Image(nsImage: logoImg)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(GlassHairlineBorder(cornerRadius: 8, isEmphasized: true))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Wall-E")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Version \(appVersionString) (Build \(appBuildNumber))")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(red: 0.56, green: 0.82, blue: 1.0))
                }
                Spacer()
            }

            // Detailed Version Metadata Card
            VStack(spacing: 5) {
                versionDetailRow(label: "Architecture", value: appArchitectureLabel)
                versionDetailRow(label: "Bundle ID", value: Bundle.main.bundleIdentifier ?? "com.wall-e.app")
                versionDetailRow(label: "Platform", value: "macOS 14.0+ Native")
            }
            .padding(9)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(GlassHairlineBorder(cornerRadius: 8))

            Divider().overlay(Color.white.opacity(0.1))

            Text("CHANGELOG")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.42))

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    changelogEntry(
                        version: "v1.2.0",
                        date: "2026-12-23",
                        items: [
                            "Detailed version info & in-app Changelog popover",
                            "Versioned DMG installer (Wall-E-v1.2.0.dmg)",
                            "Uniform 16:10 wallpaper cards with zero grid overlap",
                            "Play on Lock Screen via bundled Wall-E.saver plugin",
                            "Video Random Timestamp Shuffle (⇧⌘S) & Random Start",
                            "Per-wallpaper Browse Local Files on cards & inspector",
                            "Launch at Login toggle & responsive header/sidebar/dock"
                        ]
                    )
                    changelogEntry(
                        version: "v1.1.0",
                        date: "2026-12-22",
                        items: [
                            "Readable Storage Folder, Open Folder (⌘O) & auto-sync",
                            "In-app Library sorting (Newest, Oldest, Name, Type)",
                            "Custom rocket-orbit app icon & sidebar logo"
                        ]
                    )
                    changelogEntry(
                        version: "v1.0.0",
                        date: "2026-12-22",
                        items: [
                            "Native macOS desktop engine + multi-display & Menu Bar sync",
                            "AVFoundation video, WebGL/Three.js & Steam Workshop PKG/MDLA scenes",
                            "60fps cursor tracking & per-display Smart Pause"
                        ]
                    )
                }
            }
            .frame(maxHeight: 240)
        }
        .padding(14)
        .frame(width: 340)
        .preferredColorScheme(.dark)
    }

    private func versionDetailRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.48))
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.86))
                .lineLimit(1)
        }
    }

    private func changelogEntry(version: String, date: String, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(version)
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                Text(date)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.45))
            }
            ForEach(items, id: \.self) { bullet in
                HStack(alignment: .top, spacing: 6) {
                    Text("•")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                    Text(bullet)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private var liveStatusPill: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(engine.settings.isManuallyPaused ? Color.orange : (engine.smartPauseStatusReason != nil ? Color.mint : Color(red: 0.30, green: 0.90, blue: 0.56)))
                .frame(width: 5.5, height: 5.5)
            Text(engine.settings.isManuallyPaused ? "Paused" : (engine.smartPauseStatusReason ?? "Live"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
        }
    }

    private func sidebarSectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.9)
            .foregroundStyle(.white.opacity(0.38))
            .padding(.horizontal, 8)
            .padding(.bottom, 3)
    }

    private func sidebarNavButton(
        title: String,
        icon: String,
        badge: String,
        isSelected: Bool,
        hasAccentDot: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.6))
                    .frame(width: 16)

                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.78))
                    .lineLimit(1)
                    .truncationMode(.tail)

                if hasAccentDot {
                    Circle()
                        .fill(Color(red: 0.45, green: 0.78, blue: 1.0))
                        .frame(width: 5, height: 5)
                }

                Spacer(minLength: 4)

                Text(badge)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(isSelected ? .white.opacity(0.75) : .white.opacity(0.35))
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                isSelected ? Color.white.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                Group {
                    if isSelected {
                        GlassHairlineBorder(cornerRadius: 8)
                    }
                }
            )
        }
        .buttonStyle(.plain)
    }

    private func sidebarToggleRow(title: String, icon: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 15)
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)
            Spacer(minLength: 4)
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
    }

    private func countForFilter(_ filter: LibraryFilter) -> Int {
        switch filter {
        case .all: return engine.wallpapers.count
        case .scene: return engine.wallpapers.filter { $0.type == .scene }.count
        case .video: return engine.wallpapers.filter { $0.type == .video }.count
        case .web: return engine.wallpapers.filter { $0.type == .web }.count
        }
    }

    // MARK: - Responsive Top Bar (Automatically adapts to 2 rows when Inspector opens or window narrows!)

    private var minimalTopBar: some View {
        ViewThatFits(in: .horizontal) {
            // Wide single-row layout
            HStack(spacing: 10) {
                headerTitleStack
                Spacer(minLength: 12)
                searchField(width: 165)
                sortMenuPill(compact: false)
                configureTogglePill
            }

            // Medium single-row layout (compact sort icon)
            HStack(spacing: 8) {
                headerTitleStack
                Spacer(minLength: 8)
                searchField(width: 135)
                sortMenuPill(compact: true)
                configureTogglePill
            }

            // Narrow / Inspector-open stacked 2-row layout (zero overlap guaranteed)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    headerTitleStack
                    Spacer(minLength: 8)
                    configureTogglePill
                }
                HStack(spacing: 8) {
                    searchField(width: nil)
                    sortMenuPill(compact: false)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    private var headerTitleStack: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(selectedFilter.rawValue)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(targetCaption)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.48))
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private func searchField(width: CGFloat?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.45))
            TextField("Search…", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.45))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6.5)
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .background(Color.white.opacity(0.065), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
    }

    private func sortMenuPill(compact: Bool) -> some View {
        Menu {
            ForEach(LibrarySortOrder.allCases) { order in
                Button {
                    engine.setSortOrder(order)
                } label: {
                    HStack {
                        Text(order.rawValue)
                        if engine.settings.sortOrder == order {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 10.5, weight: .semibold))
                if !compact {
                    Text(engine.settings.sortOrder.rawValue)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white.opacity(0.86))
            .padding(.horizontal, compact ? 10 : 11)
            .padding(.vertical, 6.5)
            .background(Color.white.opacity(0.075), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Sort Wallpapers (\(engine.settings.sortOrder.rawValue))")
    }

    private var configureTogglePill: some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                isInspectorVisible.toggle()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 11, weight: .semibold))
                Text("Configure")
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isInspectorVisible ? .black : .white.opacity(0.88))
            .padding(.horizontal, 11)
            .padding(.vertical, 6.5)
            .background(
                isInspectorVisible ? Color.white.opacity(0.92) : Color.white.opacity(0.075),
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(Color.white.opacity(isInspectorVisible ? 0.0 : 0.14), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Show Wallpaper Settings & Local File Browser")
    }

    private var targetCaption: String {
        if let targetID = selectedDisplayTarget,
           let disp = engine.displays.first(where: { $0.id == targetID }) {
            return "Applying to \(disp.name) (\(disp.resolutionLabel))"
        }
        return "Applying to All Displays · Drop files or Workshop folders anywhere"
    }

    // MARK: - Error Banner

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.92))
            Spacer()
            Button {
                engine.lastErrorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.red.opacity(0.25), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(GlassHairlineBorder(cornerRadius: 10))
        .padding(.horizontal, 22)
    }

    // MARK: - Gallery Grid (Clipped cleanly below top bar!)

    private var libraryGrid: some View {
        ScrollView(showsIndicators: false) {
            if filteredWallpapers.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 36, weight: .ultraLight))
                        .foregroundStyle(.white.opacity(0.32))
                    Text("No Wallpapers Here Yet")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                    Text("Drag & drop .mp4/.mov/.webm videos, Three.js folders, or a Steam Workshop 431960 folder to import.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.45))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 110)
                .padding(.horizontal, 32)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 16) {
                    ForEach(filteredWallpapers) { item in
                        let assignedCount = engine.displays.filter {
                            engine.assignedWallpaperID(for: $0.id) == item.id
                        }.count

                        WallpaperCardView(
                            item: item,
                            thumbnail: engine.thumbnailImage(for: item),
                            isActive: engine.isWallpaperActive(item, forDisplay: selectedDisplayTarget),
                            isInspected: isInspectorVisible && resolvedInspectedID == item.id,
                            activeDisplayCount: assignedCount,
                            onSelect: {
                                inspectedWallpaperID = item.id
                                engine.assignWallpaper(item, toDisplay: selectedDisplayTarget)
                            },
                            onConfigure: {
                                inspectedWallpaperID = item.id
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                    isInspectorVisible = true
                                }
                            },
                            onAssignAll: {
                                selectedDisplayTarget = nil
                                inspectedWallpaperID = item.id
                                engine.assignWallpaper(item, toDisplay: nil)
                            },
                            onBrowseFiles: {
                                engine.browseLocalFiles(for: item)
                            },
                            onDelete: {
                                if inspectedWallpaperID == item.id {
                                    inspectedWallpaperID = nil
                                }
                                engine.deleteWallpaper(item)
                            }
                        )
                        .id("\(item.id.uuidString)-\(engine.thumbnailRevision)")
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 14)
                .padding(.bottom, 92)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    // MARK: - Responsive Floating Frosted-Glass Control Dock

    private var floatingControlDock: some View {
        ViewThatFits(in: .horizontal) {
            dockPill(showTitle: true, sliderWidth: 78)
            dockPill(showTitle: false, sliderWidth: 72)
            dockPill(showTitle: false, sliderWidth: 52)
        }
    }

    private func dockPill(showTitle: Bool, sliderWidth: CGFloat) -> some View {
        HStack(spacing: 11) {
            // Play / Pause
            Button(action: engine.toggleManualPlayPause) {
                Image(systemName: engine.settings.isManuallyPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.92), in: Circle())
            }
            .buttonStyle(.plain)
            .help(engine.settings.isManuallyPaused ? "Resume" : "Pause")

            // Reload
            Button(action: engine.reloadAllScenes) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 27, height: 27)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Reload Active Wallpaper")

            // Video Shuffle / Random Timestamp Jump (shown when a video wallpaper is active!)
            if engine.hasActiveVideoDisplay {
                Button {
                    engine.shuffleVideoTimestamp(forDisplay: selectedDisplayTarget)
                } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(engine.settings.isVideoRandomStartEnabled ? .black : .white.opacity(0.9))
                        .frame(width: 27, height: 27)
                        .background(
                            engine.settings.isVideoRandomStartEnabled ? Color.white.opacity(0.90) : Color.white.opacity(0.10),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .help("Jump Video to Random Timestamp (Right-click or Configure for Auto Random Start)")
                .contextMenu {
                    Button("Jump to Random Timestamp Now") {
                        engine.shuffleVideoTimestamp(forDisplay: selectedDisplayTarget)
                    }
                    Toggle(
                        "Always Start Videos at Random Timestamp",
                        isOn: Binding(
                            get: { engine.settings.isVideoRandomStartEnabled },
                            set: { engine.setVideoRandomStart($0) }
                        )
                    )
                }
            }

            if showTitle {
                Rectangle().fill(Color.white.opacity(0.14)).frame(width: 0.75, height: 16)

                Text(engine.activeWallpaperSummaryName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                    .frame(maxWidth: 135, alignment: .leading)
            }

            Rectangle().fill(Color.white.opacity(0.14)).frame(width: 0.75, height: 16)

            // Mute + Volume
            HStack(spacing: 6) {
                Button(action: engine.toggleMute) {
                    Image(systemName: engine.settings.isMuted || engine.settings.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(engine.settings.isMuted ? .white.opacity(0.45) : .white)
                        .frame(width: 17)
                }
                .buttonStyle(.plain)

                Slider(
                    value: Binding(
                        get: { engine.settings.isMuted ? 0.0 : engine.settings.volume },
                        set: { engine.setVolume($0) }
                    ),
                    in: 0.0...1.0
                )
                .frame(width: sliderWidth)
                .tint(.white.opacity(0.88))
            }

            Rectangle().fill(Color.white.opacity(0.14)).frame(width: 0.75, height: 16)

            // Speed
            HStack(spacing: 5) {
                Slider(
                    value: Binding(
                        get: { engine.settings.playbackRate },
                        set: { engine.setPlaybackRate($0) }
                    ),
                    in: 0.5...2.0,
                    step: 0.1
                )
                .frame(width: max(48, sliderWidth - 10))
                .tint(.white.opacity(0.88))

                Text(String(format: "%.1fx", engine.settings.playbackRate))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(width: 28, alignment: .trailing)
            }
            .help("Playback Speed (0.5x – 2.0x)")
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8.5)
        .background(.ultraThinMaterial, in: Capsule())
        .background(Color.black.opacity(0.36), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.30), Color.white.opacity(0.08)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.9
                )
        )
        .shadow(color: .black.opacity(0.42), radius: 18, y: 8)
    }

    // MARK: - Importing & Drop Overlays

    private var importingPillOverlay: some View {
        VStack {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                Text(engine.importStatusText ?? "Importing…")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .background(Color.black.opacity(0.45), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
            .padding(.top, 20)
            Spacer()
        }
    }

    private var dropOverlay: some View {
        ZStack {
            VisualEffectBlur(material: .hudWindow, blendingMode: .withinWindow, state: .active)
                .opacity(0.85)
                .ignoresSafeArea()
            Color.black.opacity(0.45).ignoresSafeArea()

            VStack(spacing: 12) {
                Image(systemName: "square.and.arrow.down.on.square")
                    .font(.system(size: 40, weight: .ultraLight))
                    .foregroundStyle(.white)

                Text("Drop to Import into Wall-E")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)

                Text("Supports videos, Three.js folders, Wallpaper Engine scenes, or an entire 431960 Workshop folder")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.62))
            }
            .padding(38)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(GlassHairlineBorder(cornerRadius: 22, isEmphasized: true))
        }
    }

    // MARK: - Import Actions

    private func presentImportPanel() {
        let panel = NSOpenPanel()
        panel.title = "Import into Wall-E"
        panel.message = "Select videos (.mp4/.mov/.webm), HTML/Three.js folders, Wallpaper Engine folders, or your entire 431960 Workshop folder."
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .movie, .html, .json, .folder]

        if panel.runModal() == .OK {
            engine.importURLsAsync(panel.urls) { imported in
                if let first = imported.first {
                    inspectedWallpaperID = first.id
                    if first.hasConfigurableProperties {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            isInspectorVisible = true
                        }
                    }
                }
            }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let fileTypeID = UTType.fileURL.identifier
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(fileTypeID) }
        guard !matching.isEmpty else { return false }

        Task {
            var collected: [URL] = []
            for provider in matching {
                if let url = await loadFileURL(from: provider, typeIdentifier: fileTypeID) {
                    collected.append(url)
                }
            }
            if !collected.isEmpty {
                await MainActor.run {
                    engine.importURLsAsync(collected) { imported in
                        if let first = imported.first {
                            inspectedWallpaperID = first.id
                            if first.hasConfigurableProperties {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                    isInspectorVisible = true
                                }
                            }
                        }
                    }
                }
            }
        }
        return true
    }

    private func loadFileURL(from provider: NSItemProvider, typeIdentifier: String) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let nsurl = item as? NSURL, let url = nsurl as URL? {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
