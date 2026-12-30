---
description: Instruções do projeto Uso Claude (app de Mac em Swift) para o Antigravity.
---

# Uso Claude — Antigravity

**Antes de qualquer tarefa, leia o `AGENTS.md` na raiz do repositório:** ele tem a estrutura, os
comandos e as regras do projeto, e vale igual para todos os agentes. Este arquivo só acrescenta o que é
do Antigravity.

@AGENTS.md

## Específico do Antigravity

- Skill do projeto: `.agents/skills/reinstalar-app` (recompila, reinstala em /Applications e reabre o app).
- Referências a arquivos nas respostas: link markdown `file:///caminho/absoluto` (com `#L10-L20` quando
  citar linhas).
- Ao terminar, mostre o que mudou, os testes que rodou com o resultado real e o que ficou pendente.
