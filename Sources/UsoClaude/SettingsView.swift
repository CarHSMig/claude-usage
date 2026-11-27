import AppKit
import ServiceManagement
import SwiftUI
import UsoClaudeCore

/// O que a aba Ajustes pede ao app (ações que abrem diálogos ou mexem fora da janela).
struct SettingsActions {
    var saveAccounts: ([Account]) -> Void
    var setHooks: (Bool) -> Void
    var sendTestAlert: () -> Void
    var resetZoom: () -> Void
    var togglePin: () -> Void
}

/// Uma conta em edição: guarda o texto como digitado (a pasta pode estar com `~`).
private struct DraftAccount: Identifiable, Equatable {
    let id = UUID()
    var label: String
    var directory: String
    /// Rótulo original, para levar a cor escolhida junto se o nome mudar.
    var original: String?
}

struct SettingsView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var prefs: Preferences
    @ObservedObject var hours: HoursStore
    @ObservedObject var pin: PinState
    let actions: SettingsActions

    @State private var drafts: [DraftAccount] = []
    @State private var editing: UUID?
    @State private var error: String?
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    private var home: String { NSHomeDirectory() }

    private var dirty: Bool {
        drafts.map { [$0.label, expand($0.directory)] } != Account.all.map { [$0.label, $0.directory] }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                accountsGroup
                projectsGroup
                alertsGroup
                hoursGroup
                shortcutsGroup
                windowGroup
            }
            .padding(.bottom, 4)
        }
        .frame(height: 500)
        .onAppear(perform: resetDrafts)
    }

    // MARK: Contas

    private var accountsGroup: some View {
        group("Contas do Claude Code",
              footer: "Cada conta é uma pasta de configuração do Claude Code. Ao salvar, o app grava o accounts.json e reabre.") {
            ForEach(Array(drafts.enumerated()), id: \.element.id) { index, draft in
                PanelRow(first: index == 0) {
                    Dot(color: palette.series(prefs.accountColorIndex(draft.original ?? draft.label)), size: 9)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(draft.label.isEmpty ? "sem nome" : draft.label).font(.system(size: 12.5, weight: .medium))
                        Text(draft.directory).font(.system(size: 11.5)).foregroundStyle(palette.muted)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button(editing == draft.id ? "Concluir" : "Editar") {
                        editing = editing == draft.id ? nil : draft.id
                    }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.accent)
                }
                if editing == draft.id { editor(index) }
            }
            PanelRow {
                Image(systemName: "plus").foregroundStyle(palette.muted).frame(width: 9)
                Button {
                    let draft = DraftAccount(label: "", directory: "~/.claude-")
                    drafts.append(draft)
                    editing = draft.id
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Adicionar conta…").font(.system(size: 12.5, weight: .medium))
                        Text("Uma pasta como ~/.claude-trabalho").font(.system(size: 11.5)).foregroundStyle(palette.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if dirty || error != nil {
                PanelRow {
                    if let error {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(palette.crit)
                        Text(error).font(.system(size: 12)).foregroundStyle(palette.crit)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Alterações não salvas").font(.system(size: 12)).foregroundStyle(palette.muted)
                    }
                    Spacer()
                    PlainButton(title: "Descartar", primary: false) { resetDrafts() }
                    PlainButton(title: "Salvar e reabrir") { save() }
                }
            }
        }
    }

    private func editor(_ index: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                field("Nome", text: $drafts[index].label, prompt: "trabalho")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pasta").font(.system(size: 11.5)).foregroundStyle(palette.muted)
                    HStack(spacing: 6) {
                        TextField("", text: $drafts[index].directory, prompt: Text("~/.claude-trabalho"))
                            .textFieldStyle(.roundedBorder)
                        PlainButton(title: "Escolher…", primary: false) { choose(index) }
                    }
                }
            }
            HStack(spacing: 8) {
                Text("Cor").font(.system(size: 11.5)).foregroundStyle(palette.muted)
                swatches(selected: prefs.accountColorIndex(drafts[index].original ?? drafts[index].label)) { color in
                    prefs.accountColors[drafts[index].original ?? drafts[index].label] = color
                }
                Spacer()
                tagPicker(Binding(get: { prefs.accountTagsRaw[drafts[index].original ?? drafts[index].label] ?? "" },
                                  set: { prefs.accountTagsRaw[drafts[index].original ?? drafts[index].label] = $0.isEmpty ? nil : $0 }))
                PlainButton(title: "Remover", primary: false, destructive: true) {
                    drafts.remove(at: index)
                    editing = nil
                }
                .disabled(drafts.count == 1)
                .help(drafts.count == 1 ? "É preciso ter pelo menos uma conta" : "Remover esta conta da lista (a pasta não é apagada)")
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 12).padding(.top, 2)
    }

    private func field(_ title: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11.5)).foregroundStyle(palette.muted)
            TextField("", text: text, prompt: Text(prompt)).textFieldStyle(.roundedBorder).frame(width: 130)
        }
    }

    private func choose(_ index: Int) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.directoryURL = URL(fileURLWithPath: home)
        panel.prompt = "Usar esta pasta"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        drafts[index].directory = shorten(url.path)
        if drafts[index].label.isEmpty {
            drafts[index].label = String(url.lastPathComponent.drop(while: { $0 == "." }))
        }
    }

    private func save() {
        let accounts = drafts.map { Account(label: $0.label.trimmingCharacters(in: .whitespaces), directory: expand($0.directory)) }
        do {
            _ = try AccountConfig.encode(accounts, home: home)
        } catch {
            self.error = "Não dá para salvar: " + ((error as? AccountConfigError)?.message ?? error.localizedDescription) + "."
            return
        }
        // A cor acompanha a conta renomeada.
        for draft in drafts {
            if let original = draft.original, original != draft.label, let color = prefs.accountColors[original] {
                prefs.accountColors[draft.label] = color
            }
        }
        error = nil
        actions.saveAccounts(accounts)
    }

    private func resetDrafts() {
        drafts = Account.all.map { DraftAccount(label: $0.label, directory: shorten($0.directory), original: $0.label) }
        editing = nil
        error = nil
    }

    private func shorten(_ path: String) -> String {
        path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    private func expand(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        let full = trimmed == "~" ? home : trimmed.hasPrefix("~/") ? home + trimmed.dropFirst(1) : trimmed
        return URL(fileURLWithPath: full).standardizedFileURL.path
    }

    // MARK: Projetos

    private var projectsGroup: some View {
        group("Projetos", footer: hours.listProjects.isEmpty ? "Os projetos aparecem aqui quando houver horas no período aberto em Horas."
                                : "Uso: trabalho ou pessoal, para o aviso de conta trocada. Meta: horas por semana, na visão Semana das Horas.") {
            ForEach(Array(hours.listProjects.prefix(12).enumerated()), id: \.element.id) { index, project in
                PanelRow(first: index == 0) {
                    Dot(color: palette.series(prefs.projectColorIndex(project.project)), size: 9, square: true)
                    Text(project.project).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    Spacer()
                    swatches(selected: prefs.projectColorIndex(project.project)) { prefs.projectColors[project.project] = $0 }
                    tagPicker(Binding(get: { prefs.projectTagsRaw[project.project] ?? "" },
                                      set: { prefs.projectTagsRaw[project.project] = $0.isEmpty ? nil : $0 }))
                    TextField("", value: budgetBinding(project.project), format: .number, prompt: Text("meta"))
                        .textFieldStyle(.roundedBorder).frame(width: 52).controlSize(.small)
                        .help("Meta semanal de horas (vazio = sem meta)")
                }
            }
        }
    }

    /// Uso trabalho/pessoal; vazio = sem rótulo (não entra no aviso de conta trocada).
    private func tagPicker(_ selection: Binding<String>) -> some View {
        Picker("", selection: selection) {
            Text("Uso: —").tag("")
            ForEach(UsageTag.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
        }
        .labelsHidden().fixedSize().controlSize(.small)
        .help("Trabalho ou pessoal: o app avisa quando um projeto usa uma conta do outro lado")
    }

    private func budgetBinding(_ project: String) -> Binding<Double?> {
        Binding(get: { prefs.projectBudgets[project] },
                set: { prefs.projectBudgets[project] = ($0 ?? 0) > 0 ? $0 : nil })
    }

    private func swatches(selected: Int, onPick: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<palette.series.count, id: \.self) { i in
                Button { onPick(i) } label: {
                    Circle().fill(palette.series(i)).frame(width: 15, height: 15)
                        .overlay(Circle().stroke(palette.text, lineWidth: selected == i ? 1.5 : 0).padding(-3))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cor \(i + 1)\(selected == i ? ", selecionada" : "")")
            }
        }
        .padding(.horizontal, 3)
    }

    // MARK: Avisos, horas e janela

    private var alertsGroup: some View {
        group("Avisos") {
            PanelRow(first: true) {
                label("Avisar ao passar de", "Sessão ou semana, por conta. A barra fica âmbar a partir daqui.")
                Slider(value: $prefs.alertThreshold, in: 50...95, step: 5).frame(width: 120)
                Text("\(Int(prefs.alertThreshold))%").font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .frame(width: 34, alignment: .trailing)
            }
            PanelRow {
                label("Avisar antes de esgotar", "Pela previsão no ritmo da última hora")
                Picker("", selection: $prefs.forecastAlertLead) {
                    Text("Desligado").tag(TimeInterval(0))
                    Text("15 min antes").tag(TimeInterval(900))
                    Text("30 min antes").tag(TimeInterval(1800))
                    Text("1 h antes").tag(TimeInterval(3600))
                }
                .labelsHidden().fixedSize().controlSize(.small)
            }
            PanelRow {
                label("Avisar quando um limite renovar", "Já indica a outra conta com folga")
                Toggle("", isOn: $prefs.notifyRenewals).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            PanelRow {
                label("Notificação de teste", "Confere a permissão de notificações do macOS")
                PlainButton(title: "Enviar", primary: false, action: actions.sendTestAlert)
            }
        }
    }

    private var hoursGroup: some View {
        group("Registro de horas") {
            PanelRow(first: true) {
                let active = hours.accounts.filter { hours.hooksActive[$0.label] == true }.count
                label("Hooks do Claude Code",
                      active == 0 ? "Desligados: só o histórico importado aparece" : "Ativos em \(active) de \(hours.accounts.count) contas")
                Toggle("", isOn: Binding(get: { hours.allHooksActive }, set: { actions.setHooks($0) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
        }
    }

    /// Caminho do CLI dentro do app instalado (fora do .app, o binário ao lado do executável).
    private var cliPath: String {
        Bundle.main.bundleURL.pathExtension == "app"
            ? Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/uso-claude").path
            : Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("UsoClaudeCLI").path
    }

    private var shortcutsGroup: some View {
        group("Atalhos e terminal",
              footer: "No app Atalhos, use a ação “Executar script de shell” com este comando. "
                + "Opções: --json (dados completos) e recomendada (só o nome da conta).") {
            PanelRow(first: true) {
                Text(cliPath).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(palette.text2)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                PlainButton(title: "Copiar", primary: false) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("\"\(cliPath)\"", forType: .string)
                }
            }
        }
    }

    private var windowGroup: some View {
        group("Janela") {
            PanelRow(first: true) {
                label("Estilo", prefs.variant == .graphite ? "Barra lateral e cores por conta" : "Abas, preto e branco, mais estreita")
                Segmented(options: UIVariant.allCases.map { ($0, $0.title) }, selection: $prefs.variant)
            }
            PanelRow {
                label("Aparência", nil)
                Segmented(options: AppearancePref.allCases.map { ($0, $0.title) }, selection: $prefs.appearance)
            }
            PanelRow {
                label("Barra de menus", "O que aparece ao lado do ícone, para a conta indicada")
                Picker("", selection: $prefs.menuBarDisplay) {
                    Text("Só o ícone").tag(MenuBarDisplay.icon)
                    Text("Sessão livre").tag(MenuBarDisplay.session)
                    Text("Sessão · semana").tag(MenuBarDisplay.sessionAndWeek)
                }
                .labelsHidden().fixedSize().controlSize(.small)
            }
            PanelRow {
                label("Mostrar/ocultar com ⌥⌘U",
                      prefs.hotKeyUnavailable ? "⌥⌘U já está em uso por outro app" : "Funciona com qualquer app em foco")
                Toggle("", isOn: $prefs.globalHotKey).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            PanelRow {
                label("Fixar na frente", "Em todos os apps e em todas as Mesas")
                Toggle("", isOn: Binding(get: { pin.isPinned }, set: { if $0 != pin.isPinned { actions.togglePin() } }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            PanelRow {
                label("Atualizar a cada", "Consultas mais frequentes podem ser pausadas pelo servidor")
                Picker("", selection: $prefs.refreshInterval) {
                    Text("90 segundos").tag(TimeInterval(90))
                    Text("150 segundos").tag(TimeInterval(150))
                    Text("5 minutos").tag(TimeInterval(300))
                }
                .labelsHidden().fixedSize().controlSize(.small)
            }
            PanelRow {
                label("Tamanho", "Arraste as bordas da janela para aumentar ou diminuir")
                PlainButton(title: "Tamanho original", primary: false, action: actions.resetZoom)
            }
            PanelRow {
                label("Abrir ao iniciar sessão", nil)
                Toggle("", isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            // Fora do .app (swift run) o registro falha; o interruptor volta ao estado real.
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func label(_ title: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(palette.text)
            if let detail {
                Text(detail).font(.system(size: 11.5)).foregroundStyle(palette.muted).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func group<Content: View>(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.text2).padding(.horizontal, 2)
            Panel { VStack(spacing: 0) { content() } }
            if let footer {
                Text(footer).font(.system(size: 11.5)).foregroundStyle(palette.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2)
            }
        }
    }
}
