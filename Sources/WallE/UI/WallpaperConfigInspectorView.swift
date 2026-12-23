import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct WallpaperConfigInspectorView: View {
    @ObservedObject var engine: WallpaperEngine
    let wallpaperID: UUID
    let selectedDisplayTarget: String?
    let onClose: () -> Void

    private var item: WallpaperItem? {
        engine.wallpaper(for: wallpaperID)
    }

    private func isVideoLike(_ item: WallpaperItem) -> Bool {
        item.type == .video || item.entryFile == "_walle_webm_player.html"
    }

    var body: some View {
        VStack(spacing: 0) {
            if let item {
                inspectorHeader(item: item)
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.75)

                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if isVideoLike(item) {
                            videoControlsSection(item: item)
                        }

                        if item.hasConfigurableProperties {
                            let visibleProps = item.properties.filter {
                                ProjectJSONParser.isPropertyVisible($0, item: item)
                            }
                            ForEach(visibleProps) { prop in
                                propertyControl(prop: prop, item: item)
                            }
                        } else if !isVideoLike(item) {
                            noPropertiesPlaceholder
                        }
                    }
                    .padding(14)
                }

                if item.hasConfigurableProperties {
                    Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.75)
                    inspectorFooter(item: item)
                }
            } else {
                Spacer()
                Text("Select a wallpaper")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.4))
                Spacer()
            }
        }
        .frame(width: 288)
        .background(Color.black.opacity(0.24))
    }

    // MARK: - Header

    private func inspectorHeader(item: WallpaperItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    if let desc = item.projectDescription, !desc.isEmpty {
                        Text(desc)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(2)
                    } else {
                        Text(item.type == .scene ? "Wallpaper Engine Scene" : item.type == .video ? "Video Wallpaper" : "Interactive Web Scene")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.48))
                    }
                }

                Spacer(minLength: 4)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.07), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Close Inspector")
            }

            HStack(spacing: 8) {
                if !engine.isWallpaperActive(item, forDisplay: selectedDisplayTarget) {
                    Button {
                        engine.assignWallpaper(item, toDisplay: selectedDisplayTarget)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                            Text(selectedDisplayTarget == nil ? "Apply All" : "Apply")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6.5)
                        .background(Color.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    engine.browseLocalFiles(for: item)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder")
                            .font(.system(size: 10.5, weight: .medium))
                        Text("Browse Files")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6.5)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(GlassHairlineBorder(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .help("Open this wallpaper's local folder in Finder")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    // MARK: - Video Random Timestamp Section

    private func videoControlsSection(item: WallpaperItem) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("VIDEO PLAYBACK")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.9)
                .foregroundStyle(.white.opacity(0.42))
                .padding(.horizontal, 2)

            // Auto-start videos at a random timestamp toggle
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Random Start Timestamp")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                    Text("Start video at a random moment instead of 0:00")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.48))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Toggle(
                    "",
                    isOn: Binding(
                        get: { engine.settings.isVideoRandomStartEnabled },
                        set: { engine.setVideoRandomStart($0) }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(GlassHairlineBorder(cornerRadius: 10))

            // Instant jump to random timestamp button
            Button {
                if !engine.isWallpaperActive(item, forDisplay: selectedDisplayTarget) {
                    engine.assignWallpaper(item, toDisplay: selectedDisplayTarget)
                }
                engine.shuffleVideoTimestamp(forDisplay: selectedDisplayTarget)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "shuffle")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Jump to Random Timestamp")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(GlassHairlineBorder(cornerRadius: 9, isEmphasized: true))
            }
            .buttonStyle(.plain)
            .help("Seek this video immediately to a random timestamp")
        }
        .padding(.bottom, item.hasConfigurableProperties ? 6 : 0)
    }

    // MARK: - Dynamic project.json Property Controls

    @ViewBuilder
    private func propertyControl(prop: WallpaperPropertyDefinition, item: WallpaperItem) -> some View {
        let currentValue = item.effectiveValue(for: prop)

        switch prop.kind {
        case .text:
            Text(prop.label.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.9)
                .foregroundStyle(.white.opacity(0.42))
                .padding(.top, 8)
                .padding(.horizontal, 2)

        case .bool:
            HStack {
                Text(prop.label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                Spacer()
                Toggle(
                    "",
                    isOn: Binding(
                        get: { currentValue.boolValue },
                        set: { newVal in
                            engine.updatePropertyValue(.bool(newVal), forKey: prop.key, wallpaperID: item.id)
                        }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(GlassHairlineBorder(cornerRadius: 10))

        case .slider:
            let minVal = prop.min ?? 0.0
            let maxVal = prop.max ?? 100.0
            let stepVal = prop.step ?? 1.0
            let precision = prop.precision ?? (stepVal < 1.0 ? 2 : 0)
            let clamped = max(minVal, min(maxVal, currentValue.numberValue))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(prop.label)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                    Spacer()
                    Text(String(format: "%.\(precision)f", clamped))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.65))
                }

                Slider(
                    value: Binding(
                        get: { clamped },
                        set: { newVal in
                            engine.updatePropertyValue(.number(newVal), forKey: prop.key, wallpaperID: item.id)
                        }
                    ),
                    in: minVal...maxVal,
                    step: stepVal
                )
                .tint(.white.opacity(0.85))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(GlassHairlineBorder(cornerRadius: 10))

        case .color:
            HStack {
                Text(prop.label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                Spacer()
                ColorPicker(
                    "",
                    selection: Binding(
                        get: { currentValue.colorValue },
                        set: { newColor in
                            engine.updatePropertyValue(
                                WallpaperPropertyValue.from(color: newColor),
                                forKey: prop.key,
                                wallpaperID: item.id
                            )
                        }
                    ),
                    supportsOpacity: false
                )
                .labelsHidden()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(GlassHairlineBorder(cornerRadius: 10))

        case .combo:
            VStack(alignment: .leading, spacing: 6) {
                Text(prop.label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))

                Picker(
                    "",
                    selection: Binding(
                        get: { currentValue.stringValue },
                        set: { newVal in
                            engine.updatePropertyValue(.string(newVal), forKey: prop.key, wallpaperID: item.id)
                        }
                    )
                ) {
                    ForEach(prop.options) { opt in
                        Text(opt.label).tag(opt.value)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(GlassHairlineBorder(cornerRadius: 10))

        case .textinput:
            VStack(alignment: .leading, spacing: 6) {
                Text(prop.label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))

                TextField(
                    "Enter value…",
                    text: Binding(
                        get: { currentValue.stringValue },
                        set: { newVal in
                            engine.updatePropertyValue(.string(newVal), forKey: prop.key, wallpaperID: item.id)
                        }
                    )
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(GlassHairlineBorder(cornerRadius: 7))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(GlassHairlineBorder(cornerRadius: 10))

        case .file:
            let fileVal = currentValue.stringValue
            VStack(alignment: .leading, spacing: 6) {
                Text(prop.label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))

                HStack(spacing: 6) {
                    Text(fileVal.isEmpty ? "None" : URL(fileURLWithPath: fileVal).lastPathComponent)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(fileVal.isEmpty ? 0.4 : 0.8))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer()

                    if !fileVal.isEmpty {
                        Button {
                            engine.updatePropertyValue(.string(""), forKey: prop.key, wallpaperID: item.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                    }

                    Button("Choose…") {
                        pickFile(forKey: prop.key, item: item)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(GlassHairlineBorder(cornerRadius: 10))
        }
    }

    // MARK: - Footer & Empty State

    private func inspectorFooter(item: WallpaperItem) -> some View {
        HStack {
            let customCount = item.userPropertyValues.count
            Text(customCount == 0 ? "Default preset" : "\(customCount) modified")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.45))

            Spacer()

            Button("Reset") {
                engine.resetPropertiesToDefaults(for: item.id)
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(item.userPropertyValues.isEmpty ? .white.opacity(0.3) : .white.opacity(0.9))
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(Color.white.opacity(0.08), in: Capsule())
            .buttonStyle(.plain)
            .disabled(item.userPropertyValues.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var noPropertiesPlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 26, weight: .ultraLight))
                .foregroundStyle(.white.opacity(0.28))
            Text("No Scene Options")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.78))
            Text("Wallpapers with project.json properties expose live sliders, toggles, and colors here.")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.42))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 54)
    }

    private func pickFile(forKey key: String, item: WallpaperItem) {
        let panel = NSOpenPanel()
        panel.title = "Choose Asset File"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image, .movie, .mpeg4Movie, .quickTimeMovie, .audio]

        if panel.runModal() == .OK, let url = panel.url {
            engine.pickPropertyFile(forKey: key, wallpaperID: item.id, sourceURL: url)
        }
    }
}
