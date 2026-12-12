import Foundation

/// Configuración compartida entre la app principal `FinderStamp` y la extensión `FinderStampFinderSync`.
///
/// En Xcode, asegúrate de configurar el mismo App Group (`group.com.finderstamp.shared` o
/// `$(TeamIdentifierPrefix)com.finderstamp.shared` en distribuciones Developer ID) en los
/// `.entitlements` de ambos targets.
public enum AppGroupConfig {
    /// Identificador de App Group compartido entre la app y la Finder Sync Extension.
    public static let suiteName = "group.com.finderstamp.shared"

    /// Esquema de URL registrado en `Info.plist` de la app principal.
    public static let urlScheme = "finderstamp"

    /// Notificación distribuida usada como canal rápido de respaldo cuando la app ya está abierta.
    public static let handoffNotificationName = Notification.Name("com.finderstamp.finderSyncHandoff")

    /// Notificación distribuida para indicar a la extensión que refresque badges dinámicos.
    public static let badgesDidChangeNotificationName = Notification.Name("com.finderstamp.badgesDidChange")

    /// Claves en el contenedor compartido / `UserDefaults`.
    public enum Files {
        public static let handoffFileName = "pending-selection.json"
        public static let dynamicBadgesFileName = "dynamic-badges.json"
        public static let monitoredFoldersFileName = "monitored-folders.json"
        public static let lastUsedStickerIDKey = "lastUsedStickerID"
    }

    /// URL del contenedor compartido del App Group.
    /// Si se ejecuta sin firma de App Group (por ejemplo, `swift run` o tests locales),
    /// hace fallback a `Application Support/FinderStamp/Shared`.
    public static var sharedContainerURL: URL {
        if let groupURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: suiteName
        ) {
            return groupURL
        }
        return applicationSupportURL.appendingPathComponent("Shared", isDirectory: true)
    }

    /// Directorio principal en `~/Library/Application Support/FinderStamp` para persistencia de stickers.
    public static var applicationSupportURL: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("FinderStamp", isDirectory: true)
    }

    /// Construye la URL de activación `finderstamp://action?request=<uuid>`.
    public static func makeHandoffURL(action: FinderSyncAction, requestID: UUID) -> URL? {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = action.rawValue
        components.queryItems = [
            URLQueryItem(name: "request", value: requestID.uuidString)
        ]
        return components.url
    }
}
