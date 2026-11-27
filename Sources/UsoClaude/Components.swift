import AppKit
import SwiftUI
import UsoClaudeCore

// MARK: Barra de uso

/// Barra de % usado: contínua no Grafite, segmentada (20 blocos) no Relatório. Marca o limite de aviso e,
/// quando há previsão de esgotar, hachura o trecho que ainda vai ser consumido.
struct MeterBar: View {
    @Environment(\.palette) private var palette
    let percent: Double
    let threshold: Double
    var projected = false

    private var level: Color {
        if percent >= 90 { return palette.crit }
        if percent >= threshold { return palette.warn }
        return palette.fill
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, p = min(max(percent, 0), 100) / 100
            ZStack(alignment: .leading) {
                if palette.segmented {
                    segments(width: w, filled: p)
                } else {
                    Capsule().fill(palette.track)
                    Capsule().fill(level).frame(width: max(w * p, p > 0 ? 3 : 0))
                }
                if projected, p < 1 {
                    Hatch().stroke(palette.crit.opacity(0.75), lineWidth: 1.2)
                        .frame(width: w * (1 - p))
                        .clipShape(RoundedRectangle(cornerRadius: palette.segmented ? 1 : 3))
                        .offset(x: w * p)
                }
                Rectangle().fill(palette.muted.opacity(0.6))
                    .frame(width: 1.5, height: geo.size.height + 6)
                    .offset(x: w * threshold / 100 - 0.75)
            }
            .animation(.easeOut(duration: 0.4), value: percent)
        }
        .frame(height: palette.segmented ? 8 : 6)
        .accessibilityElement()
        .accessibilityLabel("\(displayPercent(percent))% usado")
    }

    private func segments(width: CGFloat, filled: Double) -> some View {
        let count = 20, gap: CGFloat = 2
        let seg = (width - gap * CGFloat(count - 1)) / CGFloat(count)
        return HStack(spacing: gap) {
            ForEach(0..<count, id: \.self) { i in
                let start = Double(i) / Double(count), end = Double(i + 1) / Double(count)
                let part = min(max((filled - start) / (end - start), 0), 1)
                ZStack(alignment: .leading) {
                    Rectangle().fill(palette.track)
                    Rectangle().fill(level).frame(width: seg * part)
                }
                .frame(width: seg)
            }
        }
    }
}

/// Listras diagonais para o trecho previsto da barra.
private struct Hatch: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += 4
        }
        return path
    }
}

// MARK: Trilha da sessão

/// Linha fina com as leituras da sessão ao longo da janela de 5 h (do início da sessão até a renovação):
/// mostra se o consumo está acelerando, parado, e quanto da janela já passou.
struct UsageTrail: View {
    @Environment(\.palette) private var palette
    let samples: [UsageSample]
    let resetsAt: Date?
    let now: Date

    private static let window: TimeInterval = 5 * 3600

    var body: some View {
        Canvas { context, size in
            let window = Self.window
            let end = resetsAt ?? now
            let start = end.addingTimeInterval(-window)
            func x(_ date: Date) -> CGFloat { size.width * min(max(date.timeIntervalSince(start) / window, 0), 1) }
            // Trilho da janela inteira e a marca de "agora".
            context.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(palette.line))
            context.fill(Path(CGRect(x: x(now) - 0.5, y: 0, width: 1, height: size.height)), with: .color(palette.line2))
            let points = samples.filter { $0.date >= start }.map { sample in
                CGPoint(x: x(sample.date), y: (size.height - 2) * (1 - min(max(sample.utilization, 0), 100) / 100))
            }
            guard points.count >= 2, let last = points.last else { return }
            var path = Path()
            path.addLines(points)
            context.stroke(path, with: .color(palette.muted), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            context.fill(Path(ellipseIn: CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)), with: .color(palette.text))
        }
        .frame(height: 22)
        .accessibilityLabel("Trilha da sessão na janela de 5 horas")
    }
}

// MARK: Peças pequenas

enum TagStyle { case neutral, ok, warn, crit }

struct Tag: View {
    @Environment(\.palette) private var palette
    let text: String
    var style: TagStyle = .neutral

    var body: some View {
        let (fg, bg): (Color, Color) = switch style {
        case .neutral: (palette.text2, .clear)
        case .ok: (palette.ok, palette.okSoft)
        case .warn: (palette.warn, palette.warnSoft)
        case .crit: (palette.crit, palette.critSoft)
        }
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(fg)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(bg))
            .overlay(Capsule().stroke(style == .neutral ? palette.line2 : .clear))
            .fixedSize()
    }
}

struct Dot: View {
    let color: Color
    var size: CGFloat = 7
    var square = false
    var body: some View {
        RoundedRectangle(cornerRadius: square ? 2 : size / 2).fill(color).frame(width: size, height: size)
    }
}

/// Botão só de ícone, com área de clique de 28 pt e nome para o VoiceOver.
struct IconButton: View {
    @Environment(\.palette) private var palette
    let symbol: String
    let label: String
    var active = false
    var size: CGFloat = 28
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(active ? palette.accent : hover ? palette.text : palette.muted)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(active ? palette.accentSoft : hover ? palette.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Controle segmentado no estilo da janela (o nativo não acompanha as duas paletas).
struct Segmented<T: Hashable>: View {
    @Environment(\.palette) private var palette
    let options: [(T, String)]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, title in
                let on = value == selection
                Button { selection = value } label: {
                    Text(title)
                        .font(.system(size: 12, weight: on ? .medium : .regular))
                        .foregroundStyle(on ? palette.text : palette.muted)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: palette.segmented ? 3 : 5)
                            .fill(on ? palette.bg : .clear)
                            .shadow(color: .black.opacity(on ? 0.15 : 0), radius: 1, y: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: palette.segmented ? 4 : 7).fill(palette.surface2))
        .overlay(RoundedRectangle(cornerRadius: palette.segmented ? 4 : 7).stroke(palette.line))
        .fixedSize()
    }
}

/// Botão de texto: primário (cheio) ou secundário (contorno).
struct PlainButton: View {
    @Environment(\.palette) private var palette
    let title: String
    var primary = true
    var destructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(primary ? palette.bg : destructive ? palette.crit : palette.text)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(primary ? palette.text : palette.surface2))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(primary ? .clear : palette.line2))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}

/// Caixa com borda fina, base de cartões e grupos.
struct Panel<Content: View>: View {
    @Environment(\.palette) private var palette
    var padding: CGFloat = 0
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: palette.radius).fill(palette.surface))
            .overlay(RoundedRectangle(cornerRadius: palette.radius).stroke(palette.line))
    }
}

/// Linha dentro de um `Panel`, com filete entre linhas.
struct PanelRow<Content: View>: View {
    @Environment(\.palette) private var palette
    var first = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            if !first { Rectangle().fill(palette.line).frame(height: 1) }
            HStack(spacing: 10) { content }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(minHeight: 44)
        }
    }
}

// MARK: Arrastar a janela

/// NSView de fundo que arrasta a janela; se o mouse soltar sem mover, conta como clique.
struct DragArea: NSViewRepresentable {
    let onClick: (() -> Void)?
    /// Menu do clique com o botão direito (a área cobre o cartão, então o menu de contexto mora aqui).
    var menu: (() -> NSMenu)? = nil

    func makeNSView(context: Context) -> DragNSView {
        let view = DragNSView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: DragNSView, context: Context) {
        view.onClick = onClick
        view.menuProvider = menu
    }

    final class DragNSView: NSView {
        var onClick: (() -> Void)?
        var menuProvider: (() -> NSMenu)?

        override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }

        // Sem isso, com o app inativo o primeiro clique só ativaria a janela.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            let before = window.frame.origin
            window.performDrag(with: event)
            if window.frame.origin == before { onClick?() }
        }
    }
}

// MARK: Formatação

/// Versão curta para tabelas: "2h48", "33min".
func formatHoursShort(_ seconds: TimeInterval) -> String {
    let minutes = Int((seconds / 60).rounded())
    if minutes < 60 { return "\(minutes)min" }
    return String(format: "%dh%02d", minutes / 60, minutes % 60)
}
