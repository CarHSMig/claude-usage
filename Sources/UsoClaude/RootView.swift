import SwiftUI
import UsoClaudeCore

/// Ações da janela que dependem do app (diálogos, janela, menu).
struct WindowActions {
    var togglePin: () -> Void
    var activateHooks: () -> Void
    var settings: SettingsActions
}

/// Raiz da janela: escolhe o layout (Grafite com barra lateral, Relatório com abas, ou compacto) e a paleta.
struct RootView: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var store: UsageStore
    @ObservedObject var antigravity: AntigravityStore
    @ObservedObject var hours: HoursStore
    @ObservedObject var notes: NotesStore
    @ObservedObject var prefs: Preferences
    @ObservedObject var pin: PinState
    @ObservedObject var clockify: ClockifyStore
    let actions: WindowActions

    @State private var lastUpdate: Date?

    var body: some View {
        let palette = Palette.make(prefs.variant, dark: scheme == .dark)
        Group {
            if prefs.compact {
                CompactLayout(root: self)
            } else if prefs.variant == .graphite {
                GraphiteLayout(root: self)
            } else {
                ReportLayout(root: self)
            }
        }
        .foregroundStyle(palette.text)
        .background(DragArea(onClick: prefs.page == .overview || prefs.compact ? { refresh() } : nil))
        .background(palette.bg)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line2.opacity(0.6), lineWidth: 1))
        .environment(\.palette, palette)
        .environment(\.variant, prefs.variant)
        .onChange(of: store.refreshing) { _, now in if now.isEmpty { lastUpdate = Date() } }
    }

    func refresh() { Task { await store.refreshIfIdle() } }

    var updatedText: String {
        if !store.refreshing.isEmpty { return "Atualizando…" }
        return lastUpdate.map { "Atualizado às \(clockText($0))" } ?? "Atualizando…"
    }

    @ViewBuilder func page(_ page: Page) -> some View {
        switch page {
        case .overview: OverviewView(store: store, antigravity: antigravity, hours: hours, notes: notes, prefs: prefs)
        case .hours: HoursView(hours: hours, prefs: prefs, notes: notes, onActivateHooks: actions.activateHooks)
        case .notes: NotesView(notes: notes, hours: hours)
        case .clockify: ClockifyView(clockify: clockify, prefs: prefs)
        case .settings: SettingsView(prefs: prefs, hours: hours, pin: pin, clockify: clockify, actions: actions.settings)
        }
    }

    func subtitle(_ page: Page) -> String {
        switch page {
        case .overview:
            let n = store.columns.count
            return "\(n) \(n == 1 ? "conta" : "contas")"
        case .hours: return "por projeto e conta"
        case .notes: return "checklist do dia"
        case .clockify: return "tracker de horas"
        case .settings: return ""
        }
    }

    @ViewBuilder var windowButtons: some View {
        IconButton(symbol: "arrow.clockwise", label: "Atualizar todas as contas (⌘R)") { refresh() }
        IconButton(symbol: "arrow.down.right.and.arrow.up.left", label: "Modo compacto") { prefs.compact = true }
        IconButton(symbol: pin.isPinned ? "pin.fill" : "pin", label: pin.isPinned ? "Desafixar" : "Fixar na frente de todos os apps",
                   active: pin.isPinned, action: actions.togglePin)
    }
}

/// Marca do app: um medidor numa placa.
struct AppMark: View {
    @Environment(\.palette) private var palette
    var body: some View {
        Image(systemName: "gauge.with.dots.needle.33percent")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(palette.bg)
            .frame(width: 20, height: 20)
            .background(RoundedRectangle(cornerRadius: 5).fill(palette.text))
            .accessibilityHidden(true)
    }
}

// MARK: Grafite

private struct GraphiteLayout: View {
    @Environment(\.palette) private var palette
    let root: RootView

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(palette.line).frame(width: 1)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(root.prefs.page.title).font(.system(size: 15, weight: .semibold))
                    Text(root.subtitle(root.prefs.page)).font(.system(size: 12)).foregroundStyle(palette.muted)
                    Spacer()
                    root.windowButtons
                }
                .padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 10)
                Rectangle().fill(palette.line).frame(height: 1)
                root.page(root.prefs.page)
                    .padding(18)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            .frame(width: 476)
        }
        .frame(minHeight: 540)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                AppMark()
                Text("Uso Claude").font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 14)
            ForEach(Page.allCases) { page in NavItem(page: page, prefs: root.prefs, notes: root.notes) }
            Text("Contas").font(.system(size: 11, weight: .medium)).foregroundStyle(palette.muted)
                .padding(.horizontal, 8).padding(.top, 18).padding(.bottom, 6)
            ForEach(root.store.columns, id: \.first!.label) { group in
                let main = root.store.representative(of: group)
                HStack(spacing: 8) {
                    Dot(color: palette.series(root.prefs.accountColorIndex(group[0].label)))
                    Text(group.map(\.label).joined(separator: " + ")).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    if case .ok(let usage, _)? = root.store.states[main] {
                        Text("\(displayPercent(usage.session.utilization))%").dataFont(12, variant: .graphite)
                            .foregroundStyle(palette.muted)
                    } else {
                        Text("–").foregroundStyle(palette.muted)
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(palette.text2)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .help("Sessão usada")
            }
            Spacer(minLength: 16)
            Rectangle().fill(palette.line).frame(height: 1)
            HStack(spacing: 6) {
                Circle().fill(root.store.refreshing.isEmpty ? palette.ok : palette.warn).frame(width: 6, height: 6)
                Text(root.updatedText)
            }
            .font(.system(size: 11)).foregroundStyle(palette.muted)
            .padding(.horizontal, 8).padding(.top, 10)
        }
        .padding(.horizontal, 8).padding(.bottom, 12)
        .frame(width: 183, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(palette.side)
    }
}

private struct NavItem: View {
    @Environment(\.palette) private var palette
    let page: Page
    @ObservedObject var prefs: Preferences
    @ObservedObject var notes: NotesStore
    @State private var hover = false

    var body: some View {
        let on = prefs.page == page
        Button { prefs.page = page } label: {
            HStack(spacing: 9) {
                Image(systemName: page.symbol).font(.system(size: 13)).frame(width: 16)
                Text(page.title).font(.system(size: 13, weight: on ? .medium : .regular))
                Spacer()
                if page == .notes {
                    let pending = noteCounts(notes.lines).pending
                    if pending > 0 { Text("\(pending)").dataFont(11, variant: .graphite).foregroundStyle(palette.muted) }
                }
            }
            .foregroundStyle(on || hover ? palette.text : palette.text2)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(on || hover ? palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: Relatório

private struct ReportLayout: View {
    @Environment(\.palette) private var palette
    @Environment(\.variant) private var variant
    let root: RootView

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                AppMark()
                Text("Uso Claude").font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(root.updatedText.lowercased()).dataFont(11, variant: variant).foregroundStyle(palette.muted)
                root.windowButtons
            }
            .padding(.leading, 16).padding(.trailing, 10).padding(.top, 10)
            HStack(spacing: 18) {
                ForEach(Page.allCases) { page in
                    let on = root.prefs.page == page
                    Button { root.prefs.page = page } label: {
                        Text(page.shortTitle)
                            .font(.system(size: 13, weight: on ? .medium : .regular))
                            .foregroundStyle(on ? palette.text : palette.muted)
                            .padding(.vertical, 9)
                            .overlay(alignment: .bottom) { Rectangle().fill(on ? palette.text : .clear).frame(height: 1.5) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            Rectangle().fill(palette.line).frame(height: 1)
            root.page(root.prefs.page).padding(16)
        }
        .frame(width: 440)
    }
}

// MARK: Compacto

private struct CompactLayout: View {
    @Environment(\.palette) private var palette
    let root: RootView

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                AppMark()
                Text("Uso Claude").font(.system(size: 12.5, weight: .semibold))
                Spacer()
                IconButton(symbol: "arrow.clockwise", label: "Atualizar") { root.refresh() }
                IconButton(symbol: "arrow.up.left.and.arrow.down.right", label: "Expandir") { root.prefs.compact = false }
                IconButton(symbol: root.pin.isPinned ? "pin.fill" : "pin", label: root.pin.isPinned ? "Desafixar" : "Fixar na frente",
                           active: root.pin.isPinned, action: root.actions.togglePin)
            }
            .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6)
            Rectangle().fill(palette.line).frame(height: 1)
            OverviewView(store: root.store, antigravity: root.antigravity, hours: root.hours, notes: root.notes, prefs: root.prefs, compact: true)
                .padding(10)
        }
        .frame(width: 300)
    }
}
