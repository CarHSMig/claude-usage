import SwiftUI
import UsoClaudeCore

/// Seção "Antigravity" na Visão geral: um cartão por grupo de modelos com sessão (5 h) e semana.
struct AntigravitySection: View {
    @Environment(\.palette) private var palette
    @ObservedObject var antigravity: AntigravityStore
    @ObservedObject var prefs: Preferences
    let now: Date
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            header
            content
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Antigravity")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.text2)
            Spacer()
            if antigravity.refreshing {
                Tag(text: "Atualizando…")
            } else {
                switch antigravity.state {
                case .loading:
                    Tag(text: "Carregando")
                case .ok(_, let fetchedAt, true):
                    Tag(text: "Leitura das \(clockText(fetchedAt))", style: .warn)
                case .unavailable:
                    Tag(text: "Indisponível", style: .warn)
                case .ok(_, _, false), .notInstalled:
                    EmptyView()
                }
            }
        }
        .padding(.horizontal, 2)
    }

    @ViewBuilder private var content: some View {
        switch antigravity.state {
        case .loading:
            cardContainer {
                RoundedRectangle(cornerRadius: 6).fill(palette.surface2).frame(height: 44)
            }
        case .notInstalled:
            cardContainer {
                message("terminal", "Instale a CLI do Antigravity (agy) para ver as cotas.")
            }
        case .unavailable:
            cardContainer {
                message("exclamationmark.triangle", "Não foi possível ler as cotas.")
            }
            .overlay(DragArea(onClick: { Task { await antigravity.refresh() } }))
            .help("Clique para tentar atualizar as cotas do Antigravity")
        case .ok(let groups, _, let stale):
            if groups.isEmpty {
                cardContainer {
                    message("exclamationmark.triangle", "Não foi possível ler as cotas.")
                }
            } else {
                VStack(alignment: .leading, spacing: compact ? 8 : 10) {
                    ForEach(groups) { group in
                        AntigravityGroupCard(
                            group: group,
                            stale: stale,
                            refreshing: antigravity.refreshing,
                            threshold: prefs.alertThreshold,
                            now: now,
                            compact: compact,
                            onRefresh: { Task { await antigravity.refresh() } }
                        )
                    }
                }
            }
        }
    }

    private func cardContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: palette.radius).fill(palette.surface))
            .overlay(RoundedRectangle(cornerRadius: palette.radius).stroke(palette.line))
    }

    private func message(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(palette.muted)
            Text(text).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12))
    }
}

/// Cartão de um grupo de modelos do Antigravity, no mesmo formato do cartão de conta do Claude.
private struct AntigravityGroupCard: View {
    @Environment(\.palette) private var palette
    @Environment(\.variant) private var variant
    let group: AntigravityGroup
    let stale: Bool
    let refreshing: Bool
    let threshold: Double
    let now: Date
    let compact: Bool
    let onRefresh: () -> Void
    @State private var hover = false

    private var modelsText: String { group.models.joined(separator: ", ") }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            meters
        }
        .padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: palette.radius).fill(palette.surface))
        .overlay(RoundedRectangle(cornerRadius: palette.radius).stroke(hover ? palette.line2 : palette.line))
        .overlay(DragArea(onClick: onRefresh))
        .opacity(refreshing ? 0.6 : 1)
        .onHover { hover = $0 }
        .help(tooltip)
        .accessibilityElement(children: .combine)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                if !compact, !modelsText.isEmpty {
                    Text(modelsText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 6)
            if !stale, group.hasSession, group.usage.session.utilization >= 90 {
                Tag(text: "Sessão crítica", style: .crit)
            }
        }
    }

    private var meters: some View {
        let twoColumns = !compact && variant != .report && group.hasSession && group.hasWeekly
        let columns = twoColumns
            ? [GridItem(.flexible(), spacing: 18, alignment: .top), GridItem(.flexible(), alignment: .top)]
            : [GridItem(.flexible(), alignment: .top)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: compact ? 10 : 12) {
            if group.hasSession {
                meter("Sessão (5 h)", group.usage.session.utilization) {
                    Text("Renova \(sessionResetText(group.usage.session.resetsAt, now: now))")
                    Spacer()
                    if let resetsAt = group.usage.session.resetsAt {
                        Text(clockText(resetsAt))
                    }
                }
            }
            if group.hasWeekly {
                meter("Semana", group.usage.weekly.utilization) {
                    Text("Renova \(weeklyResetText(group.usage.weekly.resetsAt))")
                    Spacer()
                }
            }
        }
        .opacity(stale ? 0.5 : 1)
    }

    private func meter<Foot: View>(_ title: String, _ utilization: Double, @ViewBuilder foot: () -> Foot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(title).font(.system(size: 12)).foregroundStyle(palette.muted)
                Spacer()
                Text("\(displayPercent(utilization))").dataFont(compact ? 16 : 20, weight: .semibold, variant: variant)
                    .foregroundStyle(palette.text)
                Text("%").font(.system(size: 12)).foregroundStyle(palette.muted)
            }
            MeterBar(percent: utilization, threshold: threshold, projected: false)
            HStack(spacing: 4) { foot() }
                .font(.system(size: 11.5)).foregroundStyle(palette.muted)
                .lineLimit(1)
                .padding(.top, 2)
        }
    }

    private var tooltip: String {
        if modelsText.isEmpty {
            return "Clique para atualizar as cotas do Antigravity"
        }
        return "\(modelsText)\nClique para atualizar as cotas do Antigravity"
    }
}
