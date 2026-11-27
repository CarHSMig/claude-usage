import AppKit
import SwiftUI
import UniformTypeIdentifiers
import UsoClaudeCore

/// Horas de IA: período, total, gráfico por conta e tabela de projetos (com as sessões de cada um).
struct HoursView: View {
    @Environment(\.palette) private var palette
    @Environment(\.variant) private var variant
    @ObservedObject var hours: HoursStore
    @ObservedObject var prefs: Preferences
    @ObservedObject var notes: NotesStore
    let onActivateHooks: () -> Void

    @AppStorage("hoursPeriodKind") private var kindRaw = HoursStore.PeriodKind.day.rawValue
    @State private var customFrom = Calendar.current.date(byAdding: .day, value: -6, to: Date())!
    @State private var customTo = Date()
    @State private var expanded: Set<String> = []
    @State private var selectedHours: Set<Int> = []
    @AppStorage("hoursHeatmapOpen") private var heatmapOpen = true
    @State private var sort: (key: SortKey, ascending: Bool) = (.hours, false)

    enum SortKey { case name, sessions, hours }

    private var kind: HoursStore.PeriodKind { HoursStore.PeriodKind(rawValue: kindRaw) ?? .day }
    private var labels: [String] { hours.accounts.map(\.label) }
    /// Coluna "Por conta": mais estreita no Relatório, para o nome do projeto caber.
    private var barWidth: CGFloat { variant == .report ? 96 : 150 }

    @State private var contentHeight: CGFloat = 400

    var body: some View {
        // A página cresce com o conteúdo até 640 pt; daí em diante rola, para a janela não passar da tela.
        ScrollView {
            content.onGeometryChange(for: CGFloat.self, of: \.size.height) { contentHeight = $0 }
        }
        .scrollIndicators(.automatic)
        .frame(height: min(contentHeight, 640))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar.padding(.bottom, 14)
            if let report = hours.report {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(formatHours(report.total)).dataFont(26, weight: .semibold, variant: variant)
                        .foregroundStyle(palette.text)
                    Text(subtitle(report)).font(.system(size: 12)).foregroundStyle(palette.muted)
                    Spacer(minLength: 4)
                    if let previous = hours.previousReport, kind != .custom || previous.total > 0 {
                        Text("\(comparisonText(percentChange(report.total, previous.total))) \(previousLabel)")
                            .font(.system(size: 12)).foregroundStyle(palette.muted)
                            .help("Período anterior até o mesmo ponto: \(formatHours(previous.total))")
                    }
                }
                chartBox(report).padding(.top, 10)
                table(hours.listProjects).padding(.top, 14)
                HStack {
                    Spacer()
                    Button { export(report) } label: {
                        Label("Exportar CSV…", systemImage: "square.and.arrow.up").font(.system(size: 12))
                    }
                    .buttonStyle(.plain).foregroundStyle(palette.accent)
                    .disabled(report.projects.isEmpty)
                }
                .padding(.top, 8)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 30)
            }
            if !hours.yearBuckets.isEmpty { heatmapSection.padding(.top, 14) }
            if hours.importing {
                Text("Importando histórico…").font(.system(size: 11.5)).foregroundStyle(palette.muted).padding(.top, 8)
            }
            if !hours.allHooksActive { hooksNotice.padding(.top, 12) }
        }
        .onAppear(perform: restorePeriod)
        .onChange(of: hours.period) { selectedHours = [] }
    }

    // MARK: Barra de período

    private var toolbar: some View {
        HStack(spacing: 8) {
            Segmented(options: [(HoursStore.PeriodKind.day, "Dia"), (.week, "Semana"), (.month, "Mês"), (.custom, "Período")],
                      selection: Binding(get: { kind }, set: select))
            Spacer(minLength: 8)
            if kind == .custom {
                DatePicker("", selection: $customFrom, in: ...customTo, displayedComponents: .date).labelsHidden()
                Text("até").font(.system(size: 12)).foregroundStyle(palette.muted)
                DatePicker("", selection: $customTo, in: customFrom..., displayedComponents: .date).labelsHidden()
            } else {
                IconButton(symbol: "chevron.left", label: "Período anterior", size: 24) {
                    hours.period = hours.period.previous(calendar: hours.calendar)
                }
                Text(hours.period.title(calendar: hours.calendar))
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(palette.text).lineLimit(1)
                IconButton(symbol: "chevron.right", label: "Próximo período", size: 24) {
                    hours.period = hours.period.next(calendar: hours.calendar)
                }
            }
        }
        .controlSize(.small)
        .onChange(of: customFrom) { hours.period = .custom(customFrom, customTo) }
        .onChange(of: customTo) { hours.period = .custom(customFrom, customTo) }
    }

    private func restorePeriod() {
        switch hours.period {
        case .custom(let from, let to):
            customFrom = from
            customTo = to
            if kind != .custom { select(kind) }
        case .day: if kind != .day { select(kind) }
        case .week: if kind != .week { select(kind) }
        case .month: if kind != .month { select(kind) }
        }
    }

    private func select(_ newKind: HoursStore.PeriodKind) {
        kindRaw = newKind.rawValue
        let now = Date()
        switch newKind {
        case .day: hours.period = .day(now)
        case .week: hours.period = .week(now)
        case .month: hours.period = .month(now)
        case .custom: hours.period = .custom(customFrom, customTo)
        }
    }

    private var previousLabel: String {
        switch kind {
        case .day: "vs. dia anterior"
        case .week: "vs. semana anterior"
        case .month: "vs. mês anterior"
        case .custom: "vs. período anterior"
        }
    }

    private func subtitle(_ report: HoursReport) -> String {
        switch kind {
        case .day: "de IA executando · 00:00–23:59"
        case .custom: "de IA executando · média de \(formatHours(report.averagePerDay)) por dia"
        default: "de IA executando no período"
        }
    }

    // MARK: Mapa de calor

    private var heatmapSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { heatmapOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(heatmapOpen ? 90 : 0))
                    Text("Últimos 12 meses").font(.system(size: 12, weight: .semibold))
                    Spacer()
                }
                .foregroundStyle(palette.text2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if heatmapOpen {
                HeatmapView(buckets: hours.yearBuckets, calendar: hours.calendar) { day in
                    kindRaw = HoursStore.PeriodKind.day.rawValue
                    hours.period = .day(day)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: palette.radius).stroke(palette.line))
    }

    // MARK: Gráfico

    private func chartBox(_ report: HoursReport) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HoursChart(buckets: report.buckets, accounts: labels, hourly: kind == .day,
                       selected: kind == .day ? selectedHours : [],
                       color: { palette.series(prefs.accountColorIndex($0)) }) { index in
                if kind == .day {
                    if selectedHours.remove(index) == nil { selectedHours.insert(index) }
                } else if report.buckets.indices.contains(index) {
                    kindRaw = HoursStore.PeriodKind.day.rawValue
                    hours.period = .day(report.buckets[index].start)
                }
            }
            if kind == .day, !selectedHours.isEmpty { selectionLine(report).padding(.top, 10) }
            legend.padding(.top, 10)
        }
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 10)
        .background(RoundedRectangle(cornerRadius: palette.radius).stroke(palette.line))
    }

    private func selectionLine(_ report: HoursReport) -> some View {
        let sum = selectionSummary(report.buckets, selected: selectedHours)
        let parts = labels.compactMap { label in sum.byAccount[label].flatMap { $0 > 0 ? "\(label) \(formatHoursShort($0))" : nil } }
        let count = selectedHours.count
        return HStack(spacing: 8) {
            Text(formatHours(sum.total)).dataFont(12, weight: .semibold, variant: variant).foregroundStyle(palette.text)
            Text("\(count) \(count == 1 ? "hora selecionada" : "horas selecionadas") · \(parts.joined(separator: " · "))")
                .font(.system(size: 12)).foregroundStyle(palette.muted).lineLimit(1)
            Spacer(minLength: 0)
            IconButton(symbol: "xmark", label: "Limpar seleção", size: 22) { selectedHours = [] }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(palette.accentSoft))
    }

    /// Legenda que filtra: clicar numa conta mostra só ela (clicar de novo tira).
    private var legend: some View {
        HStack(spacing: 14) {
            ForEach(labels, id: \.self) { label in
                Button { hours.filter.toggleAccount(label) } label: {
                    HStack(spacing: 6) {
                        Dot(color: palette.series(prefs.accountColorIndex(label)))
                        Text(label)
                    }
                    .opacity(hours.filter.accounts.isEmpty || hours.filter.accounts.contains(label) ? 1 : 0.35)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Filtrar por \(label)")
            }
            Spacer(minLength: 0)
            if !hours.filter.isEmpty {
                Button("Limpar filtros") { hours.filter = ReportFilter() }
                    .buttonStyle(.plain).foregroundStyle(palette.accent)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(palette.text2)
    }

    // MARK: Tabela de projetos

    private func sorted(_ projects: [ProjectRow]) -> [ProjectRow] {
        projects.sorted { a, b in
            let result: Bool = switch sort.key {
            case .name: a.project.localizedCaseInsensitiveCompare(b.project) == .orderedAscending
            case .sessions: a.sessions.count < b.sessions.count
            case .hours: a.total < b.total
            }
            return sort.ascending ? result : !result
        }
    }

    private func table(_ projects: [ProjectRow]) -> some View {
        let rows = sorted(projects)
        let maxTotal = rows.map(\.total).max() ?? 1
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                header("Projeto", .name).frame(maxWidth: .infinity, alignment: .leading)
                Text("Por conta").frame(width: barWidth, alignment: .leading)
                header("Sessões", .sessions).frame(width: 54, alignment: .trailing)
                header("Horas", .hours).frame(width: 62, alignment: .trailing)
            }
            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(palette.muted)
            .padding(.horizontal, 8).padding(.vertical, 6)
            Rectangle().fill(palette.line).frame(height: 1)
            VStack(spacing: 0) {
                ForEach(rows) { project in
                    projectRow(project, maxTotal: maxTotal)
                    if expanded.contains(project.project) {
                        ForEach(project.sessions) { session in sessionRow(session) }
                    }
                }
                if rows.isEmpty {
                    Text("Nenhuma hora de IA neste período.")
                        .font(.system(size: 12.5)).foregroundStyle(palette.muted)
                        .frame(maxWidth: .infinity).padding(.vertical, 22)
                }
            }
        }
    }

    private func header(_ title: String, _ key: SortKey) -> some View {
        Button {
            sort = sort.key == key ? (key, !sort.ascending) : (key, key == .name)
        } label: {
            HStack(spacing: 2) {
                Text(title)
                if sort.key == key { Image(systemName: sort.ascending ? "arrow.up" : "arrow.down").font(.system(size: 9, weight: .semibold)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ordenar por \(title.lowercased())")
    }

    private func projectRow(_ project: ProjectRow, maxTotal: TimeInterval) -> some View {
        let open = expanded.contains(project.project)
        let filtered = hours.filter.projects
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    if open { expanded.remove(project.project) } else { expanded.insert(project.project) }
                } label: {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .foregroundStyle(palette.muted)
                        .frame(width: 14, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(open ? "Fechar sessões" : "Abrir sessões")
                Button { hours.filter.toggleProject(project.project) } label: {
                    HStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Dot(color: palette.series(prefs.projectColorIndex(project.project)), size: 8, square: true)
                            Text(project.project).font(.system(size: 12.5, weight: .medium)).foregroundStyle(palette.text)
                                .lineLimit(1).truncationMode(.tail)
                            if let tagged = noteTags(notes.lines)[project.project.lowercased()] {
                                Text("\(tagged.count) \(tagged.count == 1 ? "nota" : "notas")")
                                    .font(.system(size: 11)).foregroundStyle(palette.muted)
                                    .help(tagged.map { "• " + $0.text }.joined(separator: "\n"))
                                    .fixedSize()
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        stackedBar(project.byAccount, scale: project.total / max(maxTotal, 1)).frame(width: barWidth)
                        Text("\(project.sessions.count)").dataFont(12.5, variant: variant).frame(width: 54, alignment: .trailing)
                        hoursCell(project)
                    }
                    .foregroundStyle(palette.text)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(rowHelp(project))
            }
            .padding(.horizontal, 8).frame(height: 36)
            .opacity(filtered.isEmpty || filtered.contains(project.project) ? 1 : 0.4)
            Rectangle().fill(palette.line).frame(height: 1)
        }
    }

    /// Salva as sessões do período (com o filtro atual) num CSV escolhido pelo usuário.
    private func export(_ report: HoursReport) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        let slug = hours.period.title(calendar: hours.calendar)
            .folding(options: .diacriticInsensitive, locale: nil)
            .map { $0.isLetter || $0.isNumber ? $0 : "-" }
        panel.nameFieldStringValue = "uso-claude-\(String(slug)).csv"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let csv = csvReport(report, titles: hours.sessionTitles, calendar: hours.calendar)
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Não foi possível salvar o CSV"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    /// Horas do projeto; na visão Semana com meta, "3h/20h" em âmbar se a meta deve estourar e vermelho se estourou.
    @ViewBuilder private func hoursCell(_ project: ProjectRow) -> some View {
        if kind == .week, let budget = prefs.projectBudgets[project.project], budget > 0 {
            // Semana já encerrada conta como inteira: só "estourada", sem projeção pelo ritmo da semana atual.
            let weekRange = hours.period.range(calendar: hours.calendar)
            let status = budgetStatus(used: project.total, weeklyBudget: budget * 3600,
                                      elapsedFraction: periodElapsedFraction(start: weekRange.start, end: weekRange.end, now: Date()))
            HStack(spacing: 0) {
                Text(formatHoursShort(project.total)).dataFont(12.5, weight: .medium, variant: variant)
                Text("/\(Int(budget))h").dataFont(11, variant: variant).foregroundStyle(palette.muted)
            }
            .foregroundStyle(status.fraction >= 1 ? palette.crit : status.projectedOver ? palette.warn : palette.text)
            .frame(width: 62, alignment: .trailing)
            .help(status.fraction >= 1 ? "Meta semanal estourada" : status.projectedOver ? "No ritmo da semana, a meta vai estourar" : "Dentro da meta semanal")
        } else {
            Text(formatHoursShort(project.total)).dataFont(12.5, weight: .medium, variant: variant)
                .frame(width: 62, alignment: .trailing)
        }
    }

    private func rowHelp(_ project: ProjectRow) -> String {
        let action = hours.filter.projects.contains(project.project) ? "Clique para tirar do filtro" : "Clique para filtrar por \(project.project)"
        guard let previous = hours.previousReport else { return action }
        let before = previous.projects.first { $0.project == project.project }?.total ?? 0
        return "\(action)\nPeríodo anterior: \(formatHours(before)) (\(comparisonText(percentChange(project.total, before))))"
    }

    private func stackedBar(_ byAccount: [String: TimeInterval], scale: Double) -> some View {
        GeometryReader { geo in
            let total = max(byAccount.values.reduce(0, +), 1)
            HStack(spacing: 0) {
                ForEach(labels, id: \.self) { label in
                    if let s = byAccount[label], s > 0 {
                        Rectangle().fill(palette.series(prefs.accountColorIndex(label)))
                            .frame(width: geo.size.width * scale * s / total)
                    }
                }
                Spacer(minLength: 0)
            }
            .background(palette.track)
            .clipShape(RoundedRectangle(cornerRadius: 2))
        }
        .frame(height: 6)
    }

    private func sessionRow(_ session: SessionRow) -> some View {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm dd/MM"
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(hours.sessionTitles[session.sessionId] ?? "sem título").lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 22)
                HStack(spacing: 6) {
                    Dot(color: palette.series(prefs.accountColorIndex(session.account)))
                    Text(session.account).lineLimit(1)
                }
                .frame(width: barWidth, alignment: .leading)
                Text(formatter.string(from: session.start)).dataFont(12, variant: variant).frame(width: 64, alignment: .trailing)
                Text(formatHoursShort(session.seconds)).dataFont(12, variant: variant).frame(width: 52, alignment: .trailing)
            }
            .font(.system(size: 12)).foregroundStyle(palette.text2)
            .padding(.horizontal, 8).frame(height: 30)
            .background(palette.surface2)
            Rectangle().fill(palette.line).frame(height: 1)
        }
    }

    private var hooksNotice: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(palette.warn)
            Text("Registro de horas desligado. Só o histórico importado aparece.")
                .font(.system(size: 12.5)).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            PlainButton(title: "Ativar", action: onActivateHooks)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: palette.radius).stroke(palette.line))
    }
}
