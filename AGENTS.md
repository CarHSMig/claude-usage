# Uso Claude — guia para agentes de código

Vale para qualquer agente que trabalhe neste repositório (Claude Code, Antigravity/Gemini, outros).
O `CLAUDE.md` e o `GEMINI.md` apontam para cá e só acrescentam o que é específico de cada ferramenta.

## O que é

App nativo de Mac (SwiftUI + AppKit, macOS 14+) que mostra, de relance, quanto resta dos limites de uso
das contas do Claude Code (sessão de 5 h e semana), qual conta usar agora, as horas de IA por projeto,
notas do dia e um tracker do Clockify. Produto em `PRODUCT.md`, sistema visual em `DESIGN.md`, uso e
privacidade no `README.md`, specs e planos em `docs/superpowers/`.

## Comunicação

- Responda ao usuário (Carlos) **sempre em português do Brasil**, com acentuação correta. Interface,
  mensagens do app, comentários e mensagens de commit também em pt-BR; identificadores em inglês.
- Ele trabalha com vários chats em paralelo: pare para perguntar só quando a resposta depender dele;
  no resto, escolha a opção mais conservadora e reversível, diga qual foi e siga.

## Estrutura

| Pasta | O que tem |
|---|---|
| `Sources/UsoClaude` | O app: janela (Grafite/Relatório/compacto), páginas, Ajustes, Dock, barra de menus |
| `Sources/UsoClaudeCore` | Lógica sem interface (uso, contas, alertas, horas, notas, Clockify). **Toda regra nova nasce aqui como código puro e testável**; a interface só consome |
| `Sources/UsoClaudeHook` | Hook chamado pelo Claude Code; nunca imprime nada e sempre sai com 0 |
| `Sources/UsoClaudeCLI` | O `uso-claude`, para terminal e app Atalhos |
| `Widget` | Widget (WidgetKit), compilado pelo `scripts/build-app.sh` |
| `Tests/UsoClaudeCoreTests` | Testes do Core (Swift Testing: `@Test`, `#expect`) |
| `docs/superpowers` | `specs/` (desenhos aprovados) e `plans/` (planos de implementação) |

Peças centrais do fluxo de uso: `Usage.swift` (`Usage`, `LimitWindow`), `UsageClient.swift`
(protocolo `UsageSource` + `LiveUsageSource`), `UsageStore.swift` (estados, timer, backoff),
`Credentials.swift` (`runProcess`, leitura do Keychain), `OverviewView.swift` (cartões das contas).

## Comandos

```bash
swift build                                   # compila
swift test --filter <Suite>                   # testes só do que mudou
swift run UsoClaude --demo-shots <pasta>      # capturas de todas as telas com dados de demonstração
./scripts/build-app.sh --install              # compila em release e instala em /Applications
```

## Regras do projeto

- **Sem dependências externas.** Só Foundation, SwiftUI, AppKit, WidgetKit, SQLite3 e o que já está no
  `Package.swift`.
- **TDD:** teste falhando primeiro (pelo motivo certo), implementação mínima, refatoração com testes
  verdes. Fontes externas (rede, processos, disco) entram por protocolo e são trocadas por fakes nos
  testes; nenhum teste faz rede nem roda binário de verdade.
- **Cores só pelos papéis da `Palette`** (DESIGN.md, "Cor Tem Motivo"): âmbar acima do limite de aviso,
  vermelho a partir de 90% ou com previsão de esgotar. Números de dados com `dataFont`.
- **Nunca consultar servidores mais do que o necessário:** reaproveite o ciclo de atualização existente
  (`refreshInterval`, 150 s por padrão) e o backoff do `UsageStore`.
- **Segredos:** o app só lê logins que outras ferramentas já mantêm (Keychain do Claude Code) e nunca
  copia, grava, renova ou registra em log um token. Chaves próprias (Clockify, Claude API) ficam no
  Keychain via `KeychainSecret`, que guarda a leitura em memória para não pedir acesso várias vezes.
- **Privacidade documentada:** qualquer chamada de rede ou leitura nova entra na seção
  "Privacidade e segurança" do `README.md`.

## Recursos da máquina (Mac M2, 8 GB, várias sessões de agentes abertas)

- Rode o mínimo que prova a mudança: `swift test --filter <Suite>` dos arquivos tocados. Suíte inteira
  só no fim de um trabalho grande ou quando o usuário pedir.
- Um build/teste pesado de cada vez; confira antes com `pgrep -fl "swift-build|swift-test|xctest"`.
- Não deixe processos órfãos; nunca encerre processos que você não iniciou.

## Git

- Commit só quando o usuário pedir. Nunca faça push sem pedido.
- O working tree costuma ter mudanças de outros chats em andamento: não reverta, não formate e não
  inclua no seu commit arquivos que você não mexeu.
