#if DEBUG
import AppKit
import SwiftUI
import UsoClaudeCore

/// Só na build de debug: `UsoClaude --demo-shots <pasta>` monta a janela com dados de demonstração
/// (sem Porta-Chaves, sem rede e sem tocar nos dados reais) e salva um PNG de cada página e variante.
@MainActor
enum DemoShots {
    /// Fonte de demonstração: a primeira leitura de cada conta vem 6 pontos abaixo, para a previsão de consumo
    /// (que precisa de duas leituras com 10 min de intervalo) aparecer. "pessoal" não tem login.
    private final class DemoSource: UsageSource, @unchecked Sendable {
        let usages: [String: Usage]
        let identities: [String: AccountIdentity]
        private var calls: [String: Int] = [:]
        private let lock = NSLock()

        init(usages: [String: Usage], identities: [String: AccountIdentity]) {
            self.usages = usages
            self.identities = identities
        }

        func credential(for account: Account) async -> Credential? {
            account.label == "pessoal" ? nil : Credential(accessToken: account.label, expiresAt: Date().addingTimeInterval(3600))
        }

        func fetch(token: String) async throws -> Usage {
            let usage = usages[token]!
            let first: Bool = lock.withLock {
                calls[token, default: 0] += 1
                return calls[token] == 1
            }
            guard first else { return usage }
            return Usage(session: LimitWindow(utilization: max(usage.session.utilization - 6, 0), resetsAt: usage.session.resetsAt),
                         weekly: usage.weekly)
        }

        func identity(token: String) async -> AccountIdentity? { identities[token] }
    }

    private struct DemoAntigravitySource: AntigravityUsageSource {
        let groups: [AntigravityGroup]
        func fetch() async throws -> [AntigravityGroup] { groups }
    }

    static func run(output: URL) {
        let now = Date()
        func usage(_ session: Double, _ weekly: Double, sessionIn: Double, weeklyIn: Double) -> Usage {
            Usage(session: LimitWindow(utilization: session, resetsAt: now.addingTimeInterval(sessionIn * 60)),
                  weekly: LimitWindow(utilization: weekly, resetsAt: now.addingTimeInterval(weeklyIn * 60)))
        }
        let accounts = [Account(label: "claude", directory: "/demo/.claude"),
                        Account(label: "proteo", directory: "/demo/.claude-proteo"),
                        Account(label: "estudos", directory: "/demo/.claude-estudos"),
                        Account(label: "pessoal", directory: "/demo/.claude-pessoal")]
        let source = DemoSource(
            usages: ["claude": usage(38, 84, sessionIn: 160, weeklyIn: 3 * 1440),
                     "proteo": usage(92, 77, sessionIn: 160, weeklyIn: 1440 + 600),
                     "estudos": usage(12, 23, sessionIn: 258, weeklyIn: 2 * 1440 + 300)],
            identities: ["claude": AccountIdentity(uuid: "1", email: "voce@pessoal.dev", plan: "Max"),
                         "proteo": AccountIdentity(uuid: "2", email: "voce@empresa.com.br", plan: "Max"),
                         "estudos": AccountIdentity(uuid: "3", email: "voce@estudos.dev", plan: "Pro")])
        let store = UsageStore(accounts: accounts, source: source)
        let antigravity = AntigravityStore(
            source: DemoAntigravitySource(groups: [
                AntigravityGroup(
                    name: "Gemini Models",
                    models: ["Gemini 4 Neon", "Gemini 4 Carbon", "Gemini 3.1 Pro"],
                    usage: usage(18, 73, sessionIn: 215, weeklyIn: 5 * 1440 + 1140)
                ),
                AntigravityGroup(
                    name: "Claude and GPT models",
                    models: ["Claude Opus 5.5", "Claude Sonnet 5.5"],
                    usage: Usage(
                        session: LimitWindow(utilization: 0, resetsAt: nil),
                        weekly: LimitWindow(utilization: 84, resetsAt: now.addingTimeInterval((5 * 1440 + 1200) * 60))
                    )
                ),
            ]),
            cacheURL: nil
        )

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("usoclaude-demo-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let db = try! HoursDB(url: tmp.appendingPathComponent("demo.sqlite"))
        let day = Calendar.current.startOfDay(for: now)
        func at(_ h: Double) -> Date { day.addingTimeInterval(h * 3600) }
        let sessions: [(String, String, String, Double, Double, String)] = [
            ("s1", "claude", "/demo/usage-tokens", 10.05, 11.55, "Redesenho da janela"),
            ("s2", "claude", "/demo/usage-tokens", 13.15, 14.2, "Previsão de consumo"),
            ("s3", "estudos", "/demo/usage-tokens", 8.65, 8.85, "Leitura do endpoint"),
            ("s4", "proteo", "/demo/proteo", 9.25, 10.1, "Auditoria PR 5735"),
            ("s5", "proteo", "/demo/proteo", 11.5, 12.25, "Filtro de relatórios"),
            ("s6", "estudos", "/demo/tcc-redes", 7.8, 8.35, "Resumo capítulo 3"),
            ("s7", "claude", "/demo/dotfiles", 12.65, 13.0, "Atalhos do zsh"),
        ]
        for (id, account, cwd, start, end, title) in sessions {
            db.setProject(URL(fileURLWithPath: cwd).lastPathComponent, forCwd: cwd)
            db.replaceIntervals(session: id, account: account, cwd: cwd,
                                [AIInterval(start: at(start), end: at(min(end, (now.timeIntervalSince(day)) / 3600)))],
                                source: "hook")
            db.setSessionTitle(title, session: id, account: account)
        }
        let hours = HoursStore(accounts: accounts, db: db, eventsDir: tmp, defaults: UserDefaults(suiteName: "usoclaude.demo")!)
        let notes = NotesStore(db: try! NotesDB(url: tmp.appendingPathComponent("notes.sqlite")))
        notes.update(["Hoje:", "revisar PR 5735 da auditoria", "- conferir migração de dados antes do merge",
                      "subir build 1.4 do Uso Claude", "ajustar accounts.json da conta de estudos", "revisar migração #proteo",
                      "Depois:", "testar o ícone do Dock no modo escuro"].enumerated().map {
            NoteLine(text: $0.element, done: $0.offset == 3)
        })
        let defaults = UserDefaults(suiteName: "usoclaude.demo.prefs")!
        defaults.removePersistentDomain(forName: "usoclaude.demo.prefs")
        let prefs = Preferences(defaults: defaults)
        prefs.accountColors = ["claude": 0, "proteo": 1, "estudos": 2, "pessoal": 3]
        prefs.accountTagsRaw = ["claude": "personal", "proteo": "work"]
        prefs.projectTagsRaw = ["usage-tokens": "work", "proteo": "work"]
        prefs.projectBudgets = ["usage-tokens": 6]
        let pin = PinState(isPinned: false)
        let demoAPI = DemoClockifyAPI(day: day, now: now)
        let clockify = ClockifyStore(db: db, api: demoAPI, stateURL: tmp.appendingPathComponent("clockify.json"), hasKey: { true })
        let emptyClockify = ClockifyStore(db: db, api: demoAPI, stateURL: tmp.appendingPathComponent("clockify-vazio.json"),
                                          hasKey: { false })
        db.setProject("proteo", forCwd: "/demo/proteo")
        db.insertEvents([HookEvent(ts: now.addingTimeInterval(-50 * 60), event: "UserPromptSubmit", sessionId: "s9",
                                   cwd: "/demo/proteo", transcriptPath: nil, toolName: nil, notificationType: nil,
                                   branch: "5806-ajuste-relatorio")], account: "proteo")
        let noop = WindowActions(togglePin: {}, activateHooks: {},
                                 settings: SettingsActions(saveAccounts: { _ in }, setHooks: { _ in }, sendTestAlert: {},
                                                           resetZoom: {}, togglePin: {}))
        let window = NSWindow(contentRect: NSRect(x: -3000, y: 0, width: 700, height: 700), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        let host = NSHostingView(rootView: RootView(store: store, antigravity: antigravity, hours: hours, notes: notes, prefs: prefs, pin: pin, clockify: clockify, actions: noop))
        window.contentView = host
        window.orderFrontRegardless()

        let shots: [(String, UIVariant, Bool, Page, Bool)] = [
            ("grafite-escuro-visao", .graphite, true, .overview, false),
            ("grafite-escuro-horas", .graphite, true, .hours, false),
            ("grafite-claro-visao", .graphite, false, .overview, false),
            ("grafite-claro-notas", .graphite, false, .notes, false),
            ("grafite-escuro-ajustes", .graphite, true, .settings, false),
            ("relatorio-claro-visao", .report, false, .overview, false),
            ("relatorio-escuro-horas", .report, true, .hours, false),
            ("compacto-escuro", .graphite, true, .overview, true),
            ("grafite-escuro-clockify", .graphite, true, .clockify, false),
            ("grafite-claro-clockify", .graphite, false, .clockify, false),
            ("relatorio-claro-clockify", .report, false, .clockify, false),
        ]
        Task { @MainActor in
            await store.refresh(now: Date().addingTimeInterval(-15 * 60))
            await store.refresh()
            await antigravity.refresh()
            hours.start()
            clockify.updateConfig {
                $0.enabledSince = day
                $0.projectForRepo = ["proteo": "p1", "usage-tokens": "p2"]
                $0.windows = ["p1": [TagWindow(startMinute: 8 * 60, endMinute: 18 * 60, tagId: "com"),
                                     TagWindow(startMinute: 18 * 60, endMinute: 22 * 60, tagId: "ext")]]
            }
            _ = await clockify.testConnection()
            await clockify.refreshEntries(force: true)
            // Dois timers em andamento, um por projeto, com chats operando em cada um.
            db.setProject("usage-tokens", forCwd: "/demo/usage-tokens")
            for (cwd, session) in [("/demo/proteo", "s9"), ("/demo/proteo", "s10"), ("/demo/usage-tokens", "s11")] {
                db.insertEvents([HookEvent(ts: Date(), event: "UserPromptSubmit", sessionId: session, cwd: cwd,
                                           transcriptPath: nil, toolName: nil, notificationType: nil, branch: "main")],
                                account: "proteo")
            }
            await clockify.startTimer(CKEntryDraft(start: Date(), end: nil, description: "Ajuste do relatório de horas",
                                                   projectId: "p1", taskId: nil, tagIds: [], billable: false))
            await clockify.startTimer(CKEntryDraft(start: Date(), end: nil, description: "Aviso de nova task",
                                                   projectId: "p2", taskId: nil, tagIds: [], billable: false))
            await clockify.tick()
            try? await Task.sleep(for: .seconds(1.5))
            try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            for (name, variant, dark, page, compact) in shots {
                NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.appearance = NSApp.appearance
                prefs.variant = variant
                prefs.page = page
                prefs.compact = compact
                try? await Task.sleep(for: .milliseconds(500))
                let size = host.fittingSize
                window.setContentSize(size)
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(300))
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("\(name).png"))
                print("salvo \(name).png \(Int(size.width))x\(Int(size.height))")
            }
            // O aviso de retomada precisa de um timer já parado no projeto.
            if let timer = clockify.state.timers.first(where: { $0.repo == "proteo" }) { await clockify.stopTimer(id: timer.id) }
            clockify.muteRepo("pessoal")
            // Peças do Clockify fora da janela: os avisos, a seção dos Ajustes e o estado sem conta.
            for (name, dark, view) in [
                ("aviso-nova-task", true, AnyView(TimerPromptCard(clockify: clockify, prompt: TimerPrompt(repo: "usage-tokens", branch: "feat/aviso-clockify", promptAt: Date())))),
                ("aviso-retomada", false, AnyView(TimerPromptCard(clockify: clockify, prompt: TimerPrompt(repo: "proteo", branch: "main", promptAt: Date())))),
                ("ajustes-clockify", true, AnyView(VStack(alignment: .leading, spacing: 18) {
                    ClockifySettingsGroup(clockify: clockify, hooksActive: true, activateHooks: {})
                })),
                ("clockify-sem-conta", false, AnyView(ClockifyView(clockify: emptyClockify, prefs: prefs))),
            ] {
                NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let palette = Palette.make(.graphite, dark: dark)
                let piece = NSHostingView(rootView: view.padding(18).frame(width: 476).background(palette.bg)
                    .foregroundStyle(palette.text).environment(\.palette, palette).environment(\.variant, .graphite))
                window.contentView = piece
                window.appearance = NSApp.appearance
                try? await Task.sleep(for: .milliseconds(400))
                let size = piece.fittingSize
                window.setContentSize(size)
                piece.frame = NSRect(origin: .zero, size: size)
                piece.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(300))
                if let rep = piece.bitmapImageRepForCachingDisplay(in: piece.bounds) {
                    piece.cacheDisplay(in: piece.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("\(name).png"))
                    print("salvo \(name).png \(Int(size.width))x\(Int(size.height))")
                }
            }
            let dock = NSHostingView(rootView: DockTileView(store: store).frame(width: 128, height: 128))
            window.contentView = dock
            window.setContentSize(NSSize(width: 128, height: 128))
            dock.frame = NSRect(x: 0, y: 0, width: 128, height: 128)
            try? await Task.sleep(for: .milliseconds(400))
            if let rep = dock.bitmapImageRepForCachingDisplay(in: dock.bounds) {
                dock.cacheDisplay(in: dock.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("dock.png"))
                print("salvo dock.png")
            }
            try? FileManager.default.removeItem(at: tmp)
            NSApp.terminate(nil)
        }
    }
}

/// Clockify de mentira para as capturas: dois projetos, duas etiquetas e um dia de entradas.
final class DemoClockifyAPI: ClockifyAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: CKTimeEntry] = [:]
    private var counter = 0

    init(day: Date, now: Date) {
        // Horários relativos a agora (em blocos de 15 min), para as capturas terem um dia cheio a qualquer hora.
        let anchor = floorQuarter(now, calendar: .current)
        func at(_ h: Double) -> Date { anchor.addingTimeInterval(h * 3600) }
        let seed: [(String, String, String, Double, Double, [String])] = [
            ("d1", "Auditoria PR 5735", "p1", -5, -3.25, ["com"]),
            ("d2", "Redesenho da janela", "p2", -3.25, -2, []),
            ("d3", "5790-filtro-relatorios", "p1", -2, -1, ["com"]),
            ("d4", "Reunião de planejamento", "p1", -26, -25, ["com"]),
        ]
        _ = day
        for (id, text, project, start, end, tags) in seed {
            entries[id] = CKTimeEntry(id: id, description: text, projectId: project, taskId: nil, tagIds: tags, billable: false,
                                      timeInterval: CKInterval(start: at(start), end: at(end)))
        }
    }

    private func list() -> [CKTimeEntry] { lock.withLock { Array(entries.values) } }

    func user(priority: RequestPriority) async throws -> CKUser { CKUser(id: "u", name: "Você", activeWorkspace: "w") }
    func workspaces(priority: RequestPriority) async throws -> [CKWorkspace] { [CKWorkspace(id: "w", name: "Proteo")] }
    func projects(workspace: String, priority: RequestPriority) async throws -> [CKProject] {
        [CKProject(id: "p1", name: "Proteo", color: "#03A9F4"), CKProject(id: "p2", name: "Uso Claude", color: "#8BC34A")]
    }
    func tags(workspace: String, priority: RequestPriority) async throws -> [CKTag] {
        [CKTag(id: "com", name: "Comercial"), CKTag(id: "ext", name: "Hora extra")]
    }
    func tasks(workspace: String, project: String, priority: RequestPriority) async throws -> [CKTask] {
        [CKTask(id: "t1", name: "Desenvolvimento", projectId: project), CKTask(id: "t2", name: "Revisão", projectId: project)]
    }
    func createTask(workspace: String, project: String, name: String, priority: RequestPriority) async throws -> CKTask {
        CKTask(id: UUID().uuidString, name: name, projectId: project)
    }
    func entries(workspace: String, user: String, from: Date, to: Date, priority: RequestPriority) async throws -> [CKTimeEntry] { list() }
    func running(workspace: String, user: String, priority: RequestPriority) async throws -> CKTimeEntry? {
        list().first { $0.timeInterval.end == nil }
    }
    func create(workspace: String, _ draft: CKEntryDraft, priority: RequestPriority) async throws -> CKTimeEntry {
        lock.withLock {
            counter += 1
            let e = CKTimeEntry(id: "n\(counter)", description: draft.description, projectId: draft.projectId, taskId: draft.taskId,
                                tagIds: draft.tagIds, billable: draft.billable, timeInterval: CKInterval(start: draft.start, end: draft.end))
            entries[e.id] = e
            return e
        }
    }
    func update(workspace: String, id: String, _ draft: CKEntryDraft, priority: RequestPriority) async throws -> CKTimeEntry {
        lock.withLock {
            let e = CKTimeEntry(id: id, description: draft.description, projectId: draft.projectId, taskId: draft.taskId,
                                tagIds: draft.tagIds, billable: draft.billable, timeInterval: CKInterval(start: draft.start, end: draft.end))
            entries[id] = e
            return e
        }
    }
    func delete(workspace: String, id: String, priority: RequestPriority) async throws { _ = lock.withLock { entries.removeValue(forKey: id) } }
}
#endif
