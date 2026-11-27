import Foundation

/// Comando de shell que faz o Claude Code usar a conta: `export CLAUDE_CONFIG_DIR="$HOME/..."`,
/// ou `unset CLAUDE_CONFIG_DIR` para a pasta padrão (~/.claude). Aspas, `\`, `$` e crase do caminho são escapados.
public func exportCommand(for account: Account, home: String) -> String {
    if account.directory == home + "/.claude" { return "unset CLAUDE_CONFIG_DIR" }
    func escaped(_ text: String) -> String {
        text.reduce(into: "") { result, c in
            if "\"\\$`".contains(c) { result.append("\\") }
            result.append(c)
        }
    }
    // `~` não expande entre aspas; `$HOME` sim.
    let value = account.directory.hasPrefix(home + "/")
        ? "$HOME" + escaped(String(account.directory.dropFirst(home.count)))
        : escaped(account.directory)
    return "export CLAUDE_CONFIG_DIR=\"\(value)\""
}

/// Script `.command` que abre um shell de login no Terminal já com a conta configurada.
public func terminalScript(for account: Account, home: String) -> String {
    ["#!/bin/zsh -l", exportCommand(for: account, home: home), "cd ~",
     "echo \"Claude Code usando a conta \(account.label.filter { $0.isLetter || $0.isNumber || "-_.".contains($0) }).\"",
     "exec \"$SHELL\" -l"].joined(separator: "\n")
}
