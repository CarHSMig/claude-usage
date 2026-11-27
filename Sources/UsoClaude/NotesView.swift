import AppKit
import SwiftUI
import UsoClaudeCore

/// Aba Notas: uma nota contínua em forma de checklist; os dias anteriores aparecem como snapshots só de leitura.
struct NotesView: View {
    @ObservedObject var notes: NotesStore
    @FocusState private var focused: UUID?
    @State private var keyMonitor: Any?
    @State private var listHeight: CGFloat = 20

    private let rowHeight: CGFloat = 20
    private var readOnly: Bool { notes.viewingDay != nil }

    var body: some View {
        let lines = notes.viewedLines
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                navButton("chevron.left", enabled: notes.canGoPrevious) { notes.goPrevious() }
                Spacer()
                Text(title).font(.system(size: 11, weight: .semibold))
                badge
                Spacer()
                navButton("chevron.right", enabled: notes.canGoNext) { notes.goNext() }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                            row(line, index: index).id(line.id)
                        }
                    }
                    // Itens longos quebram em várias linhas, então a altura vem do conteúdo medido, não da contagem.
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { listHeight = $0 }
                }
                .frame(height: min(max(listHeight, rowHeight), 320))
                // Com a lista rolando, o item novo (Enter) ou o alcançado pelas setas fica à vista.
                .onChange(of: focused) { _, id in
                    guard let id else { return }
                    DispatchQueue.main.async { proxy.scrollTo(id) }
                }
            }

            let counts = noteCounts(lines)
            HStack {
                Text("\(counts.pending) pendente\(counts.pending == 1 ? "" : "s") · \(counts.done) feita\(counts.done == 1 ? "" : "s")")
                Spacer()
                Text(readOnly ? "só leitura" : "Enter = novo item · \"Título:\" · \"- obs\"")
            }
            .font(.system(size: 9))
            .foregroundStyle(Color(white: 0.45))
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .onAppear(perform: installBackspaceMonitor)
        .onDisappear {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
    }

    private var title: String {
        let date: Date
        if let day = notes.viewingDay, let parsed = Self.dayParser.date(from: day) { date = parsed } else { date = Date() }
        return ReportPeriod.day(date).title(calendar: notes.calendar)
    }

    private var badge: some View {
        Text(readOnly ? "snapshot" : "hoje")
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(readOnly ? Color(white: 0.7) : Color(red: 0.05, green: 0.16, blue: 0.09))
            .padding(.horizontal, 6)
            .background(Capsule().fill(readOnly ? Color(white: 0.25) : Color(red: 0.30, green: 0.76, blue: 0.48)))
    }

    @ViewBuilder private func row(_ line: NoteLine, index: Int) -> some View {
        let kind = noteLineKind(line.text)
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            switch kind {
            case .item:
                Button { if !readOnly { edit(index) { $0.done.toggle() } } } label: {
                    Image(systemName: line.done ? "checkmark.square.fill" : "square")
                        .font(.system(size: 12))
                        .foregroundStyle(line.done ? Color(red: 0.30, green: 0.76, blue: 0.48) : Color(white: 0.5))
                        .frame(width: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(readOnly)
            case .remark, .heading:
                Text(" ").frame(width: 16)
            }

            if readOnly {
                Text(line.text)
                    .modifier(LineStyle(kind: kind, done: line.done))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // Eixo vertical: o texto longo quebra linha em vez de rolar para o lado. Enter continua criando item.
                TextField(index == 0 && notes.lines.count == 1 ? "Escreva uma tarefa e tecle Enter" : "",
                          text: Binding(get: { line.text }, set: { text in edit(index) { $0.text = text } }),
                          axis: .vertical)
                    .textFieldStyle(.plain)
                    .modifier(LineStyle(kind: kind, done: line.done))
                    .focused($focused, equals: line.id)
                    .onSubmit { insertLine(after: index) }
            }
        }
        .padding(.vertical, 2)
        .frame(minHeight: rowHeight)
    }

    // MARK: Edição

    private func edit(_ index: Int, _ change: (inout NoteLine) -> Void) {
        var lines = notes.lines
        guard lines.indices.contains(index) else { return }
        change(&lines[index])
        notes.update(lines)
    }

    private func insertLine(after index: Int) {
        var lines = notes.lines
        let new = NoteLine()
        lines.insert(new, at: min(index + 1, lines.count))
        notes.update(lines)
        focused = new.id
    }

    /// O campo em edição entrega Backspace e setas ao editor de texto do AppKit (`deleteBackward:`, `moveUp:`)
    /// antes do `onKeyPress`, então as teclas são interceptadas aqui, antes de chegar ao campo.
    private func installBackspaceMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard modifiers.isEmpty, !readOnly,
                  let id = focused, let index = notes.lines.firstIndex(where: { $0.id == id }) else { return event }
            switch event.keyCode {
            case 51: return removeIfEmpty(index) ? nil : event
            // ↑/↓ só pulam de item com o cursor na primeira/última linha; num item quebrado em várias
            // linhas, antes disso andam dentro do texto.
            case 126: return caretOnEdgeLine(top: true) && moveFocus(from: index, by: -1) ? nil : event
            case 125: return caretOnEdgeLine(top: false) && moveFocus(from: index, by: 1) ? nil : event
            default: return event
            }
        }
    }

    /// O cursor do campo em edição está na primeira (ou última) linha visual do texto?
    private func caretOnEdgeLine(top: Bool) -> Bool {
        guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
              let layout = editor.layoutManager, let container = editor.textContainer else { return true }
        let length = (editor.string as NSString).length
        guard length > 0 else { return true }
        layout.ensureLayout(for: container)
        func lineTop(_ char: Int) -> CGFloat {
            layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: min(char, length - 1)),
                                    effectiveRange: nil).minY
        }
        let caret = lineTop(editor.selectedRange().location)
        return top ? caret <= lineTop(0) : caret >= lineTop(length - 1)
    }

    /// Ao ganhar foco o NSTextField seleciona o texto todo, e digitar apagaria o item. Põe o cursor no fim
    /// (vindo de baixo) ou no começo (vindo de cima).
    private func placeCaret(atEnd: Bool) {
        DispatchQueue.main.async {
            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
            editor.setSelectedRange(NSRange(location: atEnd ? editor.string.utf16.count : 0, length: 0))
        }
    }

    /// Backspace numa linha vazia apaga a linha e volta para a anterior, com o cursor no fim do texto.
    private func removeIfEmpty(_ index: Int) -> Bool {
        var lines = notes.lines
        guard lines.count > 1, lines.indices.contains(index), lines[index].text.isEmpty else { return false }
        lines.remove(at: index)
        notes.update(lines)
        focused = lines[max(index - 1, 0)].id
        // Sem isso o próximo Backspace apagaria a linha anterior inteira.
        placeCaret(atEnd: true)
        return true
    }

    /// Passa o foco para o item vizinho; `false` se não há vizinho nessa direção.
    private func moveFocus(from index: Int, by step: Int) -> Bool {
        let target = index + step
        guard notes.lines.indices.contains(target) else { return false }
        focused = notes.lines[target].id
        placeCaret(atEnd: step < 0)
        return true
    }

    private func navButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).frame(width: 26, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.18)))
        .opacity(enabled ? 1 : 0.3)
        .disabled(!enabled)
    }

    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

private struct LineStyle: ViewModifier {
    let kind: NoteLineKind
    let done: Bool

    func body(content: Content) -> some View {
        switch kind {
        case .heading:
            content.font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(white: 0.82))
        case .remark:
            content.italic().foregroundStyle(Color(white: 0.6))
        case .item:
            content.strikethrough(done).foregroundStyle(done ? Color(white: 0.48) : Color(white: 0.92))
        }
    }
}
