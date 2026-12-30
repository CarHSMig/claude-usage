import AppKit
import Combine
import SwiftUI
import UsoClaudeCore

/// Cartão do aviso "iniciar uma task?" de um repositório: formulário de nova task ou retomada da anterior.
struct TimerPromptCard: View {
    @Environment(\.palette) private var palette
    @Environment(\.variant) private var variant
    @ObservedObject var clockify: ClockifyStore
    let prompt: TimerPrompt
    /// Chamado quando a altura do cartão muda (retomada → formulário), para o painel se ajustar.
    var onResize: () -> Void = {}

    @State private var draft: CKEntryDraft
    @State private var newTask: Bool

    init(clockify: ClockifyStore, prompt: TimerPrompt, forceNew: Bool = false, onResize: @escaping () -> Void = {}) {
        self.clockify = clockify
        self.prompt = prompt
        self.onResize = onResize
        _draft = State(initialValue: clockify.promptDefaults(repo: prompt.repo))
        _newTask = State(initialValue: forceNew)
    }

    private var last: StoppedTimer? { clockify.state.lastTimers[prompt.repo] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let last, !newTask { resume(last) } else { form }
        }
        .padding(12)
        .frame(width: 320, alignment: .leading)
        .foregroundStyle(palette.text)
        .background(RoundedRectangle(cornerRadius: 12).fill(palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line2, lineWidth: 1))
        .onChange(of: newTask) { _, _ in onResize() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Aviso do Clockify para \(prompt.repo)")
    }

    private func header(_ detail: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "timer").font(.system(size: 12)).foregroundStyle(palette.accent).accessibilityHidden(true)
            Text(prompt.repo).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Text("· \(detail)").font(.system(size: 12.5)).foregroundStyle(palette.text2).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 4)
            Menu {
                Button("Não perguntar neste projeto") { clockify.muteRepo(prompt.repo) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 12)).foregroundStyle(palette.muted)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Mais opções")
        }
    }

    // MARK: Nova task

    private var form: some View {
        Group {
            header("iniciar uma task?")
            TextField("", text: $draft.description, prompt: Text(prompt.branch ?? prompt.repo))
                .textFieldStyle(.plain).font(.system(size: 13))
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7).fill(palette.surface2))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(palette.line, lineWidth: 1))
                .onSubmit(confirm)
                .accessibilityLabel("Nome da task")
            HStack(spacing: 8) {
                ProjectMenu(clockify: clockify, selected: draft.projectId) { id in draft.projectId = id; draft.taskId = nil }
                if let projectId = draft.projectId {
                    TaskMenu(clockify: clockify, projectId: projectId, selected: draft.taskId) { id in draft.taskId = id }
                }
                Spacer(minLength: 0)
            }
            TagsMenu(clockify: clockify, selected: draft.tagIds) { ids in draft.tagIds = ids }
            HStack(spacing: 8) {
                since
                Spacer(minLength: 0)
                PlainButton(title: "Agora não", primary: false) { clockify.dismissPrompt(repo: prompt.repo) }
                    .keyboardShortcut(.cancelAction)
                PlainButton(title: "Iniciar", action: confirm).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func confirm() { clockify.confirmPrompt(repo: prompt.repo, draft: draft) }

    /// De quando o timer vai contar: a hora do prompt, na grade de 15 min (não a hora do clique).
    private var since: some View {
        Text("desde \(clockText(draft.start))").dataFont(11.5, variant: variant).foregroundStyle(palette.muted)
            .help("O timer conta a partir do prompt que abriu este aviso.")
    }

    // MARK: Retomada

    private func resume(_ last: StoppedTimer) -> some View {
        let project = clockify.state.projects.first { $0.id == last.projectId }?.name
        let tags = clockify.state.tags.filter { last.tagIds.contains($0.id) }.map(\.name)
        let detail = ([project].compactMap { $0 } + tags).joined(separator: " · ")
        return Group {
            header("parado desde \(clockText(last.end))")
            VStack(alignment: .leading, spacing: 2) {
                Text(last.name.isEmpty ? "Sem nome" : last.name).font(.system(size: 13, weight: .medium))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(palette.muted).lineLimit(1)
                }
            }
            HStack(spacing: 8) {
                since
                Spacer(minLength: 0)
                PlainButton(title: "Agora não", primary: false) { clockify.dismissPrompt(repo: prompt.repo) }
                    .keyboardShortcut(.cancelAction)
                PlainButton(title: "Nova task", primary: false) { newTask = true }
                PlainButton(title: "Retomar") { clockify.resumePrompt(repo: prompt.repo) }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// Aplica a paleta da variante escolhida, no claro ou escuro do sistema.
private struct ThemedPromptCard: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var clockify: ClockifyStore
    @ObservedObject var prefs: Preferences
    let prompt: TimerPrompt
    let onResize: () -> Void

    var body: some View {
        TimerPromptCard(clockify: clockify, prompt: prompt, onResize: onResize)
            .environment(\.palette, Palette.make(prefs.variant, dark: scheme == .dark))
            .environment(\.variant, prefs.variant)
    }
}

/// Aceita o primeiro clique sem precisar ativar a janela antes.
private final class PromptHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Painel do aviso: flutua acima das janelas sem ativar o app nem roubar o foco de quem está digitando.
private final class PromptPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 320, height: 120), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    // Só vira janela-chave quando o usuário clica num campo de texto (por `becomesKeyOnlyIfNeeded`).
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Mostra um painel por aviso aberto, empilhados no canto superior direito da tela.
@MainActor
final class TimerPromptController {
    private let clockify: ClockifyStore
    private let prefs: Preferences
    private var panels: [String: PromptPanel] = [:]
    private var order: [String] = []
    private var subscription: AnyCancellable?
    private var screenObserver: NSObjectProtocol?
    private static let margin: CGFloat = 12
    private static let gap: CGFloat = 8

    init(clockify: ClockifyStore, prefs: Preferences) {
        self.clockify = clockify
        self.prefs = prefs
    }

    func start() {
        subscription = clockify.$state.map(\.prompts).removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] prompts in MainActor.assumeIsolated { self?.sync(prompts) } }
        // Monitor ligado, desligado ou rearranjado: os avisos voltam para o canto da tela principal.
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        }
    }

    private func sync(_ prompts: [TimerPrompt]) {
        let repos = prompts.map(\.repo)
        for (repo, panel) in panels where !repos.contains(repo) {
            panel.close()
            panels[repo] = nil
        }
        for prompt in prompts where panels[prompt.repo] == nil {
            let panel = PromptPanel()
            panel.contentView = PromptHostingView(rootView: ThemedPromptCard(clockify: clockify, prefs: prefs, prompt: prompt) { [weak self] in
                DispatchQueue.main.async { self?.layout() }
            })
            panels[prompt.repo] = panel
        }
        order = repos
        layout()
    }

    /// Canto superior direito da tela principal (a da barra de menus); os avisos seguintes empilham para baixo.
    private func layout() {
        guard let screen = NSScreen.screens.first ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        var top = area.maxY - Self.margin
        for repo in order {
            guard let panel = panels[repo], let content = panel.contentView else { continue }
            let size = content.fittingSize
            panel.setFrame(NSRect(x: area.maxX - Self.margin - size.width, y: top - size.height, width: size.width, height: size.height),
                           display: true)
            panel.invalidateShadow()
            // Nunca ativa o app: quem está digitando em outra janela continua digitando lá.
            panel.orderFrontRegardless()
            top -= size.height + Self.gap
        }
    }
}
