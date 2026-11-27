import Foundation
import UsoClaudeCore

// CLI para o terminal e o app Atalhos ("Executar script de shell"): lê o status.json que o Uso Claude grava.
//   uso-claude              resumo em texto
//   uso-claude --json       o retrato completo em JSON
//   uso-claude recomendada  só o nome da conta indicada

let arguments = Array(CommandLine.arguments.dropFirst())
let snapshot = StatusSnapshot.load()
let now = Date()

switch arguments.first {
case "--json":
    guard let snapshot, let data = try? snapshot.encoded() else {
        FileHandle.standardError.write(Data("sem dados (abra o Uso Claude)\n".utf8))
        exit(1)
    }
    FileHandle.standardOutput.write(data)
    print()
case "recomendada":
    let result = statusText(snapshot, now: now)
    guard result.exitCode == 0, let pick = snapshot?.recommended else {
        FileHandle.standardError.write(Data("nenhuma conta indicada agora\n".utf8))
        exit(1)
    }
    print(pick)
case nil:
    let result = statusText(snapshot, now: now)
    print(result.text)
    exit(result.exitCode)
default:
    FileHandle.standardError.write(Data("uso: uso-claude [--json | recomendada]\n".utf8))
    exit(2)
}
