import SwiftUI
import UsoClaudeCore

extension Color {
    /// Cor de projeto do Clockify ("#03A9F4").
    init?(clockifyHex text: String?) {
        guard let text, let value = UInt32(text.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) else { return nil }
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255, opacity: 1)
    }
}

/// Duração em "1h05" / "45min".
private func durationText(_ entry: CKTimeEntry, now: Date) -> String {
    formatHoursShort((entry.timeInterval.end ?? now).timeIntervalSince(entry.timeInterval.start))
}

/// Aba Clockify: timer, semana agrupada por dia e editor de entradas, tudo pelo app.
struct ClockifyView: View {
    @Environment(\.palette) private var palette
    @Environment(\.variant) private var variant
    @ObservedObject var clockify: ClockifyStore
    @ObservedObject var prefs: Preferences

    @State private var draft = CKEntryDraft(start: Date(), end: nil, description: "", projectId: nil, taskId: nil, tagIds: [], billable: false)
    @State private var editing: EditorTarget?
    @State private var confirmDelete: CKTimeEntry?

    private var calendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }

    var body: some View {
        Group {
            if clockify.isConfigured { content } else { notConfigured }
        }
        .task {
            await clockify.refreshEntries(force: false)
            await clockify.refreshLists(force: false)
            // Com a página aberta, relê a cada 10 min (o orçamento de pedidos decide se dá).
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(600))
                if Task.isCancelled { break }
                await clockify.refreshEntries(force: false)
            }
        }
    }

    // MARK: Não configurado

    private var notConfigured: some View {
        Panel(padding: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "timer").font(.system(size: 20)).foregroundStyle(palette.muted).accessibilityHidden(true)
                Text("Conecte sua conta do Clockify").font(.system(size: 14, weight: .semibold))
                Text("Com a chave da API, o app pergunta qual task marcar quando você começa a trabalhar com o Claude, para o timer depois de 30 min parado e mantém tudo em blocos de 15 min.")
                    .font(.system(size: 12.5)).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
                PlainButton(title: "Abrir Ajustes") { prefs.page = .settings }.padding(.top, 4)
            }
        }
    }

    // MARK: Conteúdo

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            timerBar
            if let message = clockify.message { messageStrip(message) }
            if let notice = clockify.state.cutNotice { cutStrip(notice) }
            if !clockify.waiting.isEmpty { waitingList }
            if !clockify.state.rejected.isEmpty { rejectedList }
            weekSummary
            entriesList
            footer
        }
        .popover(item: $editing, arrowEdge: .top) { target in
            ClockifyEntryEditor(clockify: clockify, target: target) { editing = nil }
                .environment(\.palette, palette)
                .environment(\.variant, variant)
        }
        .confirmationDialog("Apagar esta entrada do Clockify?", isPresented: Binding(get: { confirmDelete != nil },
                                                                                   set: { if !$0 { confirmDelete = nil } }),
                            presenting: confirmDelete) { entry in
            Button("Apagar", role: .destructive) { Task { await clockify.delete(entryId: entry.id) } }
            Button("Cancelar", role: .cancel) {}
        } message: { entry in
            Text(entry.description?.isEmpty == false ? entry.description! : "Sem descrição")
        }
    }

    // MARK: Timers

    /// Timers em andamento (um por projeto, mais o avulso) e a linha para iniciar outro pela página.
    private var timerBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(clockify.state.timers) { timer in runningRow(timer) }
            newTimerRow
        }
    }

    private func runningRow(_ timer: LocalTimer) -> some View {
        let limit = formatHoursShort(clockify.state.config.idleLimit)
        return Panel(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    TextField("", text: Binding(get: { timer.name }, set: { text in clockify.updateTimer(id: timer.id) { $0.name = text } }),
                              prompt: Text("Nome da task"))
                        .textFieldStyle(.plain).font(.system(size: 13.5))
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(elapsedText(timer.start, now: context.date))
                            .dataFont(15, weight: .semibold, variant: variant)
                    }
                    PlainButton(title: "Parar", destructive: false) { Task { await clockify.stopTimer(id: timer.id) } }
                }
                HStack(spacing: 8) {
                    ProjectMenu(clockify: clockify, selected: timer.projectId) { id in
                        clockify.updateTimer(id: timer.id) { $0.projectId = id; $0.taskId = nil }
                    }
                    if let projectId = timer.projectId {
                        TaskMenu(clockify: clockify, projectId: projectId, selected: timer.taskId) { id in
                            clockify.updateTimer(id: timer.id) { $0.taskId = id }
                        }
                    }
                    TagsMenu(clockify: clockify, selected: timer.tagIds) { ids in
                        clockify.updateTimer(id: timer.id) { $0.tagIds = ids }
                    }
                    Spacer(minLength: 0)
                    if let repo = timer.repo {
                        let chats = clockify.liveChatCount(timer)
                        Text(chats == 1 ? "1 chat" : "\(chats) chats").dataFont(11.5, variant: variant).foregroundStyle(palette.muted).fixedSize()
                        Tag(text: repo, style: .ok).help("Para sozinho depois de \(limit) sem atividade do Claude em \(repo).")
                    } else {
                        Tag(text: "avulso").help("Sem projeto ligado a um repositório. Para sozinho ao completar 4 h.")
                    }
                }
            }
        }
    }

    private var newTimerRow: some View {
        Panel(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    TextField("", text: $draft.description, prompt: Text("No que você está trabalhando?"))
                        .textFieldStyle(.plain).font(.system(size: 13.5))
                        .onSubmit(startDraft)
                    PlainButton(title: "Iniciar", action: startDraft)
                }
                HStack(spacing: 8) {
                    ProjectMenu(clockify: clockify, selected: draft.projectId) { id in draft.projectId = id; draft.taskId = nil }
                    if let projectId = draft.projectId {
                        TaskMenu(clockify: clockify, projectId: projectId, selected: draft.taskId) { id in draft.taskId = id }
                    }
                    TagsMenu(clockify: clockify, selected: draft.tagIds) { ids in draft.tagIds = ids }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func startDraft() {
        let d = draft
        Task { await clockify.startTimer(d) }
        draft.description = ""
    }

    private func elapsedText(_ start: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
    }

    /// Aviso de um timer avulso cortado no teto; some quando o usuário confirma que viu.
    private func cutStrip(_ notice: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "scissors").foregroundStyle(palette.warn).accessibilityHidden(true)
            Text(notice).font(.system(size: 12)).foregroundStyle(palette.text)
            Spacer()
            Button("Entendi") { clockify.dismissCutNotice() }
                .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.accent)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: palette.radius).fill(palette.warnSoft))
    }

    /// Entradas que o Clockify recusou: ficam aqui até o usuário reenviar ou descartar.
    private var rejectedList: some View {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return Panel {
            VStack(spacing: 0) {
                ForEach(Array(clockify.state.rejected.enumerated()), id: \.element.id) { index, write in
                    if index > 0 { Rectangle().fill(palette.line).frame(height: 1) }
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(write.draft.description.isEmpty ? "Sem descrição" : write.draft.description)
                                .font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                            HStack(spacing: 6) {
                                Tag(text: "recusada pelo Clockify", style: .crit)
                                Text("\(f.string(from: write.draft.start))–\(write.draft.end.map(f.string(from:)) ?? "")")
                                    .dataFont(11, variant: variant).foregroundStyle(palette.muted)
                            }
                        }
                        Spacer(minLength: 6)
                        PlainButton(title: "Reenviar", primary: false) { Task { await clockify.retryRejected(id: write.id) } }
                        PlainButton(title: "Descartar", primary: false, destructive: true) { clockify.discardRejected(id: write.id) }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                }
            }
        }
    }

    /// Entradas de timers já parados que ainda não subiram (sem rede ou limite de pedidos).
    private var waitingList: some View {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return Panel {
            VStack(spacing: 0) {
                ForEach(Array(clockify.waiting.enumerated()), id: \.offset) { index, draft in
                    if index > 0 { Rectangle().fill(palette.line).frame(height: 1) }
                    HStack(spacing: 10) {
                        Text(draft.description.isEmpty ? "Sem descrição" : draft.description)
                            .font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        Tag(text: "aguardando envio", style: .warn)
                        Spacer(minLength: 6)
                        Text("\(f.string(from: draft.start))–\(draft.end.map(f.string(from:)) ?? "")")
                            .dataFont(11, variant: variant).foregroundStyle(palette.muted)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                }
            }
        }
    }

    private func messageStrip(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(palette.warn).accessibilityHidden(true)
            Text(message).font(.system(size: 12)).foregroundStyle(palette.text)
            Spacer()
            Button("Tentar de novo") { Task { await clockify.tick(); await clockify.refreshEntries(force: true) } }
                .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.accent)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: palette.radius).fill(palette.warnSoft))
    }

    // MARK: Semana

    private var weekEntries: [CKTimeEntry] {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: Date()) else { return [] }
        return clockify.state.weekEntries.filter { week.contains($0.timeInterval.start) }
    }

    private var weekSummary: some View {
        let now = Date()
        let entries = weekEntries
        let total = entries.reduce(0) { $0 + (($1.timeInterval.end ?? now).timeIntervalSince($1.timeInterval.start)) }
        let byProject = Dictionary(grouping: entries, by: { $0.projectId ?? "" })
            .map { id, list in (id, list.reduce(0) { $0 + (($1.timeInterval.end ?? now).timeIntervalSince($1.timeInterval.start)) }) }
            .sorted { $0.1 > $1.1 }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Semana").font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.text2)
                Spacer()
                Text(formatHoursShort(total)).dataFont(13, weight: .semibold, variant: variant)
            }
            if total > 0 {
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        ForEach(byProject, id: \.0) { id, seconds in
                            let project = clockify.state.projects.first { $0.id == id }
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color(clockifyHex: project?.color) ?? palette.track)
                                .frame(width: max(3, (geo.size.width - CGFloat(byProject.count - 1) * 2) * seconds / total))
                                .help("\(project?.name ?? "Sem projeto"): \(formatHoursShort(seconds))")
                        }
                    }
                }
                .frame(height: 6)
                .accessibilityHidden(true)
                FlowLegend(items: byProject.prefix(4).map { id, seconds in
                    let project = clockify.state.projects.first { $0.id == id }
                    return (Color(clockifyHex: project?.color) ?? palette.track, project?.name ?? "Sem projeto", formatHoursShort(seconds))
                })
            }
        }
    }

    // MARK: Lista

    private var entriesList: some View {
        let now = Date()
        let days = Dictionary(grouping: weekEntries, by: { calendar.startOfDay(for: $0.timeInterval.start) })
            .sorted { $0.key > $1.key }
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if days.isEmpty {
                    Text("Nenhuma entrada nesta semana.").font(.system(size: 12.5)).foregroundStyle(palette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                }
                ForEach(days, id: \.key) { day, entries in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(dayTitle(day)).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.text2)
                            Spacer()
                            Text(formatHoursShort(entries.reduce(0) { $0 + (($1.timeInterval.end ?? now).timeIntervalSince($1.timeInterval.start)) }))
                                .dataFont(12, weight: .medium, variant: variant).foregroundStyle(palette.text2)
                        }
                        .padding(.horizontal, 2)
                        Panel {
                            VStack(spacing: 0) {
                                ForEach(Array(entries.sorted { $0.timeInterval.start > $1.timeInterval.start }.enumerated()), id: \.element.id) { index, entry in
                                    entryRow(entry, first: index == 0, now: now)
                                }
                            }
                        }
                    }
                }
            }
        }
        .frame(maxHeight: 300)
    }

    private func dayTitle(_ day: Date) -> String {
        if calendar.isDateInToday(day) { return "Hoje" }
        if calendar.isDateInYesterday(day) { return "Ontem" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = "EEEE, d 'de' MMM"
        return f.string(from: day).capitalized(with: f.locale)
    }

    private func entryRow(_ entry: CKTimeEntry, first: Bool, now: Date) -> some View {
        let project = clockify.state.projects.first { $0.id == entry.projectId }
        let tags = clockify.state.tags.filter { (entry.tagIds ?? []).contains($0.id) }.map(\.name)
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        let range = "\(f.string(from: entry.timeInterval.start))–\(entry.timeInterval.end.map(f.string(from:)) ?? "agora")"
        return Button { editing = .entry(entry) } label: {
            VStack(spacing: 0) {
                if !first { Rectangle().fill(palette.line).frame(height: 1) }
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.description?.isEmpty == false ? entry.description! : "Sem descrição")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(entry.description?.isEmpty == false ? palette.text : palette.muted)
                            .lineLimit(1).truncationMode(.middle)
                        HStack(spacing: 6) {
                            if let project {
                                Dot(color: Color(clockifyHex: project.color) ?? palette.muted, size: 6)
                                Text(project.name).lineLimit(1)
                            }
                            if !tags.isEmpty { Text(tags.joined(separator: ", ")).lineLimit(1) }
                            if entry.timeInterval.end == nil {
                                Tag(text: "em andamento no site").help("Timer iniciado no site do Clockify; o app só mostra.")
                            }
                        }
                        .font(.system(size: 11.5)).foregroundStyle(palette.muted)
                    }
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(durationText(entry, now: now)).dataFont(12.5, weight: .semibold, variant: variant)
                        Text(range).dataFont(11, variant: variant).foregroundStyle(palette.muted)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Editar") { editing = .entry(entry) }
            Button("Continuar") { Task { await clockify.continueEntry(entry) } }
            Divider()
            Button("Apagar…", role: .destructive) { confirmDelete = entry }
        }
        .accessibilityLabel("\(entry.description ?? "Sem descrição"), \(project?.name ?? "sem projeto"), \(durationText(entry, now: now))")
    }

    // MARK: Rodapé

    private var footer: some View {
        HStack(spacing: 8) {
            Group {
                if let fetched = clockify.state.entriesFetchedAt {
                    Text("Atualizado às \(clockText(fetched)) · \(clockify.requestsUsed) de \(clockify.requestLimit) pedidos na hora")
                } else {
                    Text("\(clockify.requestsUsed) de \(clockify.requestLimit) pedidos na hora")
                }
            }
            .font(.system(size: 11.5)).foregroundStyle(palette.muted).lineLimit(1)
            Spacer()
            IconButton(symbol: "arrow.clockwise", label: "Atualizar do Clockify", size: 24) {
                Task { await clockify.refreshEntries(force: true) }
            }
            PlainButton(title: "Lançar", primary: false) { editing = .new }
        }
    }
}

/// Legenda curta de cores, na mesma linha enquanto couber.
private struct FlowLegend: View {
    @Environment(\.palette) private var palette
    let items: [(Color, String, String)]
    var body: some View {
        HStack(spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 5) {
                    Dot(color: item.0, size: 6)
                    Text(item.1).lineLimit(1)
                    Text(item.2).foregroundStyle(palette.muted)
                }
            }
        }
        .font(.system(size: 11.5)).foregroundStyle(palette.text2)
    }
}

/// Seletor de task de um projeto, com "Nova task…".
struct TaskMenu: View {
    @Environment(\.palette) private var palette
    @ObservedObject var clockify: ClockifyStore
    let projectId: String
    let selected: String?
    let onPick: (String?) -> Void
    @State private var creating = false
    @State private var newName = ""

    var body: some View {
        let tasks = clockify.state.tasks[projectId] ?? []
        let current = tasks.first { $0.id == selected }
        Menu {
            Button("Sem task") { onPick(nil) }
            Divider()
            ForEach(tasks) { t in Button(t.name) { onPick(t.id) } }
            Divider()
            Button("Nova task…") { creating = true }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "checklist").font(.system(size: 10.5))
                Text(current?.name ?? "Task").lineLimit(1)
            }
            .font(.system(size: 12)).foregroundStyle(current == nil ? palette.muted : palette.text2)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .task(id: projectId) { _ = await clockify.tasks(for: projectId) }
        .popover(isPresented: $creating, arrowEdge: .bottom) {
            HStack(spacing: 8) {
                TextField("", text: $newName, prompt: Text("Nome da task")).textFieldStyle(.roundedBorder).frame(width: 180)
                    .onSubmit(create)
                PlainButton(title: "Criar", action: create).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(12)
            .environment(\.palette, palette)
        }
        .accessibilityLabel("Task: \(current?.name ?? "nenhuma")")
    }

    private func create() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        Task {
            if let task = await clockify.createTask(project: projectId, name: name) { onPick(task.id) }
            newName = ""
            creating = false
        }
    }
}
