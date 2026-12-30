import AppKit
import SwiftUI
import UsoClaudeCore

/// Páginas da janela.
enum Page: String, CaseIterable, Identifiable {
    case overview, hours, notes, clockify, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: "Visão geral"
        case .hours: "Horas de IA"
        case .notes: "Notas"
        case .clockify: "Clockify"
        case .settings: "Ajustes"
        }
    }
    var shortTitle: String { self == .hours ? "Horas" : title }
    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .hours: "clock"
        case .notes: "checklist"
        case .clockify: "timer"
        case .settings: "gearshape"
        }
    }
}

/// Preferências da interface (Ajustes), guardadas no UserDefaults. As contas em si continuam no accounts.json.
@MainActor
final class Preferences: ObservableObject {
    private let defaults: UserDefaults

    @Published var variant: UIVariant { didSet { defaults.set(variant.rawValue, forKey: "ui.variant") } }
    @Published var appearance: AppearancePref {
        didSet { defaults.set(appearance.rawValue, forKey: "ui.appearance"); applyAppearance() }
    }
    @Published var page: Page { didSet { defaults.set(page.rawValue, forKey: "ui.page") } }
    @Published var compact: Bool { didSet { defaults.set(compact, forKey: "ui.compact") } }
    /// Mostra a seção do Antigravity na Visão geral (ligado por padrão).
    @Published var showAntigravity: Bool { didSet { defaults.set(showAntigravity, forKey: "ui.showAntigravity") } }
    /// % em que o aviso dispara e a barra fica âmbar.
    @Published var alertThreshold: Double { didSet { defaults.set(alertThreshold, forKey: "alerts.threshold") } }
    @Published var notifyRenewals: Bool { didSet { defaults.set(notifyRenewals, forKey: "alerts.renewals") } }
    /// Atalho global ⌥⌘U para mostrar/ocultar a janela.
    @Published var globalHotKey: Bool { didSet { defaults.set(globalHotKey, forKey: "ui.hotkey") } }
    /// O registro do atalho falhou (outro app já usa ⌥⌘U); só para mostrar nos Ajustes.
    @Published var hotKeyUnavailable = false
    @Published var menuBarDisplay: MenuBarDisplay { didSet { defaults.set(menuBarDisplay.rawValue, forKey: "ui.menuBar") } }
    /// Antecedência do aviso de previsão (0 = desligado).
    @Published var forecastAlertLead: TimeInterval { didSet { defaults.set(forecastAlertLead, forKey: "alerts.forecastLead") } }
    @Published var refreshInterval: TimeInterval { didSet { defaults.set(refreshInterval, forKey: "refresh.interval") } }
    /// Índice da cor (em `Palette.series`) por conta e por projeto; sem entrada, vale a ordem / um índice estável.
    @Published var accountColors: [String: Int] { didSet { defaults.set(accountColors, forKey: "colors.accounts") } }
    @Published var projectColors: [String: Int] { didSet { defaults.set(projectColors, forKey: "colors.projects") } }
    /// Rótulo trabalho/pessoal por conta e por projeto (valores de `UsageTag`).
    @Published var accountTagsRaw: [String: String] { didSet { defaults.set(accountTagsRaw, forKey: "tags.accounts") } }
    @Published var projectTagsRaw: [String: String] { didSet { defaults.set(projectTagsRaw, forKey: "tags.projects") } }
    var accountTags: [String: UsageTag] { accountTagsRaw.compactMapValues(UsageTag.init(rawValue:)) }
    var projectTags: [String: UsageTag] { projectTagsRaw.compactMapValues(UsageTag.init(rawValue:)) }
    /// Meta semanal de horas por projeto (sem entrada = sem meta).
    @Published var projectBudgets: [String: Double] { didSet { defaults.set(projectBudgets, forKey: "budgets.projects") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        variant = UIVariant(rawValue: defaults.string(forKey: "ui.variant") ?? "") ?? .graphite
        appearance = AppearancePref(rawValue: defaults.string(forKey: "ui.appearance") ?? "") ?? .system
        page = Page(rawValue: defaults.string(forKey: "ui.page") ?? "") ?? .overview
        compact = defaults.bool(forKey: "ui.compact")
        showAntigravity = defaults.object(forKey: "ui.showAntigravity") as? Bool ?? true
        let threshold = defaults.double(forKey: "alerts.threshold")
        alertThreshold = threshold > 0 ? threshold : 80
        notifyRenewals = defaults.object(forKey: "alerts.renewals") as? Bool ?? true
        globalHotKey = defaults.object(forKey: "ui.hotkey") as? Bool ?? true
        menuBarDisplay = MenuBarDisplay(rawValue: defaults.string(forKey: "ui.menuBar") ?? "") ?? .session
        forecastAlertLead = defaults.object(forKey: "alerts.forecastLead") as? Double ?? 1800
        let interval = defaults.double(forKey: "refresh.interval")
        refreshInterval = interval > 0 ? interval : 150
        accountColors = defaults.dictionary(forKey: "colors.accounts") as? [String: Int] ?? [:]
        projectColors = defaults.dictionary(forKey: "colors.projects") as? [String: Int] ?? [:]
        accountTagsRaw = defaults.dictionary(forKey: "tags.accounts") as? [String: String] ?? [:]
        projectTagsRaw = defaults.dictionary(forKey: "tags.projects") as? [String: String] ?? [:]
        projectBudgets = defaults.dictionary(forKey: "budgets.projects") as? [String: Double] ?? [:]
    }

    func applyAppearance() {
        switch appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func accountColorIndex(_ label: String) -> Int {
        accountColors[label] ?? Account.all.firstIndex(where: { $0.label == label }) ?? 0
    }

    /// Projetos sem cor escolhida ganham uma cor estável derivada do nome (a mesma a cada abertura).
    func projectColorIndex(_ name: String) -> Int {
        if let chosen = projectColors[name] { return chosen }
        return Int(name.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value } % 6)
    }
}
