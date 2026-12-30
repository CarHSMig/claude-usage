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
    // Seleção múltipla pela margem esquerda: clique alterna, ⇧-clique estende, arrastar seleciona o intervalo.
    @State private var selection: Set<UUID> = []
    @State private var anchor: UUID?
    @State private var hovered: UUID?
    @State private var rowFrames: [UUID: CGRect] = [:]
    @State private var drag: (origin: UUID, base: Set<UUID>, moved: Bool)?
    @State private var refine: RefineState?
    @State private var refineTask: Task<Void, Never>?
    @State private var flash: String?

    private let refiner = NoteRefiner(key: { KeychainSecret.anthropic.read() })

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
                exportMenu(lines)
                if !readOnly {
                    IconButton(symbol: "sparkles", label: "Aprimorar a nota inteira com IA", size: 24) {
                        startRefine(ids: lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }.map(\.id))
                    }
                    .disabled(refine != nil)
                    IconButton(symbol: "doc.text", label: "Resumo do dia", size: 24) { showSummary = true }
                        .popover(isPresented: $showSummary, arrowEdge: .bottom) { summaryPopover }
                }
                IconButton(symbol: "chevron.right", label: "Próximo dia", size: 24) { notes.goNext() }
                    .disabled(!notes.canGoNext).opacity(notes.canGoNext ? 1 : 0.35)
            }
            .padding(.bottom, 12)

            if let refine {
                refineCard(refine).padding(.bottom, 8)
            } else if !selection.isEmpty {
                selectionBar(lines).padding(.bottom, 8)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                            row(line, index: index).id(line.id)
                        }
                    }
                    .padding(.vertical, 6)
                    .coordinateSpace(name: Self.listSpace)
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
                if let flash {
                    Text(flash).foregroundStyle(palette.accent)
                } else if !selection.isEmpty {
                    Text("Esc limpa a seleção · ⇧-clique estende")
                } else {
                    Text(readOnly ? "Dias anteriores ficam salvos como estavam." : "↩ novo item · “Título:” seção · “- ” observação · #projeto")
                }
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
            refineTask?.cancel()
        }
        .onChange(of: notes.viewingDay) {
            selection = []
            anchor = nil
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
        let selected = selection.contains(line.id)
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            selectionHandle(line.id, selected: selected)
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
        .padding(.leading, 4)
        .padding(.trailing, 12)
        .background(RoundedRectangle(cornerRadius: 5).fill(selected ? palette.accentSoft : .clear).padding(.horizontal, 4))
        .padding(.top, kind == .heading ? 8 : 0)
        .frame(minHeight: rowHeight)
        .onHover { inside in
            if inside { hovered = line.id } else if hovered == line.id { hovered = nil }
        }
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(Self.listSpace)) }) { rowFrames[line.id] = $0 }
    }

    // MARK: Seleção

    private static let listSpace = "notesList"

    private func selectionHandle(_ id: UUID, selected: Bool) -> some View {
        let visible = selected || hovered == id || !selection.isEmpty
        return Circle()
            .fill(selected ? palette.accent : .clear)
            .overlay(Circle().stroke(selected ? palette.accent : palette.muted, lineWidth: 1).opacity(visible ? 1 : 0))
            .frame(width: 8, height: 8)
            .frame(width: 14, height: 16)
            .contentShape(Rectangle())
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            .help("Selecionar (arraste para selecionar vários)")
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.listSpace))
                .onChanged { value in dragChanged(from: id, value) }
                .onEnded { _ in dragEnded(on: id) })
    }

    private func dragChanged(from id: UUID, _ value: DragGesture.Value) {
        if drag == nil {
            let keep = !NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty
            drag = (id, keep ? selection : [], false)
        }
        guard var current = drag else { return }
        let distance = hypot(value.translation.width, value.translation.height)
        guard current.moved || distance > 3 else { return }
        current.moved = true
        drag = current
        // Linha sob o cursor; acima do topo ou abaixo do fim, a primeira ou a última.
        let ids = notes.viewedLines.map(\.id)
        let y = value.location.y
        let target = ids.first { rowFrames[$0].map { y >= $0.minY && y < $0.maxY } ?? false }
            ?? (y < (rowFrames[ids.first ?? id]?.minY ?? 0) ? ids.first : ids.last) ?? id
        selection = current.base.union(range(current.origin, target, in: ids))
        anchor = current.origin
    }

    private func dragEnded(on id: UUID) {
        defer { drag = nil }
        guard drag?.moved != true else { return }
        let ids = notes.viewedLines.map(\.id)
        if NSEvent.modifierFlags.contains(.shift), let anchor, ids.contains(anchor) {
            selection.formUnion(range(anchor, id, in: ids))
        } else {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            anchor = id
        }
    }

    private func range(_ a: UUID, _ b: UUID, in ids: [UUID]) -> Set<UUID> {
        guard let i = ids.firstIndex(of: a), let j = ids.firstIndex(of: b) else { return [a, b] }
        return Set(ids[min(i, j)...max(i, j)])
    }

    /// Linhas selecionadas, na ordem da nota.
    private func selectedLines(_ lines: [NoteLine]) -> [NoteLine] { lines.filter { selection.contains($0.id) } }

    private func selectionBar(_ lines: [NoteLine]) -> some View {
        let chosen = selectedLines(lines)
        let items = chosen.filter { noteLineKind($0.text) == .item && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        let allDone = !items.isEmpty && items.allSatisfy(\.done)
        return HStack(spacing: 12) {
            Text("\(chosen.count) \(chosen.count == 1 ? "selecionado" : "selecionados")")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.text)
            Spacer()
            barButton("doc.on.doc", "Copiar Markdown") {
                copy(notesMarkdown(chosen), message: "Markdown da seleção copiado")
            }
            if !readOnly {
                if !items.isEmpty {
                    barButton(allDone ? "arrow.uturn.backward" : "checkmark", allDone ? "Reabrir" : "Concluir") {
                        notes.update(notes.lines.map { line in
                            var line = line
                            if items.contains(where: { $0.id == line.id }) { line.done = !allDone }
                            return line
                        })
                    }
                }
                barButton("sparkles", "Aprimorar") { startRefine(ids: chosen.map(\.id)) }
                barButton("trash", "Excluir", destructive: true) {
                    notes.update(notes.lines.filter { !selection.contains($0.id) })
                    selection = []
                }
            }
            IconButton(symbol: "xmark", label: "Limpar seleção", size: 22) { selection = [] }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: palette.radius).fill(palette.accentSoft))
    }

    private func barButton(_ symbol: String, _ title: String, destructive: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .medium))
                .foregroundStyle(destructive ? palette.crit : palette.accent)
        }
        .buttonStyle(.plain)
    }

    // MARK: Exportar

    private func exportMenu(_ lines: [NoteLine]) -> some View {
        Menu {
            Button("Copiar nota em Markdown") {
                copy(notesMarkdown(lines, title: "Notas de \(title)"), message: "Markdown da nota copiado")
            }
            Button("Salvar como .md…") { saveMarkdown(notesMarkdown(lines, title: "Notas de \(title)")) }
        } label: {
            Image(systemName: "square.and.arrow.up").font(.system(size: 12.5, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 24, height: 24)
        .help("Exportar em Markdown")
    }

    private func copy(_ text: String, message: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        flash = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { if flash == message { flash = nil } }
    }

    private func saveMarkdown(_ text: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "notas-\(notes.viewingDay ?? dayKey(Date(), calendar: notes.calendar)).md"
        panel.level = .floating
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            flash = "Salvo em \(url.lastPathComponent)"
        } catch {
            flash = "Não foi possível salvar o arquivo"
        }
    }

    // MARK: Aprimorar com IA

    private func startRefine(ids: [UUID]) {
        let original = notes.lines.filter { ids.contains($0.id) }
        guard !original.isEmpty else { return }
        guard refiner.hasKey else {
            refine = .failed(NoteRefinerError.noKey.message)
            return
        }
        refine = .loading
        refineTask = Task {
            do {
                let suggested = try await refiner.refine(original)
                refine = .proposal(ids: original.map(\.id), suggested: suggested)
            } catch is CancellationError {
                refine = nil
            } catch let error as NoteRefinerError {
                refine = .failed(error.message)
            } catch {
                refine = Task.isCancelled ? nil : .failed(error.localizedDescription)
            }
        }
    }

    /// Troca as linhas originais pelas sugeridas, no lugar da primeira original que ainda existe.
    private func applyRefine(ids: [UUID], suggested: [NoteLine]) {
        var lines = notes.lines
        guard let first = lines.firstIndex(where: { ids.contains($0.id) }) else {
            refine = .failed("As linhas originais mudaram; peça de novo.")
            return
        }
        lines.removeAll { ids.contains($0.id) }
        lines.insert(contentsOf: suggested, at: min(first, lines.count))
        notes.update(lines)
        selection = Set(suggested.map(\.id))
        refine = nil
    }

    @ViewBuilder private func refineCard(_ state: RefineState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch state {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Aprimorando com o Haiku…").foregroundStyle(palette.text)
                    Spacer()
                    PlainButton(title: "Cancelar", primary: false) {
                        refineTask?.cancel()
                        refine = nil
                    }
                }
            case .failed(let message):
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(palette.warn)
                    Text(message).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    PlainButton(title: "Fechar", primary: false) { refine = nil }
                }
            case .proposal(let ids, let suggested):
                Text("Sugestão do Haiku").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.muted)
                ScrollView {
                    Text(notesMarkdown(suggested)).font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(palette.text).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 160)
                HStack {
                    Text("Substitui \(ids.count) \(ids.count == 1 ? "linha" : "linhas").")
                        .font(.system(size: 11.5)).foregroundStyle(palette.muted)
                    Spacer()
                    PlainButton(title: "Descartar", primary: false) { refine = nil }
                    PlainButton(title: "Aplicar") { applyRefine(ids: ids, suggested: suggested) }
                }
            }
        }
        .font(.system(size: 12.5))
        .padding(10)
        .background(RoundedRectangle(cornerRadius: palette.radius).fill(palette.surface2))
        .overlay(RoundedRectangle(cornerRadius: palette.radius).stroke(palette.line))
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
            if event.keyCode == 53, !selection.isEmpty {
                selection = []
                return nil
            }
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

private enum RefineState {
    case loading
    case proposal(ids: [UUID], suggested: [NoteLine])
    case failed(String)
}
