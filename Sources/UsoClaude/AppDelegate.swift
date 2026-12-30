import AppKit
import Combine
import SwiftUI
@preconcurrency import UserNotifications
import UsoClaudeCore
import WidgetKit
import os

private let notifyLog = Logger(subsystem: "com.carlosmigon.usoclaude", category: "notifications")

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private var alertsSubscription: AnyCancellable?
    private static let notifiedKey = "limitAlertsNotified"
    private let store = UsageStore(accounts: Account.all, source: LiveUsageSource())
    private let antigravity = AntigravityStore(source: LiveAntigravityUsageSource())
    private static let hoursDB = (try? HoursDB(url: DataPaths.database))
        ?? (try! HoursDB(url: FileManager.default.temporaryDirectory.appendingPathComponent("usoclaude-fallback.sqlite")))
    private let hours = HoursStore(accounts: Account.all, db: AppDelegate.hoursDB, eventsDir: DataPaths.eventsDir)
    private let clockify: ClockifyStore = {
        let budgetURL = DataPaths.root.appendingPathComponent("clockify-budget.json")
        let saved = (try? Data(contentsOf: budgetURL)).flatMap { try? JSONDecoder().decode(RequestBudget.self, from: $0) }
        let gate = BudgetGate(budget: saved ?? RequestBudget()) { budget in
            if let data = try? JSONEncoder().encode(budget) { try? data.write(to: budgetURL, options: .atomic) }
        }
        let client = ClockifyClient(key: { KeychainSecret.clockify.read() }, budget: gate)
        return ClockifyStore(db: AppDelegate.hoursDB, api: client, stateURL: DataPaths.root.appendingPathComponent("clockify.json"),
                             hasKey: { KeychainSecret.clockify.read() != nil }, budget: gate)
    }()
    private let notes = NotesStore(db: (try? NotesDB(url: DataPaths.database))
        ?? (try! NotesDB(url: FileManager.default.temporaryDirectory.appendingPathComponent("usoclaude-fallback.sqlite"))))
    private let prefs = Preferences()
    private var panel: FloatingPanel!
    /// Avisos "iniciar uma task?" do Clockify, no canto da tela.
    private var timerPrompts: TimerPromptController?
    private var dockIcon: DockIcon!
    private var statusItem: NSStatusItem!
    private var accountsWatch: Timer?
    private var subscriptions: Set<AnyCancellable> = []
    private var hotKey: GlobalHotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        prefs.applyAppearance()
        store.refreshInterval = prefs.refreshInterval
        antigravity.refreshInterval = prefs.refreshInterval
        store.onFullRefresh = { [weak self] now in
            guard let self, self.prefs.showAntigravity else { return }
            Task { await self.antigravity.refresh(now: now) }
        }
        panel = FloatingPanel()
        let actions = WindowActions(
            togglePin: { [weak self] in self?.panel.isPinned.toggle() },
            activateHooks: { [weak self] in self?.confirmHooks(active: true) },
            settings: SettingsActions(
                saveAccounts: { [weak self] in self?.saveAccounts($0) },
                setHooks: { [weak self] in self?.confirmHooks(active: $0) },
                sendTestAlert: { [weak self] in self?.sendTestAlert() },
                resetZoom: { [weak self] in self?.panel.resetZoom() },
                togglePin: { [weak self] in self?.panel.isPinned.toggle() }))
        panel.setContent(RootView(store: store, antigravity: antigravity, hours: hours, notes: notes, prefs: prefs, pin: panel.pin, clockify: clockify, actions: actions))
        panel.restoreOrigin()
        panel.orderFrontRegardless()
        dockIcon = DockIcon(store: store)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "gauge.with.dots.needle.33percent",
                                           accessibilityDescription: "Uso Claude")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Menu principal: ⌘R, ⌘, e ⌘Q com o app em foco, e o menu Editar para copiar e colar nos campos.
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        appItem.submenu = NSMenu()
        appItem.submenu?.addItem(withTitle: "Ajustes…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appItem.submenu?.addItem(withTitle: "Atualizar agora", action: #selector(refreshNow), keyEquivalent: "r").target = self
        appItem.submenu?.addItem(.separator())
        appItem.submenu?.addItem(withTitle: "Sair do Uso Claude", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        mainMenu.addItem(appItem)
        let editItem = NSMenuItem()
        editItem.submenu = NSMenu(title: "Editar")
        editItem.submenu?.addItem(withTitle: "Desfazer", action: Selector(("undo:")), keyEquivalent: "z")
        editItem.submenu?.addItem(withTitle: "Refazer", action: Selector(("redo:")), keyEquivalent: "Z")
        editItem.submenu?.addItem(.separator())
        editItem.submenu?.addItem(withTitle: "Recortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editItem.submenu?.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editItem.submenu?.addItem(withTitle: "Colar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editItem.submenu?.addItem(withTitle: "Selecionar tudo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu

        statusItem.button?.imagePosition = .imageLeading
        Publishers.Merge4(store.$states.map { _ in () }, store.$identities.map { _ in () },
                          prefs.$menuBarDisplay.map { _ in () }, prefs.$alertThreshold.map { _ in () })
            // Os @Published emitem no willSet: atualiza na volta do run loop, já com os valores novos.
            .sink { [weak self] in DispatchQueue.main.async { self?.updateStatusTitle() } }
            .store(in: &subscriptions)
        // Retrato para o CLI uso-claude (Atalhos/terminal), gravado ao fim de cada atualização.
        store.$refreshing.dropFirst().filter(\.isEmpty)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    try? self?.store.statusSnapshot().write()
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
            .store(in: &subscriptions)
        prefs.$globalHotKey.sink { [weak self] on in DispatchQueue.main.async { self?.applyHotKey(on) } }.store(in: &subscriptions)
        prefs.$refreshInterval.dropFirst().sink { [weak self] interval in
            self?.store.refreshInterval = interval
            self?.antigravity.refreshInterval = interval
        }.store(in: &subscriptions)
        prefs.$showAntigravity.dropFirst().filter { $0 }.sink { [weak self] _ in
            Task { await self?.antigravity.refresh() }
        }.store(in: &subscriptions)

        if let warning = Account.loaded.warning { explainAccountsFile(warning) }
        store.start()
        hours.start()
        notes.start()
        clockify.start()
        let prompts = TimerPromptController(clockify: clockify, prefs: prefs)
        prompts.start()
        timerPrompts = prompts
        startLimitAlerts()
        if CommandLine.arguments.contains("--test-notification") { sendTestAlert() }
    }

    /// O menu da barra é montado ao abrir: o uso de cada conta no topo, depois as ações.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for group in store.columns {
            let main = store.representative(of: group)
            var detail = "–"
            if case .ok(let usage, let stale)? = store.states[main] {
                detail = "sessão \(displayPercent(usage.session.utilization))% · semana \(displayPercent(usage.weekly.utilization))%"
                    + (stale ? " (antiga)" : "")
            }
            let name = group.map(\.label).joined(separator: " + ")
            let recommended = store.recommendedLabel.map { label in group.contains { $0.label == label } } ?? false
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            let title = NSMutableAttributedString(string: name + (recommended ? "  ·  indicada" : ""),
                                                  attributes: [.font: NSFont.menuFont(ofSize: 13)])
            title.append(NSAttributedString(string: "\n" + detail, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor]))
            item.attributedTitle = title
            item.isEnabled = false
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let use = NSMenuItem(title: "Usar conta no Terminal", action: nil, keyEquivalent: "")
        use.submenu = NSMenu()
        for account in Account.all {
            let item = NSMenuItem(title: account.label, action: nil, keyEquivalent: "")
            item.submenu = AccountLauncher.menu(for: account)
            use.submenu?.addItem(item)
        }
        menu.addItem(use)
        menu.addItem(withTitle: "Mostrar/Ocultar janela", action: #selector(toggleWindow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Atualizar agora", action: #selector(refreshNow), keyEquivalent: "").target = self
        menu.addItem(withTitle: prefs.compact ? "Janela completa" : "Modo compacto", action: #selector(toggleCompact),
                     keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Ajustes…", action: #selector(openSettings), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Sair", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    private func applyHotKey(_ on: Bool) {
        hotKey = nil
        guard on else { prefs.hotKeyUnavailable = false; return }
        hotKey = GlobalHotKey { [weak self] in self?.toggleWindow() }
        prefs.hotKeyUnavailable = hotKey == nil
    }

    private func updateStatusTitle() {
        let title = statusItemTitle(store: store, display: prefs.menuBarDisplay, threshold: prefs.alertThreshold)
        statusItem.button?.attributedTitle = title ?? NSAttributedString(string: "")
    }

    @objc private func openSettings() {
        prefs.compact = false
        prefs.page = .settings
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    @objc private func toggleCompact() {
        prefs.compact.toggle()
        panel.orderFrontRegardless()
    }

    /// Ajustes › Contas: grava o accounts.json e oferece reabrir (as contas são lidas na abertura do app).
    private func saveAccounts(_ accounts: [Account]) {
        do {
            stopWatchingAccounts()
            try AccountConfig.save(accounts)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Não foi possível salvar as contas"
            alert.informativeText = (error as? AccountConfigError)?.message ?? error.localizedDescription
            alert.runModal()
            return
        }
        let alert = NSAlert()
        alert.messageText = "Contas salvas"
        alert.informativeText = "Reabrir o Uso Claude agora para usar as contas " + accounts.map(\.label).joined(separator: ", ") + "?"
        alert.addButton(withTitle: "Reabrir agora")
        alert.addButton(withTitle: "Depois")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { relaunch() }
    }

    /// Notificação de exemplo, para conferir a aparência e a permissão de notificações.
    @objc private func sendTestAlert() {
        post(LimitAlert(title: "\(Account.all.first?.label ?? "conta"): sessão em 96% (teste)",
                        body: "Renova em 2h40. Nenhuma outra conta com folga: claude renova qui 07:00."))
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            guard settings.authorizationStatus == .denied else { return }
            DispatchQueue.main.async { self?.explainNotificationsDenied() }
        }
    }

    /// Com a permissão negada o macOS aceita o aviso mas não mostra nada; explica e leva ao ajuste.
    private func explainNotificationsDenied() {
        let alert = NSAlert()
        alert.messageText = "Notificações desativadas para o Uso Claude"
        alert.informativeText = "O macOS está bloqueando os avisos deste app. Em Ajustes do Sistema › Notificações › "
            + "Uso Claude, ative \"Permitir notificações\" e escolha o estilo Faixas ou Alertas."
        alert.addButton(withTitle: "Abrir Ajustes")
        alert.addButton(withTitle: "Agora não")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let id = Bundle.main.bundleIdentifier ?? "com.carlosmigon.usoclaude"
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func post(_ alert: LimitAlert) {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        let center = UNUserNotificationCenter.current()
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        // Pede a permissão antes de postar: sem ela o aviso some sem erro visível.
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            notifyLog.notice("authorization granted=\(granted, privacy: .public) error=\(String(describing: error), privacy: .public)")
            center.getNotificationSettings { settings in
                notifyLog.notice("settings auth=\(settings.authorizationStatus.rawValue, privacy: .public) alert=\(settings.alertSetting.rawValue, privacy: .public) style=\(settings.alertStyle.rawValue, privacy: .public) nc=\(settings.notificationCenterSetting.rawValue, privacy: .public)")
            }
            center.add(request) { error in
                notifyLog.notice("add \(alert.title, privacy: .public) error=\(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Avisa (notificação do macOS) quando uma conta passa de 80% na sessão ou na semana, e quando renova.
    private func startLimitAlerts() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            notifyLog.notice("startup authorization granted=\(granted, privacy: .public) error=\(String(describing: error), privacy: .public)")
        }
        alertsSubscription = store.$states.sink { [weak self] _ in
            // `states` emite no willSet: na volta do run loop o store já tem os números novos.
            DispatchQueue.main.async { self?.checkLimits() }
        }
    }

    private func checkLimits() {
        // Por coluna: pastas no mesmo login do Claude geram um aviso só.
        let usages = store.freshUsageByColumn
        guard !usages.isEmpty else { return }
        let defaults = UserDefaults.standard
        var notified = defaults.dictionary(forKey: Self.notifiedKey) as? [String: Double] ?? [:]
        let now = Date()
        let alerts = evaluateAlerts(usages, notified: &notified, threshold: prefs.alertThreshold,
                                    notifyRenewals: prefs.notifyRenewals, now: now, calendar: .current)
            + evaluateForecastAlerts(store.exhaustionByColumn(now: now), usages: usages, notified: &notified,
                                     lead: prefs.forecastAlertLead, now: now)
        defaults.set(notified, forKey: Self.notifiedKey)
        alerts.forEach(post)
    }

    /// Mostra o aviso mesmo com o app em primeiro plano.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    /// "Ativar" só aparece habilitado se falta ativar em alguma conta; "Desativar", se há algo ativo.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(activateHooks): return !hours.allHooksActive
        case #selector(deactivateHooks): return hours.hooksActive.values.contains(true)
        default: return true
        }
    }

    @objc private func activateHooks() { confirmHooks(active: true) }
    @objc private func deactivateHooks() { confirmHooks(active: false) }

    /// Mostra o que vai mudar nos settings.json e só aplica se o usuário confirmar.
    private func confirmHooks(active: Bool) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = active ? "Ativar registro de horas" : "Desativar registro de horas"
        alert.informativeText = active
            ? hours.previewText()
            : "Os hooks do Uso Claude serão removidos dos settings.json de todas as contas (com backup). Os outros hooks não são alterados."
        alert.addButton(withTitle: active ? "Ativar" : "Desativar")
        alert.addButton(withTitle: "Cancelar")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            do {
                try await hours.setHooks(active: active)
            } catch {
                let failure = NSAlert()
                failure.messageText = "Não foi possível alterar os settings.json"
                failure.informativeText = error.localizedDescription
                failure.runModal()
            }
        }
    }

    // Command-Tab ou clique no Dock: traz a janela para a frente.
    func applicationDidBecomeActive(_ notification: Notification) {
        panel.orderFrontRegardless()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel.orderFrontRegardless()
        return true
    }

    /// Só esconde se a janela já estiver à vista; se estiver atrás de outra, traz para a frente.
    @objc private func toggleWindow() {
        if panel.isVisible, panel.occlusionState.contains(.visible), !isCoveredByOtherWindow() {
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    /// Alguma janela de outro app, no mesmo nível e acima da nossa, sobrepõe a janela?
    private func isCoveredByOtherWindow() -> Bool {
        guard let infos = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .excludeDesktopElements],
                                                     CGWindowID(panel.windowNumber)) as? [[String: Any]],
              let screenHeight = NSScreen.screens.first?.frame.height else { return false }
        // CGWindowList usa origem no canto superior esquerdo da tela principal.
        let f = panel.frame
        let ours = CGRect(x: f.minX, y: screenHeight - f.maxY, width: f.width, height: f.height)
        let myPID = ProcessInfo.processInfo.processIdentifier
        return infos.contains { info in
            guard (info[kCGWindowOwnerPID as String] as? Int32) != myPID,
                  (info[kCGWindowLayer as String] as? Int) == panel.level.rawValue,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else { return false }
            return bounds.intersects(ours)
        }
    }

    /// Abre o `accounts.json` no editor de texto. As contas são lidas só na abertura do app, então,
    /// quando o arquivo é salvo, o app oferece reabrir (em vez de um alerta por cima do editor na hora).
    @objc private func editAccounts() {
        let editor = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        NSWorkspace.shared.open([AccountConfig.file], withApplicationAt: editor,
                                configuration: NSWorkspace.OpenConfiguration())
        watchAccountsFile()
    }

    private func accountsFileDate() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: AccountConfig.file.path))?[.modificationDate] as? Date
    }

    /// Confere a cada 2 s, por até 1 h, se o arquivo foi salvo. Verificar a data resiste ao TextEdit,
    /// que salva trocando o arquivo inteiro.
    private func watchAccountsFile() {
        accountsWatch?.invalidate()
        let initial = accountsFileDate()
        let started = Date()
        accountsWatch = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if Date().timeIntervalSince(started) > 3600 { return self.stopWatchingAccounts() }
                guard self.accountsFileDate() != initial else { return }
                self.stopWatchingAccounts()
                self.accountsFileSaved()
            }
        }
    }

    private func stopWatchingAccounts() {
        accountsWatch?.invalidate()
        accountsWatch = nil
    }

    private func accountsFileSaved() {
        let alert = NSAlert()
        do {
            let accounts = try AccountConfig.parse(Data(contentsOf: AccountConfig.file), home: NSHomeDirectory())
            alert.messageText = "Contas alteradas"
            alert.informativeText = "Reabrir o Uso Claude agora para usar as contas "
                + accounts.map(\.label).joined(separator: ", ") + "?"
            alert.addButton(withTitle: "Reabrir agora")
            alert.addButton(withTitle: "Depois")
            NSApp.activate()
            if alert.runModal() == .alertFirstButtonReturn { relaunch() }
        } catch {
            alert.messageText = "Arquivo de contas com problema"
            alert.informativeText = ((error as? AccountConfigError)?.message ?? error.localizedDescription)
                + ".\nCorrija e salve de novo; o app continua com as contas atuais."
            NSApp.activate()
            alert.runModal()
            watchAccountsFile()
        }
    }

    /// Abre uma nova cópia do app depois que esta fecha. Rodando fora do `.app` (`swift run`), só explica.
    private func relaunch() {
        let bundle = Bundle.main.bundlePath
        guard bundle.hasSuffix(".app") else {
            let alert = NSAlert()
            alert.messageText = "Feche e abra o app de novo para usar as novas contas."
            alert.runModal()
            return
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", bundle]
        try? task.run()
        NSApp.terminate(nil)
    }

    private func explainAccountsFile(_ warning: String) {
        let alert = NSAlert()
        alert.messageText = "Arquivo de contas com problema"
        alert.informativeText = warning
        alert.addButton(withTitle: "Abrir arquivo")
        alert.addButton(withTitle: "Agora não")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(AccountConfig.file) }
    }

    @objc private func resetZoom() {
        panel.resetZoom()
    }

    @objc private func refreshNow() {
        Task { await store.refresh() }
    }
}
