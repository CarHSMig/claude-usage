import AppKit
import UsoClaudeCore

/// Item de menu que executa um bloco (para menus montados fora de um controlador com @objc).
final class BlockMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) não usado") }

    @objc private func run() { handler() }
}

/// "Usar esta conta": copia o comando do shell ou abre o Terminal já com a conta configurada.
@MainActor
enum AccountLauncher {
    static func copyCommand(_ account: Account) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(exportCommand(for: account, home: NSHomeDirectory()), forType: .string)
    }

    /// Grava um `.command` temporário (só o dono lê e executa) e o abre: o Terminal roda sem pedir automação.
    static func openTerminal(_ account: Account) {
        let safe = account.label.filter { $0.isLetter || $0.isNumber || "-_.".contains($0) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("uso-claude-\(safe).command")
        do {
            try terminalScript(for: account, home: NSHomeDirectory()).write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            NSWorkspace.shared.open(url)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Não foi possível abrir o Terminal"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    static func menu(for account: Account) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(BlockMenuItem("Abrir Terminal com \(account.label)") { openTerminal(account) })
        menu.addItem(BlockMenuItem("Copiar comando para usar \(account.label)") { copyCommand(account) })
        return menu
    }
}
