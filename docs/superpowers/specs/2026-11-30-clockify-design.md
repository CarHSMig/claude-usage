# Integração com o Clockify — design

## Intenção

O usuário registra as horas trabalhadas por projeto no Clockify (app.clockify.me/tracker). Quer:

1. Usar o Clockify **de dentro do Uso Claude**, sem abrir o site: iniciar/parar o timer, lançar,
   editar e apagar entradas, escolher projeto, task e etiquetas, e cadastrar tasks.
2. Que o trabalho com o Claude **inicie um timer sozinho** quando nada estiver rodando, com o nome da
   branch como descrição. O hook é só um **iniciador**: garante que exista um registro; o usuário
   corrige descrição, projeto e task depois.
3. Que o timer iniciado sozinho **pare sozinho** depois de mais de 2 h sem atividade do Claude naquela
   tarefa, com o fim na hora da última atividade.
4. Que toda entrada fique em **múltiplos de 15 min** (nunca minutos quebrados).
5. **Etiquetas por faixa de horário, por projeto** (ex.: Proteo 08:00–18:00 → "Comercial",
   18:00–22:00 → "Hora extra"). Uma entrada que atravessa faixas é **dividida** em uma entrada por faixa.
6. As configurações do Clockify ficam numa **seção própria** dos Ajustes.

Só rotas da API disponíveis no plano gratuito.

## Objetivos, não-objetivos, anti-objetivos

- Objetivos: os 6 itens acima; acompanhar no app as horas do Clockify do dia e da semana por projeto.
- Não-objetivos: relatórios do Clockify (aprovação, faturamento, exportação), webhooks, vários
  workspaces ao mesmo tempo, gestão de clientes/membros, sincronizar entradas criadas no site com as
  regras de arredondamento/divisão.
- Anti-objetivos (falha mesmo que funcione):
  - um prompt do Claude esperar a rede (o hook não pode ficar mais lento);
  - o texto do prompt ou da conversa ir para o Clockify ou para o disco;
  - o app, **por conta própria**, parar, encurtar, dividir ou reetiquetar uma entrada que não é automática
    (quando o próprio usuário salva ou para uma entrada pelo app, as regras de 15 min e de faixas valem;
    ver "Quem segue as regras");
  - criar entradas duplicadas ou sobrepostas no Clockify;
  - a chave da API em texto puro em disco.

## Restrições

- macOS 14+, Swift 6.1 SwiftPM, alvos atuais (UsoClaudeCore com Swift Testing; UsoClaude; UsoClaudeHook
  que nunca imprime e sempre sai com 0).
- Interface em português, no sistema visual já existente (variantes Grafite/Relatório/compacto,
  `Palette`, `dataFont`, componentes de `Components.swift`). DESIGN.md é a referência visual.
- O início automático depende dos hooks das Horas de IA estarem ativos (já existem; `HooksInstaller`).
- API: `https://api.clockify.me/api/v1`, cabeçalho `X-Api-Key`. **Limite do plano FREE: 30 pedidos por
  hora por workspace** (confirmado na seção "Rate limiting" de docs.clockify.me em 30/11/2026; planos pagos:
  20 req/s). O design inteiro trabalha dentro de 30/h — ver "Orçamento de pedidos".

## Abordagens

- **A. O app faz tudo (escolhida).** O hook continua só anotando o evento. O app, que já lê os eventos
  (`EventIngestor`), decide iniciar/parar/dividir e chama a API. Chave no Keychain, lida só pelo app.
  Com o app fechado, os eventos continuam gravados e, ao abrir, o app cria as entradas que faltaram com
  o horário real (a API aceita entradas no passado).
- B. O hook chama o Clockify: funcionaria com o app fechado, mas cada prompt esperaria a rede, a chave
  teria de ficar legível pelo hook, e a parada por inatividade ainda dependeria do app (dois donos do
  mesmo timer). Descartada.
- C. Processo separado em segundo plano: o mesmo que A com mais uma peça para instalar. Descartada.

## O que foi decidido

### Identidade da "tarefa"

Tarefa = (repositório, branch). Repositório = o nome que `ProjectResolver` já dá à pasta (worktrees viram
o repositório principal). Branch = a do `cwd` no momento do evento.

*Decisão minha:* o hook passa a gravar também a branch em cada evento (campo novo `branch` no
`HookEvent`), lendo o arquivo `HEAD` do git diretamente (sem rodar processo; em worktree, seguir o
arquivo `.git` → `gitdir`). HEAD destacado → os 7 primeiros caracteres do commit. Pasta sem git →
`branch` nulo e a descrição usa o nome da pasta. Motivo: o app lê os eventos depois, e a branch pode ter
mudado nesse meio-tempo. O hook continua sem rede, sem saída e sem ler o prompt.

### Início automático

Quando o app ingere um evento `UserPromptSubmit` (o sinal de "comecei uma tarefa") e:
- o Clockify está configurado e o início automático está ligado, e
- não há **nenhum** timer em andamento no Clockify (consultado na hora, `in-progress`),

o app cria uma entrada em andamento:
- descrição: a branch (ou o nome da pasta);
- projeto: o projeto do Clockify ligado ao repositório nos Ajustes; sem ligação → sem projeto;
- task: nenhuma (*decisão minha*: "task cadastrada" = a entrada de tempo; criar uma Task do Clockify por
  branch encheria a lista do projeto);
- início: a hora do evento arredondada para baixo em 15 min, mas nunca antes do fim da última entrada do
  usuário no Clockify (evita sobreposição);
- etiquetas: as da faixa em que o início cai (ver Etiquetas).

Se já houver qualquer timer em andamento (inclusive um que o usuário iniciou), não faz nada. O app nunca
troca de timer.

O app guarda localmente os ids das entradas que **ele** criou (entradas automáticas). Só essas entram nas
regras de parada automática.

### Parada automática

Para uma entrada automática em andamento da tarefa T: se a última atividade de T (qualquer evento de hook
com aquele repositório+branch) foi há mais de **2 h**, o app para a entrada com fim = última atividade
arredondada para cima em 15 min. Atividade em outra tarefa não mantém T viva (o usuário pediu "inatividade
de uma tarefa"). O limite de 2 h é configurável nos Ajustes (padrão 2 h).

Se o usuário parar, editar ou apagar a entrada automática (no app ou no site), o app respeita: entrada
parada ou apagada sai da vigilância; edições de descrição/projeto/task são mantidas.

Apagar não bloqueia nada (decisão do usuário): se a entrada automática for apagada ou parada e chegar um
novo `UserPromptSubmit` da tarefa com nada rodando, o app cria outra entrada, como de costume. Não há
lista de "períodos recusados".

Retomada (pedido do usuário): trabalhar no chat, ficar mais de 2 h parado (o app para a entrada com fim na
última atividade) e depois voltar ao **mesmo** chat gera uma **entrada nova** para a mesma tarefa, com a
mesma descrição e o mesmo projeto, começando na hora do novo prompt. Exemplo: 09:00–11:00 parada às
13:05 (fim 11:00); prompt às 14:10 no mesmo chat → nova entrada a partir de 14:00. Entradas nunca são
reabertas nem esticadas para cobrir o intervalo parado.

### Identificadores

- Chat: o `session_id` que o hook já grava em cada evento.
- Tarefa: repositório + branch (ver acima).
O estado local de cada entrada automática guarda o id da entrada no Clockify, a tarefa e os `session_id`
dos chats que a alimentaram, para a página mostrar de onde ela veio e para a parada saber qual atividade
conta.

Checagem (local, sem pedido ao Clockify): a cada ingestão de eventos (o `HoursStore` já roda num timer) e a cada 60 s enquanto houver
entrada automática em andamento.

### Recuperação com o app fechado

Ao abrir (e a cada ingestão), o app agrupa a atividade não processada por tarefa em blocos (um bloco
termina quando há mais de 2 h sem atividade). Para cada bloco que começou com um `UserPromptSubmit` e em
cujo intervalo não há nenhuma entrada no Clockify do usuário, cria a entrada com as regras acima:
fechada se o bloco já terminou, em andamento se a última atividade foi há menos de 2 h e nada está
rodando. Blocos com qualquer sobreposição com entradas existentes são ignorados (o usuário estava
registrando de outro jeito). Só considera eventos a partir do momento em que a integração foi ligada.

### Quem segue as regras (*decisão minha*)

As regras de 15 min e de faixas de etiqueta valem:
- para entradas automáticas, sempre — inclusive quando o usuário as para no site (o app arredonda e
  divide ao perceber que pararam);
- para qualquer entrada que o usuário **salva, para ou lança pela página do app**, mesmo que tenha sido
  criada no site.
Entradas que o usuário mexe só no site e não são automáticas nunca são alteradas.

### Múltiplos de 15 minutos

- início arredonda para baixo, fim para cima (9:07–10:52 → 9:00–11:00), no fuso local;
- duração mínima de 15 min;
- os campos de hora no app andam em passos de 15 min.

Conflito com sobreposição (*decisão minha*): a grade de 15 min e a regra de não sobrepor vencem juntas;
quem cede é a entrada mais nova.
- O início não pode ser antes do fim da entrada anterior; se esse fim estiver fora da grade (entrada do
  site), o início sobe para a próxima marca de 15 min.
- O fim arredondado para cima é limitado pelo início da entrada seguinte, se houver.
- Parar às 10:02 grava fim 10:15 (no futuro); um timer iniciado às 10:05 começa às 10:15.
- Se a entrada ficar com menos de 15 min por causa desses cortes, ela fica com o que sobrar na grade; se
  não sobrar nada, não é criada.

### Etiquetas por faixa de horário

Configuração por projeto do Clockify: uma lista de faixas, cada uma com início (HH:mm), fim (HH:mm),
dias da semana e uma etiqueta do Clockify. *Decisões minhas*: horas em múltiplos de 15 min; dias padrão
seg–sex; faixa que cruza a meia-noite (22:00–06:00) é permitida; faixas do mesmo projeto não podem se
sobrepor (os Ajustes recusam); horário fora de qualquer faixa → sem etiqueta de faixa. Etiquetas que o
usuário pôs à mão são mantidas; o app só acrescenta/troca as etiquetas que vêm das faixas.

Divisão: quando uma entrada do app é **fechada** (parada automática, parar no app, salvar edição ou
lançamento manual) e atravessa limites de faixa do seu projeto, o app a divide em uma entrada por trecho
(a primeira entrada é atualizada, as demais criadas), cada uma com a etiqueta do seu trecho e os mesmos
descrição, projeto e task. Enquanto em andamento, a entrada fica com a etiqueta da faixa do início.

### Orçamento de pedidos (limite de 30/h)

- O app conta os pedidos feitos na última hora (janela deslizante, guardada em disco para sobreviver a
  reaberturas). Mostra "N de 30 na última hora" nos Ajustes e na página.
- Reserva: as ações automáticas (iniciar, parar, dividir) podem usar todo o limite; atualizações da
  página só acontecem se sobrarem ao menos 6 pedidos. Uma ação pedida pelo usuário (salvar, parar,
  lançar) sempre tenta.
- Resposta 429: nada de novo pedido até a janela liberar; a página mostra "Limite do Clockify atingido,
  volta às HH:MM". Uma ação automática que não pôde rodar fica pendente e roda quando liberar.
- Nada de consulta periódica ao Clockify. A parada automática é decidida pelos eventos locais e custa
  só os pedidos de gravação.
- Cache local: usuário/workspace (na configuração), projetos e etiquetas (na configuração, no botão
  "atualizar listas" e no máximo 1×/dia), tasks por projeto (ao abrir o seletor, válidas por 1 dia),
  entradas da semana (ao abrir a página se a última leitura tiver mais de 10 min, e no botão atualizar).
  Gravações feitas pelo app atualizam o cache com a resposta da API, sem reler.
- Verificar "nada rodando" antes de iniciar: se o app sabe que a entrada automática dele está rodando,
  não pergunta. Senão consulta o Clockify; se encontrar um timer do usuário rodando, não pergunta de novo
  por 15 min. Consequência aceita: um timer iniciado/parado no site pode levar até 15 min para ser
  percebido.
- Fechar uma entrada é um único `PUT` (fim arredondado + etiquetas), mais um `POST` por trecho extra
  da divisão.
- Mudanças feitas no site só aparecem na página depois de uma atualização (automática a cada 10 min com
  a página aberta, ou no botão).

### Página do tracker

Página nova na barra lateral/abas: **Clockify**. Conteúdo:
- barra do timer: descrição, projeto, task, etiquetas, tempo corrido, iniciar/parar; mostra se a entrada
  é automática;
- lista das entradas do dia e da semana, agrupadas por dia com total do dia e da semana, e total por
  projeto na semana;
- editar uma entrada (descrição, projeto, task, etiquetas, início/fim em passos de 15 min), apagar (com
  confirmação), duplicar/continuar ("iniciar de novo" com os mesmos dados), lançar entrada manual;
- criar task dentro de um projeto (no seletor de task);
- estados: não configurado (leva aos Ajustes), sem rede / erro da API (mensagem com "tentar de novo"),
  carregando.

### Ajustes › Clockify (seção própria)

- chave da API (guardada no Keychain; botão "testar" mostra nome do usuário e workspace);
- workspace (seletor, padrão o workspace ativo);
- início automático (liga/desliga) e limite de inatividade (padrão 2 h);
- ligação repositório → projeto do Clockify (lista dos repositórios conhecidos das Horas de IA);
- faixas de etiqueta por projeto.
Se os hooks das Horas de IA não estiverem ativos, a seção diz isso e oferece ativar.

### API usada (conferida no OpenAPI de docs.clockify.me)

- `GET /user` (id, workspace ativo), `GET /workspaces`
- `GET /workspaces/{ws}/projects`, `GET|POST /workspaces/{ws}/projects/{pid}/tasks`
- `GET /workspaces/{ws}/tags`
- `GET /workspaces/{ws}/user/{uid}/time-entries` (com `in-progress=true`, ou `start`/`end`, `page-size`)
- `POST /workspaces/{ws}/time-entries` (start, end?, description, projectId, taskId, tagIds, billable),
  `PUT /workspaces/{ws}/time-entries/{id}` (`start` obrigatório),
  `DELETE /workspaces/{ws}/time-entries/{id}`, `PATCH /workspaces/{ws}/user/{uid}/time-entries` (parar)

## Deixado para o construtor

- Onde guardar o estado local (ids automáticos, ponto de processamento, configurações de faixas):
  `HoursDB` ou arquivo próprio em `DataPaths.root`; preferências simples no `Preferences`.
- Como isolar o cliente HTTP para testar a regra sem rede (a regra pura de iniciar/parar/arredondar/
  dividir fica no Core, testada com Swift Testing).
- Layout exato da página e da seção, dentro do sistema visual atual; capturas no `--demo-shots`.
- Cache de projetos/tasks/etiquetas e quando atualizá-lo.
