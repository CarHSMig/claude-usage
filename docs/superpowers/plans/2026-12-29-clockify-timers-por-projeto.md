# Clockify: timers confirmados, um por projeto — plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** trocar o início automático do Clockify por timers locais, um por repositório, confirmados num aviso no canto da tela, parados por inatividade e gravados no Clockify como entradas fechadas.

**Architecture:** a regra vive no `UsoClaudeCore` como funções puras (`planTimers`, `timerWrites`, `chatCount`) testadas com Swift Testing. O `ClockifyStore` guarda timers e avisos em `clockify.json`, roda a regra a cada 10 s e envia as entradas pela fila `PendingWrite` que já existe. A interface (aviso flutuante, página, Ajustes) só consome o store.

**Tech Stack:** Swift 6.1 SwiftPM, SwiftUI + AppKit, Swift Testing. Sem dependências novas.

**Spec:** `docs/superpowers/specs/2026-12-29-clockify-timers-por-projeto-design.md` (substitui partes de `2026-11-30-clockify-design.md`).

## Global Constraints

- macOS 14+; só Foundation, SwiftUI, AppKit e o que já está no `Package.swift`.
- Interface, mensagens e comentários em pt-BR com acentuação; identificadores em inglês.
- Cores só pelos papéis da `Palette`; números de dados com `dataFont`.
- Nenhum teste faz rede: use `FakeClockifyAPI` (em `ClockifyStoreTests.swift`) e `HoursDB` em arquivo temporário.
- Nenhum pedido novo ao Clockify além de um `POST` por trecho ao parar. Limite de 30 pedidos/hora.
- Limite de inatividade padrão: **1800 s**. Teto do timer avulso: **14400 s**. Grade: 15 min.
- Formato fixo da descrição: `<nome> · N chats` (`· 1 chat` no singular).
- **Sem commits:** a regra do repositório é commitar só a pedido do Carlos. Onde um plano normal diria "commit", deixe as mudanças no working tree.
- O working tree tem mudanças de outros chats (`ClockifySettings.swift`, `DemoShots.swift`, `SettingsView.swift`, `README.md`, entre outros): edite só os trechos necessários, sem reverter nem reformatar o resto.
- Um build/teste por vez: antes, `pgrep -fl "swift-build|swift-test|xctest"`. Rode só `swift test --filter <Suite>` da tarefa.

## Review Focus

1. `clockify.json` gravado pela versão atual (sem os campos novos) abre com a configuração preservada, não como estado vazio — Tarefa 1.
2. Evento de pasta ainda sem projeto resolvido (`project == nil`) não abre aviso nem derruba a regra — Tarefa 2.
3. Sem rede ao parar: o timer sai da lista, a entrada fica pendente, sobe depois e não duplica — Tarefa 4.
4. Timer que atravessa faixas de etiqueta ou a meia-noite: um trecho por faixa, cada um com a sua contagem de chats — Tarefa 3.
5. Nome vazio ou só espaços no aviso vira a branch; sem branch, o nome do repositório — Tarefa 4.

---

## Estrutura de arquivos

| Arquivo | Papel |
|---|---|
| `Sources/UsoClaudeCore/ClockifyTimers.swift` (novo) | Tipos dos timers e avisos, `planTimers`, `chatCount`, `entryDescription`, `timerStart`, `timerWrites` |
| `Sources/UsoClaudeCore/ClockifyState.swift` | Campos novos, leitura tolerante do JSON, migração |
| `Sources/UsoClaudeCore/ClockifyStore.swift` | Ciclo novo e ações dos timers; sai o ciclo automático antigo |
| `Sources/UsoClaudeCore/ClockifyEngine.swift` | Apagado |
| `Sources/UsoClaude/ClockifyPickers.swift` (novo) | Menus de projeto e etiquetas, tirados de `ClockifyView` para servir também ao aviso |
| `Sources/UsoClaude/TimerPromptPanel.swift` (novo) | Painel flutuante e cartão do aviso |
| `Sources/UsoClaude/ClockifyView.swift`, `ClockifySettings.swift`, `AppDelegate.swift`, `DemoShots.swift`, `README.md` | Consumo e documentação |
| `Tests/UsoClaudeCoreTests/ClockifyTimersTests.swift` (novo), `ClockifyStateTests.swift` (novo), `ClockifyStoreTests.swift` (reescrito em parte), `ClockifyEngineTests.swift` (apagado) | Testes |

---

### Tarefa 1: Estado novo e leitura tolerante

**Files:**
- Create: `Sources/UsoClaudeCore/ClockifyTimers.swift` (só os tipos desta tarefa)
- Modify: `Sources/UsoClaudeCore/ClockifyState.swift`
- Test: `Tests/UsoClaudeCoreTests/ClockifyStateTests.swift`

**Interfaces — Produces:**

```swift
public struct LocalTimer: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var repo: String?          // nil = timer avulso (iniciado pela página, sem repositório)
    public var name: String           // sem o sufixo de chats
    public var projectId: String?
    public var taskId: String?
    public var tagIds: [String]
    public var billable: Bool
    public var start: Date            // já na grade de 15 min
    public var lastActivity: Date
}
public struct StoppedTimer: Codable, Sendable, Equatable {   // o último timer parado de um repositório
    public var name: String; public var projectId: String?; public var taskId: String?
    public var tagIds: [String]; public var billable: Bool; public var end: Date
}
public struct TimerPrompt: Codable, Sendable, Equatable, Identifiable {
    public let repo: String; public let branch: String?; public let promptAt: Date
    public var id: String { repo }
}
public struct LegacyAutoEntry: Codable, Sendable, Equatable { public let id: String; public var lastActivity: Date; public var running: Bool }
```

Em `ClockifyConfig`: novos `askOnPrompt = true` e `mutedRepos: [String] = []`; `idleLimit` padrão `1800`; `autoStart` e `enabledSince` continuam lidos (chaves antigas) mas deixam de ser usados.
Em `ClockifyState`: novos `timers: [LocalTimer]`, `prompts: [TimerPrompt]`, `lastTimers: [String: StoppedTimer]`, `snoozed: [String: Date]` (repositório → quando ele disse "Agora não"), `cutNotice: String?`; `autoEntries` passa a ser `[LegacyAutoEntry]`; saem `cursors`, `runningMemo`, `activityFloor`.
Os dois tipos ganham `init(from:)` com `decodeIfPresent` e o valor padrão em cada campo.

- [ ] **Passo 1: testes que falham** (`@Suite struct ClockifyStateTests`)

```swift
@Test func arquivoAntigoMantemAConfiguracao() throws {
    // JSON no formato de hoje: config com autoStart/idleLimit 7200/projectForRepo, autoEntries com task/sessionIds, cursors, runningMemo.
    let state = try JSONDecoder().decode(ClockifyState.self, from: Data(oldJSON.utf8))
    #expect(state.config.workspaceId == "w")
    #expect(state.config.projectForRepo == ["proteo": "p1"])
    #expect(state.config.askOnPrompt)
    #expect(state.config.idleLimit == 1800)          // 7200 (padrão antigo) vira 1800
    #expect(state.autoEntries == [LegacyAutoEntry(id: "e1", lastActivity: last, running: true)])
    #expect(state.timers.isEmpty && state.prompts.isEmpty)
}
@Test func limiteEscolhidoPeloUsuarioFica() throws { /* idleLimit 3600 no JSON continua 3600 */ }
@Test func estadoNovoVaiEVolta() throws { /* encode → decode de um estado com timers, prompts, lastTimers, snoozed é igual */ }
```

`oldJSON` deve ser montado codificando à mão as chaves que a versão atual grava (veja `ClockifyState`/`ClockifyConfig`/`AutoEntry` no git: `git show HEAD:Sources/UsoClaudeCore/ClockifyState.swift`). Datas no formato padrão do `JSONEncoder` (segundos desde 2001).

- [ ] **Passo 2:** `swift test --filter ClockifyStateTests` → falha de compilação (tipos inexistentes).
- [ ] **Passo 3:** implementar os tipos e os `init(from:)`. A troca 7200 → 1800 acontece no `init(from:)` de `ClockifyConfig` só quando a chave `askOnPrompt` não existe no arquivo (arquivo antigo).
- [ ] **Passo 4:** `swift test --filter ClockifyStateTests` → passa. O alvo `UsoClaudeCore` não vai compilar por inteiro até a Tarefa 4 se `ClockifyStore`/`ClockifyEngine` usarem campos removidos: nesta tarefa **mantenha** `cursors`, `runningMemo` e `activityFloor` e o tipo `AutoEntry` intactos e acrescente `LegacyAutoEntry` como leitura paralela (`legacyAuto`) só na Tarefa 4. Ajuste os `#expect` acima de acordo: nesta tarefa o teste de `autoEntries` confere apenas `id`, `lastActivity` e `running`.

---

### Tarefa 2: Regra pura dos timers

**Files:**
- Modify: `Sources/UsoClaudeCore/ClockifyTimers.swift`
- Test: `Tests/UsoClaudeCoreTests/ClockifyTimersTests.swift`

**Interfaces — Consumes:** `LocalTimer`, `StoppedTimer`, `TimerPrompt`, `ActivityEvent` (`HoursDB.swift`), `ceilQuarter`.
**Produces:**

```swift
public struct TimerInput: Sendable {
    public var now: Date
    public var activity: [ActivityEvent]        // eventos com `project` resolvido ou não
    public var timers: [LocalTimer]
    public var prompts: [TimerPrompt]
    public var lastEnds: [String: Date]         // repositório → fim do último timer parado
    public var snoozed: [String: Date]
    public var muted: Set<String>
    public var askOnPrompt: Bool
    public var idleLimit: TimeInterval
    public var looseLimit: TimeInterval         // 14400
}
public enum TimerAction: Equatable, Sendable {
    case touch(id: UUID, lastActivity: Date)
    case stop(id: UUID, end: Date, cut: Bool)   // cut = avulso que bateu o teto
    case openPrompt(TimerPrompt)
    case closePrompt(repo: String)
    case unsnooze(repo: String)
}
public func planTimers(_ input: TimerInput, calendar: Calendar) -> [TimerAction]
```

Regras (da spec):
- Atividade de um repositório = todos os eventos com `project == repo`. Eventos com `project == nil` são ignorados.
- **Timer com repositório:** percorre os eventos depois de `lastActivity` em ordem; para no primeiro buraco `> idleLimit`. Se a última atividade mudou → `.touch`. Se houve buraco ou `now − última > idleLimit` → `.stop(end: ceilQuarter(última), cut: false)`.
- **Timer avulso (`repo == nil`):** `now − start >= looseLimit` → `.stop(end: start + looseLimit, cut: true)`.
- **Bloco atual de R:** a sequência final de eventos de R sem buraco `> idleLimit` cujo último evento está a `<= idleLimit` de `now`. Só existe para repositório sem timer rodando *depois* das paradas desta mesma chamada (um timer parado nesta chamada não conta como rodando, e só entram no bloco os eventos depois do seu fim).
- **Abrir aviso:** `askOnPrompt`, R fora de `muted`, sem aviso aberto, com bloco atual, e existe no bloco um `UserPromptSubmit` com `ts > lastEnds[R]` (ou qualquer um, sem `lastEnds`); o primeiro deles é o `promptAt`, e a `branch` é a desse evento. Silenciado se `snoozed[R] >= início do bloco`.
- **Fechar aviso:** aviso aberto de R e R sem bloco atual → `.closePrompt`.
- **Limpar silêncio:** `snoozed[R]` existe e R não tem bloco atual, ou `snoozed[R] < início do bloco` → `.unsnooze`.

- [ ] **Passo 1: testes que falham** (`@Suite struct ClockifyTimersTests`; helpers `t(h, m)` e `ev(_ ts, _ event, repo:, session:, branch:)` como em `ClockifyStoreTests.swift`; `idleLimit` 1800)

```swift
@Test func promptSemTimerAbreAviso()            // prompt 16:02 em proteo, now 16:03 → [.openPrompt(TimerPrompt(repo: "proteo", branch: "main", promptAt: t(16,2)))]
@Test func doisChatsDoMesmoProjetoUmAviso()     // prompts 16:02 (s1) e 16:04 (s2) → um openPrompt com promptAt 16:02
@Test func projetosDiferentesUmAvisoCadaUm()    // proteo 16:00 e usage 16:15 → dois openPrompt
@Test func comTimerRodandoNaoPergunta()         // timer de proteo + prompt novo → só .touch
@Test func avisoAbertoNaoRepete()
@Test func promptAntigoNaoAbre()                // prompt 14:00, now 16:00 → []
@Test func soFerramentaNaoAbre()                // só PostToolUse no bloco → []
@Test func eventoSemProjetoEIgnorado()          // project nil → []
@Test func desligadoOuCaladoNaoAbre()           // askOnPrompt false; depois muted ["proteo"]
@Test func agoraNaoSilenciaOBloco()             // snoozed 16:05, prompts 16:02 e 16:20 → []
@Test func silencioAcabaDepoisDoBuraco()        // snoozed 16:05, prompt 17:00 (buraco > 30 min) → [.unsnooze, .openPrompt(promptAt 17:00)]
@Test func timerParaNaUltimaAtividade()         // timer lastActivity 16:10, now 16:41 → [.stop(end: 16:15, cut: false)]
@Test func ferramentaMantemTimerVivo()          // PostToolUse 16:30, now 16:45 → [.touch(16:30)]
@Test func appFechadoParaNoPrimeiroBuraco()     // lastActivity 16:10; eventos 16:20 e 18:00; now 18:01 → touch 16:20, stop 16:30, openPrompt(promptAt 18:00)
@Test func outroProjetoNaoMantemVivo()          // timer proteo, atividade só em usage → stop
@Test func retomadaSoComPromptDepoisDoFim()     // lastEnds proteo 16:30; prompt 16:20 e ferramenta 16:35 → []; com prompt 16:40 → openPrompt(16:40)
@Test func avisoSemRespostaSome()               // prompts [proteo], última atividade há 31 min → [.closePrompt]
@Test func avulsoParaNoTeto()                   // repo nil, start 12:00, now 16:00 → [.stop(end: 16:00, cut: true)]
@Test func avulsoNaoSegueAtividade()            // repo nil, start 15:00, sem eventos, now 15:50 → []
```

Cada teste escreve os `#expect(planTimers(...) == [...])` com os valores acima.

- [ ] **Passo 2:** `swift test --filter ClockifyTimersTests` → falha (função inexistente).
- [ ] **Passo 3:** implementar `planTimers` em `ClockifyTimers.swift`. Ordem das ações: timers (na ordem de `input.timers`), depois repositórios em ordem alfabética (`unsnooze`, `closePrompt`, `openPrompt`).
- [ ] **Passo 4:** `swift test --filter ClockifyTimersTests` → passa.

---

### Tarefa 3: Entrada que sobe para o Clockify

**Files:**
- Modify: `Sources/UsoClaudeCore/ClockifyTimers.swift`
- Test: `Tests/UsoClaudeCoreTests/ClockifyTimersTests.swift`

**Interfaces — Consumes:** `fitEntry`, `floorQuarter`, `ceilQuarter` (`QuarterHour.swift`); `splitByWindows`, `segmentTags`, `windowTag`, `TagWindow` (`TagWindows.swift`); `PendingWrite`, `CKEntryDraft`.
**Produces:**

```swift
/// Chats distintos que receberam ao menos um prompt do repositório em [from, to).
public func chatCount(_ activity: [ActivityEvent], repo: String, from: Date, to: Date) -> Int
/// "Nome · 3 chats", "Nome · 1 chat"; sem sufixo quando chats é nil ou 0.
public func entryDescription(name: String, chats: Int?) -> String
/// Início na grade: hora do prompt para baixo, nunca antes do fim do timer anterior do repositório.
public func timerStart(promptAt: Date, previousEnd: Date?, calendar: Calendar) -> Date
/// Uma gravação `.create` por trecho de faixa; vazio se não sobrar nada na grade.
public func timerWrites(timer: LocalTimer, end: Date, windows: [TagWindow], activity: [ActivityEvent],
                        calendar: Calendar) -> [PendingWrite]
```

`timerWrites`: `fitEntry(start: timer.start, end: end, previousEnd: nil, nextStart: nil)`, depois `splitByWindows`; em cada trecho, `tagIds = segmentTags(timer.tagIds, segmentTag:, windows:)` e `description = entryDescription(name: timer.name, chats: timer.repo.map { chatCount(activity, repo: $0, from: trecho.start, to: trecho.end) })`.

- [ ] **Passo 1: testes que falham**

```swift
@Test func contaSoChatsComPrompt()          // s1 prompt, s2 só PostToolUse, s3 prompt em outro repo, s4 prompt fora do período → 1
@Test func descricaoComSufixo()             // ("Relatório", 3) → "Relatório · 3 chats"; 1 → "Relatório · 1 chat"; 0 e nil → "Relatório"
@Test func inicioNaoVoltaAntesDoAnterior()  // prompt 11:05, previousEnd 11:00 → 11:00; prompt 11:05, previousEnd 11:15 → 11:15; sem anterior → 11:00
@Test func entradaSimples()                 // timer 16:00, end 16:40, sem faixas, 2 chats → 1 write .create, 16:00–16:45, "Nome · 2 chats", entryId nil
@Test func divideNaFaixaComContagemPorTrecho()
// faixas comercial 08–18 ("com") e extra 18–22 ("ext"); timer 17:00 com tagIds ["com"]; end 19:00;
// s1 prompt 17:10, s2 prompt 17:40, s1 prompt 18:20 → 2 writes: 17:00–18:00 ["com"] "Nome · 2 chats"; 18:00–19:00 ["ext"] "Nome · 1 chat"
@Test func atravessaMeiaNoite()             // timer 23:30, end 00:20 do dia seguinte, sem faixas → um write 23:30–00:30
@Test func avulsoSemSufixo()                // repo nil → descrição igual ao nome
@Test func minimoDeQuinzeMinutos()          // start 16:00, end 16:00 → 16:00–16:15
```

- [ ] **Passo 2:** `swift test --filter ClockifyTimersTests` → falha.
- [ ] **Passo 3:** implementar as quatro funções.
- [ ] **Passo 4:** `swift test --filter ClockifyTimersTests` → passa.

---

### Tarefa 4: Store — ciclo novo e ações

**Files:**
- Modify: `Sources/UsoClaudeCore/ClockifyStore.swift`, `Sources/UsoClaudeCore/ClockifyState.swift`
- Delete: `Sources/UsoClaudeCore/ClockifyEngine.swift`, `Tests/UsoClaudeCoreTests/ClockifyEngineTests.swift`
- Modify (só para compilar): `Sources/UsoClaude/ClockifyView.swift`, `Sources/UsoClaude/ClockifySettings.swift`, `Sources/UsoClaude/DemoShots.swift`
- Test: `Tests/UsoClaudeCoreTests/ClockifyStoreTests.swift`

**Interfaces — Consumes:** tudo das Tarefas 1–3.
**Produces (em `ClockifyStore`):**

```swift
public func tick() async                                   // flushPending → migração → planTimers (até 3 voltas)
public func promptDefaults(repo: String) -> CKEntryDraft   // projeto do vínculo, etiqueta da faixa do início, descrição vazia
public func confirmPrompt(repo: String, draft: CKEntryDraft)   // nome vazio → branch do aviso → repo
public func resumePrompt(repo: String)                     // usa state.lastTimers[repo]
public func dismissPrompt(repo: String)                    // "Agora não": snoozed[repo] = now
public func muteRepo(_ repo: String)                       // fecha o aviso e põe em config.mutedRepos
public func unmuteRepo(_ repo: String)
public func startTimer(_ draft: CKEntryDraft) async        // pela página; ver regra abaixo
public func stopTimer(id: UUID) async                      // fim = agora
public func updateTimer(id: UUID, _ change: (inout LocalTimer) -> Void)
public func liveChatCount(_ timer: LocalTimer) -> Int
public var waiting: [CKEntryDraft]                         // pendências `.create`, para "aguardando envio"
public func continueEntry(_ entry: CKTimeEntry) async      // = startTimer com os dados dela
```

Saem: `isAuto`, `stopRunning`, `checkRunning`, `closeAuto`, `reconcileAutoEntries`, `currentRunningState`, `engineConfig`, `engineInput`, e em `ClockifyState` os campos `cursors`, `runningMemo`, `activityFloor` e o tipo `AutoEntry` (vira `LegacyAutoEntry`, decodificado da chave `autoEntries`). `running: CKTimeEntry?` fica, só leitura: o timer em andamento no site.

Regras:
- `tick`: precisa de `isConfigured`. Lê `db.activity(since: min(menor lastActivity dos timers, now − max(idleLimit, 86400)))`. Aplica as ações: `.touch` atualiza; `.stop` chama a parada (abaixo) e, com `cut`, grava `cutNotice = "O timer avulso \"<nome>\" foi parado ao completar 4 h"`; `.openPrompt`/`.closePrompt`/`.unsnooze` mexem no estado.
- **Parar um timer** (automático ou à mão): remove de `state.timers`; se tem repositório, grava `lastTimers[repo]` (com o `end` do último trecho, ou `ceilQuarter(end)` se não houver trecho); acrescenta `timerWrites(...)` a `state.pending` e chama `flushPending`. As janelas são as de `config.windows[timer.projectId]`.
- **Confirmar aviso:** `start = timerStart(promptAt: aviso.promptAt, previousEnd: lastTimers[repo]?.end)`; `lastActivity = max(promptAt, última atividade de R)`; etiquetas = `segmentTags(draft.tagIds, segmentTag: windowTag(at: start, ...), windows:)`; remove o aviso e `snoozed[repo]`. Não fala com a rede.
- **Retomar:** igual, com nome, projeto, task, faturável e etiquetas do `lastTimers[repo]`, trocando a etiqueta de faixa pela do novo início.
- **`startTimer` (página):** repositórios ligados ao `projectId` em `config.projectForRepo`; exatamente um → timer daquele repositório (`start = timerStart(promptAt: now, previousEnd: lastTimers[repo]?.end)`); se ele já tem timer → `message = "Já existe um timer em andamento em <repo>"`. Zero ou mais de um → avulso; se já existe um avulso → `message = "Já existe um timer avulso em andamento"`.
- **Migração:** no primeiro `tick` com `autoEntries` rodando: `api.running`; se a entrada em andamento tem o mesmo id, enfileira `closingWrites(entry:end: ceilQuarter(lastActivity), ...)` (função que já existe); em qualquer caso esvazia `autoEntries`.
- `flushPending`, `save`, `delete`, `loadEntries`, listas, `testConnection`, orçamento: como hoje (tirando as referências removidas). `updateConfig` deixa de mexer em `enabledSince`/`activityFloor`.
- Interface: nesta tarefa só o mínimo para compilar (trocar `clockify.stopRunning()` por nada visível, remover o `Tag "automático"`, trocar `autoStart` por `askOnPrompt` no toggle). O desenho final vem na Tarefa 5.

- [ ] **Passo 1: testes que falham** — apague de `ClockifyStoreTests.swift` os testes do ciclo automático antigo (início sozinho, parada de 2 h, recuperação de blocos, `checkRunning`, reconciliação) e mantenha os de `save`/`delete`/listas/orçamento/fila. Acrescente:

```swift
@Test func promptAbreAvisoENaoFalaComARede()        // tick → state.prompts == [proteo]; api.count("create") == 0, api.count("running") == 0
@Test func confirmarCriaTimerComInicioDoPrompt()    // prompt 16:02, confirma às 16:10 com nome "Relatório" → timers[0].start == 16:00, name "Relatório", projectId "p1", tagIds ["com"]
@Test func nomeVazioUsaABranch()                    // draft.description "  " → name == "feat/x"; evento sem branch → name == "proteo"
@Test func paradaPorInatividadeGravaEntradaFechada()
// prompts de s1 (16:02) e s2 (16:20), confirma, clock → 16:51, tick → timers vazio; api.entriesList == [16:00–16:30, "Relatório · 2 chats", p1, ["com"]]; lastTimers["proteo"].end == 16:30
@Test func retomarCriaEntradaNova()                 // depois da parada, prompt 17:10, tick → aviso; resumePrompt → timer start 17:00 com mesmo nome; a entrada antiga não muda
@Test func agoraNaoNaoPerguntaDeNovoNoBloco()       // dismissPrompt, novo prompt 5 min depois, tick → prompts vazio
@Test func calarProjeto()                           // muteRepo → config.mutedRepos == ["proteo"], sem aviso em prompts futuros; unmuteRepo volta
@Test func doisProjetosDoisTimers()                 // proteo 16:00 e usage 16:15 confirmados → 2 timers; parar os dois → 2 entradas sobrepostas
@Test func semRedeAoPararFicaPendenteENaoDuplica()  // api.failNext["create"] = .network("x"); stopTimer → timers vazio, pending.count == 1, waiting.count == 1; novo tick sem erro → entriesList.count == 1, pending vazio
@Test func timerSobreviveAReabertura()              // novo ClockifyStore com o mesmo stateURL → timers iguais
@Test func iniciarPelaPaginaComVinculoUnico()       // startTimer(projectId "p1") → timer.repo == "proteo"; segundo startTimer → message "Já existe um timer em andamento em proteo"
@Test func avulsoParaEm4hComAviso()                 // startTimer sem projeto às 12:00; clock 16:00; tick → entrada 12:00–16:00 sem sufixo; cutNotice contém "4 h"
@Test func entradaAutomaticaAntigaEFechada()        // estado com autoEntries [e1 rodando, lastActivity 15:40] e entrada e1 em andamento na API → após tick, e1 termina 15:45 e autoEntries vazio
```

- [ ] **Passo 2:** `swift test --filter ClockifyStoreTests` → falha de compilação.
- [ ] **Passo 3:** implementar no store e no estado; apagar `ClockifyEngine.swift` e `ClockifyEngineTests.swift`; ajustar a interface só para compilar.
- [ ] **Passo 4:** `swift test --filter Clockify` → passam `ClockifyStateTests`, `ClockifyTimersTests`, `ClockifyStoreTests`, `ClockifyClientTests`. `swift build` → compila.

---

### Tarefa 5: Página Clockify e Ajustes

**Files:**
- Create: `Sources/UsoClaude/ClockifyPickers.swift`
- Modify: `Sources/UsoClaude/ClockifyView.swift`, `Sources/UsoClaude/ClockifySettings.swift`

**Interfaces — Produces:** `struct ProjectMenu: View` (`clockify`, `selected: String?`, `onPick: (String?) -> Void`) e `struct TagsMenu: View` (`clockify`, `selected: [String]`, `onPick: ([String]) -> Void`), movidos de `projectMenu`/`tagsMenu` de `ClockifyView` sem mudar a aparência. `TaskMenu` já é reutilizável.

- [ ] **Passo 1:** mover os dois menus para `ClockifyPickers.swift` e usar em `ClockifyView`.
- [ ] **Passo 2:** `timerBar` vira duas partes:
  - **"Em andamento":** um item por `clockify.state.timers` — nome editável (`updateTimer`), `ProjectMenu`, `TaskMenu`, `TagsMenu`, tempo corrido (`TimelineView`, `dataFont`), `Tag` com o repositório ou "avulso", contagem `"N chats"` (`liveChatCount`) e "Parar" (`stopTimer`). Tooltip no `Tag`: `"Para sozinho depois de <limite> sem atividade em <repo>"` ou `"Para sozinho ao completar 4 h"`.
  - **Novo timer:** a linha atual de rascunho com "Iniciar" (`startTimer`).
- [ ] **Passo 3:** na lista de entradas: itens de `clockify.waiting` no topo do dia com `Tag(text: "aguardando envio")`; a entrada de `clockify.running` (do site) com `Tag(text: "em andamento no site")` e sem botões de parar. `cutNotice` aparece na mesma faixa de `message`.
- [ ] **Passo 4:** texto do estado sem conta: "Com a chave da API, o app pergunta qual task marcar quando você começa a trabalhar com o Claude, para o timer depois de 30 min parado e mantém tudo em blocos de 15 min."
- [ ] **Passo 5:** `ClockifySettings.autoRows`: título "Perguntar ao começar a trabalhar", detalhe "Um aviso no canto da tela; nada é marcado sem você confirmar" (ou o de hooks inativos), toggle em `askOnPrompt`. "Parar depois de": detalhe "Sem atividade do Claude no projeto; o fim fica na última atividade", `Stepper` `in: 900...14400, step: 900`. Nova linha "Projetos sem aviso": lista de `config.mutedRepos` com botão "Voltar a perguntar" (`unmuteRepo`); some quando vazia.
- [ ] **Passo 6:** `swift build` → compila. A conferência visual é a Tarefa 7.

---

### Tarefa 6: O aviso flutuante

**Files:**
- Create: `Sources/UsoClaude/TimerPromptPanel.swift`
- Modify: `Sources/UsoClaude/AppDelegate.swift`

**Interfaces — Produces:**

```swift
struct TimerPromptCard: View      // init(clockify: ClockifyStore, prompt: TimerPrompt)
@MainActor final class TimerPromptController   // init(clockify: ClockifyStore, palette/variante a partir de Preferences); func start()
```

- [ ] **Passo 1:** `TimerPromptCard`, largura fixa 320, no estilo `Panel` do app:
  - **Nova task:** cabeçalho `"<repo> · iniciar uma task?"`; `TextField` com `prompt: Text(prompt.branch ?? prompt.repo)`; `ProjectMenu`, `TaskMenu`, `TagsMenu` partindo de `clockify.promptDefaults(repo:)`; botões "Agora não" (`dismissPrompt`, também Esc) e "Iniciar" (`confirmPrompt`, também Enter); menu "…" com "Não perguntar neste projeto" (`muteRepo`).
  - **Retomada** (quando `clockify.state.lastTimers[repo] != nil` e o usuário não tocou em "Nova task"): cabeçalho `"<repo> · parado desde HH:mm"`, nome e `projeto · etiquetas` do timer anterior; botões "Agora não", "Nova task" (troca para o formulário) e "Retomar" (`resumePrompt`).
- [ ] **Passo 2:** `TimerPromptController` observa `clockify.$state` (só `prompts`) e mantém um `NSPanel` por repositório: `styleMask: [.borderless, .nonactivatingPanel]`, `level = .floating`, `becomesKeyOnlyIfNeeded = true`, `hidesOnDeactivate = false`, `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]`, fundo transparente com sombra, `canBecomeKey` verdadeiro (subclasse) para o campo de texto aceitar teclado depois de um clique. Mostrar com `orderFrontRegardless()` (nunca `makeKeyAndOrderFront` nem `NSApp.activate`). Posição: canto superior direito de `NSScreen.main?.visibleFrame`, margem 12; os seguintes empilham para baixo com 8 de espaço, na ordem de `prompts`. Ao sumir um aviso, fechar o painel e reposicionar os demais.
- [ ] **Passo 3:** em `AppDelegate.applicationDidFinishLaunching`, criar e iniciar o controlador depois de `clockify.start()`, com o mesmo `palette`/`variant` da janela principal (veja como `RootView` os injeta).
- [ ] **Passo 4:** `swift build` → compila.

---

### Tarefa 7: Capturas, README e conferência real

**Files:**
- Modify: `Sources/UsoClaude/DemoShots.swift`, `README.md`

- [ ] **Passo 1:** em `DemoShots`, preparar o `clockify` de demonstração com dois timers em andamento (um por repositório) e acrescentar às peças avulsas `("aviso-nova-task", ...)` e `("aviso-retomada", ...)` com `TimerPromptCard`. Remover a chamada `clockify.tick()` se ela passar a abrir avisos indesejados nas capturas da página.
- [ ] **Passo 2:** `swift run UsoClaude --demo-shots <pasta do scratchpad>` e olhar as capturas `*-clockify`, `ajustes-clockify`, `aviso-nova-task`, `aviso-retomada`: textos sem corte, cores pela `Palette`, nada sobreposto.
- [ ] **Passo 3:** README, seção "Clockify" (linhas ~163–195): trocar a descrição do início automático, da parada de 2 h e da recuperação com o app fechado pelo novo fluxo (aviso, um timer por projeto, parada em 30 min, retomada, sufixo `· N chats`, a entrada só aparece no site ao parar, timer avulso com teto de 4 h, "não perguntar neste projeto"). Seção "Privacidade e segurança": dizer que o nome da task digitado no aviso fica em `clockify.json` e vai para o Clockify. Não mexer em trechos de outros assuntos.
- [ ] **Passo 4:** `swift test --filter Clockify` → tudo verde; `swift build` → compila.
- [ ] **Passo 5 (com o Carlos):** conferência que a spec exige e que nenhum teste cobre — a API do Clockify aceitar entradas fechadas sobrepostas. Depois de instalar (`./scripts/build-app.sh --install`, só com o aval dele), rodar dois timers de projetos diferentes ao mesmo tempo, parar os dois e conferir no site que as duas entradas subiram. Se o Clockify recusar, parar e voltar a ele: a spec não tem plano B.
