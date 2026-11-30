import SwiftUI
import UsoClaudeCore

/// Entrada a editar, ou uma nova (lançamento manual).
enum EditorTarget: Identifiable {
    case new
    case entry(CKTimeEntry)
    var id: String { if case .entry(let e) = self { e.id } else { "nova" } }
}

/// Editor de uma entrada: horários em passos de 15 min (a gravação ainda encaixa e divide pelas faixas).
struct ClockifyEntryEditor: View {
    @Environment(\.palette) private var palette
    @ObservedObject var clockify: ClockifyStore
    let target: EditorTarget
    let close: () -> Void

    @State private var draft: CKEntryDraft
    @State private var day: Date
    @State private var startMinute: Int
    @State private var endMinute: Int
    private let isRunning: Bool

    init(clockify: ClockifyStore, target: EditorTarget, close: @escaping () -> Void) {
        self.clockify = clockify
        self.target = target
        self.close = close
        let cal = Calendar.current
        let now = Date()
        let entry: CKEntryDraft
        switch target {
        case .new:
            let end = floorQuarter(now, calendar: cal)
            entry = CKEntryDraft(start: end.addingTimeInterval(-3600), end: end, description: "", projectId: nil, taskId: nil,
                                 tagIds: [], billable: false)
        case .entry(let e):
            entry = CKEntryDraft(entry: e)
        }
        isRunning = entry.end == nil
        _draft = State(initialValue: entry)
        let start = floorQuarter(entry.start, calendar: cal)
        _day = State(initialValue: cal.startOfDay(for: start))
        let minutes = { (d: Date) in cal.component(.hour, from: d) * 60 + cal.component(.minute, from: d) }
        _startMinute = State(initialValue: minutes(start))
        _endMinute = State(initialValue: minutes(ceilQuarter(entry.end ?? now, calendar: cal)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 13, weight: .semibold))
            TextField("", text: $draft.description, prompt: Text("Descrição")).textFieldStyle(.roundedBorder)
            HStack(spacing: 8) {
                Picker("Projeto", selection: Binding(get: { draft.projectId ?? "" },
                                                     set: { draft.projectId = $0.isEmpty ? nil : $0; draft.taskId = nil })) {
                    Text("Sem projeto").tag("")
                    ForEach(clockify.state.projects) { Text($0.name).tag($0.id) }
                }
                if let projectId = draft.projectId {
                    TaskMenu(clockify: clockify, projectId: projectId, selected: draft.taskId) { draft.taskId = $0 }
                }
            }
            .controlSize(.small)
            if !clockify.state.tags.isEmpty {
                HStack(spacing: 6) {
                    ForEach(clockify.state.tags) { tag in
                        let on = draft.tagIds.contains(tag.id)
                        Button {
                            if on { draft.tagIds.removeAll { $0 == tag.id } } else { draft.tagIds.append(tag.id) }
                        } label: {
                            Text(tag.name).font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(on ? palette.bg : palette.text2)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(on ? palette.text : palette.surface2))
                                .overlay(Capsule().stroke(on ? .clear : palette.line2))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            HStack(spacing: 8) {
                DatePicker("", selection: $day, displayedComponents: .date).labelsHidden().datePickerStyle(.field)
                quarterPicker($startMinute)
                Text("–").foregroundStyle(palette.muted)
                if isRunning {
                    Text("agora").font(.system(size: 12.5)).foregroundStyle(palette.muted)
                } else {
                    quarterPicker($endMinute)
                }
            }
            .controlSize(.small)
            Text(hint).font(.system(size: 11.5)).foregroundStyle(palette.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                PlainButton(title: "Cancelar", primary: false, action: close)
                PlainButton(title: isNew ? "Lançar" : "Salvar") { save() }
            }
        }
        .padding(14)
        .frame(width: 340)
        .background(palette.bg)
    }

    private var isNew: Bool { if case .new = target { true } else { false } }
    private var title: String { isNew ? "Lançar horas" : isRunning ? "Timer em andamento" : "Editar entrada" }
    private var hint: String {
        isRunning ? "O fim é definido ao parar." :
            "Entradas ficam em blocos de 15 min e são divididas pelas faixas de etiqueta do projeto."
    }

    private func quarterPicker(_ minute: Binding<Int>) -> some View {
        Picker("", selection: minute) {
            ForEach(Array(stride(from: 0, to: 1440, by: 15)), id: \.self) { Text(minuteText($0)).tag($0) }
        }
        .labelsHidden().fixedSize()
    }

    private func save() {
        let cal = Calendar.current
        var d = draft
        d.start = cal.date(byAdding: .minute, value: startMinute, to: day) ?? d.start
        if !isRunning {
            var end = cal.date(byAdding: .minute, value: endMinute, to: day) ?? d.start
            if end <= d.start { end = cal.date(byAdding: .day, value: 1, to: end) ?? end }
            d.end = end
        }
        let id: String? = if case .entry(let e) = target { e.id } else { nil }
        Task { await clockify.save(entryId: id, d) }
        close()
    }
}
