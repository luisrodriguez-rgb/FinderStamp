import AppKit
import FinderStampCore
import SwiftUI

/// Modal para crear etiquetas visuales de estado (texto + color) con vista previa real CoreGraphics.
struct BadgeCreatorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let compositor: IconCompositor
    let onCreate: (String, BadgeStyle) -> Void

    @State private var badgeText: String = "LISTO"
    @State private var selectedColor: RGBAColor = .statusGreen
    @State private var uppercase: Bool = true
    @State private var previewImage: NSImage?

    private let colorPalette: [(String, RGBAColor)] = [
        ("Verde", .statusGreen),
        ("Ámbar", .statusAmber),
        ("Azul", .statusBlue),
        ("Púrpura", .statusPurple),
        ("Rojo", .statusRed),
        ("Rosa", .statusPink),
        ("Turquesa", .statusTeal),
        ("Pizarra", .statusSlate)
    ]

    private var currentStyle: BadgeStyle {
        BadgeStyle(
            text: badgeText.isEmpty ? "TAG" : badgeText,
            backgroundColor: selectedColor,
            textColor: .white,
            uppercase: uppercase
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Nueva Etiqueta de Estado", systemImage: "tag.fill")
                    .font(.headline)
                Spacer()
                Button("Cerrar") { dismiss() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }

            // Vista previa real renderizada con CoreGraphics + CoreText
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                if let previewImage {
                    Image(nsImage: previewImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 220, maxHeight: 74)
                        .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
                }
            }
            .frame(height: 100)

            VStack(alignment: .leading, spacing: 6) {
                Text("Texto de la etiqueta")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextField("Ej. SUBIDO, CLIENTE, FINAL", text: $badgeText)
                    .textFieldStyle(.roundedBorder)
            }

            Toggle("Forzar MAYÚSCULAS", isOn: $uppercase)
                .toggleStyle(.checkbox)

            VStack(alignment: .leading, spacing: 8) {
                Text("Color de fondo")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    ForEach(colorPalette, id: \.0) { name, color in
                        Button {
                            selectedColor = color
                        } label: {
                            Circle()
                                .fill(Color(red: color.red, green: color.green, blue: color.blue))
                                .frame(width: 24, height: 24)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white, lineWidth: selectedColor == color ? 2.5 : 0)
                                )
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.accentColor, lineWidth: selectedColor == color ? 1.5 : 0)
                                        .padding(-2)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(name)
                    }
                }
            }

            Divider()

            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Crear Etiqueta") {
                    let cleanText = badgeText.trimmingCharacters(in: .whitespacesAndNewlines)
                    onCreate(cleanText.isEmpty ? "Etiqueta" : cleanText, currentStyle)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(badgeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 360)
        .onAppear { regeneratePreview() }
        .onChange(of: badgeText) { _, _ in regeneratePreview() }
        .onChange(of: selectedColor) { _, _ in regeneratePreview() }
        .onChange(of: uppercase) { _, _ in regeneratePreview() }
    }

    private func regeneratePreview() {
        if let cgImage = try? compositor.renderBadgeImage(style: currentStyle, targetWidth: 520) {
            previewImage = NSImage(
                cgImage: cgImage,
                size: NSSize(width: cgImage.width / 2, height: cgImage.height / 2)
            )
        }
    }
}
