# Mecanismos novos do Uso Claude — Plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implementar os 15 mecanismos sugeridos em 2026-11-27 (relance, previsão, análise de horas, organização de contas, notas e integração com o macOS) sobre a interface redesenhada.

**Architecture:** Toda regra nova nasce como função pura testável em `UsoClaudeCore` (Swift Testing), e a interface (`Sources/UsoClaude`) só a consome. Preferências novas entram em `Preferences` (UserDefaults); nada novo vai para o `accounts.json`. O CLI para Atalhos é um executável novo, porque o hook nunca pode imprimir nada.

**Tech Stack:** Swift 6.1, SwiftPM, SwiftUI + AppKit (macOS 14+), SQLite (já existente), Swift Testing, Carbon (atalho global).

**Spec:** a lista de 15 itens aprovada pelo usuário na conversa de 2026-11-27 ("gostei de tudo, pode planejar e implementar tudo"); sistema visual em `DESIGN.md`; produto em `PRODUCT.md`.

## Global Constraints

- Interface e mensagens em português do Brasil; números de dados via `dataFont` (tabular no Grafite, SF Mono no Relatório).
- Cores só pelos papéis de `Palette` (DESIGN.md: "Cor Tem Motivo"); âmbar = acima do limite de aviso, vermelho = ≥ 90% ou previsão de esgotar.
- macOS 14 como mínimo (`Package.swift`); sem dependências externas.
- Testes: rodar só os arquivos tocados (`swift test --filter <Suite>`); suíte inteira só no fim de cada fase.
- O hook (`UsoClaudeHook`) continua sem imprimir nada e saindo com 0.
- Nunca consultar o servidor mais do que hoje: os mecanismos novos reaproveitam as leituras existentes.

## Review Focus

1. Nenhuma conta com previsão de esgotar (ou todas esgotando): a recomendação ainda indica a de menor uso semanal, sem ficar vazia → teste em Task 1.
2. Período anterior sem horas: a comparação mostra "—", nunca "+∞%" ou divisão por zero → teste em Task 5.
3. Nota com `#Projeto` em maiúsculas/acentos, ou projeto inexistente: casa sem diferenciar maiúsculas; tag sem projeto não quebra a aba Horas → teste em Task 9.
4. CSV com vírgula, aspas ou quebra de linha no título da sessão: campo entre aspas com aspas duplicadas → teste em Task 6.
5. `status.json` ausente ou antigo: o CLI diz "sem dados (abra o Uso Claude)" e sai com código 1, sem travar → teste em Task 11.

---

## Fase A — Nunca ser pego de surpresa (itens 1–4)

### Task 1: Recomendação que considera a previsão (item 1)

**Files:**
- Modify: `Sources/UsoClaudeCore/Recommendation.swift`, `Sources/UsoClaudeCore/UsageStore.swift:69-79` (`recommendedLabel`)
- Test: `Tests/UsoClaudeCoreTests/RecommendationForecastTests.swift`

**Interfaces:**
- Produces: `public func recommended(_ usages: [String: Usage], exhausting: Set<String>) -> String?` — exclui as contas de `exhausting`; se isso esvaziar a lista, usa a regra antiga sobre todas. A versão de um argumento continua existindo (chama a nova com `[]`).
- Produces: `UsageStore.exhaustingLabels(now: Date = Date()) -> Set<String>` — rótulos com `sessionExhaustion(for:now:) != nil`.

- [ ] Escrever `recommendationSkipsAccountForecastToRunOut` (a: semana 10%/sessão 50% esgotando; b: semana 30%/sessão 20% → indica "b"), `recommendationFallsBackWhenAllExhausting` (as duas esgotando → mesma resposta de `recommended(_:)`), `recommendationIgnoresUnknownExhaustingLabel`.
- [ ] Rodar `swift test --filter RecommendationForecastTests` → falha (função inexistente).
- [ ] Implementar e fazer `recommendedLabel` passar `exhaustingLabels()`.
- [ ] Rodar o filtro + `StoreTests` → passa.
- [ ] Commit: "Recomendação descarta conta com previsão de esgotar antes de renovar".

### Task 2: Histórico curto da sessão no cartão (item 3)

**Files:**
- Modify: `Sources/UsoClaudeCore/UsageStore.swift` (expor amostras), `Sources/UsoClaude/OverviewView.swift` (cartão), `Sources/UsoClaude/Components.swift` (novo `UsageTrail`)
- Test: `Tests/UsoClaudeCoreTests/StoreTests.swift`

**Interfaces:**
- Produces: `UsageStore.sessionSamples(for label: String) -> [UsageSample]` (cópia das amostras da janela atual, ordem cronológica).
- Produces: `struct UsageTrail: View { let samples: [UsageSample]; let resetsAt: Date?; let now: Date }` — linha de 1,5 pt, eixo x = últimas 5 h até `now`, eixo y = 0–100 %, cor `palette.muted`; último ponto em `palette.text`. Altura 22 pt. Só aparece com ≥ 2 amostras.

- [ ] Teste `sessionSamplesResetWhenWindowRenews` (duas leituras subindo, terceira menor → só 1 amostra).
- [ ] Rodar → falha; implementar o acessor; rodar → passa.
- [ ] Inserir `UsageTrail` sob a barra da Sessão no cartão (não no compacto). Conferir nas capturas `--demo-shots` (o demo já semeia 2 leituras).
- [ ] Commit: "Cartão da conta mostra a trilha da sessão nas últimas 5 h".

### Task 3: Aviso de previsão (item 4)

**Files:**
- Modify: `Sources/UsoClaudeCore/Alerts.swift`, `Sources/UsoClaude/AppDelegate.swift` (`checkLimits`), `Sources/UsoClaude/Preferences.swift`, `Sources/UsoClaude/SettingsView.swift` (grupo Avisos)
- Test: `Tests/UsoClaudeCoreTests/ForecastAlertTests.swift`

**Interfaces:**
- Produces: `public func evaluateForecastAlerts(_ exhaustions: [String: Date], usages: [String: Usage], notified: inout [String: Double], lead: TimeInterval, now: Date) -> [LimitAlert]` — um aviso por conta e janela de sessão (chave `"<conta>.forecast"` = minuto do `resetsAt`) quando `exhaustion - now <= lead`. Título `"<conta>: sessão acaba ~HH:MM"`; corpo `"No ritmo atual. Use a <outra> (sessão X% livre)."` com `recommended(_:exhausting:)` sobre as outras, ou `"Nenhuma outra conta com folga."`.
- Produces: `Preferences.forecastAlertLead: TimeInterval` (padrão 1800; 0 = desligado), chave `alerts.forecastLead`.

- [ ] Testes: `forecastAlertFiresOnceWithinLead`, `forecastAlertSilentBeyondLead`, `forecastAlertRearmsOnNewWindow`, `forecastAlertSuggestsRoomyAccount`.
- [ ] Rodar → falha; implementar; rodar → passa.
- [ ] Ligar em `checkLimits` (mesmo dicionário persistido `limitAlertsNotified`) e no Ajustes: linha "Avisar antes de esgotar" com Picker Desligado / 15 min / 30 min / 1 h.
- [ ] Commit: "Aviso de previsão antes de a sessão acabar".

### Task 4: Número na barra de menus (item 2)

**Files:**
- Create: `Sources/UsoClaude/StatusItemLabel.swift`
- Modify: `Sources/UsoClaude/AppDelegate.swift`, `Preferences.swift`, `SettingsView.swift` (grupo Janela)

**Interfaces:**
- Produces: `enum MenuBarDisplay: String, CaseIterable { case icon, session, sessionAndWeek }` em `Preferences.menuBarDisplay` (chave `ui.menuBar`, padrão `.session`).
- Produces: `func statusItemTitle(store: UsageStore, display: MenuBarDisplay) -> NSAttributedString?` — conta indicada; `.session` = "62%", `.sessionAndWeek` = "62 · 41" (livres); âmbar/vermelho pelos mesmos limites de `MeterBar`; `nil` em `.icon`.

- [ ] Implementar; o `AppDelegate` troca `squareLength` por `variableLength`, assina `store.$states`, `store.$identities` e `prefs.$menuBarDisplay` e atualiza `button.attributedTitle` ao lado do ícone.
- [ ] Verificar: build + o item mostra o número após abrir o app instalado (verificação manual descrita no relatório; não há captura do NSStatusItem).
- [ ] Commit: "Barra de menus mostra quanto resta da conta indicada".

---

## Fase B — Análise de horas (itens 5–8)

### Task 5: Comparação com o período anterior (item 5)

**Files:**
- Modify: `Sources/UsoClaudeCore/HoursStore.swift` (`reload`), `Sources/UsoClaudeCore/HoursReport.swift`, `Sources/UsoClaude/HoursView.swift`
- Test: `Tests/UsoClaudeCoreTests/ComparisonTests.swift`

**Interfaces:**
- Produces: `public func percentChange(_ current: TimeInterval, _ previous: TimeInterval) -> Double?` (`nil` se `previous < 60`).
- Produces: `HoursStore.previousReport: HoursReport?` (`@Published`, mesmo filtro, `period.previous(calendar:)`).
- UI: ao lado do total "+18% vs. semana anterior" (âmbar nunca; texto `muted`); na tabela, coluna nenhuma nova — tooltip `.help` na linha com o valor anterior.

- [ ] Testes: `percentChangeBasic` (120 min vs 100 min = 20), `percentChangeNilWhenNoPrevious` (Review Focus 2), `percentChangeNegative`.
- [ ] Rodar → falha; implementar; rodar → passa; `HoursStoreTests` passa.
- [ ] Commit: "Horas comparadas com o período anterior".

### Task 6: Exportar CSV (item 7)

**Files:**
- Create: `Sources/UsoClaudeCore/Export.swift`
- Modify: `Sources/UsoClaude/HoursView.swift` (botão "Exportar CSV…" na barra de período, `NSSavePanel`, nome `uso-claude-<período>.csv`)
- Test: `Tests/UsoClaudeCoreTests/ExportTests.swift`

**Interfaces:**
- Produces: `public func csvReport(_ report: HoursReport, titles: [String: String], calendar: Calendar) -> String` — cabeçalho `projeto,conta,sessao,titulo,inicio,horas`; `inicio` em `yyyy-MM-dd HH:mm`; `horas` com ponto e 2 casas; uma linha por sessão; separador `\n`.

- [ ] Testes: `csvHasHeaderAndOneRowPerSession`, `csvQuotesCommasQuotesAndNewlines` (Review Focus 4: título `Ajuste, "fino"\nlinha` → `"Ajuste, ""fino""\nlinha"`).
- [ ] Rodar → falha; implementar; rodar → passa.
- [ ] Commit: "Exporta as horas do período em CSV".

### Task 7: Mapa de calor dos últimos 12 meses (item 6)

**Files:**
- Modify: `Sources/UsoClaudeCore/HoursStore.swift`, `Sources/UsoClaudeCore/HoursReport.swift`
- Create: `Sources/UsoClaude/HeatmapView.swift`
- Modify: `Sources/UsoClaude/HoursView.swift` (seção "Últimos 12 meses" abaixo da tabela, recolhível, estado em `@AppStorage("hoursHeatmapOpen")`)
- Test: `Tests/UsoClaudeCoreTests/HeatmapTests.swift`

**Interfaces:**
- Produces: `public func heatLevel(_ seconds: TimeInterval, max: TimeInterval) -> Int` (0 sem horas; 1–4 por quartis de `max`).
- Produces: `HoursStore.yearBuckets: [Bucket]` (`@Published`, `makeReport` de `.custom(hoje-364d, hoje)`, recalculado no máximo a cada 10 min ou quando o filtro muda).
- UI: grade 7 linhas (seg→dom) × 53 colunas, células 7 pt com 2 pt de vão, rampa de 5 passos de `palette.fill` (opacidades 0.08/0.3/0.5/0.75/1), tooltip `.help` "qui, 27/11 · 5h 15min", clique abre o dia em Horas. No Relatório, a mesma grade em tons de cinza.

- [ ] Testes: `heatLevelZeroWithoutHours`, `heatLevelQuartiles` (max 4h: 30min→1, 1h30→2, 2h30→3, 4h→4).
- [ ] Rodar → falha; implementar; rodar → passa.
- [ ] Commit: "Mapa de calor das horas dos últimos 12 meses".

### Task 8: Metas por projeto (item 8)

**Files:**
- Modify: `Sources/UsoClaudeCore/HoursReport.swift`, `Sources/UsoClaude/Preferences.swift`, `HoursView.swift`, `SettingsView.swift` (grupo "Cores dos projetos" vira "Projetos": cor + meta semanal em horas, campo numérico, vazio = sem meta)
- Test: `Tests/UsoClaudeCoreTests/BudgetTests.swift`

**Interfaces:**
- Produces: `public struct BudgetStatus: Equatable { public let fraction: Double; public let projectedOver: Bool }` e `public func budgetStatus(used: TimeInterval, weeklyBudget: TimeInterval, elapsedFraction: Double) -> BudgetStatus` (`projectedOver` = `used / max(elapsedFraction, 0.05) > weeklyBudget`).
- Produces: `Preferences.projectBudgets: [String: Double]` (horas/semana; chave `budgets.projects`).
- UI: só na visão Semana; a linha do projeto ganha "3h / 20h" e a barra fica âmbar se `projectedOver`, vermelha se `fraction ≥ 1`.

- [ ] Testes: `budgetUnderPace`, `budgetProjectedOver` (8h usadas com 25% da semana e meta 20h → over), `budgetIgnoresTinyElapsed`.
- [ ] Rodar → falha; implementar; rodar → passa.
- [ ] Commit: "Metas semanais de horas por projeto".

---

## Fase C — Contas, notas, resumo e CLI (itens 9–12 e 15)

### Task 9: Notas ligadas a projetos (item 11)

**Files:**
- Modify: `Sources/UsoClaudeCore/Notes.swift`, `HoursView.swift` (linha do projeto mostra "2 notas" com `.help` listando os itens pendentes), `NotesView.swift` (realça `#tag` em `palette.accent`)
- Test: `Tests/UsoClaudeCoreTests/NotesTests.swift`

**Interfaces:**
- Produces: `public func noteTags(_ lines: [NoteLine]) -> [String: [NoteLine]]` — chave em minúsculas sem `#`; tag = `#` seguido de letras, números, `-`, `_`, `.`; só itens pendentes (`.item`, não feitos).

- [ ] Testes: `noteTagsCaseInsensitive` (`#Proteo` e `#proteo` na mesma chave — Review Focus 3), `noteTagsSkipDoneAndHeadings`, `noteTagsAllowsDashesAndDots` (`#usage-tokens`).
- [ ] Rodar → falha; implementar; rodar → passa.
- [ ] Commit: "Notas com #projeto aparecem nas Horas".

### Task 10: Rótulos trabalho/pessoal e alerta de conta trocada (item 9)

**Files:**
- Modify: `Sources/UsoClaudeCore/HoursReport.swift`, `Preferences.swift`, `SettingsView.swift` (conta: Picker "Uso: Trabalho / Pessoal / —"; projeto: o mesmo), `OverviewView.swift` (aviso discreto abaixo da frase de decisão quando houver troca hoje)
- Test: `Tests/UsoClaudeCoreTests/TagMismatchTests.swift`

**Interfaces:**
- Produces: `public enum UsageTag: String, Codable, CaseIterable { case work, personal }`.
- Produces: `public struct TagMismatch: Equatable { public let project: String; public let account: String; public let seconds: TimeInterval }` e `public func tagMismatches(_ projects: [ProjectRow], accountTags: [String: UsageTag], projectTags: [String: UsageTag]) -> [TagMismatch]` — só pares com as duas tags definidas e diferentes, ordenados por `seconds` decrescente.
- Produces: `Preferences.accountTags`, `Preferences.projectTags` (`[String: String]` no UserDefaults, chaves `tags.accounts` / `tags.projects`).
- Texto: "proteo usou a conta pessoal hoje (40min)".

- [ ] Testes: `mismatchWhenTagsDiffer`, `noMismatchWhenTagMissing`, `mismatchesSortedBySeconds`.
- [ ] Rodar → falha; implementar; rodar → passa.
- [ ] Commit: "Rótulos trabalho/pessoal e aviso de conta trocada".

### Task 11: Status para o app Atalhos via CLI (item 15)

**Files:**
- Create: `Sources/UsoClaudeCore/StatusSnapshot.swift`, `Sources/UsoClaudeCLI/main.swift`
- Modify: `Package.swift` (novo `.executableTarget(name: "UsoClaudeCLI", dependencies: ["UsoClaudeCore"])`), `scripts/build-app.sh` (copia para `Contents/MacOS/uso-claude`), `AppDelegate.swift` (grava o snapshot após cada atualização), `SettingsView.swift` (linha "Atalhos e terminal" com o caminho do CLI e botão "Copiar")
- Test: `Tests/UsoClaudeCoreTests/StatusSnapshotTests.swift`

**Interfaces:**
- Produces: `public struct StatusSnapshot: Codable, Equatable { generatedAt: Date; recommended: String?; accounts: [Entry] }`, `Entry { label: String; session: Int?; weekly: Int?; sessionResetsAt: Date?; exhaustsAt: Date? }`; arquivo `DataPaths.root/status.json`.
- Produces: `public func statusText(_ snapshot: StatusSnapshot?, now: Date) -> (text: String, exitCode: Int32)` — `nil` ou `generatedAt` > 15 min → `("sem dados recentes (abra o Uso Claude)", 1)`; senão `"Use claude (62% livre)\nclaude: sessão 38% · semana 41%\n…"` e 0.
- CLI: `uso-claude` (texto), `uso-claude --json` (o snapshot), `uso-claude recomendada` (só o rótulo). Ações de Atalhos usam "Executar script de shell".

- [ ] Testes: `statusTextMissingSnapshot` e `statusTextStaleSnapshot` (Review Focus 5), `statusTextListsAccountsAndRecommendation`, `snapshotRoundTripsJSON`.
- [ ] Rodar → falha; implementar; rodar → passa; `swift build` gera `uso-claude`.
- [ ] Commit: "CLI uso-claude para Atalhos e terminal".

### Task 12: Troca rápida de conta (item 10)

**Files:**
- Create: `Sources/UsoClaudeCore/Launch.swift`
- Modify: `OverviewView.swift` (menu de contexto do cartão: "Copiar comando", "Abrir Terminal com esta conta"), `AppDelegate.swift` (menu da barra: submenu "Usar conta")
- Test: `Tests/UsoClaudeCoreTests/LaunchTests.swift`

**Interfaces:**
- Produces: `public func exportCommand(for account: Account, home: String) -> String` — `export CLAUDE_CONFIG_DIR="~/.claude-proteo"` (para `~/.claude` devolve `unset CLAUDE_CONFIG_DIR`); aspas escapadas.
- Produces: `public func terminalScript(for account: Account, home: String) -> String` — `#!/bin/zsh -l` + o comando + `cd ~` + `exec $SHELL -l`; o app grava em `FileManager.temporaryDirectory/uso-claude-<conta>.command` (0700) e abre com `NSWorkspace.open` (Terminal, sem permissão de automação).

- [ ] Testes: `exportCommandUsesTildeAndQuotes`, `exportCommandDefaultDirUnsets`, `terminalScriptStartsLoginShell`.
- [ ] Rodar → falha; implementar; rodar → passa.
- [ ] Commit: "Usar conta: copiar comando ou abrir Terminal já configurado".

### Task 13: Resumo do dia (item 12)

**Files:**
- Modify: `Sources/UsoClaudeCore/Export.swift`, `NotesView.swift` (botão "Resumo do dia" no cabeçalho abre um painel com o texto e "Copiar")
- Test: `Tests/UsoClaudeCoreTests/ExportTests.swift`

**Interfaces:**
- Produces: `public func dailySummary(day: Date, report: HoursReport, notes: [NoteLine], calendar: Calendar) -> String` — Markdown: `## Resumo de qui, 27/11`, `**Horas de IA:** 5h 15min`, lista de projetos (`- usage-tokens: 2h45`), `**Concluído:**` (itens feitos), `**Pendente:**` (itens pendentes); seções vazias omitidas.

- [ ] Testes: `summaryListsProjectsDoneAndPending`, `summaryOmitsEmptySections`.
- [ ] Rodar → falha; implementar; rodar → passa.
- [ ] Commit: "Resumo do dia pronto para copiar".

---

## Fase D — Integração com o macOS (itens 13–14)

### Task 14: Atalho global ⌥⌘U (item 14)

**Files:**
- Create: `Sources/UsoClaude/GlobalHotKey.swift` (Carbon `RegisterEventHotKey`; sem permissão de Acessibilidade)
- Modify: `AppDelegate.swift`, `Preferences.swift` (`globalHotKey: Bool`, padrão `true`, chave `ui.hotkey`), `SettingsView.swift` (Janela: "Mostrar/ocultar com ⌥⌘U")

**Interfaces:**
- Produces: `final class GlobalHotKey { init?(keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void); deinit }` — `nil` se o registro falhar (atalho já em uso): o Ajustes mostra "⌥⌘U já está em uso por outro app".

- [ ] Implementar; verificar com build e, no app instalado, ⌥⌘U alternando a janela (manual, descrito no relatório).
- [ ] Commit: "Atalho global ⌥⌘U para mostrar/ocultar".

### Task 15: Widget (item 13) — **depende de decisão do usuário**

O WidgetKit exige uma extensão de app (`.appex`) assinada e embutida, que o SwiftPM sozinho não gera. Caminho: criar um projeto Xcode (via XcodeGen, gerado por `project.yml` versionado) que reaproveita `UsoClaudeCore` e adiciona o alvo `UsoClaudeWidget` lendo o `status.json` da Task 11 por um App Group. Muda o build (`build-app.sh` passa a usar `xcodebuild`) e exige um Apple ID para assinar o App Group. Fica como plano separado, executado só se o usuário aprovar; até lá o item 15 (CLI) cobre o uso em Atalhos e o item 2 cobre o relance fora da janela.

---

## Fechamento

- [ ] `swift test` completo (só aqui) e `swift build -c release`.
- [ ] `UsoClaude --demo-shots .impeccable/review/native` atualizado com os estados novos (trilha, comparação, mapa de calor, meta, aviso de conta trocada) e revisão visual pelo `impeccable-finish-reviewer` em passe de veredito.
- [ ] Atualizar `README.md` (seções novas) e pedir ao `impeccable-documenter` a atualização do `DESIGN.md` (componentes novos: UsageTrail, Heatmap, meta).
