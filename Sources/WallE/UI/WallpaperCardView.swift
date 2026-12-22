import AppKit
import SwiftUI

struct WallpaperCardView: View {
    let item: WallpaperItem
    let thumbnail: NSImage?
    let isActive: Bool
    let isInspected: Bool
    let activeDisplayCount: Int
    let onSelect: () -> Void
    let onConfigure: () -> Void
    let onAssignAll: () -> Void
    let onRevealInFinder: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // Full-bleed 16:9 artwork
            thumbnailSurface
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

            // Minimalist soft bottom scrim for crisp typography
            LinearGradient(
                colors: [
                    .clear,
                    .black.opacity(0.12),
                    .black.opacity(0.76)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // Top frosted status pills
            VStack {
                HStack(spacing: 6) {
                    typeGlassPill

                    if item.hasConfigurableProperties {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 22, height: 22)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6))
                    }

                    Spacer()

                    if isActive {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Color(red: 0.30, green: 0.90, blue: 0.56))
                                .frame(width: 6, height: 6)
                                .shadow(color: Color(red: 0.30, green: 0.90, blue: 0.56).opacity(0.8), radius: 4)
                            Text("Active")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6))
                    } else if activeDisplayCount > 0 {
                        Text("\(activeDisplayCount) Screen\(activeDisplayCount == 1 ? "" : "s")")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.88))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.15), lineWidth: 0.6))
                    }
                }
                .padding(11)

                Spacer()
            }

            // Bottom floating metadata + hover glass controls
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.5), radius: 3, y: 1)

                    Text(subtitleLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if isHovered {
                    HStack(spacing: 6) {
                        if item.hasConfigurableProperties {
                            Button(action: onConfigure) {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 28, height: 28)
                                    .background(.ultraThinMaterial, in: Circle())
                                    .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7))
                            }
                            .buttonStyle(.plain)
                            .help("Configure Properties")
                        }

                        if !item.isBundled {
                            Button(role: .destructive, action: onDelete) {
                                Image(systemName: "trash")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .frame(width: 28, height: 28)
                                    .background(Color.red.opacity(0.45), in: Circle())
                                    .background(.ultraThinMaterial, in: Circle())
                                    .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7))
                            }
                            .buttonStyle(.plain)
                            .help("Remove from Library")
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
            .padding(.horizontal, 13)
            .padding(.bottom, 12)
        }
        .aspectRatio(16.0 / 10.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            GlassHairlineBorder(
                cornerRadius: 16,
                isEmphasized: isActive || isInspected || isHovered
            )
        )
        .shadow(
            color: isActive ? Color.white.opacity(0.10) : .black.opacity(0.32),
            radius: isHovered ? 16 : 8,
            y: isHovered ? 8 : 4
        )
        .scaleEffect(isHovered ? 1.018 : 1.0)
        .animation(.spring(response: 0.24, dampingFraction: 0.82), value: isHovered)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture {
            onSelect()
        }
        .contextMenu {
            Button("Apply to Selected Target", action: onSelect)
            Button("Apply to All Displays", action: onAssignAll)
            if item.hasConfigurableProperties {
                Button("Configure Properties…", action: onConfigure)
            }
            Button("Reveal in Finder", action: onRevealInFinder)
            if !item.isBundled {
                Divider()
                Button("Remove from Library", role: .destructive, action: onDelete)
            }
        }
    }

    private var subtitleLabel: String {
        if item.isBundled {
            return "Interactive 3D · Built-in"
        }
        if item.hasConfigurableProperties {
            let count = item.properties.filter { $0.kind != .text }.count
            return "\(item.type == .scene ? "Workshop Scene" : item.type == .video ? "Video" : "Web Scene") · \(count) option\(count == 1 ? "" : "s")"
        }
        switch item.type {
        case .scene: return "Animated Scene"
        case .video: return "Live Video"
        case .web: return "Interactive Web"
        }
    }

    @ViewBuilder
    private var thumbnailSurface: some View {
        if let thumbnail {
            Image(nsImage: thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                LinearGradient(
                    colors: item.type == .scene
                        ? [Color(red: 0.08, green: 0.14, blue: 0.18), Color(red: 0.16, green: 0.11, blue: 0.24)]
                        : item.type == .web
                            ? [Color(red: 0.08, green: 0.10, blue: 0.22), Color(red: 0.20, green: 0.11, blue: 0.30)]
                            : [Color(red: 0.09, green: 0.12, blue: 0.16), Color(red: 0.12, green: 0.17, blue: 0.22)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                Image(systemName: item.type.systemIcon)
                    .font(.system(size: 26, weight: .ultraLight))
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
    }

    private var typeGlassPill: some View {
        HStack(spacing: 4) {
            Image(systemName: item.type.systemIcon)
                .font(.system(size: 8.5, weight: .semibold))
            Text(item.type.badgeLabel)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(0.6)
        }
        .foregroundStyle(.white.opacity(0.92))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6)
        )
    }
}
