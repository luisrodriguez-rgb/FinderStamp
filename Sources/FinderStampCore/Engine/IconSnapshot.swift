import AppKit
import Darwin
import Foundation

/// Copia exacta del ícono personalizado que tenía un archivo o carpeta antes de modificarlo.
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
        let info = try readAttribute(finderInfoName, atPath: url.path)

        return IconSnapshot(
            url: url,
            previousBadgeID: nil,
            isDirectory: isDirectory.boolValue,
            resourceFork: holderExists ? try readAttribute(resourceForkName, atPath: holder) : nil,
            iconFileFinderInfo: isDirectory.boolValue && holderExists
                ? try readAttribute(finderInfoName, atPath: holder)
                : nil,
            hadCustomIconFlag: info.map(hasCustomIconFlag) ?? false
        )
    }

    /// Devuelve el elemento al estado capturado. Debe ejecutarse en la cola serial de íconos.
    func restore() -> Bool {
        guard NSWorkspace.shared.setIcon(nil, forFile: url.path, options: []) else { return false }
        guard let resourceFork else { return true }

        let holder = Self.iconHolderPath(for: url, isDirectory: isDirectory)
        do {
            if isDirectory, !FileManager.default.fileExists(atPath: holder) {
                try Data().write(to: URL(fileURLWithPath: holder), options: .withoutOverwriting)
            }
            try Self.writeAttribute(Self.resourceForkName, resourceFork, atPath: holder)
            if let iconFileFinderInfo {
                try Self.writeAttribute(Self.finderInfoName, iconFileFinderInfo, atPath: holder)
            }
            if hadCustomIconFlag {
                // Solo tocamos el bit del ícono: el resto de FinderInfo incluye etiquetas de color
                // que el usuario pudo cambiar después de estampar.
                var info = try Self.readAttribute(Self.finderInfoName, atPath: url.path)
                    ?? Data(count: Self.finderInfoLength)
                info[Self.flagsByteOffset] |= Self.customIconMask
                try Self.writeAttribute(Self.finderInfoName, info, atPath: url.path)
            }
        } catch {
            return false
        }
        NSWorkspace.shared.noteFileSystemChanged(url.path)
        return true
    }

    // MARK: - Atributos extendidos

    private static func iconHolderPath(for url: URL, isDirectory: Bool) -> String {
        isDirectory ? url.appendingPathComponent("Icon\r").path : url.path
    }

    private static func hasCustomIconFlag(_ info: Data) -> Bool {
        info.count > flagsByteOffset && info[flagsByteOffset] & customIconMask != 0
    }

    private static func readAttribute(_ name: String, atPath path: String) throws -> Data? {
        let size = getxattr(path, name, nil, 0, 0, 0)
        if size < 0 {
            if errno == ENOATTR { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard size > 0 else { return nil }

        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, 0) }
        guard read == size else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return data
    }

    private static func writeAttribute(_ name: String, _ data: Data, atPath path: String) throws {
        let status = data.withUnsafeBytes { setxattr(path, name, $0.baseAddress, data.count, 0, 0) }
        guard status == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
