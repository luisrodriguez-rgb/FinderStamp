import AppKit
import Foundation

/// Copia exacta del ícono personalizado y la etiqueta de estado que tenía un elemento antes de modificarlo.
///
/// macOS guarda el ícono personalizado en el *resource fork* del archivo (o del archivo oculto
/// `Icon\r` dentro de la carpeta) y lo activa con un bit de `com.apple.FinderInfo`. Guardamos los
/// bytes originales para que "Deshacer" devuelva exactamente lo que había, no el ícono genérico.
public struct IconSnapshot: Sendable {
    public let url: URL
    /// Badge de Finder Sync que tenía el elemento antes de la operación.
    var previousBadgeID: String?

    private let isDirectory: Bool
    private let resourceFork: Data?
    private let iconFileFinderInfo: Data?
    private let hadCustomIconFlag: Bool
    private let statusTag: FinderTag?

    private static let resourceForkName = "com.apple.ResourceFork"
    private static let finderInfoName = "com.apple.FinderInfo"
    private static let finderInfoLength = 32
    /// `kHasCustomIcon` (0x0400) vive en el byte alto de `finderFlags`, en el offset 8.
    private static let flagsByteOffset = 8
    private static let customIconMask: UInt8 = 0x04

    /// Lee el estado actual. Lanza un error si no puede leerlo, para no sobrescribir algo irrecuperable.
    static func capture(for url: URL) throws -> IconSnapshot {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw IconCompositorError.fileDoesNotExist(url)
        }

        let holder = iconHolderPath(for: url, isDirectory: isDirectory.boolValue)
        let holderExists = FileManager.default.fileExists(atPath: holder)
        let info = try ExtendedAttribute.read(finderInfoName, atPath: url.path)

        return IconSnapshot(
            url: url,
            previousBadgeID: nil,
            isDirectory: isDirectory.boolValue,
            resourceFork: holderExists ? try ExtendedAttribute.read(resourceForkName, atPath: holder) : nil,
            iconFileFinderInfo: isDirectory.boolValue && holderExists
                ? try ExtendedAttribute.read(finderInfoName, atPath: holder)
                : nil,
            hadCustomIconFlag: info.map(hasCustomIconFlag) ?? false,
            statusTag: try FinderStatusTag.current(of: url)
        )
    }

    /// Devuelve el elemento al estado capturado. Debe ejecutarse en la cola serial de íconos.
    func restore() -> Bool {
        guard NSWorkspace.shared.setIcon(nil, forFile: url.path, options: []) else { return false }
        do {
            // El ícono va primero: un fallo al etiquetar no debe impedir recuperarlo.
            try restoreIcon()
            try FinderStatusTag.apply(statusTag, to: url)
        } catch {
            return false
        }
        NSWorkspace.shared.noteFileSystemChanged(url.path)
        return true
    }

    private func restoreIcon() throws {
        guard let resourceFork else { return }

        let holder = Self.iconHolderPath(for: url, isDirectory: isDirectory)
        if isDirectory, !FileManager.default.fileExists(atPath: holder) {
            try Data().write(to: URL(fileURLWithPath: holder), options: .withoutOverwriting)
        }
        try ExtendedAttribute.write(Self.resourceForkName, resourceFork, atPath: holder)
        if let iconFileFinderInfo {
            try ExtendedAttribute.write(Self.finderInfoName, iconFileFinderInfo, atPath: holder)
        }
        if hadCustomIconFlag {
            // Solo tocamos el bit del ícono: el resto de FinderInfo incluye etiquetas de color
            // que el usuario pudo cambiar después de estampar.
            var info = try ExtendedAttribute.read(Self.finderInfoName, atPath: url.path)
                ?? Data(count: Self.finderInfoLength)
            info[Self.flagsByteOffset] |= Self.customIconMask
            try ExtendedAttribute.write(Self.finderInfoName, info, atPath: url.path)
        }
    }

    private static func iconHolderPath(for url: URL, isDirectory: Bool) -> String {
        isDirectory ? url.appendingPathComponent("Icon\r").path : url.path
    }

    private static func hasCustomIconFlag(_ info: Data) -> Bool {
        info.count > flagsByteOffset && info[flagsByteOffset] & customIconMask != 0
    }
}
