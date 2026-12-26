import SwiftUI

/// Single neutral surface tokens aligned with macOS Control Center / System Settings.
/// Color is reserved strictly for state (warning / critical / accent), never decoration.
enum NativeStyle {
    static let groupRadius: CGFloat = 10
    static let sectionSpacing: CGFloat = 14
    static let outerPaddingH: CGFloat = 14
    static let outerPaddingV: CGFloat = 12

    static func groupShape() -> RoundedRectangle {
        RoundedRectangle(cornerRadius: groupRadius, style: .continuous)
    }

    static func groupFill(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.032)
    }

    static func groupStroke(for colorScheme: ColorScheme) -> Color {
        Color(nsColor: .separatorColor).opacity(colorScheme == .dark ? 0.36 : 0.28)
    }

    static func dividerOpacity(for colorScheme: ColorScheme) -> Double {
        colorScheme == .dark ? 0.45 : 0.50
    }

    static func meterTrack(for colorScheme: ColorScheme) -> Color {
        Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08)
    }

    /// Graphite monochrome healthy fill. Change to `Color.green` if system green is preferred later.
    static func meterHealthy(for colorScheme: ColorScheme) -> Color {
        Color.primary.opacity(colorScheme == .dark ? 0.78 : 0.72)
    }

    static let meterWarning: Color = .orange
    static let meterCritical: Color = .red
}

/// Borderless native icon button (24×24 pt hit target) with subtle neutral hover pill.
struct NativeIconButton: View {
    let systemImage: String
    let tooltip: String
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(
                    isDisabled
                        ? AnyShapeStyle(.tertiary)
                        : (hovering ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                )
                .frame(width: 24, height: 24)
                .background(
                    hovering && !isDisabled ? Color.primary.opacity(0.06) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { hovering = $0 }
        .help(tooltip)
    }
}

/// Reusable Inset Grouped section container modifier.
struct NativeGroupContainerModifier: ViewModifier {
    let colorScheme: ColorScheme
    var paddingH: CGFloat = 12
    var paddingV: CGFloat = 10

    func body(content: Content) -> some View {
        let shape = NativeStyle.groupShape()
        content
            .padding(.horizontal, paddingH)
            .padding(.vertical, paddingV)
            .background(NativeStyle.groupFill(for: colorScheme), in: shape)
            .overlay(
                shape.strokeBorder(NativeStyle.groupStroke(for: colorScheme), lineWidth: 0.5)
            )
    }
}

extension View {
    func nativeGroupContainer(
        colorScheme: ColorScheme,
        paddingH: CGFloat = 12,
        paddingV: CGFloat = 10
    ) -> some View {
        modifier(NativeGroupContainerModifier(colorScheme: colorScheme, paddingH: paddingH, paddingV: paddingV))
    }
}
