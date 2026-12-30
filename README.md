# Uso Claude

App de Mac (barra de menus + janela flutuante + ícone no Dock) que mostra, em tempo real, **quanto você já usou dos limites do Claude Code**: a janela de **sessão (5 h)** e a **semanal**, para cada conta que você usa. Mostra também quais contas têm **mais folga** e quantas **horas de IA** você gastou por projeto.

Feito para quem alterna entre uma ou mais contas do Claude Code (por exemplo, pessoal e trabalho) e quer saber de relance **qual conta usar agora**, sem abrir o terminal.

> Não é um produto da Anthropic nem usa uma API oficial documentada: o app lê o mesmo endpoint de uso que o Claude Code consulta. Veja [Privacidade e segurança](#privacidade-e-segurança).

## O que ele faz

- **Qual conta usar, numa frase.** O topo da Visão geral diz qual conta usar agora e avisa se alguma vai esgotar a sessão ("proteo deve esgotar por volta de 15:05. Use claude, com 62% livres"). A conta prevista para esgotar antes de renovar não é indicada.
- **Limites das contas.** Cada conta mostra a sessão (5 h) e a semana em barras finas, com a marca do limite de aviso, o horário de renovação e uma trilha da sessão. Âmbar acima do limite de aviso, vermelho a partir de 90%.
- **Cotas do Antigravity.** Seção opcional na Visão geral (ligada por padrão em Ajustes) com um cartão por grupo de modelos ("Gemini Models", "Claude and GPT models"), mostrando sessão (5 h) e semana lidas pelo comando `agy usage --json` no mesmo ciclo de atualização.
- **Previsão de consumo.** Com o ritmo da última hora, a barra hachura em vermelho o que ainda vai ser consumido e mostra "Esgota ~16:20". Aparece depois de uns 10 minutos de leituras.
- **Dois estilos e modo compacto.** Grafite (barra lateral, cores por conta) ou Relatório (abas, preto e branco, números monoespaçados), em tema claro ou escuro; o modo compacto (300 pt) mostra só as contas, para deixar fixo num canto.
- **Barra de menus e Dock.** Ao lado do ícone, quanto resta da conta indicada ("62%"); o menu lista o uso de cada conta. O ícone do Dock mostra a conta indicada ao vivo.
- **Widget.** Na mesa ou na Central de Notificações, a conta indicada (pequeno) ou todas as contas (médio).
- **Avisos do macOS.** Ao passar do limite de aviso (80% por padrão), antes de a sessão esgotar (15 min a 1 h antes, pela previsão) e quando um limite renova, já indicando a outra conta com folga.
- **Horas de IA** por conta, projeto e sessão: gráfico com escala e detalhe ao passar o mouse, comparação com o período anterior, tabela ordenável, metas semanais por projeto, mapa de calor dos últimos 12 meses e exportação em CSV.
- **Trabalho ou pessoal.** Marque contas e projetos; o app avisa quando um projeto de trabalho usou a conta pessoal (ou o contrário).
- **Notas do dia**: checklist contínua com histórico; itens com `#projeto` aparecem na linha do projeto em Horas; o **Resumo do dia** gera um Markdown pronto para a daily.
- **Usar esta conta.** Botão direito no cartão da conta (ou menu da barra › Usar conta no Terminal): abre o Terminal já com a conta ou copia o `export CLAUDE_CONFIG_DIR=…`.
- **Atalhos e terminal.** O comando `uso-claude` (dentro do app) imprime o resumo, `--json` ou só a conta `recomendada`, para usar no app Atalhos com "Executar script de shell".
- **Atalho global ⌥⌘U** para mostrar ou ocultar a janela de qualquer app.
- **Ajustes no app:** contas (com seletor de pasta, grava o `accounts.json`), cores de contas e projetos, metas, rótulos, avisos, registro de horas, estilo, aparência, barra de menus, intervalo de atualização, fixar na frente e abrir ao iniciar sessão.
- **Atualização automática** a cada 2,5 minutos (configurável). Clique no cartão de uma conta para atualizar só ela.

## Requisitos

- macOS 14 (Sonoma) ou mais novo.
- Toolchain Swift 6.1 ou mais nova (vem com o **Xcode 16.3+**; ou só as Command Line Tools: `xcode-select --install`).
- O **Claude Code** instalado e logado em cada conta que você quer acompanhar.

## Baixar e instalar

Não há binário pronto para baixar: o app é compilado na sua máquina, o que leva menos de um minuto.

```bash
git clone https://github.com/CarHSMig/claude-usage.git
cd claude-usage
bash scripts/build-app.sh --install
open "/Applications/Uso Claude.app"
```

O script compila, monta o `Uso Claude.app`, assina localmente (assinatura *ad hoc*) e copia para `/Applications`. Sem `--install`, o app é gerado só em `build/Uso Claude.app`. Para atualizar depois, rode `git pull` e o mesmo comando de novo.

Como o app é compilado por você, o macOS não bloqueia a abertura (o aviso de "desenvolvedor não identificado" só aparece em apps baixados prontos). Se copiar o `.app` para outro Mac, abra pela primeira vez com botão direito › **Abrir**.

## Configurar as contas

As contas vêm do login que **já existe no Claude Code**: não é preciso cadastrar senha nem token. O que você informa ao app é só **em qual pasta** cada conta do Claude Code guarda a configuração.

Isso fica num arquivo seu, fora do projeto: `~/Library/Application Support/UsoClaude/accounts.json`. Na primeira abertura o app cria o arquivo com a pasta padrão do Claude Code:

```json
{
  "accounts": [
    { "label": "claude", "directory": "~/.claude" }
  ]
}
```

Para acompanhar mais contas, acrescente uma entrada por conta. Duas contas, por exemplo:

```json
{
  "accounts": [
    { "label": "pessoal", "directory": "~/.claude" },
    { "label": "trabalho", "directory": "~/.claude-trabalho" }
  ]
}
```

| Campo | O que é |
|---|---|
| `directory` | A pasta de configuração daquela conta do Claude Code: a padrão `~/.claude`, ou a que você aponta com a variável `CLAUDE_CONFIG_DIR` ao abrir o Claude Code. Aceita `~`. Obrigatório. |
| `label` | O nome que aparece na janela, no Dock e nos gráficos. Opcional: sem ele, vale o nome da pasta sem o ponto inicial (`~/.claude-trabalho` vira `claude-trabalho`). Use só letras, números, `.`, `-` e `_`. |

Para editar, use **Editar contas…** no ícone da barra de menus, ou abra o arquivo à mão. As contas são lidas **quando o app abre**: pelo **Editar contas…**, ao salvar o arquivo o app confere o conteúdo e oferece **Reabrir agora** (se você editar à mão, feche e abra o Uso Claude de novo). Se o arquivo estiver com erro (JSON inválido, nome repetido, pasta sem caminho completo), o app avisa o motivo ao abrir e usa só `~/.claude` até você corrigir.

O nome da conta identifica as horas dela no histórico. Se você **renomear** uma conta, as horas antigas ficam com o nome antigo (em cinza nos gráficos). Prefira não mudar nomes depois de começar a usar.

Se aparecer **"limite de consultas"**, o servidor da Anthropic recusou consultas demais (HTTP 429). O app pausa só aquela conta, mantém os últimos números e volta a consultar depois de 5 minutos, dobrando a espera a cada recusa seguida (até 30 min) ou seguindo o que o servidor pedir. Clicar no quadro durante a pausa não adianta; o tooltip diz a hora em que volta. Já **"sem conexão"** é falha de rede ou do servidor.

Se aparecer **"abra o Claude Code nessa conta"**, o login daquela conta venceu. Abra o Claude Code com aquela pasta e mande qualquer mensagem: ele renova o login e a janela volta a mostrar os números. O app nunca renova login sozinho, para não deslogar o Claude Code.

## Como usar

1. Abra o **Uso Claude**. A janela aparece e o ícone entra no Dock e na barra de menus.
2. Leia a frase do topo e as barras de cada conta. O selo **Indicada** marca a conta para usar agora.
3. Para deixar sempre à vista, clique no alfinete (ou ative **Ajustes › Janela › Fixar na frente**) e use o modo compacto. **⌥⌘U** mostra ou oculta a janela de qualquer app; **⌘,** abre os Ajustes.
4. Horas, Notas e Ajustes ficam na barra lateral (Grafite) ou nas abas (Relatório).

### Ícone no Dock

O ícone do app no Dock mostra os números ao vivo da **conta indicada para uso**: o nome dela, quanto resta da sessão e as barras de sessão e de semana. Para deixá-lo fixo, com o app aberto clique com o botão direito no ícone › Opções › **Manter no Dock**. Com o app fechado, o Dock mostra o ícone estático (`Resources/AppIcon.icns`, gerado por `swift scripts/make-icon.swift`). Clicar no ícone traz a janela completa para a frente.

### Abrir ao ligar o Mac

Ative **Ajustes › Janela › Abrir ao iniciar sessão** (só funciona com o app instalado em Aplicativos).

### Widget

Clique com o botão direito na mesa › **Editar Widgets** e procure **Uso Claude**. O widget lê os números que o app grava a cada atualização, então o app precisa estar aberto. Ele é assinado localmente (sem conta de desenvolvedor da Apple); se não aparecer na galeria, abra o app instalado uma vez e tente de novo.

### Atalhos e terminal

```bash
"/Applications/Uso Claude.app/Contents/MacOS/uso-claude"              # resumo
"/Applications/Uso Claude.app/Contents/MacOS/uso-claude" --json       # dados completos
"/Applications/Uso Claude.app/Contents/MacOS/uso-claude" recomendada  # só o nome da conta
```

Sem dados recentes (app fechado há mais de 15 minutos), o comando avisa e sai com código 1.

## Horas de IA

A página **Horas de IA** mostra as horas em que a **IA esteve executando**, por conta, projeto e sessão:

- **Dia:** das 00:00 às 23:59, com uma barra por hora.
- **Semana, Mês e Período…:** uma barra por dia. As setas ‹ › voltam para períodos anteriores.
- **Tooltip:** aparece ao passar o mouse sobre uma barra.
- **Sessões:** clique num projeto para ver as sessões dele.

O que conta como tempo:

- **Conta:** o trecho entre você enviar uma mensagem e a IA terminar a resposta.
- **Não conta:**
  - a espera por você aprovar uma permissão ou responder a uma pergunta da IA;
  - o tempo em que nada acontece.
- **Sessões em paralelo:** somam, porque cada projeto tem suas horas. Por isso o total do dia pode passar do tempo de relógio.
- **Worktrees:** as worktrees de um mesmo repositório contam como um projeto só.

### Ativar o registro

Em **Ajustes › Registro de horas**, ligue **Hooks do Claude Code** (ou use o aviso da página Horas). O app mostra o que vai mudar e, se você confirmar, faz o seguinte:

1. Faz backup do `settings.json` da pasta de cada conta (`settings.json.bak-usoclaude-…`).
2. Acrescenta um hook do tipo `command` em cada evento, sem mexer nos hooks que já existem.

O hook não gasta tokens: ele não imprime nada e só grava o horário, o evento, a sessão e a pasta em `~/Library/Application Support/UsoClaude/events/`. O texto das suas mensagens não é guardado. Os dados ficam em `~/Library/Application Support/UsoClaude/usage.sqlite`, e o histórico se mantém mesmo depois que o Claude Code apaga as conversas antigas.

O histórico de antes da ativação vem dos transcripts do Claude Code. Dele, entra só o tempo exato de cada resposta (`turn_duration`), sem contar duas vezes os turnos copiados por sessões retomadas.

**Antes de apagar o app**, use **Desativar registro de horas** (no ícone da barra de menus). Senão, o Claude Code vai tentar rodar um hook que não existe mais.

Limitações conhecidas:

- Depois que você aprova uma permissão, o tempo até aquela ferramenta terminar pode ficar de fora, porque não há um evento que marque o momento da aprovação.
- Uma worktree antiga, apagada antes da importação e fora dos padrões `<repo>/.claude/worktrees/…` e `~/.herdr/worktrees/<repo>/…`, pode aparecer como um projeto separado.

## Notas

A página **Notas** tem uma nota contínua em forma de checklist.

- Cada linha é uma tarefa com checkbox; **Enter** cria a próxima, **Backspace** numa linha vazia apaga, ↑/↓ navegam.
  Texto longo quebra em várias linhas dentro do item.
- Linha terminada em `:` vira título de grupo; linha começando com `-` vira observação solta.
- Na virada do dia o app guarda um **snapshot** de como a nota estava (só em dias em que ela foi mexida) e tira as tarefas
  marcadas; as pendentes continuam. Use ‹ › para ver os dias anteriores (só leitura).
- Fica no mesmo banco local das horas (`usage.sqlite`), tabelas `notes_live` e `notes_snapshots`.

## Clockify

A página **Clockify** é um tracker do [Clockify](https://clockify.me) dentro do app. Nela dá para iniciar e parar o
timer, lançar, editar, continuar e apagar entradas, escolher projeto, task e etiquetas, e criar tasks. A semana aparece
agrupada por dia, com o total por projeto.

**Conectar:** no Clockify, abra *Preferências › Avançado › Gerenciar chaves de API* e gere uma chave. Cole a chave em
**Ajustes › Clockify** e toque em **Salvar e testar**. A chave fica no Keychain do macOS. Na mesma seção você liga cada
repositório a um projeto do Clockify e define as etiquetas por horário de cada projeto.

**Timers por projeto** (precisa do registro de horas ativo):

- Quando você manda um prompt no Claude num projeto (repositório) **sem timer em andamento**, o app mostra um aviso
  pequeno no canto superior direito da tela: "iniciar uma task?". Você dá o nome, confere projeto, task e etiquetas e
  toca em **Iniciar**. **Nada é marcado sem você confirmar.** O aviso não tira o foco de onde você está digitando.
- O início do timer é a hora do prompt que abriu o aviso, mesmo que você demore a responder. Nome vazio usa a branch.
- **Um timer por projeto, vários ao mesmo tempo.** Vários chats do mesmo projeto alimentam o mesmo timer; projetos
  diferentes têm timers separados, cada um com o seu início.
- O timer é do app: a entrada só aparece no site do Clockify **quando o timer para**, já fechada. O timer fica salvo em
  disco, então fechar o app não o perde.
- Depois de **30 min sem atividade do Claude naquele projeto**, o timer para sozinho. O fim é a hora da última
  atividade. Esse limite pode ser mudado nos Ajustes. Também dá para parar à mão na página.
- No próximo prompt depois da parada, o aviso volta oferecendo **Retomar** a task anterior (uma entrada nova, com os
  mesmos dados; o intervalo parado não é marcado) ou começar uma **Nova task**.
- A descrição que sobe leva quantos chats operaram no período: `Ajuste do relatório · 3 chats`. Só conta o chat que
  recebeu pelo menos um prompt naquele projeto; chat aberto sem prompt não conta.
- **Agora não** fecha o aviso até a próxima pausa de trabalho naquele projeto. **Não perguntar neste projeto** (no menu
  "…" do aviso) cala o projeto de vez; dá para voltar atrás nos Ajustes.
- Aviso sem resposta some quando o projeto fica parado pelo limite, e esse tempo não é marcado. O tempo trabalhado com
  o app fechado também não é marcado, a não ser que já houvesse um timer em andamento.
- **Iniciar** pela página cria o mesmo tipo de timer. Se o projeto escolhido não está ligado a um repositório, é um
  timer avulso: só um por vez, e para sozinho ao completar 4 h.

**Regras das entradas**, para as que o app cria e para as que você salva ou lança pela página:

- **Blocos de 15 min:** o início arredonda para baixo e o fim para cima (9:07–10:52 vira 9:00–11:00), com mínimo de
  15 min. Uma entrada lançada à mão nunca sobrepõe a vizinha; quando duas encostam, a mais nova cede. Timers de
  projetos diferentes podem se sobrepor (é para isso que são separados); dentro do mesmo projeto, um timer nunca
  começa antes do fim do anterior.
- **Etiquetas por horário:** cada projeto pode ter faixas, como 08:00–18:00 "Comercial" e 18:00–22:00 "Hora extra", com
  os dias da semana. Uma entrada que atravessa faixas é dividida, uma entrada por faixa. Etiquetas que você pôs à mão
  ficam.
- Entradas que você cria ou mexe só no site do Clockify não são alteradas.

**Limite do plano gratuito:** a API do Clockify aceita **30 pedidos por hora** no plano FREE. Por isso o app nunca fica
consultando o Clockify:

- O aviso e a parada automática são decididos pelos eventos locais, sem nenhum pedido.
- Cada timer custa um pedido ao parar (mais um por faixa de etiqueta que ele atravessar).
- A lista é relida ao abrir a página, se tiver mais de 10 min, ou no botão de atualizar. Uma mudança feita no site pode
  levar esse tempo para aparecer no app.
- A página e os Ajustes mostram quantos pedidos foram usados na última hora.
- Se o limite estourar ou faltar rede, o app avisa, a entrada do timer parado aparece na página como "aguardando
  envio" e é gravada quando der.

## Privacidade e segurança

- **Credenciais:** o app lê o login do Claude Code no **Keychain** do macOS (pelo comando `security find-generic-password`, o mesmo acesso que o Claude Code tem) e usa o token só para consultar o uso. Ele **não copia nem guarda** o token, e nunca renova login. No caso do **Antigravity**, o app não lê, copia, decifra nem renova credenciais do Google/Antigravity — ele só executa o binário oficial `agy` com `agy usage --json` em modo só-leitura (sem gastar cota), e a própria CLI cuida da autenticação.
- **Rede:** além do Clockify (só se você conectar a conta, com a sua chave da API, em `api.clockify.me`) e das consultas feitas pela própria CLI `agy` quando **Mostrar Antigravity** está ativo, as únicas chamadas são `GET https://api.anthropic.com/api/oauth/usage` (a cada ciclo) e `GET https://api.anthropic.com/api/oauth/profile` (só quando o login da conta muda, para mostrar e-mail e plano), ambas com o token da conta. Nada é enviado a outros servidores, e o e-mail só é exibido na janela, nunca gravado.
- **Dados locais:** a lista de contas, as horas, as notas e a última leitura boa do Antigravity ficam em `~/Library/Application Support/UsoClaude/` (`accounts.json`, `usage.sqlite`, `clockify.json`, `clockify-budget.json`, `antigravity.json` — só nomes de grupos/modelos, porcentagens e datas — e a pasta `events/`). O hook grava também o nome da branch de cada evento. O texto das suas mensagens não é gravado. O nome que você digita para uma task do Clockify fica em `clockify.json` e vai para o Clockify quando o timer para.
- **Settings do Claude Code:** só são alterados se você pedir (**Ativar registro de horas**), com backup e confirmação antes. Dá para desfazer em **Desativar registro de horas**.
- O endpoint de uso não é documentado oficialmente e pode mudar sem aviso; se parar de funcionar, a janela mostra "sem conexão" (ou "limite de consultas", se o servidor estiver recusando).

## Desenvolvimento

```bash
swift test           # testes
swift run UsoClaude  # roda sem montar o .app
swift run UsoClaude --demo-shots /tmp/shots  # capturas de todas as telas com dados de demonstração
```

O projeto também abre no Xcode: basta abrir a pasta (ou o `Package.swift`).

Estrutura:

| Pasta | O que tem |
|---|---|
| `Sources/UsoClaude` | O app: janela (Grafite/Relatório/compacto), páginas, Ajustes, Dock, barra de menus, atalho global |
| `Sources/UsoClaudeCore` | Lógica sem interface: uso, contas e `accounts.json`, alertas, horas, notas (a parte testada) |
| `Sources/UsoClaudeHook` | O `uso-claude-hook`, executado pelo Claude Code para registrar as horas |
| `Sources/UsoClaudeCLI` | O `uso-claude`, para o terminal e o app Atalhos |
| `Widget` | O widget (WidgetKit), compilado e assinado pelo `build-app.sh` |
| `prototype` | Protótipos HTML da interface |
| `Tests` | Testes do `UsoClaudeCore` |
| `scripts` | `build-app.sh` (compila e instala) e `make-icon.swift` (gera o ícone) |
| `docs` | Specs e planos de implementação |

## Licença

Ainda não definida: sem um arquivo `LICENSE`, o código é de uso privado por padrão. Se for abrir o projeto, adicione uma licença.
