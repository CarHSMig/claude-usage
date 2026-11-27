import AppKit
import SwiftUI
import UsoClaudeCore

/// Aba Notas: uma nota contínua em forma de checklist; os dias anteriores aparecem como snapshots só de leitura.
struct NotesView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var notes: NotesStore
    @ObservedObject var hours: HoursStore
    @State private var showSummary = false
    @FocusState private var focused: UUID?
    @State private var keyMonitor: Any?
    @State private var listHeight: CGFloat = 20

    private let rowHeight: CGFloat = 20
    private var readOnly: Bool { notes.viewingDay != nil }

    var body: some View {
        let lines = notes.viewedLines
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                IconButton(symbol: "chevron.left", label: "Dia anterior", size: 24) { notes.goPrevious() }
                    .disabled(!notes.canGoPrevious).opacity(notes.canGoPrevious ? 1 : 0.35)
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.text)
                Tag(text: readOnly ? "Só leitura" : "Hoje", style: readOnly ? .neutral : .ok)
                Spacer()
                if readOnly {
                    Button("Voltar para hoje") { notes.goToday() }.buttonStyle(.plain)
                        .font(.system(size: 12)).foregroundStyle(palette.accent)
                }
                if !readOnly {
                    IconButton(symbol: "doc.text", label: "Resumo do dia", size: 24) { showSummary = true }
                        .popover(isPresented: $showSummary, arrowEdge: .bottom) { summaryPopover }
                }
                IconButton(symbol: "chevron.right", label: "Próximo dia", size: 24) { notes.goNext() }
                    .disabled(!notes.canGoNext).opacity(notes.canGoNext ? 1 : 0.35)
            }
            .padding(.bottom, 12)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                            row(line, index: index).id(line.id)
                        }
                    }
                    .padding(.vertical, 6)
                    // Itens longos quebram em várias linhas, então a altura vem do conteúdo medido, não da contagem.
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { listHeight = $0 }
                }
                .frame(height: min(max(listHeight, rowHeight), 360))
                .background(RoundedRectangle(cornerRadius: palette.radius).fill(palette.surface))
                .overlay(RoundedRectangle(cornerRadius: palette.radius).stroke(palette.line))
                // Com a lista rolando, o item novo (Enter) ou o alcançado pelas setas fica à vista.
                .onChange(of: focused) { _, id in
                    guard let id else { return }
                    DispatchQueue.main.async { proxy.scrollTo(id) }
                }
            }

            let counts = noteCounts(lines)
            HStack {
                Text("\(counts.pending) \(counts.pending == 1 ? "pendente" : "pendentes") · \(counts.done) \(counts.done == 1 ? "concluída" : "concluídas")")
                Spacer()
                Text(readOnly ? "Dias anteriores ficam salvos como estavam." : "↩ novo item · “Título:” seção · “- ” observação · #projeto")
            }
            .font(.system(size: 11.5))
            .foregroundStyle(palette.muted)
            .padding(.top, 8)
        }
        .font(.system(size: 13))
        .onAppear(perform: installBackspaceMonitor)
        .onDisappear {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
    }

    /// Resumo em Markdown com as horas de hoje (se a aba Horas estiver no dia de hoje) e as tarefas.
    private var summaryText: String {
        let today = Date()
        var report = hours.report
        if case .day(let date) = hours.period, hours.calendar.isDateInToday(date) {} else { report = nil }
        let empty = makeReport([], period: .day(today), now: today, calendar: hours.calendar)
        return dailySummary(day: today, report: report ?? empty, notes: notes.lines, calendar: hours.calendar)
    }

    private var summaryPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                Text(summaryText).font(.system(size: 12, design: .monospaced)).foregroundStyle(palette.text)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: 320, height: 220)
            HStack {
                Text("Markdown, pronto para colar na daily.").font(.system(size: 11.5)).foregroundStyle(palette.muted)
                Spacer()
                PlainButton(title: "Copiar") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(summaryText, forType: .string)
                    showSummary = false
                }
            }
        }
        .padding(14)
        .background(palette.bg)
    }

    private var title: String {
        let date: Date
        if let day = notes.viewingDay, let parsed = Self.dayParser.date(from: day) { date = parsed } else { date = Date() }
        return ReportPeriod.day(date).title(calendar: notes.calendar)
    }

    @ViewBuilder private func row(_ line: NoteLine, index: Int) -> some View {
        let kind = noteLineKind(line.text)
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            switch kind {
            case .item:
                Button { if !readOnly { edit(index) { $0.done.toggle() } } } label: {
                    Image(systemName: line.done ? "checkmark.square.fill" : "square")
                        .font(.system(size: 13))
                        .foregroundStyle(line.done ? palette.text : palette.muted)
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
                    .modifier(LineStyle(kind: kind, done: line.done, palette: palette))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // Eixo vertical: o texto longo quebra linha em vez de rolar para o lado. Enter continua criando item.
                TextField(index == 0 && notes.lines.count == 1 ? "Escreva uma tarefa e tecle Enter" : "",
                          text: Binding(get: { line.text }, set: { text in edit(index) { $0.text = text } }),
                          axis: .vertical)
                    .textFieldStyle(.plain)
                    .modifier(LineStyle(kind: kind, done: line.done, palette: palette))
                    .focused($focused, equals: line.id)
                    .onSubmit { insertLine(after: index) }
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 12)
        .padding(.top, kind == .heading ? 8 : 0)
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
    let palette: Palette

    func body(content: Content) -> some View {
        switch kind {
        case .heading:
            content.font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.muted)
        case .remark:
            content.font(.system(size: 12)).foregroundStyle(palette.muted)
        case .item:
            content.strikethrough(done).foregroundStyle(done ? palette.muted : palette.text)
        }
    }
}
