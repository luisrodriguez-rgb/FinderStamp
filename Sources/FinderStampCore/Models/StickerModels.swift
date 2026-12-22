import CoreGraphics
import Foundation

// MARK: - Placement & Geometry

/// Esquina o posición donde se estampa el sticker o etiqueta sobre el ícono base.
public enum StampCorner: String, Codable, CaseIterable, Sendable, Identifiable {
    case topLeft
    case topCenter
    case topRight
    case center
    case bottomLeft
    case bottomCenter
    case bottomRight

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .topLeft: "Superior izquierda"
        case .topCenter: "Arriba centro"
        case .topRight: "Superior derecha"
        case .center: "Centro"
        case .bottomLeft: "Inferior izquierda"
        case .bottomCenter: "Abajo centro"
        case .bottomRight: "Inferior derecha"
        }
    }

    public var shortLabel: String {
        switch self {
        case .topLeft: "↖"
        case .topCenter: "↑"
        case .topRight: "↗"
        case .center: "◎"
        case .bottomLeft: "↙"
        case .bottomCenter: "↓"
        case .bottomRight: "↘"
        }
    }
}

/// Configuración geométrica y visual del estampado.
public struct StampConfiguration: Codable, Hashable, Sendable {
    /// Resolución de salida del ícono compuesto en píxeles (512 o 1024 recomendado para Retina).
    public var canvasSize: Int
    /// Esquina o posición ancla donde se coloca el sticker.
    public var corner: StampCorner
    /// Tamaño relativo del sticker respecto al lado mayor del contenido base (0.18 ... 0.80).
    public var relativeScale: Double
    /// Margen relativo desde el borde de la miniatura (0.0 ... 0.15).
    public var edgeInsetRatio: Double
    /// Ángulo de inclinación del sticker en grados (-45 ... +45; positivo = horario).
    public var rotationDegrees: Double
    /// Desplazamiento horizontal fino respecto al tamaño del contenido base (-0.45 ... +0.45).
    public var offsetX: Double
    /// Desplazamiento vertical fino respecto al tamaño del contenido base (-0.45 ... +0.45; positivo = abajo).
    public var offsetY: Double
    /// Añade una sombra sutil bajo el sticker para legibilidad sobre fondos claros u oscuros.
    public var dropShadowEnabled: Bool
    /// Aplica esquinas redondeadas estilo macOS a las miniaturas rectangulares de video/imagen.
    public var roundedThumbnailCorners: Bool
    /// Si `true`, restaura el ícono base antes de leer la miniatura en carpetas/archivos ya estampados
    /// para evitar apilar dos stickers uno encima del otro.
    public var cleanExistingIconBeforeRestamp: Bool
    /// Añade también la etiqueta nativa de Finder del sticker (`StickerItem.finderTag`).
    public var addFinderTag: Bool

    public init(
        canvasSize: Int = 1024,
        corner: StampCorner = .bottomRight,
        relativeScale: Double = 0.42,
        edgeInsetRatio: Double = 0.04,
        rotationDegrees: Double = 0.0,
        offsetX: Double = 0.0,
        offsetY: Double = 0.0,
        dropShadowEnabled: Bool = true,
        roundedThumbnailCorners: Bool = true,
        cleanExistingIconBeforeRestamp: Bool = true,
        addFinderTag: Bool = true
    ) {
        self.canvasSize = canvasSize
        self.corner = corner
        self.relativeScale = relativeScale
        self.edgeInsetRatio = edgeInsetRatio
        self.rotationDegrees = rotationDegrees
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.dropShadowEnabled = dropShadowEnabled
        self.roundedThumbnailCorners = roundedThumbnailCorners
        self.cleanExistingIconBeforeRestamp = cleanExistingIconBeforeRestamp
        self.addFinderTag = addFinderTag
    }

    private enum CodingKeys: String, CodingKey {
        case canvasSize
        case corner
        case relativeScale
        case edgeInsetRatio
        case rotationDegrees
        case offsetX
        case offsetY
        case dropShadowEnabled
        case roundedThumbnailCorners
        case cleanExistingIconBeforeRestamp
        case addFinderTag
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.canvasSize = try container.decodeIfPresent(Int.self, forKey: .canvasSize) ?? 1024
        self.corner = try container.decodeIfPresent(StampCorner.self, forKey: .corner) ?? .bottomRight
        self.relativeScale = try container.decodeIfPresent(Double.self, forKey: .relativeScale) ?? 0.42
        self.edgeInsetRatio = try container.decodeIfPresent(Double.self, forKey: .edgeInsetRatio) ?? 0.04
        self.rotationDegrees = try container.decodeIfPresent(Double.self, forKey: .rotationDegrees) ?? 0.0
        self.offsetX = try container.decodeIfPresent(Double.self, forKey: .offsetX) ?? 0.0
        self.offsetY = try container.decodeIfPresent(Double.self, forKey: .offsetY) ?? 0.0
        self.dropShadowEnabled = try container.decodeIfPresent(Bool.self, forKey: .dropShadowEnabled) ?? true
        self.roundedThumbnailCorners = try container.decodeIfPresent(Bool.self, forKey: .roundedThumbnailCorners) ?? true
        self.cleanExistingIconBeforeRestamp = try container.decodeIfPresent(Bool.self, forKey: .cleanExistingIconBeforeRestamp) ?? true
        self.addFinderTag = try container.decodeIfPresent(Bool.self, forKey: .addFinderTag) ?? true
    }
}

// MARK: - Color Representation (Codable & Sendable)

/// Representación RGBA portable (sin depender de `NSColor`/`Color` en el modelo `Codable`).
public struct RGBAColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init(hex: UInt32, alpha: Double = 1.0) {
        self.red = Double((hex >> 16) & 0xFF) / 255.0
        self.green = Double((hex >> 8) & 0xFF) / 255.0
        self.blue = Double(hex & 0xFF) / 255.0
        self.alpha = alpha
    }

    public var cgColor: CGColor {
        CGColor(
            colorSpace: CGColorSpaceCreateDeviceRGB(),
            components: [red, green, blue, alpha]
        ) ?? CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    // Presets semánticos pensados para flujos de edición de video y producción
    public static let statusGreen  = RGBAColor(hex: 0x16A34A) // Subido / Publicado
    public static let statusAmber  = RGBAColor(hex: 0xD97706) // Pendiente
    public static let statusBlue   = RGBAColor(hex: 0x2563EB) // Editando
    public static let statusPurple = RGBAColor(hex: 0x7C3AED) // Revisión
    public static let statusRed    = RGBAColor(hex: 0xDC2626) // Urgente / Bloqueado
    public static let statusPink   = RGBAColor(hex: 0xDB2777) // Destacado
    public static let statusTeal   = RGBAColor(hex: 0x0D9488) // Aprobado
    public static let statusSlate  = RGBAColor(hex: 0x334155) // Archivado
    public static let white        = RGBAColor(hex: 0xFFFFFF)
}

// MARK: - Stickers & Badges

/// Estilo de una etiqueta visual (badge de texto + color).
public struct BadgeStyle: Codable, Hashable, Sendable {
    public var text: String
    public var backgroundColor: RGBAColor
    public var textColor: RGBAColor
    public var borderColor: RGBAColor
    /// Si es `true`, renderiza el texto en mayúsculas con ligero tracking editorial.
    public var uppercase: Bool

    public init(
        text: String,
        backgroundColor: RGBAColor,
        textColor: RGBAColor = .white,
        borderColor: RGBAColor = RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.45),
        uppercase: Bool = true
    ) {
        self.text = text
        self.backgroundColor = backgroundColor
        self.textColor = textColor
        self.borderColor = borderColor
        self.uppercase = uppercase
    }
}

/// Tipo de sticker disponible en la librería del usuario.
public enum StickerKind: Codable, Hashable, Sendable {
    /// Etiqueta de texto con fondo de color sólido/cápsula (ej. "SUBIDO", "EDITANDO").
    case badge(BadgeStyle)
    /// Sticker PNG incluido de serie en el bundle de la app (diseñados con Nano Banana 3).
    case bundledImage(resourceName: String)
    /// Imagen PNG o SVG importada por el usuario.
    /// - `originalFilename`: archivo original guardado dentro de `Application Support/FinderStamp/Stickers/`
    /// - `rasterizedFilename`: copia PNG 1024×1024 con transparencia (usada especialmente para SVGs).
    case image(originalFilename: String, rasterizedFilename: String?)
}

/// Elemento persistible de la librería de stickers y etiquetas.
public struct StickerItem: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var category: String
    public var kind: StickerKind
    /// Identificador opcional para mostrar también como badge dinámico en la Finder Sync Extension.
    public var finderSyncBadgeID: String?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        category: String = "General",
        kind: StickerKind,
        finderSyncBadgeID: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.kind = kind
        self.finderSyncBadgeID = finderSyncBadgeID
        self.createdAt = createdAt
    }

    public var isBadge: Bool {
        if case .badge = kind { return true }
        return false
    }

    public var isImage: Bool {
        switch kind {
        case .image, .bundledImage: true
        case .badge: false
        }
    }
}

// MARK: - Target Items & Batch Execution Results

/// Representa un archivo o carpeta seleccionado en el Finder.
public struct FinderTargetItem: Hashable, Identifiable, Sendable {
    public var id: String { url.standardizedFileURL.path }
    public let url: URL
    public let displayName: String
    public let isDirectory: Bool
    public let fileExtension: String

    public init(url: URL) {
        let standardized = url.standardizedFileURL
        self.url = standardized
        self.displayName = standardized.lastPathComponent
        self.fileExtension = standardized.pathExtension.lowercased()
        let values = try? standardized.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        let isDir = values?.isDirectory ?? false
        let isPackage = values?.isPackage ?? false
        self.isDirectory = isDir && !isPackage
    }

    public var isVideo: Bool {
        Self.videoExtensions.contains(fileExtension)
    }

    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "prores", "mts", "m2ts", "hevc"
    ]
}

/// Resultado individual al estampar o restaurar un archivo/carpeta.
public struct StampFileResult: Identifiable, Sendable {
    public let id: UUID
    public let url: URL
    public let succeeded: Bool
    public let errorDescription: String?
    /// Ícono que tenía el elemento antes de la operación (para `IconCompositor.undoBatch`).
    public let previousIcon: IconSnapshot?

    public init(
        url: URL,
        succeeded: Bool,
        errorDescription: String? = nil,
        previousIcon: IconSnapshot? = nil
    ) {
        self.id = UUID()
        self.url = url
        self.succeeded = succeeded
        self.errorDescription = errorDescription
        self.previousIcon = previousIcon
    }
}

/// Resumen de un lote procesado con `IconCompositor`.
public struct BatchStampSummary: Sendable {
    public let results: [StampFileResult]
    public let duration: TimeInterval

    public var succeededCount: Int { results.filter(\.succeeded).count }
    public var failedCount: Int { results.count - succeededCount }
    public var allSucceeded: Bool { failedCount == 0 }

    public init(results: [StampFileResult], duration: TimeInterval) {
        self.results = results
        self.duration = duration
    }
}

// MARK: - App Group IPC Handoff (Finder Sync Extension -> Main App)

/// Acción solicitada desde el menú contextual de la Finder Sync Extension.
public enum FinderSyncAction: String, Codable, Sendable {
    case openSelector
    case applyLastSticker
    case restoreOriginal
}

/// Payload compartido mediante el contenedor de App Group entre la extensión y la app principal.
public struct SelectionHandoff: Codable, Sendable {
    public let requestID: UUID
    public let action: FinderSyncAction
    public let filePaths: [String]
    public let timestamp: Date

    public init(
        requestID: UUID = UUID(),
        action: FinderSyncAction,
        filePaths: [String],
        timestamp: Date = Date()
    ) {
        self.requestID = requestID
        self.action = action
        self.filePaths = filePaths
        self.timestamp = timestamp
    }

    public var urls: [URL] {
        filePaths.map { URL(fileURLWithPath: $0) }
    }
}
