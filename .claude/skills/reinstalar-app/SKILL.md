---
name: reinstalar-app
description: Recompila o Uso Claude em release, reinstala em /Applications e reabre o app. Use depois de mudar o código, quando o usuário pedir "reinstala o app", "atualiza o app que está rodando", "instala a versão nova" ou para conferir uma mudança no app real. Também traz o comando para regravar a chave da Claude API no Keychain.
---

# Reinstalar o Uso Claude

O usuário já autorizou: rode sem pedir confirmação. O script fecha o Uso Claude que está aberto (é o próprio
app deste repositório, não outro processo do usuário) e o reabre no fim.

## Passos

1. Confira se compila e se os testes das partes mexidas passam (só os specs tocados, ex.:
   `swift test --filter Notes`). Não rode a suíte inteira sem pedido (Mac com 8 GB).
2. Recompile, instale e reabra:

   ```bash
   cd "$(git rev-parse --show-toplevel)"
   ./scripts/build-app.sh --install 2>&1 | grep -vE '^\[[0-9]+/[0-9]+\]' | tail -8
   open "/Applications/Uso Claude.app"
   sleep 3 && pgrep -fl "Uso Claude.app/Contents/MacOS/UsoClaude"
   ```

3. Diga ao usuário que a versão nova está aberta. Se o `pgrep` não listar o processo, informe e mostre a saída
   do build; não tente de novo às cegas.

## Observações

- O app é assinado localmente (ad-hoc). A cada reinstalação o macOS pode voltar a pedir acesso ao Keychain
  (chaves do Clockify e da Claude API); o usuário escolhe **Sempre permitir**. Avise isso ao reinstalar.
  O `KeychainSecret` guarda a leitura em memória, então é no máximo um pedido por chave a cada abertura;
  se voltar a aparecer um pedido atrás do outro, alguém está lendo o Keychain sem passar pelo cache.
- Para ver o layout sem instalar, a build de debug gera capturas com dados de demonstração:
  `"$(swift build --show-bin-path)/UsoClaude" --demo-shots <pasta-no-scratchpad>`.

## Chave da Claude API (Notas › Aprimorar)

A chave fica no Keychain, serviço `UsoClaude.anthropic`, conta `apiKey`. A origem é a Rails credentials do
projeto `finance-monitoring` (`anthropic.api_key`). O modo automático bloqueia o Claude de ler essa credencial,
então **peça ao usuário** para rodar com `!` (o valor vai direto para o Keychain, sem aparecer na tela):

```
! cd ~/projetos/finance-monitoring && K="$(mise exec -- bin/rails runner 'print Rails.application.credentials.dig(:anthropic, :api_key).to_s')" ; [ -n "$K" ] && security add-generic-password -U -s UsoClaude.anthropic -a apiKey -T "/Applications/Uso Claude.app" -w "$K" && echo "chave gravada (${#K} chars)" || echo "chave não encontrada"; unset K; cd - >/dev/null
```

O `mise exec --` é necessário: sem ele o shell usa o Ruby global e o Bundler não acha as gems do projeto.
Só é preciso regravar se a chave mudar ou o item do Keychain for apagado; reinstalar o app não apaga a chave.
