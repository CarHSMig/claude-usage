# Clockify: timers confirmados, um por projeto — design

Substitui as partes "Início automático", "Parada automática", "Recuperação com o app fechado" e
"Identidade da tarefa" de `2026-11-30-clockify-design.md`. O resto daquele desenho (grade de 15 min,
etiquetas por faixa, orçamento de pedidos, página, Ajustes, API) continua valendo, com os ajustes
descritos aqui.

## Intenção

Hoje o app cria a entrada do Clockify sozinho quando chega um prompt, com a branch como descrição. Na
prática a marcação sai sem nome útil, sem as etiquetas certas, e o Carlos precisa corrigir tudo depois:
"não está servindo praticamente para nada". Ele quer **decidir o que está marcando no momento em que
começa**, com o mínimo de atrito, e não ter de lembrar de parar.

O que ele pediu:

1. Em vez de iniciar sozinho, o app mostra um **aviso pequeno no canto superior da tela** ("iniciar uma
   task?") onde ele preenche o nome e escolhe projeto e etiquetas, como no Clockify. Só marca depois de
   confirmar.
2. Se esquecer de parar, o app **para sozinho** depois de um tempo sem atividade no chat (30 min).
3. No próximo prompt depois da parada, o aviso volta perguntando se **retoma a task anterior ou inicia
   uma nova**.
4. **Um timer por projeto, vários ao mesmo tempo.** Vários chats do mesmo projeto alimentam o mesmo
   timer; projetos diferentes têm timers separados, cada um com seu início (ex.: X às 16:00, Y às 16:15).
5. Como o Clockify só mantém um timer em andamento por usuário, **o timer é do app** e a entrada sobe para
   o Clockify pela API quando o timer para.

## Objetivos, não-objetivos, anti-objetivos

- Objetivos: os 5 itens acima.
- Não-objetivos: mostrar no site do Clockify um timer em andamento; controlar pelo app um timer iniciado
  no site; marcar o tempo trabalhado sem confirmação (inclusive com o app fechado); mais de um timer no
  mesmo projeto.
- Anti-objetivos (falha mesmo que funcione):
  - o aviso roubar o foco do que ele está digitando, ou aparecer no meio da tela;
  - o aviso repetir a cada prompt;
  - qualquer tempo ir para o Clockify sem ele ter confirmado a task;
  - perder um timer em andamento porque o app fechou ou travou;
  - um prompt do Claude esperar a rede, ou o texto do prompt ir para o disco ou para o Clockify (já valia).

## Restrições

As do desenho anterior: macOS 14+, sem dependências externas, regra pura no `UsoClaudeCore` com Swift
Testing, hook sem rede e sem saída, sistema visual do `DESIGN.md`, limite de 30 pedidos/hora no Clockify.

## Abordagens

- **A. Timers no app, entrada gravada fechada ao parar (escolhida pelo Carlos).** O app conta cada timer
  localmente (em `clockify.json`) e, ao parar, grava a entrada com início e fim. Permite vários timers,
  gasta um pedido por trecho (sem "há algo rodando?" antes) e não depende do timer do Clockify. Custo: a
  task em andamento só aparece no Uso Claude.
- B. Misto: o primeiro timer roda de verdade no Clockify, os demais locais. Dois comportamentos para a
  mesma coisa e mais casos de erro. Descartada.
- C. Um timer real no Clockify, trocando de projeto a cada prompt. Não atende ao item 4. Descartada.

## O que foi decidido

Marcado com *(meu)* o que foi decisão do Claude e não pedido do Carlos.

### Projeto e timer

- "Projeto" = o repositório que o `ProjectResolver` já dá à pasta (worktrees viram o repositório
  principal). A branch deixa de identificar a tarefa.
- No máximo **um timer em andamento por repositório**; timers de repositórios diferentes rodam juntos.
- Um timer guarda: repositório, nome (descrição), projeto do Clockify, task, etiquetas, faturável, início,
  última atividade, os `session_id` dos chats que o alimentaram.
- Atividade de um repositório = qualquer evento de hook daquele repositório (prompts e ferramentas), de
  qualquer chat. Assim um agente trabalhando sozinho mantém o timer vivo.

### Quando o aviso aparece

Chega um `UserPromptSubmit` de um repositório R e:
- o Clockify está configurado e a opção "Perguntar ao começar a trabalhar" está ligada;
- não há timer em andamento para R;
- não há aviso aberto para R;
- R não está silenciado (ver "Agora não");
- o prompt é recente: a atividade de R não ficou parada por mais que o limite de inatividade desde ele
  *(meu)*. Prompts antigos, de quando o app estava fechado, não abrem aviso.

Se existe um timer anterior de R já parado *(meu: o último, de qualquer data)*, o aviso é de **retomada**;
senão é de **nova task**.

### O aviso

Um painel pequeno (cerca de 320 pt de largura), no canto superior direito da tela principal, abaixo da
barra de menus, acima das outras janelas. Não ativa o app nem rouba o foco: só recebe teclado quando ele
clica num campo *(meu)*. Não usa a Central de Notificações, que não aceita campos. Avisos de repositórios
diferentes empilham para baixo *(meu)*.

Nova task:

```
┌──────────────────────────────────────┐
│ ◷ proteo · iniciar uma task?         │
│ [ nome da task                     ] │
│ Projeto ▾ Proteo     Task ▾ nenhuma  │
│ Etiquetas ▾ Comercial                │
│                 Agora não  [Iniciar] │
└──────────────────────────────────────┘
```

Retomada:

```
┌──────────────────────────────────────┐
│ ◷ proteo · parado desde 15:30        │
│ Ajuste do relatório de horas         │
│ Proteo · Comercial                   │
│   Agora não   Nova task   [Retomar]  │
└──────────────────────────────────────┘
```

- **Nome:** vazio, com a branch como texto de sugestão no campo; Enter com o campo vazio usa a branch
  *(meu)*.
- **Projeto:** vem do vínculo repositório → projeto dos Ajustes; pode trocar.
- **Task:** opcional, o mesmo seletor da página (com criar task).
- **Etiquetas:** vêm pré-marcadas as da faixa de horário do início; pode marcar outras.
- **Iniciar / Retomar:** cria o timer. "Retomar" é um clique: mesmo nome, projeto, task e etiquetas
  manuais do timer anterior, com a etiqueta de faixa do novo horário. "Nova task" troca o aviso para o
  formulário.
- **Início do timer:** a hora do prompt que abriu o aviso, arredondada para baixo em 15 min, e nunca antes
  do fim da última entrada do mesmo projeto do Clockify. Demorar para responder não perde tempo *(meu)*.
- **Retomar não reabre a entrada antiga:** é uma entrada nova; o intervalo parado não é marcado.
- **Agora não** (ou Esc): fecha o aviso e silencia R até R ficar inativo pelo limite (ou seja, não
  pergunta de novo neste bloco de trabalho) *(meu)*. Iniciar pela página continua possível.
- **Não perguntar neste projeto** (menu do aviso) *(meu)*: o aviso vale para qualquer repositório, e esta
  opção cala R de vez. A lista dos repositórios calados fica nos Ajustes › Clockify, onde dá para voltar
  atrás.
- **Aviso sem resposta:** fica na tela enquanto R tiver atividade. Se R ficar inativo pelo limite sem
  resposta, o aviso some e nada é marcado *(meu)*.

### Parada por inatividade

Para cada timer em andamento: se a última atividade do repositório foi há mais que o limite, o app para o
timer com fim = última atividade arredondada para cima em 15 min. Limite configurável nos Ajustes (passos
de 15 min), **padrão 30 min**; quem tinha o padrão antigo de 2 h passa para 30 min na atualização *(meu)*.

Ao abrir o app, a mesma regra roda sobre os eventos gravados enquanto ele estava fechado (o hook continua
gravando): o timer anda pela atividade e para no primeiro buraco maior que o limite. Por isso fechar o app
não perde nem estica um timer.

### Parar à mão

Na página Clockify, cada timer em andamento tem "Parar": fim = agora, arredondado para cima em 15 min.
Também dá para editar nome, projeto, task e etiquetas de um timer em andamento (mudança só local).

### Gravação no Clockify

Ao parar (sozinho ou à mão), o app monta a entrada fechada com as regras que já existem: grade de 15 min
(`fitEntry`), divisão pelas faixas de etiqueta (`splitByWindows`), um `POST` por trecho, pela fila de
pendências (`PendingWrite`), que já sobrevive a falta de rede e ao limite de pedidos. Enquanto não sobe, a
entrada aparece na página como "aguardando envio" *(meu)*.

**Quantos chats operaram (pedido do Carlos):** a descrição que sobe para o Clockify é o nome da task
seguido da contagem de chats, em formato fixo: `Ajuste do relatório · 3 chats` (`· 1 chat` no singular).
Conta como chat operando só a sessão que **recebeu pelo menos um prompt** (`UserPromptSubmit`) daquele
repositório dentro do período da entrada; chat aberto sem prompt não conta, nem eventos de ferramenta
sozinhos. *(meu)*: a contagem é de chats distintos no período, calculada por trecho quando a entrada é
dividida por faixas; a página mostra a contagem ao vivo no timer em andamento; o nome guardado no timer
não leva o sufixo (retomar não acumula sufixos); timer avulso, sem repositório, sobe sem sufixo. O campo
de nome é texto livre, então cabem vários nomes na mesma task.

**Sobreposição** *(meu)*: a regra de não sobrepor passa a valer **só dentro do mesmo repositório**: o
início de um timer nunca é anterior ao fim do timer anterior daquele repositório (o app guarda esse fim
por repositório). Entre repositórios diferentes as entradas podem se sobrepor, mesmo quando dois
repositórios estão ligados ao mesmo projeto do Clockify ou quando ele troca o projeto no aviso. Nenhum
timer confirmado é cortado ou descartado por causa de outro timer. Entradas lançadas à mão na página
seguem a regra antiga (não sobrepor as vizinhas do cache).

**A conferir na implementação:** a documentação do Clockify não diz se a API aceita entradas fechadas
sobrepostas (tentativa de leitura em 29/12/2026 não confirmou). Antes de dar o trabalho por pronto, fazer
uma gravação real de duas entradas sobrepostas em projetos diferentes. Se a API recusar, voltar ao Carlos:
este desenho não tem plano B para isso.

### Página Clockify *(meu)*

- A barra do timer vira a lista "Em andamento": um item por timer local, com nome, projeto, etiquetas,
  tempo corrido, repositório e "Parar".
- "Iniciar" na página cria um timer local. Se o projeto escolhido está ligado a exatamente um repositório, o
  timer é daquele repositório (segue a atividade e a parada dele; se já houver um, o botão avisa). Sem
  vínculo, ou ligado a mais de um repositório, é um timer avulso: só um por vez, e para sozinho ao
  completar 4 h, com um aviso na página de que foi cortado.
- "Continuar" numa entrada antiga faz o mesmo que "Iniciar" com os dados dela.
- Um timer iniciado no site do Clockify aparece na lista de entradas como "em andamento no site", sem
  controles. O app não o para nem o consulta fora das atualizações normais da página.
- Lançar, editar e apagar entradas fechadas: como hoje.

### Ajustes › Clockify

- "Início automático" vira **"Perguntar ao começar a trabalhar"** (liga/desliga o aviso). Desligado: nada
  é perguntado, e timers em andamento continuam valendo.
- Limite de inatividade: padrão 30 min.
- O resto igual.

### O que sai

- O motor atual (`planClockify`, `AutoEntry`, cursores, `RunningState`, `runningMemo`, a consulta "há
  timer rodando?", a recuperação de blocos com o app fechado) e seus testes.
- Na atualização, uma entrada automática ainda em andamento é fechada uma última vez pela regra antiga
  (fim na última atividade) *(meu)*.

### Privacidade

Nenhuma chamada de rede nova. O nome da task é digitado pelo usuário, fica em `clockify.json` e vai para
o Clockify, como as descrições editadas hoje. O README (seção "Privacidade e segurança" e o trecho do
Clockify) é atualizado para o novo comportamento.

## Deixado para o construtor

- A forma da regra pura no Core (função que recebe atividade, timers, avisos abertos, silenciados e
  "agora", e devolve ações: abrir aviso, fechar aviso, tocar timer, parar timer) e seus testes.
- O formato do estado em `clockify.json` e a migração do arquivo existente.
- A janela do aviso (painel sem ativação, posição, empilhamento, animação discreta) dentro do sistema
  visual; captura no `--demo-shots`.
- Como reaproveitar `ClockifyEntryEditor`/seletores da página dentro do aviso.
