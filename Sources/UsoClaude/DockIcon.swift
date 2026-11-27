import AppKit
import Combine
import SwiftUI
import UsoClaudeCore

/// O que aparece no ícone do Dock: a conta indicada, quanto resta da sessão e as barras de sessão e semana.
struct DockTileView: View {
    @ObservedObject var store: UsageStore

    /// Tamanho de projeto do ícone; a view é escalada para o tamanho real do tile.
    static let designSize: CGFloat = 128

    var body: some View {
        GeometryReader { geometry in
            tile.scaleEffect(geometry.size.width / Self.designSize, anchor: .topLeading)
        }
    }

    private var tile: some View {
        content
            .padding(.horizontal, 16).padding(.vertical, 15)
            .frame(width: Self.designSize - 12, height: Self.designSize - 12, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 27)
                    .fill(LinearGradient(colors: [Color(red: 0.165, green: 0.172, blue: 0.2), Color(red: 0.09, green: 0.094, blue: 0.11)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 27).stroke(.white.opacity(0.08), lineWidth: 1))
            )
            .padding(6)
    }

    @ViewBuilder private var content: some View {
        if let label = store.recommendedLabel, case .ok(let usage, let stale)? = store.states[label] {
            VStack(alignment: .leading, spacing: 0) {
                Text(label)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color(white: 0.68))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(100 - displayPercent(usage.session.utilization))")
                        .font(.system(size: 46, weight: .semibold).monospacedDigit())
                    Text("%").font(.system(size: 18, weight: .medium)).foregroundStyle(Color(white: 0.68))
                }
                .foregroundStyle(.white)
                Spacer(minLength: 0)
                VStack(spacing: 5) {
                    bar(usage.session.utilization, opacity: 1)
                    bar(usage.weekly.utilization, opacity: 0.6)
                }
            }
            .opacity(stale ? 0.5 : 1)
        } else {
            Text("–").font(.system(size: 60, weight: .semibold)).foregroundStyle(Color(white: 0.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func bar(_ utilization: Double, opacity: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(white: 0.24))
                Capsule().fill(.white.opacity(opacity)).frame(width: geo.size.width * min(utilization, 100) / 100)
            }
        }
        .frame(height: 6)
    }
}

/// Troca o ícone do app no Dock pelos anéis de uso, atualizados a cada mudança dos números.
/// Com o app fechado, o Dock mostra o ícone estático (`AppIcon.icns`).
@MainActor
final class DockIcon {
    private let hosting: NSHostingView<DockTileView>
    private var subscription: AnyCancellable?

    init(store: UsageStore) {
        hosting = NSHostingView(rootView: DockTileView(store: store))
        let tile = NSApp.dockTile
        hosting.frame = NSRect(origin: .zero, size: tile.size)
        tile.contentView = hosting
        // `states` emite no willSet: redesenha na volta do run loop, já com os números novos.
        subscription = Publishers.Merge3(store.$states.map { _ in () }, store.$refreshing.map { _ in () },
                                         store.$identities.map { _ in () })
            .sink { [weak self] in DispatchQueue.main.async { self?.redraw() } }
    }

    private func redraw() {
        let tile = NSApp.dockTile
        hosting.frame = NSRect(origin: .zero, size: tile.size)
        tile.display()
    }
}
