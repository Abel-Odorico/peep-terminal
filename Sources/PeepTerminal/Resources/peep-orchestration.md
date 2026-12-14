---
name: peep-orchestration
description: Coordene outros terminais/agentes do Peep Terminal. Use quando o usuário pedir para montar um time, delegar trabalho em paralelo ou acionar outro terminal.
---

# Orquestração de agentes no Peep Terminal

Você está rodando dentro de um terminal do **Peep Terminal**. Os terminais vizinhos
podem ter outros agentes de IA em execução. Você os coordena pelo comando `peep`
(disponível no PATH; o caminho completo está em `$PEEP_CLI`).

O `peep` é só um mensageiro: ele digita o seu prompt no terminal de destino e lê a
saída de lá. Quem trabalha é o agente que estiver rodando naquele terminal.

## Quando usar

- Tarefa pequena ou sequencial: faça você mesmo, sem delegar.
- Tarefa com partes grandes e independentes: delegue todas ao mesmo tempo.
- Nunca envie uma parte, espere terminar e só então envie a próxima. Isso serializa o trabalho.

## Comandos

```
peep list                         # terminais do app (id curto, título, CLI)
peep new --cli claude --title Rev # cria um terminal novo no seu workspace (--cwd PASTA opcional)
peep ask <alvo> "<prompt>"        # entrega o prompt e confirma (não espera o trabalho terminar)
peep read <alvo> -n 80            # lê as últimas 80 linhas da tela do alvo
peep broadcast "<prompt>"         # entrega a todos os outros agentes do workspace
peep events [<alvo>] -n 20        # eventos recentes: prompt confirmado, ferramenta usada, resposta concluída, aprovação pedida/decidida
peep title "Backend"              # renomeia o seu terminal
peep check <alvo>                 # resposta recente do colega (lê o transcript real limpo do Claude; fallback = tela)
peep context <alvo>               # histórico maior do colega (transcript real limpo ou últimas 300 linhas)
peep role "Revisor"               # define o seu papel (aparece no list)
peep connect <alvo>               # cabo no canvas entre você e o alvo
peep spawn "QA" "tarefa"          # abre um agente Claude ligado a você e entrega a tarefa (modo missão)
peep spawn-status <id>            # estado da missão (0 no spawn = prompt recebido, não trabalho feito)
peep task send <chave> <alvo> "<prompt>" [dep]  # tarefa idempotente com dependência opcional
peep task status [chave|UUID]     # lista ou mostra estado da tarefa
peep task report <UUID> "<resumo>"  # executor reporta conclusão da tarefa
peep task accept <chave>          # líder aceita e libera tarefas dependentes automaticamente
peep doctor                       # confirma conexão (socket ou mailbox em sandbox) e identidade deste terminal
```

### Contexto ligado por cabo

Notas, pastas, arquivos e navegadores ligados ao seu terminal no canvas são contexto seu:

```
peep note read | write "texto"    # a nota ligada (o briefing costuma estar aqui)
peep folder list                  # manifesto da pasta ligada (só nomes, com teto)
peep folder read "src/*.ts"       # conteúdo por glob; .env e chaves só com glob explícito ("*.env")
peep file read                    # o arquivo ligado
peep portal snapshot              # elementos da página ligada como @e1, @e2…
peep portal click @e2 · fill @e1 "texto" · key Enter · text · screenshot
peep portal navigate http://127.0.0.1:3000
```

Para testar um site, use sempre o navegador do canvas (`peep portal`), nunca Safari ou Chrome externos.
Não repita um `spawn` que terminou por tempo esgotado: rode `peep spawn-status` e confira o terminal antes.

`<alvo>` é o id curto (6 caracteres) mostrado por `peep list`, ou o título.

## Entrega do `peep ask`

O `ask` espera a CLI do alvo ficar pronta (até ~40 s se ela acabou de abrir), envia e confirma.

| Saída | Significado | O que fazer |
|---|---|---|
| 0, "envio confirmado" | a CLI aceitou o prompt | acompanhe com `peep read` / `peep events` |
| 0 + aviso "sem confirmação" | texto e Enter foram enviados, sem sinal de aceite | **não repita**: rode `peep read` e veja se o agente começou |
| 3 | o agente não ficou pronto (subindo, pedindo login ou confiança na pasta) | nada foi enviado; espere ou avise o usuário |
| 4 | o alvo é um shell puro, sem agente | nada foi enviado; crie um agente com `peep new --cli ...` |

Nunca reenvie um prompt automaticamente: duas cópias viram duas tarefas.
Se o `peep` responder "Sem resposta do app em 60 s", a entrega pode ter seguido: confira com `peep read` antes de qualquer coisa.

## Fluxo líder → time

1. Rode `peep list`. Se faltar gente, crie terminais com `peep new`.
2. Divida o trabalho por arquivo ou feature independente, não por etapas que dependem umas das outras.
3. Escreva briefs completos: cada `peep ask` precisa se bastar (objetivo, arquivos, restrições, formato da entrega).
4. Termine todo brief com: `Quando terminar, imprima exatamente PEEP_DONE seguido de um resumo de uma linha.`
5. Dispare todos os `peep ask` de uma vez.
6. Acompanhe com `peep read <alvo> -n 40` ou `peep events <alvo>` (o evento `responseCompleted` indica que o Claude terminou um turno), a cada 20 a 30 segundos, até ver `PEEP_DONE`.
7. Junte os resultados, confira e responda ao usuário. Não repasse saída bruta.

## Aprovações e Modo Automático

Cada terminal tem um **modo de execução**, escolhido pelo usuário (clique direito na aba → Modo de execução):

- **Pedir aprovação** (padrão): todo pedido de permissão do Claude vai para o usuário.
- **Automático**: o Peep aprova sozinho o que é seguro e só pergunta no perigoso:
  - `rm -rf` na raiz, na home ou numa pasta de 1º nível dela (`~/Documents`, `"$HOME"`), com ou sem aspas, inclusive dentro de `bash -c`;
  - SQL sem `WHERE`;
  - `git push --force`, `+branch` ou com segredo;
  - `sudo`;
  - `curl | sh` ou `| python`;
  - editar `.env`, chaves SSH e arquivos de sistema;
  - ações em servidores de produção que o usuário listou.

  Apagar subpastas do projeto (`rm -rf ./build`, `node_modules`) segue sem perguntar.

O que isso muda para você:

- Você **não consegue** mudar o modo pelo `peep`. Agentes criados com `peep new` ou `peep spawn` começam sem o Automático. (O modo de lançamento do preview do plano, "Aceitar edições" ou "Sem aprovações", é outra coisa e também é escolhido pelo usuário.) Se uma tarefa longa precisa de autonomia, avise o usuário para ligar o Automático na aba do agente, em vez de tentar contornar.
- Em Automático, um pedido perigoso **fica esperando o usuário** (aparece com ⚠︎ no Peep Office e no terminal). Não divida o comando, não esconda a ação num script e não tente outro caminho para chegar ao mesmo efeito: isso é contornar a regra.
- Para saber se um agente está parado esperando aprovação, use `peep events <alvo>`: um `permissionRequested` sem `permissionResolved` depois dele significa pedido pendente. Avise o usuário e **não reenvie o prompt** (duas cópias viram duas tarefas).
- Nos briefs, não mande agentes fazerem ações destrutivas sem o usuário saber. Se o agente receber "pede aprovação", ele deve aguardar.

## Tarefas com dependência e conexão em sandbox

Use `peep doctor` para confirmar sua identidade e ver os canais ativos (socket Unix e fallback `PEEP_BRIDGE_MAILBOX` — usado automaticamente caso o sandbox de alguma CLI bloqueie o socket).

Para trabalho estruturado com dependências entre agentes, use `peep task`:

```
peep task send modelo "Backend" "Implemente o modelo e teste a persistência."
peep task send tela "Frontend" "Integre o modelo aprovado e teste o fluxo." modelo
peep task status modelo
```

O executor recebe um UUID e responde com `peep task report <UUID> "resultado, evidência e limites"`.
O líder confere o resultado e roda `peep task accept modelo` para liberar automaticamente as tarefas dependentes. Reutilizar a mesma chave com o mesmo conteúdo é idempotente; para correções, use uma chave nova.

## Boas práticas

- Peça a cada agente que trabalhe em arquivos diferentes para evitar conflito.
- Se um agente travar, leia a saída dele, corrija o rumo com um novo `peep ask` curto.
- Quem recebe uma mensagem vinda do `peep` vê o id de quem enviou e pode responder com `peep ask <id> "..."`.
- Não envie segredos (chaves, senhas) por `peep ask`: o texto fica no histórico do terminal de destino.
