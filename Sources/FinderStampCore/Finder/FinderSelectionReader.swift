import AppKit
import ApplicationServices
import Foundation

/// Estado del permiso de Automatización (`NSAppleEventsUsageDescription`) hacia el Finder.
public enum FinderAutomationPermission: Sendable, Equatable {
    case granted
    case denied
    case notDetermined
    case finderNotRunning
    case unknown(OSStatus)
}

public enum FinderSelectionError: LocalizedError, Sendable {
    case automationPermissionDenied
    case appleScriptCompilationFailed
    case appleScriptExecutionFailed(code: Int, message: String)

    public var errorDescription: String? {
        switch self {
        case .automationPermissionDenied:
            "FinderStamp necesita permiso de Automatización para leer la selección del Finder. Actívalo en Configuración del Sistema → Privacidad y Seguridad → Automatización."
        case .appleScriptCompilationFailed:
            "No se pudo compilar el script interno de lectura del Finder."
        case .appleScriptExecutionFailed(let code, let message):
            "Error al consultar el Finder (\(code)): \(message)"
        }
    }
}

/// Lee de forma segura y nativa los archivos y carpetas seleccionados actualmente en el Finder.
///
/// - No depende de la app Atajos ni de procesos externos (`osascript`).
/// - Ejecuta un `NSAppleScript` estático (sin interpolación de texto, cero riesgo de inyección)
///   en una cola serial dedicada para no bloquear el hilo principal de SwiftUI.
/// - Parsea directamente el `NSAppleEventDescriptor` devuelto como lista, soportando rutas con
///   espacios, tildes, emojis o caracteres especiales.
public final class FinderSelectionReader: Sendable {
    private static let finderBundleID = "com.apple.finder"

    /// Cola serial dedicada: `NSAppleScript` no es re-entrante entre hilos concurrentes.
    private let scriptQueue = DispatchQueue(
        label: "com.finderstamp.finder-selection-reader",
        qos: .userInitiated
    )

    /// Script estático que devuelve una lista AppleEvent de rutas POSIX de la selección activa
    /// (funciona tanto en ventanas del Finder como en elementos seleccionados en el Escritorio).
    private static let selectionAppleScriptSource = """
    tell application "Finder"
        set currentSelection to selection
        if (count of currentSelection) is 0 then
            return {}
        end if
        set posixPaths to {}
        repeat with itemRef in currentSelection
            try
                set end of posixPaths to POSIX path of (itemRef as alias)
            end try
        end repeat
        return posixPaths
    end tell
    """

    public init() {}

    // MARK: - Automation Permission

    /// Consulta el estado del permiso de Automatización hacia `com.apple.finder`.
    /// - Parameter askUserIfNeeded: Si `true`, muestra el diálogo nativo de macOS si el usuario aún no decidió.
    public func checkAutomationPermission(askUserIfNeeded: Bool = false) -> FinderAutomationPermission {
        let targetDescriptor = NSAppleEventDescriptor(bundleIdentifier: Self.finderBundleID)
        let status = AEDeterminePermissionToAutomateTarget(
            targetDescriptor.aeDesc,
            typeWildCard,
            typeWildCard,
            askUserIfNeeded
        )

        switch status {
        case noErr:
            return .granted
        case OSStatus(errAEEventNotPermitted):
            return .denied
        case OSStatus(errAEEventWouldRequireUserConsent):
            return .notDetermined
        case OSStatus(procNotFound):
            return .finderNotRunning
        default:
            return .unknown(status)
        }
    }

    /// Solicita el permiso de Automatización hacia el Finder en una cola de fondo
    /// para no congelar la interfaz mientras macOS muestra el diálogo de consentimiento.
    public func requestAutomationPermission() async -> FinderAutomationPermission {
        await withCheckedContinuation { continuation in
            scriptQueue.async { [self] in
                let status = self.checkAutomationPermission(askUserIfNeeded: true)
                continuation.resume(returning: status)
            }
        }
    }

    /// Realiza una lectura ligera en las carpetas comunes del usuario para disparar
    /// de una sola vez los diálogos de permisos de carpetas de macOS (Escritorio/Documentos/Descargas).
    public func probeUserFolderPermissions() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .utility).async {
                let fm = FileManager.default
                let home = fm.homeDirectoryForCurrentUser
                let folders = ["Desktop", "Movies", "Documents", "Downloads"].map {
                    home.appendingPathComponent($0, isDirectory: true)
                }
                for folder in folders where fm.fileExists(atPath: folder.path) {
                    _ = try? fm.contentsOfDirectory(
                        at: folder,
                        includingPropertiesForKeys: nil,
                        options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
                    )
                }
                continuation.resume()
            }
        }
    }

    /// Abre directamente el panel de Privacidad → Automatización en Configuración del Sistema.
    @MainActor
    public func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Selection Reading

    /// Devuelve los `FinderTargetItem` seleccionados actualmente en la ventana activa del Finder (o Escritorio).
    public func readSelectedItems() async throws -> [FinderTargetItem] {
        let urls = try await readSelectedURLs()
        return urls.map { FinderTargetItem(url: $0) }
    }

    /// Devuelve las `URL` seleccionadas actualmente en el Finder.
    public func readSelectedURLs() async throws -> [URL] {
        try await withCheckedThrowingContinuation { continuation in
            scriptQueue.async {
                do {
                    let urls = try Self.executeSelectionScriptSynchronously()
                    continuation.resume(returning: urls)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func executeSelectionScriptSynchronously() throws -> [URL] {
        guard let script = NSAppleScript(source: selectionAppleScriptSource) else {
            throw FinderSelectionError.appleScriptCompilationFailed
        }

        var errorDict: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorDict)

        if let errorDict {
            let code = (errorDict[NSAppleScript.errorNumber] as? Int) ?? -1
            let message = (errorDict[NSAppleScript.errorMessage] as? String) ?? "Error desconocido"

            // -1743 = errAEEventNotPermitted (permiso de Automatización denegado por el usuario)
            if code == -1743 {
                throw FinderSelectionError.automationPermissionDenied
            }
            throw FinderSelectionError.appleScriptExecutionFailed(code: code, message: message)
        }

        return extractURLs(from: descriptor)
    }

    internal static func extractURLs(from descriptor: NSAppleEventDescriptor) -> [URL] {
        let count = descriptor.numberOfItems
        if count > 0 {
            var seen = Set<String>()
            var urls: [URL] = []
            urls.reserveCapacity(count)

            // Los descriptores de AppleEvent están indexados desde 1 (1-based).
            for index in 1...count {
                guard let path = descriptor.atIndex(index)?.stringValue,
                      !path.isEmpty else {
                    continue
                }
                let url = URL(fileURLWithPath: path).standardizedFileURL
                if FileManager.default.fileExists(atPath: url.path),
                   seen.insert(url.path).inserted {
                    urls.append(url)
                }
            }
            return urls
        }

        // Caso borde: descriptor de un único string
        if let singlePath = descriptor.stringValue,
           !singlePath.isEmpty,
           FileManager.default.fileExists(atPath: singlePath) {
            return [URL(fileURLWithPath: singlePath).standardizedFileURL]
        }

        return []
    }
}
