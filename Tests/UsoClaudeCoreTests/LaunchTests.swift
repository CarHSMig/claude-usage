import Testing
@testable import UsoClaudeCore

@Test func exportCommandUsesTildeAndQuotes() {
    let account = Account(label: "proteo", directory: "/Users/u/.claude-proteo")
    #expect(exportCommand(for: account, home: "/Users/u") == "export CLAUDE_CONFIG_DIR=\"$HOME/.claude-proteo\"")
    let odd = Account(label: "x", directory: "/opt/my \"cc\"")
    #expect(exportCommand(for: odd, home: "/Users/u") == "export CLAUDE_CONFIG_DIR=\"/opt/my \\\"cc\\\"\"")
}

@Test func exportCommandDefaultDirUnsets() {
    #expect(exportCommand(for: Account(label: "claude", directory: "/Users/u/.claude"), home: "/Users/u") == "unset CLAUDE_CONFIG_DIR")
}

@Test func terminalScriptStartsLoginShell() {
    let script = terminalScript(for: Account(label: "proteo", directory: "/Users/u/.claude-proteo"), home: "/Users/u")
    let lines = script.split(separator: "\n").map(String.init)
    #expect(lines.first == "#!/bin/zsh -l")
    #expect(lines.contains("export CLAUDE_CONFIG_DIR=\"$HOME/.claude-proteo\""))
    #expect(lines.contains("cd ~"))
    #expect(lines.last == "exec \"$SHELL\" -l")
}
