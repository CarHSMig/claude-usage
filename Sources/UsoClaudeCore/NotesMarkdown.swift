import Foundation

/// A nota (ou parte dela) em Markdown, para colar num chat de IA: seções viram `##`, tarefas viram
/// checklist (`- [ ]` / `- [x]`) e observações viram citação (`>`). Linhas vazias ficam de fora.
public func notesMarkdown(_ lines: [NoteLine], title: String? = nil) -> String {
    var out: [String] = []
    if let title, !title.isEmpty { out += ["# \(title)", ""] }
    var previous: NoteLineKind?
    for line in lines {
        let text = line.text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { continue }
        let kind = noteLineKind(text)
        switch kind {
        case .heading:
            if !out.isEmpty, out.last != "" { out.append("") }
            out += ["## \(String(text.dropLast()).trimmingCharacters(in: .whitespaces))", ""]
        case .item:
            out.append("- [\(line.done ? "x" : " ")] \(text)")
        case .remark:
            let body = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
            // Observação logo abaixo de uma tarefa fica recuada, como detalhe dela.
            out.append(previous == .item || previous == .remark && out.last?.hasPrefix("  ") == true
                       ? "  > \(body)" : "> \(body)")
        }
        previous = kind
    }
    while out.last == "" { out.removeLast() }
    return out.joined(separator: "\n")
}
