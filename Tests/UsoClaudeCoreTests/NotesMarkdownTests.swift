import Foundation
import Testing
@testable import UsoClaudeCore

private func line(_ text: String, done: Bool = false) -> NoteLine { NoteLine(text: text, done: done) }

@Test func markdownExportsSectionsChecklistAndRemarks() {
    let md = notesMarkdown([
        line("revisar PR 5735", done: true),
        line("Proteo:"),
        line("subir build #proteo"),
        line("- aguardando suporte"),
        line("   "),
        line("- obs solta"),
    ], title: "Notas de ter, 27/10")
    #expect(md == """
    # Notas de ter, 27/10

    - [x] revisar PR 5735

    ## Proteo

    - [ ] subir build #proteo
      > aguardando suporte
      > obs solta
    """)
}

@Test func markdownWithoutTitleAndEmptyNote() {
    #expect(notesMarkdown([line("a")]) == "- [ ] a")
    #expect(notesMarkdown([line("")]) == "")
    #expect(notesMarkdown([line("Seção:"), line("- nota")]) == "## Seção\n\n> nota")
}

@Test func refinerEncodesLinesInItsSyntax() {
    let text = NoteRefiner.encode([line("Proteo:"), line("rev pr", done: true), line("ver log"), line(""), line("- obs")])
    #expect(text == "Proteo:\n[x] rev pr\n[ ] ver log\n- obs")
}

@Test func refinerParsesModelOutput() {
    let lines = NoteRefiner.parse("""
    ```
    Proteo:
    [x] Revisar o PR 5735
    - [ ] Conferir os logs #proteo
    [ ]
    - aguardando o suporte
    ```
    """)
    #expect(lines.map(\.text) == ["Proteo:", "Revisar o PR 5735", "Conferir os logs #proteo", "- aguardando o suporte"])
    #expect(lines.map(\.done) == [false, true, false, false])
}

@Test func refinerRequestUsesHaikuWithoutSamplingParams() {
    let body = NoteRefiner.requestBody([line("x")])
    #expect(body["model"] as? String == "claude-haiku-5-5")
    #expect(body["temperature"] == nil)
    #expect((body["output_config"] as? [String: String])?["effort"] == "low")
}

@Test func refinerWithoutKeyFailsBeforeNetwork() async {
    let refiner = NoteRefiner(key: { nil })
    #expect(!refiner.hasKey)
    await #expect(throws: NoteRefinerError.noKey) { try await refiner.refine([line("x")]) }
}
