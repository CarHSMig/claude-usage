---
version: 1
slug: "sources-usoclaude-rootview-swift"
primary_target: "Sources/UsoClaude/RootView.swift"
related_targets: ["prototype/pro.html","Sources/UsoClaude/UsageView.swift"]
---

# Janela principal do Uso Claude

Escopo: a janela flutuante inteira (Visão geral, Horas de IA, Notas, Ajustes), o modo compacto, o ícone do Dock e o menu da barra. Modo: Operate.
Público e tarefa: dev que alterna contas do Claude Code; relance (quanto resta, qual usar) e análise ocasional de horas e notas.
Restrições: português do Brasil; todas as funções anteriores mantidas; Ajustes novos (contas no app gravando accounts.json, cores de contas e projetos, limite de aviso, aviso de renovação, intervalo de atualização, estilo, aparência); app nativo macOS 14+ em SwiftUI.
Histórico: a direção "Linhas do metrô" (prototype/index.html) foi construída e recusada pelo usuário ("queria um design mais profissional, mais sério"). A direção atual veio de prototype/pro.html, aprovada com as duas variantes disponíveis nos Ajustes.

## Direction contract

THESIS: Uma ferramenta de trabalho sóbria, no nível de Linear/Raycast e dos Ajustes do macOS: a decisão (qual conta usar) dita em uma frase no topo e os números em barras finas com o limite de aviso marcado. Recusa o popover de barras verde/amarelo/vermelho que a categoria inteira usa.
OWN-WORLD: Grafite: neutros de grafite (#141518 / branco), uma cor de destaque índigo, cores de série por conta, SF Pro com algarismos tabulares, filetes de 1 px, cantos de 10 pt. Relatório: preto e branco puros, números em SF Mono, barras segmentadas em 20 blocos, cantos de 4 pt, abas sublinhadas. Estados só em âmbar (≥ limite de aviso) e vermelho (≥ 90%).
STORY: Num relance a pessoa lê a frase de decisão e as barras de sessão/semana de cada conta, vê o que esgota e quando renova; com um clique vai às Horas (gráfico com escala + tabela ordenável de projetos e sessões), às Notas (checklist) ou aos Ajustes.
FIRST VIEWPORT: Grafite: barra lateral de 184 pt (marca, Visão geral/Horas de IA/Notas/Ajustes, lista de contas com % da sessão, "Atualizado às"), cabeçalho com título e botões atualizar/compacto/fixar; frase de decisão; um cartão por conta com Sessão (5 h) e Semana lado a lado; três atalhos (horas hoje, projeto mais ativo, notas pendentes). Relatório: o mesmo conteúdo em 440 pt com abas no topo e barras empilhadas.
FORM: seed: none (pinned) — "agora sim ficou do caralho aprovado" sobre prototype/pro.html; "As duas (opção nos Ajustes)". Interação assinatura: a previsão de esgotar aparece como trecho hachurado em vermelho na barra da sessão, com "Esgota ~HH:MM". Movimento: só a barra anima ao mudar (ease-out 0,4 s).
FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
