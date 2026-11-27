import Carbon.HIToolbox
import Foundation

/// Atalho de teclado global pelo Carbon (`RegisterEventHotKey`): funciona com qualquer app em foco e não pede
/// permissão de Acessibilidade. `init` devolve `nil` se o atalho já estiver registrado por outro app.
@MainActor
final class GlobalHotKey {
    // nonisolated(unsafe): só o deinit (sem isolamento) lê; o objeto vive e morre na thread principal (AppDelegate).
    nonisolated(unsafe) private var ref: EventHotKeyRef?
    nonisolated(unsafe) private var handlerRef: EventHandlerRef?
    private let handler: () -> Void

    /// ⌥⌘U.
    static let defaultKeyCode = UInt32(kVK_ANSI_U)
    static let defaultModifiers = UInt32(cmdKey | optionKey)

    init?(keyCode: UInt32 = defaultKeyCode, modifiers: UInt32 = defaultModifiers, handler: @escaping () -> Void) {
        self.handler = handler
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return noErr }
            let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { hotKey.handler() }
            return noErr
        }, 1, &spec, context, &handlerRef)
        guard installed == noErr else { return nil }
        let id = EventHotKeyID(signature: OSType(0x5543_4C44), id: 1) // "UCLD"
        // Falha (atalho já em uso): o deinit roda mesmo num init que devolve nil e remove o handler uma única vez.
        guard RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr else {
            ref = nil
            return nil
        }
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
