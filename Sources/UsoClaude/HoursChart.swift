import SwiftUI
import UsoClaudeCore

/// Barras empilhadas por conta (uma por hora no Dia, uma por dia nos demais), com escala, tooltip e seleção.
struct HoursChart: View {
    @Environment(\.palette) private var palette
    @Environment(\.variant) private var variant
    let buckets: [Bucket]
    let accounts: [String]
    let hourly: Bool
    /// Colunas selecionadas (destacadas; as demais ficam apagadas enquanto houver seleção).
    var selected: Set<Int> = []
    let color: (String) -> Color
    /// Clique numa coluna, pelo índice.
    var onTap: ((Int) -> Void)?

    @State private var hovered: Int?

    /// Topo da escala em horas cheias (mínimo 1 h), para as linhas de grade caírem em valores redondos.
    private var scaleHours: Double { max(1, (buckets.map(\.total).max() ?? 0) / 3600).rounded(.up) }

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { geo in
                let slot = geo.size.width / CGFloat(max(buckets.count, 1))
                ZStack(alignment: .topLeading) {
                    grid(width: geo.size.width, height: geo.size.height)
                    HStack(alignment: .bottom, spacing: min(3, slot * 0.25)) {
                        ForEach(buckets.indices, id: \.self) { i in
                            bar(buckets[i], height: geo.size.height)
                                .background(hovered == i ? palette.hover : .clear)
                                .opacity(selected.isEmpty || selected.contains(i) ? 1 : 0.35)
                                .overlay(RoundedRectangle(cornerRadius: 2)
                                    .stroke(palette.accent, lineWidth: selected.contains(i) ? 1.5 : 0))
                                .contentShape(Rectangle())
                                .onTapGesture { onTap?(i) }
                        }
                    }
                    if let i = hovered, buckets.indices.contains(i), buckets[i].total > 0 {
                        tooltip(buckets[i])
                            .fixedSize()
                            .offset(x: min(max(0, CGFloat(i) * slot - 60), geo.size.width - 170), y: -8)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point): hovered = min(buckets.count - 1, max(0, Int(point.x / slot)))
                    case .ended: hovered = nil
                    }
                }
            }
            .frame(height: 96)
            .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 1) }
            axis
        }
        .accessibilityElement()
        .accessibilityLabel("Gráfico de horas de IA, \(buckets.count) colunas")
    }

    private func grid(width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .topTrailing) {
            ForEach([1.0, 0.5], id: \.self) { fraction in
                let y = height * (1 - fraction)
                Path { p in p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: width, y: y)) }
                    .stroke(palette.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                Text(gridLabel(scaleHours * fraction))
                    .dataFont(10, variant: variant).foregroundStyle(palette.muted)
                    .padding(.horizontal, 3)
                    .background(palette.bg)
                    .offset(y: y - 7)
            }
        }
        .allowsHitTesting(false)
    }

    private func gridLabel(_ hours: Double) -> String {
        hours == hours.rounded() ? "\(Int(hours))h" : String(format: "%.1fh", hours).replacingOccurrences(of: ".", with: ",")
    }

    private func bar(_ bucket: Bucket, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            ForEach(accounts.reversed(), id: \.self) { account in
                let seconds = bucket.byAccount[account] ?? 0
                if seconds > 0 {
                    Rectangle().fill(color(account))
                        .frame(height: max(1, height * CGFloat(seconds / (scaleHours * 3600))))
                }
            }
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2))
        .frame(maxWidth: .infinity)
    }

    private func tooltip(_ bucket: Bucket) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(bucketLabel(bucket)).fontWeight(.semibold)
                Text("· \(formatHours(bucket.total))")
            }
            ForEach(accounts, id: \.self) { account in
                if let s = bucket.byAccount[account], s > 0 {
                    HStack(spacing: 5) { Dot(color: color(account), size: 6); Text("\(account) \(formatHours(s))") }
                }
            }
            ForEach(bucket.byProject.sorted { $0.value > $1.value }.prefix(4), id: \.key) { project, s in
                Text("\(project) \(formatHours(s))").foregroundStyle(palette.muted)
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(palette.text)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 7).fill(palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(palette.line2))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 6)
    }

    private func bucketLabel(_ bucket: Bucket) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        if hourly {
            formatter.dateFormat = "HH:mm"
            return "\(formatter.string(from: bucket.start))–\(formatter.string(from: bucket.end.addingTimeInterval(-60)))"
        }
        formatter.dateFormat = "EEE, dd/MM"
        return formatter.string(from: bucket.start).replacingOccurrences(of: ".", with: "")
    }

    private var axis: some View {
        HStack {
            ForEach(axisLabels, id: \.self) { label in
                Text(label)
                if label != axisLabels.last { Spacer() }
            }
        }
        .dataFont(10.5, variant: variant)
        .foregroundStyle(palette.muted)
    }

    private var axisLabels: [String] {
        if hourly { return ["00h", "06h", "12h", "18h", "23h"] }
        guard let first = buckets.first, let last = buckets.last else { return [] }
        let formatter = DateFormatter()
        formatter.dateFormat = "dd/MM"
        if buckets.count <= 2 { return [formatter.string(from: first.start), formatter.string(from: last.start)] }
        let mid = buckets[buckets.count / 2]
        return [formatter.string(from: first.start), formatter.string(from: mid.start), formatter.string(from: last.start)]
    }
}
