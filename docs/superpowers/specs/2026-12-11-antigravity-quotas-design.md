# Cotas do Antigravity no Uso Claude — desenho

## Por quê

O Carlos passou a usar o Antigravity (app desktop, IDE e CLI `agy`) junto com o Claude Code e quer ver,
no mesmo app e do mesmo jeito que as contas do Claude, quanto resta dos limites de lá: a janela de 5 h
e a semanal, do grupo Gemini e do grupo de outros modelos (Claude e GPT).

## Objetivos

- Mostrar no Uso Claude, para cada grupo de modelos do Antigravity, a sessão (5 h) e a semana: % usado,
  barra no mesmo estilo dos cartões de conta e quando renova.
- Atualizar no mesmo ciclo do app, sem login novo e sem tocar em token.

## Fora do escopo (por agora)

- Horas de IA, Clockify e notas: o Antigravity não entra em Horas.
- Recomendação de conta, % na barra de menus, ícone do Dock, widget, CLI `uso-claude` e avisos do macOS
  continuam só com as contas do Claude.

## Anti-objetivos

- Ler, decifrar, copiar ou renovar o login do Antigravity (Keychain, armazenamento do Electron,
  arquivos de credencial da CLI).
- Falar direto com APIs internas do Google ou com o `language_server` local.
- Rodar o `agy` com qualquer subcomando que gaste cota (prompt, `-p`, conversa).

## Abordagens consideradas

1. **Rodar `agy usage --json`** — *escolhida.* A CLI oficial já devolve as cotas estruturadas, sem
   gastar tokens (`num_turns: 0`) e cuidando ela mesma do login. É o equivalente exato do fluxo do
   Claude: uma fonte oficial que já tem o login, lida em modo só-leitura.
2. Ler o `language_server` do Antigravity IDE aberto (token CSRF da linha de comando): só funciona com o
   IDE aberto e depende de detalhe interno. Descartada.
3. Login Google próprio / ler o token salvo pelo app desktop: zona cinzenta dos termos e mexe em
   credencial de outro app. Descartada.

## Fonte de dados (confirmada em 2026-12-11, `agy` instalado em `~/.local/bin/agy`)

`agy usage --json` leva cerca de 10 s e devolve:

```json
{
  "status": "SUCCESS",
  "command": {
    "name": "usage",
    "data": {
      "description": "Within each group, models share a weekly limit and a 5-hour limit. ...",
      "groups": [
        {
          "name": "Gemini Models",
          "description": "Models within this group: Gemini 4 Neon, Gemini 4 Carbon, ...",
          "buckets": [
            {"id": "gemini-weekly", "name": "Weekly Limit Remaining", "window": "weekly",
             "remaining_fraction": 0.2653307318687439, "reset_time": "2026-12-17T13:32:54Z",
             "description": "You have used some of your weekly limit, it will fully refresh in 5 days, 19 hours."},
            {"id": "gemini-5h", "name": "Five Hour Limit Remaining", "window": "5h",
             "remaining_fraction": 1, "reset_time": "2026-12-11T22:23:41Z"}
          ]
        },
        {
          "name": "Claude and GPT models",
          "description": "Models within this group: Claude Opus 5.5, Claude Sonnet 5.5",
          "buckets": [
            {"id": "3p-weekly", "window": "weekly", "remaining_fraction": 0.5, "reset_time": "2026-12-17T16:04:52Z"},
            {"id": "3p-5h", "window": "5h", "remaining_fraction": 1}
          ]
        }
      ]
    }
  }
}
```

Observações e confirmação da CLI (`agy usage --help` e teste isolado em 2026-12-11):
- **Estabilidade para script:** `agy usage --json` (atalho documentado para `--output-format json`, presente desde a v1.5.22 do Antigravity CLI) é a interface pública da CLI para uso em scripts/automação, equivalente não-interativo de `/usage`.
- **Consumo de cota:** não gasta cota de modelos — é consulta só-leitura de conta (`num_turns: 0`, tokens zerados, sem inferência).
- **Campos opcionais e tipos:** `reset_time` pode faltar (janela de 5 h cheia e ainda não iniciada); `remaining_fraction` pode vir como inteiro (`1`); a resposta também traz `response` (texto) e `usage` (tokens zerados), que não usamos.
- **Comportamento em erros:**
  - *Deslogado* (verificado com `HOME` temporário vazio, sem tocar em credenciais reais): código de saída `1`, `stdout` vazio e `stderr` com `Error: Please sign in to view account usage. Launch the CLI without arguments to sign in.`
  - *Sem rede, conta sem acesso ou falha de inicialização:* código de saída ≠ 0 com erro no `stderr` e `stdout` vazio, JSON com `status != "SUCCESS"` (ou sem `groups`), ou estouro de tempo.
  - Em todos os casos tratamos código de saída ≠ 0, `status != "SUCCESS"`, saída que não é JSON e estouro de tempo como falha de leitura (`unavailable` sem leitura anterior, ou leitura anterior marcada como desatualizada).
- **Latência (~10 s) e alternativas:** `agy usage` inicia o servidor embutido da própria CLI para consultar o backend e encerra ao terminar, o que explica os ~10 s. Não há outro subcomando nem flag pública em `agy` (`agy --help` / `agy usage --help`) que devolva as mesmas cotas mais rápido. Como a execução roda em segundo plano no ciclo do `refreshInterval` (150 s por padrão, sem execuções concorrentes), não trava a interface e dispensa manter processo residente em memória.

## Como funciona

- **Modelo (Core):** cada grupo vira `AntigravityGroup { name, models: [String], usage: Usage }`,
  reaproveitando `Usage`/`LimitWindow`: `utilization = (1 - remaining_fraction) * 100`, `resetsAt =
  reset_time`. `window == "5h"` → sessão, `"weekly"` → semana. Grupo sem uma das janelas: a janela
  ausente fica como 0% sem data, e a interface não desenha essa barra.
- **Fonte (Core):** protocolo `AntigravityUsageSource` com `fetch() async throws -> [AntigravityGroup]`;
  a implementação real localiza o `agy` (primeiro `~/.local/bin/agy`, depois `/opt/homebrew/bin/agy`,
  `/usr/local/bin/agy`; app de GUI não herda o PATH do shell) e roda `agy usage --json` pelo
  `runProcess` existente, com tempo limite de 30 s, fora da thread principal. Sem `agy` instalado →
  erro próprio ("não instalado").
- **Store (Core):** `AntigravityStore` (`@MainActor`, `ObservableObject`) com estados `loading`,
  `notInstalled`, `ok(grupos, lidoEm, stale)` e `unavailable`. Atualiza junto com o `UsageStore` (mesmo
  timer e "Atualizar agora"), nunca duas execuções do `agy` ao mesmo tempo e no máximo uma a cada
  `refreshInterval`. Falha com leitura anterior → mantém os números marcados como desatualizados. A
  última leitura boa vai para `~/Library/Application Support/UsoClaude/antigravity.json` (só números e
  datas) para sobreviver ao reinício do app.
- **Interface:** seção "Antigravity" na Visão geral, abaixo das contas do Claude, com um cartão por
  grupo no mesmo formato do cartão de conta (sessão e semana em barras finas, "Renova …", cores de aviso
  da `Palette`). Subtítulo do cartão com os modelos do grupo. Estados: "Instale a CLI do Antigravity
  (`agy`) para ver as cotas", "Não foi possível ler as cotas" e "leitura das HH:MM" quando desatualizado.
  Ajustes ganha o interruptor "Mostrar Antigravity" (ligado por padrão). No modo compacto, os cartões dos grupos também aparecem no mesmo formato empilhado dos cartões do Claude (sem a lista de modelos no subtítulo).
- **Demonstração:** o `--demo-shots` ganha dados de exemplo da seção.
- **README:** "O que ele faz" e "Privacidade e segurança" passam a citar a execução do `agy usage`.

## Testes

Parser (a resposta acima como fixture, `reset_time` ausente, `remaining_fraction` inteiro, status de
erro, JSON inválido), localização do binário (função pura com lista de caminhos e checagem injetada),
estados do store com fonte fake (sucesso, falha com e sem leitura anterior, não instalado, sem execução
concorrente) e cache em disco num diretório temporário. Nenhum teste roda o `agy`.

## Fica a critério de quem implementa

Nomes exatos dos tipos e arquivos, texto final das mensagens, se o cartão de grupo reaproveita o
`AccountCard` ou ganha um componente irmão.
