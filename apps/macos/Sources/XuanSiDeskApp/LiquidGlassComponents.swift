import SwiftUI

/// Authentic macOS 26 (Tahoe) Liquid Glass design system components.
/// Uses native `.glassEffect()`, `GlassEffectContainer`, `.buttonStyle(.glass)`,
/// and `.buttonStyle(.glassProminent)` on macOS 26+ with graceful fallback on macOS 14/15.

struct LiquidGlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 22
    var interactive: Bool = false

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: .rect(cornerRadius: cornerRadius)
                )
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(.white.opacity(0.22), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
        }
    }
}

struct LiquidGlassCapsuleModifier: ViewModifier {
    var interactive: Bool = true

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: .capsule
                )
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(.white.opacity(0.25), lineWidth: 1)
                )
        }
    }
}

struct LiquidGlassPrimaryButtonModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.borderedProminent)
        }
    }
}

struct LiquidGlassSecondaryButtonModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

/// Container that enables macOS 26 Liquid Glass morphing & shared optical sampling across sibling glass views.
struct LiquidGlassGroup<Content: View>: View {
    var spacing: CGFloat = 14
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

/// Rich luminous ambient canvas behind Liquid Glass surfaces so real-time refraction & specular highlights shine.
struct LiquidGlassAmbientBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            if colorScheme == .dark {
                Color(red: 0.05, green: 0.07, blue: 0.12)
            } else {
                Color(red: 0.91, green: 0.94, blue: 0.98)
            }

            RadialGradient(
                colors: [
                    Color.cyan.opacity(colorScheme == .dark ? 0.38 : 0.30),
                    Color.blue.opacity(colorScheme == .dark ? 0.22 : 0.16),
                    Color.clear
                ],
                center: .topLeading,
                startRadius: 20,
                endRadius: 560
            )

            RadialGradient(
                colors: [
                    Color.indigo.opacity(colorScheme == .dark ? 0.35 : 0.22),
                    Color.teal.opacity(colorScheme == .dark ? 0.20 : 0.14),
                    Color.clear
                ],
                center: .bottomTrailing,
                startRadius: 30,
                endRadius: 620
            )

            RadialGradient(
                colors: [
                    Color.mint.opacity(colorScheme == .dark ? 0.18 : 0.20),
                    Color.clear
                ],
                center: .center,
                startRadius: 10,
                endRadius: 420
            )
        }
        .ignoresSafeArea()
    }
}

extension View {
    func xuansiGlassCard(cornerRadius: CGFloat = 22, interactive: Bool = false) -> some View {
        modifier(LiquidGlassCardModifier(cornerRadius: cornerRadius, interactive: interactive))
    }

    func xuansiGlassCapsule(interactive: Bool = true) -> some View {
        modifier(LiquidGlassCapsuleModifier(interactive: interactive))
    }

    func xuansiGlassProminentButton() -> some View {
        modifier(LiquidGlassPrimaryButtonModifier())
    }

    func xuansiGlassButton() -> some View {
        modifier(LiquidGlassSecondaryButtonModifier())
    }
}
