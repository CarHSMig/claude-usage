import SwiftUI
import UsoClaudeCore

/// Visão geral: o resumo da decisão, um cartão por conta (sessão e semana) e três atalhos.
struct OverviewView: View {
    @Environment(\.palette) private var palette
    @Environment(\.variant) private var variant
    @ObservedObject var store: UsageStore
    @ObservedObject var antigravity: AntigravityStore
    @ObservedObject var hours: HoursStore
    @ObservedObject var notes: NotesStore
    @ObservedObject var prefs: Preferences
    var compact = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: compact ? 8 : 10) {
                if !compact, let callout = callout(now: context.date) { callout }
                if !compact { mismatchNotice }
                ForEach(store.columns, id: \.first!.label) { group in
                    AccountCard(store: store, prefs: prefs, group: group, now: context.date, compact: compact)
                }
                if prefs.showAntigravity {
                    AntigravitySection(antigravity: antigravity, prefs: prefs, now: context.date, compact: compact)
                        .padding(.top, compact ? 2 : 4)
                }
                if !compact { stats.padding(.top, 4) }
            }
        }
    }

    /// Frase de decisão no topo: qual conta usar e, se for o caso, qual vai esgotar.
    private func callout(now: Date) -> AnyView? {
        guard let label = store.recommendedLabel, case .ok(let usage, _)? = store.states[label] else { return nil }
        let pick = store.columnName(containing: label)
        let freeSession = 100 - displayPercent(usage.session.utilization)
        let freeWeek = 100 - displayPercent(usage.weekly.utilization)
        let ending = store.columns.lazy.compactMap { group -> (String, Date)? in
            let main = store.representative(of: group)
            guard !group.contains(where: { $0.label == label }),
                  let date = store.sessionExhaustion(for: main, now: now) else { return nil }
            return (group.map(\.label).joined(separator: " + "), date)
        }.first
        var text: Text
        if let (name, date) = ending {
            text = Text("\(Text(name).bold()) deve esgotar a sessão por volta de \(Text(clockText(date)).bold()). ")
            text = Text("\(text)Use \(Text(pick).bold()), com \(Text("\(freeSession)%").bold()) livres.")
        } else {
            text = Text("Use \(Text(pick).bold()): \(Text("\(freeSession)%").bold()) da sessão e \(Text("\(freeWeek)%").bold()) da semana livres.")
        }
        return AnyView(
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: ending == nil ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(ending == nil ? palette.ok : palette.warn)
                text.foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12.5))
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: palette.radius).fill(palette.surface2))
            .overlay(RoundedRectangle(cornerRadius: palette.radius).stroke(palette.line))
            .padding(.bottom, 4)
        )
    }

    /// Projeto de um lado (trabalho/pessoal) usando conta do outro lado, hoje.
    @ViewBuilder private var mismatchNotice: some View {
        let isToday: Bool = {
            if case .day(let date) = hours.period { return hours.calendar.isDateInToday(date) }
            return false
        }()
        if isToday, let first = tagMismatches(hours.listProjects, accountTags: prefs.accountTags,
                                               projectTags: prefs.projectTags).first {
            HStack(spacing: 8) {
                Image(systemName: "arrow.left.arrow.right").foregroundStyle(palette.warn)
                Text("\(first.project) usou a conta \(first.account) hoje (\(formatHours(first.seconds)))")
                    .foregroundStyle(palette.text2)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 12).padding(.bottom, 2)
            .help("O projeto e a conta estão marcados com usos diferentes (trabalho/pessoal) em Ajustes.")
        }
    }

    private var stats: some View {
        let isToday: Bool = {
            if case .day(let date) = hours.period { return hours.calendar.isDateInToday(date) }
            return false
        }()
        let pending = noteCounts(notes.lines).pending
        return HStack(spacing: 0) {
            stat(isToday ? "Horas de IA hoje" : "Horas de IA no período",
                 hours.report.map { formatHours($0.total) } ?? "–", page: .hours, data: true)
            divider
            stat("Projeto mais ativo", hours.listProjects.first?.project ?? "–", page: .hours, data: false)
            divider
            stat("Notas pendentes", "\(pending)", page: .notes, data: true)
        }
        .background(RoundedRectangle(cornerRadius: palette.radius).fill(palette.surface))
        .overlay(RoundedRectangle(cornerRadius: palette.radius).stroke(palette.line))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var divider: some View { Rectangle().fill(palette.line).frame(width: 1) }

    private func stat(_ title: String, _ value: String, page: Page, data: Bool) -> some View {
        StatButton(title: title, value: value, data: data) { prefs.page = page }
    }
}

private struct StatButton: View {
    @Environment(\.palette) private var palette
    @Environment(\.variant) private var variant
    let title: String
    let value: String
    let data: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 11.5)).foregroundStyle(palette.muted)
                Group {
                    if data { Text(value).dataFont(variant == .report ? 15 : 17, weight: .semibold, variant: variant) }
                    else { Text(value).font(.system(size: variant == .report ? 15 : 17, weight: .semibold)) }
                }
                .foregroundStyle(palette.text)
                .lineLimit(1).truncationMode(.tail)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hover ? palette.hover : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Cartão de uma conta (ou de várias pastas no mesmo login): cabeçalho, etiquetas de estado e as duas barras.
private struct AccountCard: View {
    @Environment(\.palette) private var palette
    @Environment(\.variant) private var variant
    @ObservedObject var store: UsageStore
    @ObservedObject var prefs: Preferences
    let group: [Account]
    let now: Date
    let compact: Bool
    @State private var hover = false

    private var labels: [String] { group.map(\.label) }
    private var main: String { store.representative(of: group) }
    private var state: AccountState { store.states[main] ?? .loading }
    private var name: String { labels.joined(separator: " + ") }
    private var isRecommended: Bool { store.recommendedLabel.map(labels.contains) ?? false }
    private var refreshing: Bool { !store.refreshing.isDisjoint(with: labels) }
    private var pausedUntil: Date? { store.rateLimitedUntil[main].flatMap { $0 > now ? $0 : nil } }
    private var exhaustion: Date? { store.sessionExhaustion(for: main, now: now) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            content
        }
        .padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: palette.radius).fill(palette.surface))
        .overlay(RoundedRectangle(cornerRadius: palette.radius).stroke(hover ? palette.line2 : palette.line))
        .overlay(DragArea(onClick: { Task { await store.refreshIfIdle(accounts: labels) } },
                          menu: { AccountLauncher.menu(for: group.first { $0.label == main } ?? group[0]) }))
        .opacity(refreshing ? 0.6 : 1)
        .onHover { hover = $0 }
        .help(tooltip)
        .accessibilityElement(children: .combine)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Dot(color: palette.series(prefs.accountColorIndex(labels[0])))
            Text(name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(palette.text).lineLimit(1)
            if !compact, let identity = store.identities[main] {
                Text(identity.summary).font(.system(size: 12)).foregroundStyle(palette.muted)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 6)
            tags
        }
    }

    @ViewBuilder private var tags: some View {
        HStack(spacing: 6) {
            if isRecommended { Tag(text: "Indicada", style: .ok) }
            switch state {
            case .ok(let usage, let stale):
                if stale { Tag(text: pausedUntil == nil ? "Leitura antiga" : "Pausada até \(clockText(pausedUntil!))", style: .warn) }
                else if usage.session.utilization >= 90 { Tag(text: "Sessão crítica", style: .crit) }
            case .loading: Tag(text: "Carregando")
            case .unavailable: Tag(text: pausedUntil == nil ? "Sem conexão" : "Pausada até \(clockText(pausedUntil!))", style: .warn)
            case .loginExpired: Tag(text: "Login expirado", style: .crit)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .loading:
            RoundedRectangle(cornerRadius: 6).fill(palette.surface2).frame(height: 44)
        case .unavailable:
            message(pausedUntil == nil ? "wifi.slash" : "clock",
                    pausedUntil.map { "O servidor pausou as consultas desta conta. Volto a consultar às \(clockText($0))." }
                    ?? "Sem conexão. Tento de novo na próxima atualização.")
        case .loginExpired:
            message("exclamationmark.triangle", "O login expirou. Abra o Claude Code com esta pasta para entrar de novo.")
        case .ok(let usage, let stale):
            let columns = compact || variant == .report
                ? [GridItem(.flexible(), alignment: .top)]
                : [GridItem(.flexible(), spacing: 18, alignment: .top), GridItem(.flexible(), alignment: .top)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: compact ? 10 : 12) {
                meter("Sessão (5 h)", usage.session.utilization, projected: exhaustion != nil && !stale,
                      trail: compact ? [] : store.sessionSamples(for: main), trailReset: usage.session.resetsAt) {
                    if let exhaustion, !stale {
                        Text("Esgota ~\(clockText(exhaustion))").foregroundStyle(palette.crit).fontWeight(.medium)
                        Spacer()
                        Text("renova \(resetClock(usage.session.resetsAt))")
                    } else {
                        Text("Renova \(sessionResetText(usage.session.resetsAt, now: now))")
                        Spacer()
                        Text(resetClock(usage.session.resetsAt))
                    }
                }
                meter("Semana", usage.weekly.utilization, projected: false, trail: []) {
                    Text("Renova \(weeklyResetText(usage.weekly.resetsAt))")
                    Spacer()
                }
            }
            .opacity(stale ? 0.5 : 1)
        }
    }

    private func resetClock(_ date: Date?) -> String { date.map { clockText($0) } ?? "—" }

    private func meter<Foot: View>(_ title: String, _ utilization: Double, projected: Bool, trail: [UsageSample],
                                   trailReset: Date? = nil,
                                   @ViewBuilder foot: () -> Foot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(title).font(.system(size: 12)).foregroundStyle(palette.muted)
                Spacer()
                Text("\(displayPercent(utilization))").dataFont(compact ? 16 : 20, weight: .semibold, variant: variant)
                    .foregroundStyle(palette.text)
                Text("%").font(.system(size: 12)).foregroundStyle(palette.muted)
            }
            MeterBar(percent: utilization, threshold: prefs.alertThreshold, projected: projected)
            HStack(spacing: 4) { foot() }
                .font(.system(size: 11.5)).foregroundStyle(palette.muted)
                .lineLimit(1)
                .padding(.top, 2)
            if trail.count >= 2 { UsageTrail(samples: trail, resetsAt: trailReset, now: now).padding(.top, 2) }
        }
    }

    private func message(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(palette.muted)
            Text(text).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12))
    }

    private var tooltip: String {
        var lines = ["Clique para atualizar \(name) · botão direito para usar esta conta no Terminal"]
        if labels.count > 1 {
            lines.append("As pastas \(labels.joined(separator: " e ")) estão no mesmo login do Claude: o uso é um só.")
        }
        return lines.joined(separator: "\n")
    }
}
