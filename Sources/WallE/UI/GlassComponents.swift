import AppKit
import SwiftUI

/// Native macOS AppKit vibrancy blur surface for true behind-window & in-window frosted glass.
struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .active

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

/// Configures the hosting NSWindow for a seamless, frameless, glassy macOS look
/// (transparent titlebar, full-size content view, dark appearance, draggable background).
struct GlassWindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
                window.styleMask.insert(.fullSizeContentView)
                window.isOpaque = false
                window.backgroundColor = .clear
                window.isMovableByWindowBackground = true
                window.appearance = NSAppearance(named: .darkAqua)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Specular hairline border stroke giving surfaces a refined macOS Liquid Glass edge.
struct GlassHairlineBorder: View {
    var cornerRadius: CGFloat = 14
    var isEmphasized: Bool = false

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: isEmphasized
                        ? [Color.white.opacity(0.55), Color.white.opacity(0.18)]
                        : [Color.white.opacity(0.20), Color.white.opacity(0.05)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: isEmphasized ? 1.4 : 0.8
            )
    }
}
