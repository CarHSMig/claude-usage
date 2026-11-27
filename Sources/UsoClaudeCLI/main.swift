import Foundation
import UsoClaudeCore

// CLI para o terminal e o app Atalhos ("Executar script de shell"): lê o status.json que o Uso Claude grava.
//   uso-claude              resumo em texto
//   uso-claude --json       o retrato completo em JSON
//   uso-claude recomendada  só o nome da conta indicada
// A lógica fica em cliOutput (UsoClaudeCore), testada.

let output = cliOutput(arguments: Array(CommandLine.arguments.dropFirst()), snapshot: StatusSnapshot.load(), now: Date())
FileHandle.standardOutput.write(Data(output.stdout.utf8))
FileHandle.standardError.write(Data(output.stderr.utf8))
exit(output.exitCode)
