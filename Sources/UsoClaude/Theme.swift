import SwiftUI
import UsoClaudeCore

/// Estilo da janela, escolhido em Ajustes › Janela.
enum UIVariant: String, CaseIterable, Identifiable {
    /// Janela larga com barra lateral; cores por conta.
    case graphite
    /// Janela estreita com abas; preto e branco, números monoespaçados e barras segmentadas.
    case report
    var id: String { rawValue }
    var title: String { self == .graphite ? "Grafite" : "Relatório" }
}

enum AppearancePref: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "Sistema"
        case .light: "Clara"
        case .dark: "Escura"
        }
    }
}

private extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
}

/// Tokens de cor da interface. Os componentes nunca usam cor solta: sempre um papel daqui.
struct Palette {
    let bg, side, surface, surface2, hover, line, line2: Color
    let text, text2, muted: Color
    let accent, accentSoft, fill, track: Color
    let warn, warnSoft, crit, critSoft, ok, okSoft: Color
    /// Cores das séries (contas e projetos), na ordem do seletor de cores.
    let series: [Color]
    let segmented: Bool
    let radius: CGFloat

    static func make(_ variant: UIVariant, dark: Bool) -> Palette {
        switch (variant, dark) {
        case (.graphite, true):
            Palette(bg: Color(hex: 0x141518), side: Color(hex: 0x1A1B1F), surface: Color(hex: 0x1E1F24),
                    surface2: Color(hex: 0x25262C), hover: Color(hex: 0x2A2C33), line: Color(hex: 0x2C2E35),
                    line2: Color(hex: 0x383A42), text: Color(hex: 0xECEDEF), text2: Color(hex: 0xB4B7BF),
                    muted: Color(hex: 0x8A8E98), accent: Color(hex: 0x7C8CFF), accentSoft: Color(hex: 0x7C8CFF, alpha: 0.14),
                    fill: Color(hex: 0xD7D9DE), track: Color(hex: 0x2E3038),
                    warn: Color(hex: 0xF5A524), warnSoft: Color(hex: 0xF5A524, alpha: 0.14),
                    crit: Color(hex: 0xF2555A), critSoft: Color(hex: 0xF2555A, alpha: 0.14),
                    ok: Color(hex: 0x3DD68C), okSoft: Color(hex: 0x3DD68C, alpha: 0.12),
                    series: [0x7C8CFF, 0xE879A6, 0x3DD68C, 0xF5A524, 0x5CC8E6, 0xA78BFA].map { Color(hex: $0) },
                    segmented: false, radius: 10)
        case (.graphite, false):
            Palette(bg: .white, side: Color(hex: 0xF6F6F7), surface: .white,
                    surface2: Color(hex: 0xF6F6F7), hover: Color(hex: 0xEFEFF1), line: Color(hex: 0xE6E6E9),
                    line2: Color(hex: 0xD9D9DE), text: Color(hex: 0x17181C), text2: Color(hex: 0x3E4049),
                    muted: Color(hex: 0x6C6F78), accent: Color(hex: 0x4352E0), accentSoft: Color(hex: 0x4352E0, alpha: 0.09),
                    fill: Color(hex: 0x2A2C33), track: Color(hex: 0xECECEF),
                    warn: Color(hex: 0xB86E00), warnSoft: Color(hex: 0xFFF4E0),
                    crit: Color(hex: 0xD1242F), critSoft: Color(hex: 0xFDECEC),
                    ok: Color(hex: 0x13804E), okSoft: Color(hex: 0xE7F6EE),
                    series: [0x4352E0, 0xC2417A, 0x13804E, 0xB86E00, 0x0E7C9C, 0x7C4DDB].map { Color(hex: $0) },
                    segmented: false, radius: 10)
        case (.report, true):
            Palette(bg: Color(hex: 0x0A0A0A), side: Color(hex: 0x0A0A0A), surface: Color(hex: 0x0A0A0A),
                    surface2: Color(hex: 0x161616), hover: Color(hex: 0x1C1C1C), line: Color(hex: 0x242424),
                    line2: Color(hex: 0x333333), text: Color(hex: 0xEDEDED), text2: Color(hex: 0xB5B5B5),
                    muted: Color(hex: 0x8F8F8F), accent: Color(hex: 0xEDEDED), accentSoft: Color(hex: 0x161616),
                    fill: Color(hex: 0xEDEDED), track: Color(hex: 0x222222),
                    warn: Color(hex: 0xF5A524), warnSoft: Color(hex: 0xF5A524, alpha: 0.14),
                    crit: Color(hex: 0xF2555A), critSoft: Color(hex: 0xF2555A, alpha: 0.14),
                    ok: Color(hex: 0x3DD68C), okSoft: Color(hex: 0x3DD68C, alpha: 0.12),
                    series: [0xEDEDED, 0x8F8F8F, 0x5F5F5F, 0xC4C4C4, 0x777777, 0xA8A8A8].map { Color(hex: $0) },
                    segmented: true, radius: 4)
        case (.report, false):
            Palette(bg: .white, side: .white, surface: .white,
                    surface2: Color(hex: 0xF6F6F7), hover: Color(hex: 0xF0F0F0), line: Color(hex: 0xEAEAEA),
                    line2: Color(hex: 0xD9D9DE), text: Color(hex: 0x111111), text2: Color(hex: 0x3E4049),
                    muted: Color(hex: 0x6C6F78), accent: Color(hex: 0x111111), accentSoft: Color(hex: 0xF6F6F7),
                    fill: Color(hex: 0x111111), track: Color(hex: 0xECECEF),
                    warn: Color(hex: 0xB86E00), warnSoft: Color(hex: 0xFFF4E0),
                    crit: Color(hex: 0xD1242F), critSoft: Color(hex: 0xFDECEC),
                    ok: Color(hex: 0x13804E), okSoft: Color(hex: 0xE7F6EE),
                    series: [0x111111, 0x8A8A8A, 0x4D4D4D, 0x6E6E6E, 0x2E2E2E, 0x5E5E5E].map { Color(hex: $0) },
                    segmented: true, radius: 4)
        }
    }

    func series(_ index: Int) -> Color { series[((index % series.count) + series.count) % series.count] }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palette.make(.graphite, dark: true)
}

private struct VariantKey: EnvironmentKey {
    static let defaultValue = UIVariant.graphite
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }

    var variant: UIVariant {
        get { self[VariantKey.self] }
        set { self[VariantKey.self] = newValue }
    }
}

extension View {
    /// Algarismos de dados: tabulares no Grafite, monoespaçados no Relatório.
    func dataFont(_ size: CGFloat, weight: Font.Weight = .regular, variant: UIVariant) -> some View {
        font(variant == .report
             ? .system(size: size, weight: weight, design: .monospaced)
             : .system(size: size, weight: weight).monospacedDigit())
    }
}
