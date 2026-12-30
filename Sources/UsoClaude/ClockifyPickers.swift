import SwiftUI
import UsoClaudeCore

/// Seletor de projeto do Clockify (página e aviso de nova task).
struct ProjectMenu: View {
    @Environment(\.palette) private var palette
    @ObservedObject var clockify: ClockifyStore
    let selected: String?
    let onPick: (String?) -> Void

    var body: some View {
        let project = clockify.state.projects.first { $0.id == selected }
        Menu {
            Button("Sem projeto") { onPick(nil) }
            Divider()
            ForEach(clockify.state.projects) { p in Button(p.name) { onPick(p.id) } }
        } label: {
            HStack(spacing: 5) {
                Dot(color: Color(clockifyHex: project?.color) ?? palette.muted)
                Text(project?.name ?? "Projeto").lineLimit(1)
            }
            .font(.system(size: 12)).foregroundStyle(project == nil ? palette.muted : palette.text2)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("Projeto: \(project?.name ?? "nenhum")")
    }
}

/// Seletor de etiquetas do Clockify (várias ao mesmo tempo).
struct TagsMenu: View {
    @Environment(\.palette) private var palette
    @ObservedObject var clockify: ClockifyStore
    let selected: [String]
    let onPick: ([String]) -> Void

    var body: some View {
        let names = clockify.state.tags.filter { selected.contains($0.id) }.map(\.name)
        Menu {
            ForEach(clockify.state.tags) { tag in
                let on = selected.contains(tag.id)
                Button { onPick(on ? selected.filter { $0 != tag.id } : selected + [tag.id]) } label: {
                    if on { Label(tag.name, systemImage: "checkmark") } else { Text(tag.name) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "tag").font(.system(size: 10.5))
                Text(names.isEmpty ? "Etiquetas" : names.joined(separator: ", ")).lineLimit(1)
            }
            .font(.system(size: 12)).foregroundStyle(names.isEmpty ? palette.muted : palette.text2)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("Etiquetas: \(names.isEmpty ? "nenhuma" : names.joined(separator: ", "))")
    }
}
