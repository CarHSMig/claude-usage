import SwiftUI
import UsoClaudeCore

/// Ajustes › Claude API: a chave usada pelo botão "Aprimorar com IA" das Notas (modelo Haiku).
struct ClaudeAPISettingsGroup: View {
    @State private var keyDraft = ""
    @State private var hasKey = false
    @State private var status: String?

    var body: some View {
        SettingsGroup(title: "Claude API",
                      footer: "Usada só quando você pede para aprimorar notas. Modelo \(NoteRefiner.model); cobrado no Console da Anthropic.") {
            PanelRow(first: true) {
                if hasKey {
                    SettingsLabel(title: "Chave cadastrada", detail: status ?? "Guardada no Keychain")
                    PlainButton(title: "Remover chave", primary: false, destructive: true) {
                        KeychainSecret.anthropic.delete()
                        hasKey = false
                        status = nil
                    }
                } else {
                    SettingsLabel(title: "Chave da API",
                                  detail: status ?? "No Console da Anthropic: Settings › API keys (sk-ant-…)")
                    SecureField("", text: $keyDraft, prompt: Text("sk-ant-…"))
                        .textFieldStyle(.roundedBorder).frame(width: 150).controlSize(.small)
                    PlainButton(title: "Salvar") { save() }
                        .disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .onAppear { hasKey = KeychainSecret.anthropic.read() != nil }
    }

    private func save() {
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try KeychainSecret.anthropic.save(key)
            keyDraft = ""
            hasKey = true
            status = "Guardada no Keychain"
        } catch {
            status = "Não foi possível guardar a chave no Keychain"
        }
    }
}
