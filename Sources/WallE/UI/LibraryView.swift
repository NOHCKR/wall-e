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

    private let gridColumns = [
        GridItem(.adaptive(minimum: 220, maximum: 290), spacing: 18)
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
            // Native macOS behind-window frosted glass vibrancy
            VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow, state: .active)
                .ignoresSafeArea()

            // Subtle smoked obsidian veil so cards & text pop cleanly on any desktop wallpaper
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

                        if let errorMsg = engine.lastErrorMessage {
                            errorBanner(errorMsg)
                        }

                        libraryGrid
                    }

                    // Floating frosted glass control dock
                    floatingControlDock
                        .padding(.bottom, 18)
                        .padding(.horizontal, 24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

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

    // MARK: - Minimalist Glass Left Sidebar

    private var glassSidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Brand header (clear of traffic lights)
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
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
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
                    Text("Wall-E")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                    liveStatusPill
                }

                Spacer()
            }
            .padding(.top, 34)
            .padding(.horizontal, 16)

            // Library Categories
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
            .padding(.horizontal, 10)

            // Displays Target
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
            .padding(.horizontal, 10)

            Spacer()

            // Minimal Engine Toggles
            VStack(spacing: 8) {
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
            }
            .padding(.horizontal, 14)

            // Storage Folder Actions
            HStack(spacing: 6) {
                Button(action: engine.openStorageFolder) {
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("Storage Folder")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.86))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7.5)
                    .background(Color.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(GlassHairlineBorder(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .help("Open ~/Library/Application Support/Wall-E/Wallpapers/ in Finder")

                Button(action: engine.syncStorageFolder) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.84))
                        .frame(width: 32, height: 30)
                        .background(Color.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(GlassHairlineBorder(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .help("Rescan Storage Folder for newly added or removed files")
            }
            .padding(.horizontal, 14)

            // Minimalist Glass Import Button
            Button(action: presentImportPanel) {
                HStack(spacing: 7) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                    Text("Import Wallpapers")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8.5)
                .background(Color.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.bottom, 16)
            .help("Import .mp4/.mov/.webm, HTML/Three.js scenes, or Steam Workshop folders (including 431960)")
        }
        .frame(width: 222)
        .background(Color.black.opacity(0.20))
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
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.6))
                    .frame(width: 16)

                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.78))
                    .lineLimit(1)

                if hasAccentDot {
                    Circle()
                        .fill(Color(red: 0.45, green: 0.78, blue: 1.0))
                        .frame(width: 5, height: 5)
                }

                Spacer(minLength: 4)

                Text(badge)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(isSelected ? .white.opacity(0.75) : .white.opacity(0.35))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                isSelected ? Color.white.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                Group {
                    if isSelected {
                        GlassHairlineBorder(cornerRadius: 9)
                    }
                }
            )
        }
        .buttonStyle(.plain)
    }

    private func sidebarToggleRow(title: String, icon: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 15)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.78))
            Spacer()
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

    // MARK: - Minimal Top Bar

    private var minimalTopBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(selectedFilter.rawValue)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                Text(targetCaption)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.48))
            }

            Spacer()

            // Frosted Search Capsule
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.45))
                TextField("Search…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(width: 190)
            .background(Color.white.opacity(0.065), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))

            // Sort Menu Pill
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
                    Text(engine.settings.sortOrder.rawValue)
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.86))
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.075), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Sort Wallpapers")

            // Configure Inspector Toggle Pill
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    isInspectorVisible.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("Configure")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(isInspectorVisible ? .black : .white.opacity(0.88))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    isInspectorVisible ? Color.white.opacity(0.92) : Color.white.opacity(0.075),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(Color.white.opacity(isInspectorVisible ? 0.0 : 0.14), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .help("Show Wallpaper Engine project.json Settings")
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 14)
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
        .padding(.horizontal, 24)
        .padding(.bottom, 10)
    }

    // MARK: - Gallery Grid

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
                LazyVGrid(columns: gridColumns, spacing: 18) {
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
                            onRevealInFinder: {
                                engine.revealInFinder(item)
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
                .padding(.horizontal, 24)
                .padding(.top, 6)
                .padding(.bottom, 96) // Clear the floating bottom glass dock
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Floating Frosted-Glass Control Dock

    private var floatingControlDock: some View {
        HStack(spacing: 14) {
            // Play / Pause
            Button(action: engine.toggleManualPlayPause) {
                Image(systemName: engine.settings.isManuallyPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.92), in: Circle())
            }
            .buttonStyle(.plain)
            .help(engine.settings.isManuallyPaused ? "Resume" : "Pause")

            // Reload
            Button(action: engine.reloadAllScenes) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Reload Active Wallpaper")

            Rectangle().fill(Color.white.opacity(0.14)).frame(width: 0.75, height: 18)

            // Active Title
            Text(engine.activeWallpaperSummaryName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .frame(maxWidth: 160, alignment: .leading)

            Rectangle().fill(Color.white.opacity(0.14)).frame(width: 0.75, height: 18)

            // Mute + Volume
            HStack(spacing: 7) {
                Button(action: engine.toggleMute) {
                    Image(systemName: engine.settings.isMuted || engine.settings.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(engine.settings.isMuted ? .white.opacity(0.45) : .white)
                        .frame(width: 18)
                }
                .buttonStyle(.plain)

                Slider(
                    value: Binding(
                        get: { engine.settings.isMuted ? 0.0 : engine.settings.volume },
                        set: { engine.setVolume($0) }
                    ),
                    in: 0.0...1.0
                )
                .frame(width: 82)
                .tint(.white.opacity(0.88))
            }

            Rectangle().fill(Color.white.opacity(0.14)).frame(width: 0.75, height: 18)

            // Speed
            HStack(spacing: 6) {
                Slider(
                    value: Binding(
                        get: { engine.settings.playbackRate },
                        set: { engine.setPlaybackRate($0) }
                    ),
                    in: 0.5...2.0,
                    step: 0.1
                )
                .frame(width: 72)
                .tint(.white.opacity(0.88))

                Text(String(format: "%.1fx", engine.settings.playbackRate))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(width: 30, alignment: .trailing)
            }
            .help("Playback Speed (0.5x – 2.0x)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .background(Color.black.opacity(0.32), in: Capsule())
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
