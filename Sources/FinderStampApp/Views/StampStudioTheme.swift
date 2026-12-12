import SwiftUI

/// Paleta oscura de alto contraste inspirada en el diseño Nano Banana 3 y estilos táctiles sin lag.
enum StampStudioTheme {
    static let surfaceBackground = Color(red: 0x15 / 255.0, green: 0x19 / 255.0, blue: 0x22 / 255.0)
        .opacity(0.98)
    static let surfaceSolidNSColor = NSColor(red: 0x15 / 255.0, green: 0x19 / 255.0, blue: 0x22 / 255.0, alpha: 1.0)
    static let surfaceBorder = Color.white.opacity(0.11)

    static let cardBackground = Color(red: 0x1E / 255.0, green: 0x24 / 255.0, blue: 0x30 / 255.0)
    static let cardBorder = Color.white.opacity(0.09)

    static let elevatedSurface = Color(red: 0x26 / 255.0, green: 0x2E / 255.0, blue: 0x3D / 255.0)
    static let accentBlue = Color(red: 0x2F / 255.0, green: 0x7C / 255.0, blue: 0xF6 / 255.0)
}

/// Estilo táctil para tarjetas de sticker: responde en 0ms al presionar sin esperas de doble clic.
struct TactileTileButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        configuration.isPressed
                            ? StampStudioTheme.elevatedSurface
                            : (isSelected ? StampStudioTheme.accentBlue.opacity(0.18) : StampStudioTheme.cardBackground)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected ? StampStudioTheme.accentBlue : StampStudioTheme.cardBorder,
                        lineWidth: isSelected ? 1.8 : 1
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// Botón de acción principal/secundario de alto contraste con hundimiento inmediato al clic.
struct TactileActionButtonStyle: ButtonStyle {
    let prominent: Bool
    var tint: Color = StampStudioTheme.accentBlue

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let baseFill: Color = prominent
            ? tint
            : StampStudioTheme.elevatedSurface
        let pressedFill: Color = prominent
            ? tint.opacity(0.82)
            : Color.white.opacity(0.18)

        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(isEnabled ? Color.white : Color.white.opacity(0.45))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(configuration.isPressed ? pressedFill : baseFill)
                    .opacity(isEnabled ? 1.0 : 0.45)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        prominent ? Color.white.opacity(0.16) : Color.white.opacity(0.12),
                        lineWidth: 1
                    )
            )
            .scaleEffect(configuration.isPressed && isEnabled ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// Botón compacto de barra superior con respuesta visual instantánea.
struct TactileIconButtonStyle: ButtonStyle {
    var isActive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isActive ? Color.white : Color.white.opacity(0.82))
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        configuration.isPressed
                            ? Color.white.opacity(0.22)
                            : (isActive ? StampStudioTheme.accentBlue : StampStudioTheme.elevatedSurface)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// Control segmentado oscuro propio con texto blanco de alto contraste (sin clipping ni texto negro).
struct DarkSegmentedFilter<Option: Hashable & Identifiable & CaseIterable>: View where Option.AllCases: RandomAccessCollection {
    @Binding var selection: Option
    let title: (Option) -> String

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Option.allCases) { option in
                let isSelected = selection == option
                Button {
                    selection = option
                } label: {
                    Text(title(option))
                        .font(.caption2.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.74))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? StampStudioTheme.accentBlue : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(StampStudioTheme.elevatedSurface)
        )
    }
}
