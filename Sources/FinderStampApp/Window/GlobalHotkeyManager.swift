import Carbon.HIToolbox
import Foundation

/// Registra un atajo global de teclado (por defecto `⌘⇧S`) usando `Carbon.RegisterEventHotKey`.
///
/// Ventaja clave en macOS: a diferencia de `CGEventTap` o `NSEvent.addGlobalMonitorForEvents`,
/// `RegisterEventHotKey` NO requiere permiso de Accesibilidad ni Monitoreo de Entrada.
@MainActor
public final class GlobalHotkeyManager {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var onTrigger: (@MainActor () -> Void)?

    public init() {}

    /// Registra el atajo global.
    /// - Parameters:
    ///   - keyCode: Código virtual Carbon (ej. `UInt32(kVK_ANSI_S)`).
    ///   - modifiers: Combinación Carbon (ej. `UInt32(cmdKey | shiftKey)`).
    public func register(
        keyCode: UInt32 = UInt32(kVK_ANSI_S),
        modifiers: UInt32 = UInt32(cmdKey | shiftKey),
        onTrigger: @escaping @MainActor () -> Void
    ) {
        unregister()
        self.onTrigger = onTrigger

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let manager = Unmanaged<GlobalHotkeyManager>
                    .fromOpaque(userData)
                    .takeUnretainedValue()
                Task { @MainActor in
                    manager.handleHotKeyPressed()
                }
                return noErr
            },
            1,
            &eventType,
            selfPointer,
            &eventHandlerRef
        )

        // Firma de 4 bytes: 'FSTP'
        let hotKeyID = EventHotKeyID(signature: 0x4653_5450, id: 1)
        RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    public func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private func handleHotKeyPressed() {
        onTrigger?()
    }
}
