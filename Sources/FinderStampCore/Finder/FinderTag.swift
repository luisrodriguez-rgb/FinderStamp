import Darwin
import Foundation

/// Etiqueta nativa de Finder (nombre + color) que acompaña a un sticker de estado.
public struct FinderTag: Hashable, Sendable {
    /// Colores de Finder con el índice que macOS guarda en cada etiqueta.
    public enum Color: Int, Sendable {
        case none = 0, gray, green, purple, blue, yellow, red, orange
    }

    public let name: String
    public let color: Color

    public init(name: String, color: Color = .none) {
        self.name = name
        self.color = color
    }

    func matches(_ otherName: String) -> Bool {
        name.compare(otherName, options: .caseInsensitive) == .orderedSame
    }
}

public extension StickerItem {
    /// Etiqueta de Finder equivalente al estado del sticker. Las imágenes importadas no representan
    /// un estado con nombre fiable, así que no etiquetan.
    var finderTag: FinderTag? {
        switch kind {
        case .badge(let style):
            // macOS usa el salto de línea como separador entre nombre y color.
            let tagName = name.components(separatedBy: .newlines).joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            return tagName.isEmpty ? nil : FinderTag(name: tagName, color: Self.tagColor(for: style.backgroundColor))
        case .bundledImage(let resourceName):
            return Self.bundledTags[resourceName]
        case .image:
            return nil
        }
    }

    private static let bundledTags: [String: FinderTag] = [
        "sticker-subido": FinderTag(name: "Subido", color: .green),
        "sticker-editando": FinderTag(name: "Editando", color: .blue),
        "sticker-pendiente": FinderTag(name: "Pendiente", color: .orange),
        "sticker-final4k": FinderTag(name: "Final 4K", color: .purple)
    ]

    private static func tagColor(for color: RGBAColor) -> FinderTag.Color {
        switch color {
        case .statusGreen, .statusTeal: .green
        case .statusAmber: .orange
        case .statusBlue: .blue
        case .statusPurple, .statusPink: .purple
        case .statusRed: .red
        case .statusSlate: .gray
        default: .none
        }
    }
}

/// Gestiona la única etiqueta de estado que FinderStamp pone en cada archivo.
///
/// Un atributo propio recuerda cuál añadimos. Así, al cambiar de estado se reemplaza solo esa,
/// aunque el archivo se haya movido o renombrado, y nunca se quita una etiqueta del usuario.
enum FinderStatusTag {
    private static let markerName = "com.finderstamp.status-tag"
    private static let userTagsName = "com.apple.metadata:_kMDItemUserTags"

    /// Etiqueta de estado puesta por FinderStamp que el archivo conserva.
    static func current(of url: URL) throws -> FinderTag? {
        let target = url.resolvingSymlinksInPath()
        guard let marker = try readMarker(of: target) else { return nil }
        return try readTags(of: target).first { $0.matches(marker) }
    }

    /// Reemplaza la etiqueta de estado anterior por `tag`, o solo la quita si es `nil`.
    static func apply(_ tag: FinderTag?, to url: URL) throws {
        let target = url.resolvingSymlinksInPath()
        let marker = try readMarker(of: target)
        guard tag != nil || marker != nil else { return }

        let original = try readTags(of: target)
        var tags = original
        if let marker {
            tags.removeAll { $0.matches(marker) }
        }
        // Si el usuario ya tenía esa misma etiqueta, se respeta y no la marcamos como nuestra.
        var newMarker: String?
        if let tag, !tags.contains(where: { $0.matches(tag.name) }) {
            tags.append(tag)
            newMarker = tag.name
        }

        try writeMarker(newMarker, to: target)
        guard tags != original else { return }
        do {
            try (target as NSURL).setResourceValue(
                tags.map { "\($0.name)\n\($0.color.rawValue)" },
                forKey: .tagNamesKey
            )
        } catch {
            try? writeMarker(marker, to: target)
            throw error
        }
    }

    // MARK: - Lectura y escritura

    private static func readTags(of url: URL) throws -> [FinderTag] {
        // `tagNames` no informa el color, así que leemos el valor original: "Nombre\nÍndice".
        if let data = try ExtendedAttribute.read(userTagsName, atPath: url.path) {
            let entries = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String] ?? []
            return entries.map { entry in
                let parts = entry.components(separatedBy: "\n")
                let color = parts.count > 1 ? Int(parts[1]).flatMap(FinderTag.Color.init) : nil
                return FinderTag(name: parts[0], color: color ?? .none)
            }
        }
        // Archivos antiguos con solo un color de Finder, sin lista de etiquetas.
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let values = try fresh.resourceValues(forKeys: [.tagNamesKey, .labelNumberKey])
        let color = values.labelNumber.flatMap(FinderTag.Color.init) ?? .none
        return (values.tagNames ?? []).map { FinderTag(name: $0, color: color) }
    }

    private static func readMarker(of url: URL) throws -> String? {
        try ExtendedAttribute.read(markerName, atPath: url.path).map { String(decoding: $0, as: UTF8.self) }
    }

    private static func writeMarker(_ name: String?, to url: URL) throws {
        if let name {
            try ExtendedAttribute.write(markerName, Data(name.utf8), atPath: url.path)
        } else {
            try ExtendedAttribute.remove(markerName, atPath: url.path)
        }
    }
}

/// Acceso mínimo a atributos extendidos, siguiendo enlaces simbólicos.
enum ExtendedAttribute {
    static func read(_ name: String, atPath path: String) throws -> Data? {
        let size = getxattr(path, name, nil, 0, 0, 0)
        if size < 0 {
            if errno == ENOATTR { return nil }
            throw currentError()
        }
        guard size > 0 else { return nil }

        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, 0) }
        guard read == size else { throw currentError() }
        return data
    }

    static func write(_ name: String, _ data: Data, atPath path: String) throws {
        let status = data.withUnsafeBytes { setxattr(path, name, $0.baseAddress, data.count, 0, 0) }
        guard status == 0 else { throw currentError() }
    }

    static func remove(_ name: String, atPath path: String) throws {
        guard removexattr(path, name, 0) == 0 || errno == ENOATTR else { throw currentError() }
    }

    private static func currentError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
