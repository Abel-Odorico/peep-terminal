# Peep Terminal — plano de implementação (referência: DANTE CLI 2.26.0)

Data: 2026-10-27 · Base: Peep Terminal atual (~3,5 mil linhas Swift) · Referência: DANTE CLI 2.26.0 instalado em `/Applications`.

## 0. Método e limites

Engenharia reversa **de comportamento** (caixa-preta), no espírito da skill *reverse-engineer-anything* (REA):
o REA não está instalado, então usei o caminho equivalente para bundle Apple: `Info.plist`, inventário
de recursos, manual embutido e diferença de strings entre o binário 2.25.37 (DMG em `~/Downloads/Instaladores`)
e o 2.26.0. Evidências guardadas no scratchpad da sessão.

Regra do projeto (README): **nenhum código, texto ou asset do DANTE entra no Peep**. Usamos só a lista
de recursos e os contratos observáveis. A exceção legítima é o renderizador **Habblaud** (MIT, upstream
`github.com/marmottajr/habblaud`), que pode ser incorporado direto do upstream com a licença.

## 1. O que mudou na 2.26.0 (comparado com a 2.25.37)

| Área | Evidência | O que faz |
|---|---|---|
| **Dante Office** (novo) | pasta `Resources/office/` (index.html, office.js 1,1 MB, office.css, Habblaud MIT); tipos `OfficeStore`, `OfficeRoom`, `OfficeAgent`, `OfficeMission`, `OfficeLogEntry`, `OfficeSnapshot`, `OfficeProjection` | Escritório visual isométrico: **uma sala por terminal**, avatar do agente com status, histórico operacional local. Só observa: "nunca inicia nem encerra agentes". Filtro "Todos os workspaces", opção de reduzir movimento, botão na toolbar, "Voltar aos terminais". Se o visual falhar, sobra a lista de salas. |
| Ponte nativa ↔ Office | `WKURLSchemeHandler` com `dante-office://app/index.html`; JS `window.danteOffice.receive(snapshot)`, `.focus(kind,id)`, `.visibility(visible)`, `.destroy()`; `WKScriptMessageHandler` | O app empurra snapshots em JSON; clicar numa sala ou agente volta ao terminal. |
| Eventos de sessão | `AgentSessionEvents`; strings: Terminal iniciado/encerrado, Texto e Enter enviados, Envio confirmado pela CLI, Uso de ferramenta informado pela CLI, Contexto de outro terminal consultado, Mensagem entregue a outro terminal, Missão criada/concluída/com falha, Atividade de tela (estimada); `PreToolUse`, `UserPromptSubmit` | Linha do tempo por agente. Os eventos de ferramenta vêm de **hooks da CLI** (Claude Code). A atividade de tela é heurística. |
| Entrega de briefing mais robusta | `Readiness`, `OrchestrationDelivery`, `promptSent`/`promptFailed`, "O shell não ficou pronto…", "Briefings não podem ser enviados a um shell puro", "Escolha uma CLI de IA habilitada para cada agente", "evitar duplicar tarefas" | Confere se o agente está pronto antes de enviar, confirma o recebimento, não reenvia às cegas e bloqueia agente "Terminal" puro. |
| Modo de lançamento | `CLILaunchMode`, `--dangerously-skip-permissions`, `--dangerously-bypass-approvals-and-sandbox` | Opção por agente para rodar Claude ou Codex sem pedir aprovação (opt-in). |
| CLI `dante` | strings iguais às da 2.25.37 | Só foi recompilado. Manual e skill também não mudaram. |

## 2. Onde o Peep está hoje

**Já existe:** abas e workspaces, grade de 1 a 6 colunas, canvas (nós de terminal, nota, link e pasta, cabos, pan e zoom,
organizar), ▶ na nota (cria só o **líder**), comando `peep` (`list ask read new title broadcast`), skill instalável no
Claude Code, navegador com AutoFill, PiP e transcrição, chat e Image Studio (BYOK), voz (Whisper), snippets, favoritos,
credenciais no Keychain, remoto via HTTP com token, 8 temas.

**Pontos fracos encontrados no código:**
- `Orchestrator.waitUntilReady` só espera a saída ficar estável (até 25 s) e envia mesmo assim. Não confirma a entrega e não bloqueia shell puro.
- `PeepRequest` usa `cmd: String` solto, sem versão de protocolo.
- `TerminalSession` não emite eventos, então não há base para o Office nem para pulsos nos cabos.
- O ▶ não planeja um time: não há planner com IA, preview nem re-orquestração.

## 3. Lacunas, por prioridade

### P0 — base de tudo que vem depois ✅ (feito em 2026-10-27; ver seção 7)
1. **Barramento de eventos** (`AgentEventBus`): `terminalStarted/Ended`, `promptSent/Confirmed/Failed`, `delegated(from,to)`,
   `contextRead(from,to)`, `toolUse(name)` (por hook), `screenActive/Quiet` (heurística por bytes/s), `mission*`. Histórico
   em memória com teto e gravado em JSONL em Application Support.
2. **Readiness e entrega confirmada**: um detector de prontidão por CLI (prompt do Claude, Codex e Gemini visível e saída
   quieta) e um detector de submissão (eco do texto e mudança de estado, ou hook `UserPromptSubmit`). Resultado tipado
   `delivered | notReady | failed`. Nada de reenvio automático.
3. **Hooks do Claude Code**: lançar `claude --settings <json>` com hooks `UserPromptSubmit`, `PreToolUse` e `Stop`, que
   chamam `peep event …`. Para Codex e Gemini, cair só na heurística.
4. **Protocolo v2**: enum `PeepCommand`, campo `v`, erros tipados. Compatível com o v1.

### P1 — orquestração no nível do DANTE ✅ (implementado em 2026-10-27; ver seção 8)
5. Novos comandos `peep`: `check`, `context`, `connect`, `role`, `note read|write`, `folder list|path|read <glob>`
   (manifesto só com nomes e `.env` apenas por glob explícito), `file path|read`, `video transcript`, `skill`,
   `spawn` e `spawn-status` (modo missão: retorno 0 quer dizer "prompt recebido", não "trabalho feito").
6. **Planner do ▶**: a IA lê a nota e devolve um plano em JSON (agentes, papel, CLI, líder, recursos, perguntas, nível
   leve/médio/pesado). Depois vêm o **preview editável**, "Montar e iniciar" (cores únicas, cabos, briefing ao líder
   com entrega confirmada) e o 🔄 **re-orquestrar**, que cria só o que falta. O dimensionamento é calibrado: tarefa
   sequencial fica com 1 agente.
7. **Portais**: `peep portal <alvo> navigate|snapshot|click|fill|type|key|scroll|wait|text|html|screenshot|info`, com
   refs `@eN` injetadas por JS no `WebSession`.
8. **Cabos vivos**: pulso dourado em `delegated`/`contextRead` (vem do barramento) e corte com tesoura no hover.
9. `CLILaunchMode` por agente (normal ou "sem aprovações"), com aviso claro.

### P2 — Peep Office (o recurso novo) ✅ (versão nativa em SwiftUI, 2026-10-28)
10. `OfficeStore`: projeção do barramento em `OfficeSnapshot` (salas = terminais, agente = CLI + papel + status +
    `statusSince`, missões, log). Filtro de workspace.
11. `OfficeView`: `WKWebView` com `WKURLSchemeHandler` `peep-office://`, ponte JS `peepOffice.receive/focus/visibility/destroy`,
    lista nativa de salas como fallback e "reduzir movimento" seguindo o sistema ou o ajuste.
12. Front-end: Habblaud MIT do upstream com a paleta ADL (dourado/terracota), com NOTICE e LICENSE junto.
    Sem cópia do `office.js` do DANTE.

### P3 — paridade de produtividade ✅ (2026-10-28; ver seção 9)
13. Grade N×M até 6×6 com spans, costuras redimensionáveis, arrastar para trocar e templates.
14. Canvas: A−/A+ por nó, snapshot quando o nó está inativo ou o zoom é baixo, "enquadrar tudo", arrastar do Finder (arquivo vira editor ou preview) e nó de vídeo.
15. Aba de editor (⌘O, ⌘S) e editor de prompt (⌘⇧E com ⌘↩ para inserir).
16. Ajustes: scrollback de 5k a 250k linhas e sensibilidade de rolagem de 25% a 200%.
17. IA: "Explicar saída", Smart Skills (com ofuscação de segredos) e provedor/modelo por recurso.
18. Remoto: túnel Cloudflare (rápido ou nomeado), senha como 2ª camada, HTTPS para a voz.
19. Credenciais por tipo (SSH/FTP/MySQL/API) com injetar, conectar e colar senha. Cheatsheet de atalhos com abas por CLI.

## 4. Arquitetura proposta (arquivos novos)

```
Sources/PeepCore/Protocol.swift        PeepCommand enum, v2, PeepEvent (Codable)
Sources/peep/main.swift                novos subcomandos + `peep event`
Sources/PeepTerminal/Agents/
  AgentEventBus.swift                  barramento + histórico JSONL
  Readiness.swift                      detectores por CLI + DeliveryResult
  ClaudeHooks.swift                    gera settings.json de hooks por sessão
  LaunchMode.swift                     CLILaunchMode e flags
Sources/PeepTerminal/Orchestration/
  Planner.swift                        prompt + schema do plano + validação
  PlanPreview.swift                    UI do preview editável
  TeamBuilder.swift                    montar/re-orquestrar sem duplicar
  Portal.swift                         snapshot @eN e ações no WebSession
Sources/PeepTerminal/Office/
  OfficeStore.swift  OfficeView.swift  OfficeSchemeHandler.swift
  Resources/office/  (Habblaud MIT + adaptação ADL)
```

## 5. Melhores agentes para executar

| Etapa | Agente | Por quê |
|---|---|---|
| Desenho fino da fase (contratos, tipos) | **Plan** | Arquitetura antes de codar, sem editar arquivos |
| Achar pontos de integração no código | **Explore** | Busca ampla e barata |
| Implementar módulos isolados (Office, Portal, Planner) | **general-purpose**, um por pasta | Escrevem em arquivos que não se sobrepõem, então podem rodar em paralelo |
| Núcleo (EventBus, Readiness, Protocol v2) | **sessão principal** | Afeta tudo e precisa de uma mão só |
| Verificação de cada fase | **fable-judge** + **code-review** | Refazem o build e conferem as alegações de "pronto" |
| Segurança (socket, remoto, `.env`, flags sem aprovação) | **security-review** | Superfícies novas de risco |
| UI do Office e do preview | **impeccable** / **frontend-craft** | Acabamento visual ADL |

Ordem: P0 na sessão principal → P1 e P2 em paralelo (planner, portal e office em pastas separadas) → P3 → judge e security em cada fechamento.

## 6. Critério de pronto por fase

- **P0**: `swift build` passa. `peep ask` para um shell puro responde com erro claro. Para o Claude, o retorno é `delivered` e o evento `toolUse` aparece no log ao rodar uma ferramenta.
- **P1**: uma nota com briefing gera o preview, monta 3 agentes com cabos e o líder delega com `peep ask`, com pulso visível. O 🔄 adiciona 1 agente sem duplicar.
- **P2**: o Office mostra uma sala por terminal com status ao vivo. Clicar num agente foca o terminal. Desligar o WebKit mostra a lista de fallback.
- **P3**: cada item testado manualmente no app (`scripts/build-app.sh`).

## 7. Registro — P0 concluído (2026-10-27)

- `PeepCore/Protocol.swift`: protocolo v2 (`PeepCommand`, `PeepErrorCode`, `PeepEventInfo`, campos `v`, `detail`, `cwd`); aceita pedidos v1.
- `Agents/AgentEventBus.swift`: barramento com histórico de 2000 eventos e log `events.jsonl` (0600, rotação em 5 MB).
- `Agents/Readiness.swift`: prontidão por CLI, detecção de diálogo bloqueante (confiança/login), entrega confirmada por hook ou tela, sem reenvio.
- `Agents/ClaudeHooks.swift`: `claude --settings` com hooks `UserPromptSubmit`, `PreToolUse` e `Stop` → `peep event`.
- `TerminalSession`: eventos de início e fim, atividade de tela estimada, leitura da tela renderizada (`getBufferAsData`) e ambiente limpo quando o app é aberto de dentro de uma sessão do Claude Code.
- `peep`: `events`, `event`, `new --cwd`, códigos de saída 3 (não pronto) e 4 (shell puro).
- `scripts/build-app.sh`: build e assinatura fora de `~/Documents` (o iCloud deixava arquivos *dataless* e travava o SwiftPM).

Verificado no app: shell puro → saída 4; Claude subindo → saída 3 sem envio; hook → `promptConfirmed` no log;
`peep read` mostra a tela do Claude. Não foi possível ver um turno completo do Claude: o `claude` CLI deste Mac
não está logado e um mod do usuário (UserPromptSubmit "Rajada") descarta o prompt para juntá-lo.

### Teste do P0 com agentes reais (2026-10-27, 2ª rodada)

- **Codex (logado):** `peep ask` → "envio confirmado (tela)", Codex entrou em *Working* com o prompt. ✅
- **Bug achado e corrigido:** o critério "tela parada por 3 s = pronto" mandou texto + Enter para o menu de
  atualização do Codex, e o Enter escolheu "Update now" (o Codex foi de 0.160.0 para 0.165.0 sozinho).
  Agora a prontidão exige o marcador da caixa de entrada e recusa menus numerados e diálogos
  ("Press a number to choose", "enter continue · esc skip" etc.). Retestado: o aviso "Set up security"
  do Codex dá saída 3, sem envio. ✅
- **Bug achado e corrigido:** App Nap. Com o app em segundo plano, timers e leitura dos PTYs ficaram
  parados por ~3 min. Agora o app segura `beginActivity(.userInitiatedAllowingIdleSystemSleep)`. Retestado com
  `open -g`: os agentes respondem na hora. ✅
- **Claude:** hooks via `--settings` confirmados (o `promptConfirmed hook` aparece no log). O turno interativo
  completo não foi visto: o `claude` CLI deste Mac não está logado.
- **Compatibilidade com o mod "Rajada" do usuário:** ele junta mensagens quando o terminal tem ≤ 70 colunas,
  e os nós do canvas do Peep são estreitos, então cada `peep ask` é segurado e reenviado via `/melhorar`.
  Saídas: `/rajada off` nos agentes do Peep, terminais mais largos, ou o prefixo `!!` (P1: opção de prefixo por agente).

## 8. Registro — P1 (2026-10-27)

**Feito.**
- Comandos: `check`, `context`, `connect`, `role`, `note`, `folder`, `file`, `skill`, `spawn`, `spawn-status` e `portal`.
- Planner do ▶ com preview editável e 🔄 (re-orquestrar sem duplicar).
- Portais: 12 ações, com JS por argumentos e mascaramento de senha.
- Cabos vivos: pulso, tesoura e selos de papel e de "sem aprovações".
- Arrastar do Finder para o canvas.
- `LaunchMode` e `--model` por agente.

Três agentes trabalharam em paralelo (planner, portal e canvas), cada um com seus arquivos.

**Testado no app.** Portais (snapshot, fill, click, Enter, html, screenshot, navigate), role, note, connect, skill, spawn
(recusa com "não pronto"), bloqueio de identidade falsa e saneamento de teclas de controle.

**Segurança (revisão + correção):**
- "Sem aprovações" nunca vem do socket (`--mode` removido); só liga pelo toggle humano no preview.
- Prompts saneados: sem ESC/C0/C1, então ninguém sai do bracketed paste.
- Identidade por token secreto do PTY (`PEEP_TERMINAL_TOKEN`), não pelo id declarado; origem anônima vai marcada no cabeçalho.
- Portal só age em navegadores ligados por cabo a quem chama, e só abre http(s).
- XSS no remoto corrigido (`new Option` em vez de `innerHTML`).
- `peep folder`: symlink não sai da pasta e `.env` só sai com um glob que comece por `.env`.
- Timeout de leitura de 5 s no socket.

**Verificador (VERIFIED WITH CAVEATS) e correções:**
- Fila de envio por terminal: dois prompts não se misturam mais.
- O 🔄 descarta agentes repetidos.
- Líder explícito (`teamLeader`), e duplicar uma aba não clona o líder.
- O líder é resolvido antes de criar tabs.
- O objetivo da nota vai na mensagem do 🔄.
- `check`/`read` não sobem a CLI.
- `state.json` ilegível vira backup em vez de ser sobrescrito.
- `note write` vazio é recusado.
- Pasta inválida é recusada.
- `cwd` com `~` funciona.
- Duplo clique no preview não monta o time duas vezes.
- Trava no `ResponseBox`.

**Pendente:**
- Testar na UI: preview do planner (precisa de chave de IA), pulso dos cabos e drop do Finder.
- `peep folder` real e um `spawn` completo: os agentes em `~/Documents` ficam parados até o usuário permitir o acesso
  do Peep Terminal à pasta Documentos (TCC). O pedido volta a cada build, porque a assinatura ad-hoc muda.
  Solução futura: certificado local de assinatura estável.
- Achados baixos ainda abertos:
  - log de eventos no main thread;
  - timeouts do portal não cancelados;
  - navegador já aberto sem cabo para um time novo;
  - nota alterada por agente sem aviso no preview.

## 9. Registro — v0.4.0 (2026-10-28)

**P2 — Peep Office** (`Office/`). Uma sala por terminal, com estado estimado: ocioso, recebeu tarefa, trabalhando,
usando <ferramenta> (pelo hook), respondeu ou encerrado. Mostra a liderança, contadores, o histórico do time, o
filtro de workspaces e "reduzir movimento". Clicar numa sala leva ao terminal. Só observa. Atalho ⌘⇧O.
Ficou nativo em SwiftUI, e não com o renderizador web Habblaud: abre rápido e segue o tema.

**P3:**
- Grade N×M até 6×6 com mesclagem, costuras arrastáveis, troca de abas por arraste e templates (`Grid/`).
- Canvas com "enquadrar tudo", fonte por nó (A−/A+) e visão de longe com foto dos terminais (`Canvas/`).
- Editor de prompt (⌘⇧E), atalhos (⌘/) e "Explicar saída" (⌘⇧X), que mascara segredos (`Productivity/`).
- Scrollback de 5 mil a 250 mil linhas e sensibilidade da rolagem (Ajustes → Terminal).
- Acesso remoto: senha com PBKDF2 e bloqueio por IP, túnel Cloudflare aleatório ou nomeado (só liga com senha), credenciais por tipo com conectar, colar senha e injetar contexto (`Remote/`, `Credentials/`).

**Interface:**
- 4 temas novos (Meia-noite, Aurora, Musgo, Papel) mais o ADL Clássico, cada um com interface e esquema de terminal (`Theme/`).
- Telas redesenhadas: Skills, Peep AI, Image Studio e Snippets com variáveis `{{nome}}`.
- Menu lateral agrupado, com o propósito de cada item.
- Sheets responsivos (`peepSheet`).
- Brand kit aplicado: ícone do app recortado com transparência (`scripts/AppIcon.iconset`), símbolo no app (`Resources/brand`) e ícones e manifesto PWA na página remota.

**Versão e atualização** (`Update/`):
- SemVer 0.4.0 visível no menu lateral; changelog e roadmap em `Resources/changelog.json`.
- Novidades na primeira abertura de cada versão.
- Atualizador com as etapas visíveis (verificar, baixar, SHA-256, `codesign`, preparar, instalar, reabrir), com o modo "perguntar" ou "instalar e reabrir sozinho".
- `build-app.sh` gera o `.zip` e o `update.json` para testar localmente.

**Testado sem interface:**
- build, assinatura, `state.json` antigo abrindo (leitura tolerante), salvar e reabrir;
- atalho de identidade bloqueado;
- atualizador de ponta a ponta até a troca do bundle.
- **Bug achado:** com um sheet aberto, o SwiftUI recusa o encerramento. Corrigido: o popup fecha e o app sai, com reserva por `exit` depois de salvar.
- **Limite do ambiente:** a troca do bundle em `~/Documents` fica esperando a permissão de Documentos (TCC). Em `/Applications` não acontece.

**Validado na tela** (2026-10-29), numa instância isolada (`PEEP_SUPPORT_DIR`, com estado e socket próprios), sem tocar no app do usuário:
- janela principal nos temas Musgo e Papel;
- tela de Temas (cabe na janela, cartões nas próprias cores, troca imediata);
- Snippets com variável `{{porta:3000}}` e prévia;
- Peep AI;
- Peep Office (sala, estado, histórico escondido em janela estreita);
- Credenciais.

**Defeito achado e corrigido:** botão secundário com texto branco sobre fundo claro no tema Papel.

**Ainda não visto:** pulso dos cabos, drop do Finder, popup de atualização na tela, túnel Cloudflare (`brew install cloudflared`) e Gemini CLI (não instalado).

**Incidente:** `build-app.sh` trocava o pacote em `build/` com o app aberto, o que provavelmente derrubou uma sessão do usuário.
Agora, com o app aberto, o build vai para `build/next/`.

**Ambiente:** o disco chegou a 99% e o iCloud tirou do disco dezenas de fontes do projeto, o que travou o build e o grep.
Recomendado: no Finder, "Manter baixado" na pasta `peep-terminal` e liberar espaço. As pastas de build dos agentes já foram apagadas.

## 10. Teste de ponta a ponta do time de agentes (2026-10-29)

**Cenário:** instância isolada (`PEEP_SUPPORT_DIR=/private/tmp/claude-501/pt`) com dois agentes Claude no canvas, **Líder** e
**Pesquisador**, ligados por cabo a uma nota, na pasta `~/peep-agent-test`. O briefing foi entregue ao Líder por `peep ask`.

**Resultado: funcionou em ~15 s, sem nenhuma intervenção.**
1. Entrega do briefing confirmada pelo hook da CLI.
2. O Líder rodou `peep list` e delegou com `peep ask Pesquisador` (evento `delegated`).
3. O Pesquisador recebeu a tarefa (confirmação pelo hook) e gravou `pesquisa.md` (`toolUse Write`).
4. O Líder acompanhou com `peep check` (três `contextRead`) até o `responseCompleted`.
5. O Líder escreveu `RELATORIO.md` (objetivo, quem fez o quê com os ids, resultado e eventos) e atualizou a nota com `peep note write`.

**Ajustes de produto que o teste revelou:**
- Os hooks do Peep liberam `Bash(peep …)`. Sem isso, cada comando do time parava numa aprovação.
- Novo modo de lançamento **"Aceitar edições"** (`--permission-mode acceptEdits`), entre "Pedir aprovação" e "Sem aprovações": grava os relatórios sem perguntar, enquanto o shell continua pedindo aprovação. Só liga pela UI e não vai no JSON da IA.
- Permissões pré-aprovadas em `.claude/settings.json` disparam um diálogo de segurança no Claude novo, e o app recusa enviar (correto).
- Terminais com 70 colunas ou menos ativam o mod Rajada do usuário. Nós do canvas com 900 pt e zoom de 100% dão 112 colunas.
- Socket Unix com caminho de 104 bytes ou mais agora falha com mensagem clara, em vez de criar o socket no lugar errado.

**Não visto por imagem:** o Office e o pulso nos cabos durante a execução. A janela não pôde ser capturada (Stage Manager).
O funcionamento ficou comprovado pelos eventos e arquivos.

## 11. Simulação de time e Relatórios no Office (2026-10-29)

- **"Simular um time"** (no cabeçalho do Office e na tela vazia, em `Office/DemoSimulator.swift`):
  - cria o workspace "Simulação" no canvas, com nota, Líder, Pesquisador e Revisor ligados por cabo;
  - os três são shells comuns: as falas são só desenho na tela (`TerminalSession.display`), sem IA e sem custo;
  - emite os mesmos eventos de um time real (recebimento, delegação, leitura de tela, ferramenta, resposta), então o Office, os cabos e o histórico reagem;
  - grava `pesquisa.md`, `revisao.md` e `RELATORIO.md` em `Application Support/PeepTerminal/simulacoes/<data>/` e atualiza a nota;
  - dura cerca de 28 s.
- **Relatórios do time** (`Office/OfficeReports.swift`):
  - lista os relatórios e os `.md` recentes das pastas dos agentes e das simulações, sem README, CLAUDE ou AGENTS;
  - mostra relatórios primeiro, com hora, Abrir e Mostrar no Finder;
  - atualiza a cada 5 s, fora da thread principal;
  - fica na coluna direita do Office e, em janela estreita, numa faixa abaixo das salas.
- **Validado na tela:**
  - no Office, os estados ao vivo ("Usando Bash (peep list)", "Usando WebSearch", "Trabalhando", contador "3 trabalhando") e o histórico de delegações e leituras;
  - no canvas, as falas, os cabos, a nota atualizada e o aviso de conclusão;
  - nos Relatórios, a lista com RELATORIO.md em destaque.
- **Corrigido depois da validação (compila, não visto na tela):**
  - selo "SIMULAÇÃO" nos relatórios cuja pasta também é o cwd dos agentes;
  - estado "Respondeu" mantido depois da tela quieta.
- **Não capturado:** o pulso dos cabos durante a simulação.
- **Proteção confirmada:** com o app do usuário aberto a partir de `build/`, o build foi para `build/next/` e o app aberto ficou intacto.

## 12. Revisão para uso oficial (2026-11-28, PR #1)

- **SIGPIPE derrubava o app inteiro:**
  - *Quando:* um cliente do `peep` fechava a conexão antes da resposta (Ctrl+C no `peep ask`, hook do Claude encerrado por timeout).
  - *O que acontecia:* o app morria com código 141 ao responder, e todos os terminais caíam junto.
  - *Correção:* `SO_NOSIGPIPE` nos sockets de `PeepCore/Socket.swift` e `signal(SIGPIPE, SIG_IGN)` na abertura do app.
  - *Regra:* todo socket ou pipe novo que escreva para outro processo precisa da mesma proteção.
- **Modo Automático deixava passar 6 de 13 comandos perigosos:**
  - *O que passava:* `rm -rf "$HOME"`, `~/Pasta`, `/Users/nome`, `bash -c 'rm -rf ~'`, `git push origin +main`, `curl … | python3`.
  - *Correção:* as regras em `DangerRules.swift` foram ampliadas e o manual foi atualizado.
  - *Lição:* as regras são texto. Cada regra nova precisa de um caso "perigoso" e de um caso "seguro" na suíte, senão volta a ter furo ou passa a pedir confirmação em `rm -rf node_modules`.
- **Testes sem Xcode:**
  - *Por que um script:* este Mac só tem as Command Line Tools, sem XCTest e sem o plugin de macros do swift-testing (`@Test` não compila). `swift test` não funciona.
  - *Como:* `scripts/test.sh` compila cada suíte de `Tests/` com `swiftc`, junto dos fontes que ela cobre. O mini-framework fica em `Tests/Check.swift`.
  - *Regra:* só dá para testar código que compila isolado (PeepCore, regras puras). Código preso ao `AppState` precisa ser extraído antes.
  - *Armadilha (achada pela revisão do Codex no PR):* o binário de teste fica em pasta fixa. Se a compilação falhar, o script precisa parar, e não rodar o binário antigo. Já corrigido.
- **Validar corrigindo:**
  - *Prova de cada teste:* o teste do socket foi rodado contra o código antigo (morre com 141) e contra o novo (passa).
  - *Regra:* faça o mesmo em toda correção, para provar que o teste pega o bug.
- **Revisão automática:**
  - *O que roda:* o repositório tem o Codex revisando cada PR aberto.
  - *O que ele faz:* comenta os achados em linha ou reage com 👍. As respostas postadas pelo Claude saem com o nome do dono da conta.
- **Pendências recomendadas (não feitas):**
  - assinar com um certificado fixo em vez de ad-hoc: evita os pedidos do Keychain após cada atualização e permite fixar o autor na verificação do update;
  - assinar o manifesto de atualização (Ed25519);
  - exigir senha também no acesso remoto pela LAN, ou ouvir só em 127.0.0.1 quando só o túnel é usado.
