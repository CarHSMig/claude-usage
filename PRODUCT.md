# Product

<!-- impeccable:product-schema 1 -->

## Platform

macos

App nativo de Mac (SwiftUI + AppKit, macOS 14+). Não é web; as convenções a seguir são as do macOS (janela, barra de menus, Dock, notificações).

## Users

Uma pessoa desenvolvedora que alterna entre duas ou mais contas do Claude Code (ex.: pessoal e trabalho) ao longo do dia. A janela fica fixa num canto da tela enquanto ela trabalha em outros apps; o uso principal é **de relance** (quanto resta de cada conta e qual usar agora) e, algumas vezes ao dia, uma **análise com calma** das horas de IA por projeto e das notas do dia.

## Product Purpose

Mostrar em tempo real quanto de cada limite do Claude Code já foi usado (janela de sessão de 5 h e janela semanal), por conta, e indicar qual conta tem mais folga. Complementa com horas de IA executando por projeto/conta/sessão e uma checklist diária de notas. Sucesso: a pessoa nunca é surpreendida por um limite e escolhe a conta certa sem abrir o terminal.

## Positioning

Lê o mesmo endpoint de uso que o Claude Code consulta, para várias contas ao mesmo tempo, e junta isso às horas de IA medidas pelos hooks do próprio Claude Code em cada pasta de configuração. Mostra tudo lado a lado numa janela que fica sempre à vista.

## Operating Context

- Janela flutuante sem borda, que pode ser fixada na frente de todos os apps e em todas as Mesas; arrastável; zoom por arraste das bordas (0,8×–2,5×).
- Ícone do Dock vivo com a conta recomendada e seus dois anéis.
- Item na barra de menus com ações (mostrar/ocultar, atualizar, tamanho original, editar contas, ativar/desativar registro de horas, aviso de teste, sair).
- Notificações do macOS a 80% de sessão/semana e quando um limite renova.
- Contas definidas em `accounts.json`; pastas logadas na mesma conta do Claude aparecem juntas ("claude + proteo").

## Capabilities and Constraints

- Estados por conta: carregando, ok (com leitura antiga/"stale"), sem conexão, limite de consultas do servidor (com hora de retorno), login expirado.
- Por conta: % da sessão + quando renova ("em 2h40"), % da semana + quando renova ("dom 22:00"), identidade (e-mail · plano), previsão "acaba ~16:20" pelo ritmo da última hora, conta recomendada.
- Clique numa conta atualiza aquela conta; clique no fundo atualiza todas.
- Horas de IA: períodos Dia/Semana/Mês/Personalizado com navegação; total; gráfico de barras empilhadas por conta (por hora no Dia, por dia nos demais) com hover e seleção de colunas para somar; filtro por projeto e por conta; lista de projetos com barra por conta, expansível em sessões (título, início, duração); aviso quando os hooks estão desligados, com ação para ativar; "importando histórico…".
- Notas: checklist contínua do dia (Enter cria item, "Título:" vira cabeçalho, "- obs" vira observação, Backspace em item vazio apaga, setas navegam), dias anteriores como snapshots só de leitura, contagem de pendentes/feitas.
- Idioma da interface: português do Brasil.
- Planejado (pedido em 2026-11-27): aba de Ajustes para configurar as contas do Claude no próprio app (hoje só por `accounts.json`), escolher as cores dos projetos, e espaço na navegação para novas abas e novos recursos visuais. A estrutura precisa crescer sem virar remendo.
- Por decisão do usuário (2026-11-27), toda a estrutura visual pode mudar (janela, navegação, Dock, menu), desde que todas as funções e dados acima sejam mantidos.

## Brand Commitments

Nome "Uso Claude". Não é produto da Anthropic: não usar a marca, o logotipo nem a identidade visual da Anthropic/Claude.

## Evidence on Hand

Dados reais vêm das contas do usuário em tempo de execução. Protótipos usam dados de demonstração plausíveis, sem inventar recursos que o app não tem.

## Product Principles

1. O relance vem primeiro: em menos de um segundo, quanto resta e qual conta usar.
2. Nada de surpresas: o que vai acabar, quando renova e quando os números estão velhos fica sempre explícito.
3. A análise fica a um gesto, nunca no caminho do relance.
4. Discreto ao lado do trabalho: a janela convive com o editor e o terminal o dia inteiro sem cansar.
