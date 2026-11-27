import AppKit
import UsoClaudeCore

/// Título do item da barra de menus: quanto resta da conta indicada, em âmbar acima do limite de aviso
/// e em vermelho a partir de 90% usados (as mesmas faixas da barra de uso). `nil` = só o ícone.
@MainActor
func statusItemTitle(store: UsageStore, display: MenuBarDisplay, threshold: Double) -> NSAttributedString? {
    var usage: Usage?
    if let label = store.recommendedLabel, case .ok(let current, _)? = store.states[label] { usage = current }
    guard let text = menuBarText(usage, display: display) else { return nil }
    let used = max(usage?.session.utilization ?? 0, display == .sessionAndWeek ? usage?.weekly.utilization ?? 0 : 0)
    let color: NSColor = used >= 90 ? .systemRed : used >= threshold ? .systemOrange : .labelColor
    return NSAttributedString(string: " " + text, attributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium),
        .foregroundColor: color,
    ])
}
