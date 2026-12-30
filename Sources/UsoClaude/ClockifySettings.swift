import SwiftUI
import UsoClaudeCore

/// Título e explicação de uma linha dos Ajustes.
struct SettingsLabel: View {
    @Environment(\.palette) private var palette
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(palette.text)
            if let detail {
                Text(detail).font(.system(size: 11.5)).foregroundStyle(palette.muted).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Grupo dos Ajustes: título, painel com as linhas e nota de rodapé.
struct SettingsGroup<Content: View>: View {
    @Environment(\.palette) private var palette
    let title: String
    var footer: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.text2).padding(.horizontal, 2)
            Panel { VStack(spacing: 0) { content } }
            if let footer {
                Text(footer).font(.system(size: 11.5)).foregroundStyle(palette.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2)
            }
        }
    }
}

/// "08:00" a partir de minutos desde a meia-noite.
func minuteText(_ minute: Int) -> String { String(format: "%02d:%02d", (minute / 60) % 24, minute % 60) }

/// Ajustes › Clockify: chave, workspace, início automático, repositório → projeto e etiquetas por horário.
struct ClockifySettingsGroup: View {
    @Environment(\.palette) private var palette
    @ObservedObject var clockify: ClockifyStore
    let hooksActive: Bool
    let activateHooks: () -> Void

    @State private var keyDraft = ""
    @State private var status: String?
    @State private var overlapWarning: String?

    private var config: ClockifyConfig { clockify.state.config }

    var body: some View {
        SettingsGroup(title: "Clockify", footer: footer) {
            keyRow
            if clockify.isConfigured {
                workspaceRow
                autoRows
                reposRows
            }
        }
        if clockify.isConfigured, !mappedProjects.isEmpty {
            SettingsGroup(title: "Etiquetas por horário",
                          footer: overlapWarning ?? "Entradas que atravessam faixas são divididas, uma por faixa. Horários em passos de 15 min.") {
                ForEach(Array(mappedProjects.enumerated()), id: \.element.id) { index, project in
                    windowsEditor(project, first: index == 0)
                }
            }
        }
    }

    private var footer: String {
        var parts = ["Plano gratuito: \(clockify.requestsUsed) de \(clockify.requestLimit) pedidos na última hora."]
        if let message = clockify.message { parts.insert(message, at: 0) }
        return parts.joined(separator: " ")
    }

    // MARK: Conexão

    @ViewBuilder private var keyRow: some View {
        PanelRow(first: true) {
            if clockify.isConfigured {
                SettingsLabel(title: "Conectado como \(config.userName ?? "—")",
                              detail: "Chave da API guardada no Keychain")
                PlainButton(title: "Remover chave", primary: false, destructive: true) {
                    KeychainSecret.clockify.delete()
                    clockify.disconnect()
                    status = nil
                }
            } else {
                SettingsLabel(title: "Chave da API",
                              detail: status ?? "No Clockify: Preferências › Avançado › Gerenciar chaves de API")
                SecureField("", text: $keyDraft, prompt: Text("chave"))
                    .textFieldStyle(.roundedBorder).frame(width: 150).controlSize(.small)
                PlainButton(title: clockify.busy ? "Testando…" : "Salvar e testar") { connect() }
                    .disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty || clockify.busy)
            }
        }
    }

    private func connect() {
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        do { try KeychainSecret.clockify.save(key) } catch {
            status = "Não foi possível guardar a chave no Keychain"
            return
        }
        Task {
            switch await clockify.testConnection() {
            case .success:
                keyDraft = ""
                status = nil
            case .failure:
                status = clockify.message ?? "Não foi possível conectar"
                KeychainSecret.clockify.delete()
            }
        }
    }

    private var workspaceRow: some View {
        PanelRow {
            SettingsLabel(title: "Workspace", detail: nil)
            Picker("", selection: Binding(get: { config.workspaceId ?? "" },
                                          set: { id in clockify.updateConfig { $0.workspaceId = id } })) {
                ForEach(clockify.state.workspaces) { Text($0.name).tag($0.id) }
                if clockify.state.workspaces.isEmpty, let id = config.workspaceId { Text("Atual").tag(id) }
            }
            .labelsHidden().fixedSize().controlSize(.small)
            PlainButton(title: "Atualizar listas", primary: false) { Task { await clockify.refreshLists(force: true) } }
        }
    }

    // MARK: Início automático

    @ViewBuilder private var autoRows: some View {
        PanelRow {
            SettingsLabel(title: "Perguntar ao começar a trabalhar",
                          detail: hooksActive ? "Um aviso no canto da tela; nada é marcado sem você confirmar"
                                              : "Precisa do registro de horas (hooks) ativo")
            if !hooksActive {
                PlainButton(title: "Ativar hooks", primary: false, action: activateHooks)
            }
            Toggle("", isOn: Binding(get: { config.askOnPrompt }, set: { on in clockify.updateConfig { $0.askOnPrompt = on } }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
        }
        PanelRow {
            SettingsLabel(title: "Parar depois de", detail: "Sem atividade do Claude no projeto; o fim fica na última atividade")
            Stepper(value: Binding(get: { config.idleLimit }, set: { v in clockify.updateConfig { $0.idleLimit = v } }),
                    in: 900...14400, step: 900) {
                Text(formatHoursShort(config.idleLimit)).font(.system(size: 12.5, weight: .medium).monospacedDigit())
            }
            .controlSize(.small).fixedSize()
        }
        ForEach(config.mutedRepos, id: \.self) { repo in
            PanelRow {
                SettingsLabel(title: repo, detail: "Sem aviso neste projeto")
                PlainButton(title: "Voltar a perguntar", primary: false) { clockify.unmuteRepo(repo) }
            }
        }
    }

    // MARK: Repositório → projeto

    @ViewBuilder private var reposRows: some View {
        let repos = clockify.knownRepos()
        PanelRow {
            SettingsLabel(title: "Repositório → projeto",
                          detail: repos.isEmpty ? "Os repositórios aparecem aqui depois do primeiro uso do Claude neles"
                                                : "Projeto sugerido no aviso de nova task daquele repositório")
        }
        ForEach(repos, id: \.self) { repo in
            PanelRow {
                Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(palette.muted).accessibilityHidden(true)
                Text(repo).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Picker("", selection: Binding(get: { config.projectForRepo[repo] ?? "" },
                                              set: { id in clockify.updateConfig { $0.projectForRepo[repo] = id.isEmpty ? nil : id } })) {
                    Text("Sem projeto").tag("")
                    ForEach(clockify.state.projects) { Text($0.name).tag($0.id) }
                }
                .labelsHidden().frame(maxWidth: 170).controlSize(.small)
                .accessibilityLabel("Projeto do Clockify para \(repo)")
            }
        }
    }

    // MARK: Faixas de etiqueta

    private var mappedProjects: [CKProject] {
        let ids = Set(config.projectForRepo.values).union(config.windows.keys)
        return clockify.state.projects.filter { ids.contains($0.id) }
    }

    private func windowsEditor(_ project: CKProject, first: Bool) -> some View {
        let windows = config.windows[project.id] ?? []
        return VStack(spacing: 0) {
            PanelRow(first: first) {
                Text(project.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Spacer()
                PlainButton(title: "Adicionar faixa", primary: false) {
                    let start = windows.map(\.endMinute).max() ?? 8 * 60
                    let new = TagWindow(startMinute: start % 1440, endMinute: (start + 120) % 1440,
                                        tagId: clockify.state.tags.first?.id ?? "")
                    apply(project.id, windows + [new])
                }
                .disabled(clockify.state.tags.isEmpty)
            }
            ForEach(windows) { window in
                PanelRow { windowRow(project.id, window, all: windows) }
            }
        }
    }

    private func windowRow(_ projectId: String, _ window: TagWindow, all: [TagWindow]) -> some View {
        func update(_ change: (inout TagWindow) -> Void) {
            var w = window
            change(&w)
            apply(projectId, all.map { $0.id == w.id ? w : $0 })
        }
        return HStack(spacing: 8) {
            quarterPicker(window.startMinute) { m in update { $0.startMinute = m } }
            Text("–").foregroundStyle(palette.muted)
            quarterPicker(window.endMinute) { m in update { $0.endMinute = m } }
            HStack(spacing: 2) {
                ForEach(Array(zip([2, 3, 4, 5, 6, 7, 1], ["S", "T", "Q", "Q", "S", "S", "D"])), id: \.0) { day, letter in
                    let on = window.weekdays.contains(day)
                    Button {
                        update { if on { $0.weekdays.remove(day) } else { $0.weekdays.insert(day) } }
                    } label: {
                        Text(letter).font(.system(size: 11, weight: .medium))
                            .foregroundStyle(on ? palette.bg : palette.muted)
                            .frame(width: 18, height: 20)
                            .background(RoundedRectangle(cornerRadius: 4).fill(on ? palette.text : palette.surface2))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1] + (on ? ", marcado" : ""))
                }
            }
            Picker("", selection: Binding(get: { window.tagId }, set: { id in update { $0.tagId = id } })) {
                ForEach(clockify.state.tags) { Text($0.name).tag($0.id) }
            }
            .labelsHidden().frame(maxWidth: 120).controlSize(.small)
            Spacer(minLength: 0)
            IconButton(symbol: "minus.circle", label: "Remover faixa", size: 24) {
                apply(projectId, all.filter { $0.id != window.id })
            }
        }
    }

    private func quarterPicker(_ minute: Int, set: @escaping @MainActor @Sendable (Int) -> Void) -> some View {
        Picker("", selection: Binding(get: { minute }, set: set)) {
            ForEach(Array(stride(from: 0, to: 1440, by: 15)), id: \.self) { Text(minuteText($0)).tag($0) }
        }
        .labelsHidden().fixedSize().controlSize(.small)
    }

    /// Faixas sobrepostas não são salvas.
    private func apply(_ projectId: String, _ windows: [TagWindow]) {
        if windowsOverlap(windows) {
            overlapWarning = "Faixas se sobrepõem: ajuste os horários ou os dias antes de salvar."
            return
        }
        overlapWarning = nil
        clockify.updateConfig { $0.windows[projectId] = windows.isEmpty ? nil : windows }
    }
}
