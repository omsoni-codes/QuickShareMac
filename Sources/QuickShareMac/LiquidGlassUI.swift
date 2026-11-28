import SwiftUI

/// Reusable Apple Liquid Glass surface with translucent vibrancy, specular rim highlight,
/// and soft ambient depth.
struct LiquidGlassCard<Content: View>: View {
    var cornerRadius: CGFloat = 16
    var tint: Color = .clear
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(tint.opacity(0.08))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        .white.opacity(0.55),
                                        .white.opacity(0.12),
                                        .white.opacity(0.28)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    }
                    .shadow(color: .black.opacity(0.14), radius: 12, x: 0, y: 6)
            }
    }
}

/// Pill-shaped Liquid Glass button style with subtle press scale and specular rim.
struct LiquidGlassButtonStyle: ButtonStyle {
    var prominent: Bool = false
    var tint: Color = .accentColor

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .foregroundStyle(prominent ? .white : .primary)
            .background {
                Capsule(style: .continuous)
                    .fill(prominent ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(.thinMaterial))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        .white.opacity(prominent ? 0.55 : 0.45),
                                        .white.opacity(0.10)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    }
                    .shadow(color: prominent ? tint.opacity(0.32) : .black.opacity(0.08), radius: 8, x: 0, y: 3)
            }
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.9 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

/// Subtle AirDrop-inspired pulsing status orb.
struct PulsingStatusOrb: View {
    var isActive: Bool
    var color: Color = .green
    @State private var pulse = false

    var body: some View {
        ZStack {
            if isActive {
                Circle()
                    .fill(color.opacity(0.28))
                    .frame(width: 28, height: 28)
                    .scaleEffect(pulse ? 1.35 : 0.9)
                    .opacity(pulse ? 0.0 : 0.8)
            }
            Circle()
                .fill(
                    LinearGradient(
                        colors: isActive ? [color.opacity(0.95), color.opacity(0.65)] : [.gray.opacity(0.5), .gray.opacity(0.3)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 12, height: 12)
                .overlay {
                    Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1)
                }
        }
        .frame(width: 28, height: 28)
        .onAppear {
            withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) {
                pulse = true
            }
        }
    }
}
