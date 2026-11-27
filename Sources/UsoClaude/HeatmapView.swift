import SwiftUI
import UsoClaudeCore

/// Mapa de calor dos últimos 12 meses: uma célula por dia (linhas seg→dom, colunas = semanas), intensidade por quartil.
/// Passar o mouse mostra o dia e as horas; clicar abre o dia na aba Horas.
struct HeatmapView: View {
    @Environment(\.palette) private var palette
    @Environment(\.variant) private var variant
    let buckets: [Bucket]
    let calendar: Calendar
    let onOpenDay: (Date) -> Void

    @State private var hovered: Int?
    private static let gap: CGFloat = 2
    private static let opacities: [Double] = [0.08, 0.3, 0.5, 0.75, 1]

    /// Linha (0 = segunda) do primeiro dia, para alinhar as semanas.
    private var firstRow: Int { (calendar.component(.weekday, from: buckets.first?.start ?? Date()) + 5) % 7 }
    private var columns: Int { (buckets.count + firstRow + 6) / 7 }
    private var maxTotal: TimeInterval { buckets.map(\.total).max() ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let cell = cellSize(width: geo.size.width)
                Canvas { context, _ in
                    for (index, bucket) in buckets.enumerated() {
                        let level = heatLevel(bucket.total, max: maxTotal)
                        let rect = frame(index, cell: cell)
                        context.fill(Path(roundedRect: rect, cornerRadius: variant == .report ? 1 : 1.5),
                                     with: .color(palette.fill.opacity(Self.opacities[level])))
                        if index == hovered {
                            context.stroke(Path(roundedRect: rect.insetBy(dx: -1, dy: -1), cornerRadius: 2),
                                           with: .color(palette.accent), lineWidth: 1.2)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let point) = phase { hovered = index(at: point, cell: cell) } else { hovered = nil }
                }
                .gesture(SpatialTapGesture().onEnded { value in
                    if let i = index(at: value.location, cell: cell) { onOpenDay(buckets[i].start) }
                })
            }
            .frame(height: 7 * 10)
            HStack(spacing: 4) {
                Text(caption).font(.system(size: 11.5)).foregroundStyle(palette.muted)
                Spacer()
                Text("menos").font(.system(size: 10.5)).foregroundStyle(palette.muted)
                ForEach(Self.opacities.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1.5).fill(palette.fill.opacity(Self.opacities[i])).frame(width: 8, height: 8)
                }
                Text("mais").font(.system(size: 10.5)).foregroundStyle(palette.muted)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Mapa de calor das horas de IA nos últimos 12 meses")
    }

    private var caption: String {
        guard let i = hovered, buckets.indices.contains(i) else {
            let days = buckets.filter { $0.total > 0 }.count
            return "\(days) \(days == 1 ? "dia" : "dias") com IA · total \(formatHours(buckets.reduce(0) { $0 + $1.total }))"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.dateFormat = "EEE, dd/MM/yyyy"
        let day = formatter.string(from: buckets[i].start).replacingOccurrences(of: ".", with: "")
        return "\(day) · \(buckets[i].total > 0 ? formatHours(buckets[i].total) : "sem horas")"
    }

    /// Lado da célula para as semanas caberem na largura (máx. 9 pt, para não ficar alto demais).
    private func cellSize(width: CGFloat) -> CGFloat {
        min(9, (width - Self.gap * CGFloat(columns - 1)) / CGFloat(max(columns, 1)))
    }

    private func frame(_ index: Int, cell: CGFloat) -> CGRect {
        let slot = index + firstRow
        return CGRect(x: CGFloat(slot / 7) * (cell + Self.gap), y: CGFloat(slot % 7) * (cell + Self.gap), width: cell, height: cell)
    }

    private func index(at point: CGPoint, cell: CGFloat) -> Int? {
        let column = Int(point.x / (cell + Self.gap)), row = Int(point.y / (cell + Self.gap))
        guard row >= 0, row < 7, column >= 0 else { return nil }
        let index = column * 7 + row - firstRow
        return buckets.indices.contains(index) ? index : nil
    }
}
