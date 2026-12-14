# Manual do Modo Automático e da lista de servidores de produção

Peep Terminal 0.6.3 · validado em 26/11/2026

## 1. O que é

Quando o Claude Code quer fazer algo que exige aprovação (rodar um comando, editar um arquivo), ele para e pergunta. Com vários agentes abertos, isso vira fila de "sim, sim, sim".

O **Modo Automático** é uma opção por aba. Nele o Peep:

- **aprova sozinho** o que é seguro (ler, listar, rodar testes, editar código);
- **continua perguntando** o que é perigoso (apagar em massa, SQL sem `WHERE`, `git push --force`, segredos, `sudo`…), mostrando o motivo.

Os outros agentes e abas não mudam. O padrão de toda aba é **Pedir aprovação**.

## 2. Como ligar e desligar

1. Clique com o botão direito na **aba** do terminal.
2. Escolha **Modo de execução**.
3. Marque **Automático (pergunta só no perigoso)**. Para voltar, marque **Pedir aprovação (padrão)**.

Uma aba em modo Automático mostra um **escudo dourado** ao lado do nome. O modo fica salvo com a aba: continua ao fechar e abrir o app.

> O modo vale para o **Claude Code lançado pelo Peep**. Codex e Gemini não usam esse mecanismo. Um Claude que já estava aberto antes de uma atualização do Peep só recebe o hook novo depois de reaberto.

### Modo Automático × modo de lançamento

São dois controles diferentes, que podem ser combinados:

| | Modo de lançamento (preview do plano ▶) | Modo de execução (clique direito na aba) |
|---|---|---|
| Onde | ao montar um time pela nota | em qualquer aba de terminal, a qualquer momento |
| Opções | Pedir aprovação, Aceitar edições, Sem aprovações | Pedir aprovação, Automático |
| Como age | muda as opções com que o Claude é aberto (vale desde o início) | o Peep responde aos pedidos de permissão durante o uso |
| Perigoso | "Sem aprovações" desliga as perguntas, inclusive as perigosas | continua perguntando no perigoso |

Se a intenção é ganhar velocidade sem perder as perguntas importantes, prefira o **Automático**.

## 3. Como funciona por dentro

O Peep abre o Claude Code com um hook `PermissionRequest`. Cada vez que o Claude pede permissão, o hook chama o app, e o app decide:

| Aba em modo… | Pedido seguro | Pedido perigoso |
|---|---|---|
| Pedir aprovação | aparece para você | aparece para você |
| Automático | **aprovado na hora**, sem som nem alerta | aparece para você, com o motivo (⚠︎) |

Pedidos que aparecem para você ficam no **Peep Office** (painel de permissões) e no próprio terminal. **Quem responder primeiro vale.** Se ninguém responder, o pedido vale o diálogo normal do terminal depois de uns 5 minutos.

Importante: o hook só é chamado quando o Claude **já ia pedir permissão**. Ações que o Claude Code libera por conta própria (suas regras `allow`) continuam liberadas.

Os alertas da versão 0.6.2 (som, marca vermelha na aba) continuam valendo para os pedidos que chegam até você. Os aprovados sozinhos não geram alerta.

## 4. O que passa sozinho e o que pergunta

Valem as regras abaixo. A coluna "Precisa de servidor listado?" é explicada na seção 5.

| Regra | Pergunta quando… | Precisa de servidor listado? |
|---|---|---|
| `sql-total` | `DELETE FROM` ou `UPDATE … SET` **sem** `WHERE`; `DROP TABLE/DATABASE/SCHEMA`; `TRUNCATE`; `FLUSHALL/FLUSHDB`; `dropDatabase()` | Não |
| `sql-prod` | `DELETE`/`UPDATE` **com** `WHERE`, mas no comando aparece um servidor da sua lista | **Sim** |
| `rm-massa` | `rm -rf` (ou `-r`, `--recursive`) em `/` ou numa pasta de 1º nível (`/usr`), na home ou numa pasta de 1º nível dela (`~`, `"$HOME"`, `~/Documents`, `/Users/nome`), em `*`, `.` ou `..`, com ou sem aspas e também dentro de `bash -c '…'`. Subpastas fundas (`~/proj/build`) passam | Não |
| `docker-remocao` | `docker rm`, `rmi`, `volume rm`, `volume prune`, `system prune`, `network rm`, `compose down -v` | Não |
| `servico` | `reboot`, `shutdown`, `poweroff`; ou `systemctl/service/docker restart\|stop` em um servidor da lista ou em algo com nome de worker (`worker`, `queue`, `job`, `backup`, `cron`, `n8n`, `coolify`, `evolution`, `transcri…`) | Só para serviços comuns |
| `disco` | `find … -delete`, `dd … of=`, `mkfs`, `shred`, `chmod -R 777` | Não |
| `cron` | `crontab -r` | Não |
| `push-force` | `git push --force`, `-f` ou refspec com `+` (`git push origin +main`); o `--force-with-lease` passa | Não |
| `push-segredo` | `git push` quando o que vai subir tem chave, token, chave privada ou `senha=…` nas linhas adicionadas | Não |
| `git-descarte` | `git reset --hard`, `git clean -f` | Não |
| `sudo` | qualquer comando com `sudo` | Não |
| `baixa-executa` | `curl … \| sh`, `wget … \| bash`, também para `python`, `perl`, `ruby` e `node`; e `sh -c "$(curl …)"` | Não |
| `escrita-prod` | `curl` com `-X POST/PUT/PATCH/DELETE` ou `-d` para um servidor da lista | **Sim** |
| `arquivo-sensivel` | Write/Edit em `.env`, `.env.*`, `id_rsa`, `*.pem`, `*.key`, `credentials.json`, `.npmrc`, `.netrc` (`.example`, `.sample` e `.dist` passam) | Não |
| `arquivo-sistema` | Write/Edit em `/etc/`, `/System/`, `/Library/` ou dentro de `.ssh/` | Não |
| `arquivo-shell` | Write/Edit em `.zshrc`, `.zprofile`, `.bashrc`, `.bash_profile`, `.profile` | Não |

Todo o resto passa sozinho: leitura, buscas, testes, `git status/commit`, builds, edição de código comum, `WebFetch`, etc.

No `git push`, o Peep olha as linhas **adicionadas** do que vai subir (`git diff @{upstream}..HEAD`, ou o último commit se não houver upstream). Ele diz o **tipo** e o **arquivo** do segredo, nunca o valor.

## 5. Lista de servidores de produção

### Para que serve

Sem a lista, o Peep só pergunta sobre ações perigosas **em qualquer lugar** (apagar sem `WHERE`, `rm -rf ~`, etc.). Com a lista, ele também fica cauteloso com ações que seriam normais no seu computador, mas **graves em produção**:

- `UPDATE`/`DELETE` **com** `WHERE` (regra `sql-prod`);
- reiniciar ou parar um serviço comum, como `nginx` (regra `servico`);
- chamadas que **gravam** (`POST`, `PUT`, `PATCH`, `DELETE`, `-d`) em um endereço de produção (regra `escrita-prod`);
- os avisos dizem **onde** a ação acontece ("… em vps1").

### Onde editar

**Ajustes → Terminal → Modo Automático dos agentes → Servidores de produção.**

Escreva os nomes separados por **vírgula** (ou um por linha). Exemplo:

```text
vps1, vps2-peep, 203.0.113.10, producao.exemplo.com
```

A mudança vale na hora, sem reabrir nada.

### Como o Peep reconhece um servidor

Ele procura cada nome **dentro do texto do comando**, ignorando maiúsculas e minúsculas. Por isso funcionam:

- apelidos do `~/.ssh/config` (`vps1`);
- endereços IP (`203.0.113.10`);
- domínios (`producao.exemplo.com`).

Dicas:

- Use o nome que **aparece no comando** que o Claude vai rodar. Se você acessa por `ssh vps1`, liste `vps1`.
- Evite nomes curtos e comuns (`prod`, `db`, `app`): qualquer comando que contenha esse texto contará como produção.
- Se o mesmo servidor tem apelido, IP e domínio, liste os três.

### O que a lista NÃO faz

- **Não bloqueia** nada: só faz o Peep perguntar. Você ainda pode aprovar.
- **Não detecta** o servidor se ele não aparece escrito no comando (por exemplo, o Claude já está dentro da máquina de produção, ou o comando vem de um script que esconde o host).
- **Não muda** as regras que perguntam em qualquer lugar (as marcadas "Não" na tabela da seção 4).
- Um `GET` simples em produção (`curl https://producao.exemplo.com/status`) **passa**: ler é seguro.

## 6. Exemplos práticos (validados)

Estes casos foram executados contra as regras reais do app (arquivo `Agents/DangerRules.swift`, versão 0.6.3). Servidores usados nos exemplos com lista: `vps1` e `producao.exemplo.com`.

| # | Lista de servidores | Pedido do Claude | Resultado |
|---|---|---|---|
| 1 | vazia | `Bash`: `ls -la` | aprova sozinho |
| 2 | vazia | `Bash`: `git status && npm test` | aprova sozinho |
| 3 | vazia | `Edit`: `/projeto/src/main.swift` | aprova sozinho |
| 4 | vazia | `Bash`: `psql -c "UPDATE users SET ativo = false WHERE id = 7"` | aprova sozinho |
| 5 | `vps1` | `Bash`: `ssh vps1 "psql -c 'UPDATE users SET ativo = false WHERE id = 7'"` | **pergunta**: "Altera dados em produção (vps1)" |
| 6 | vazia | `Bash`: `systemctl restart nginx` | aprova sozinho |
| 7 | `vps1` | `Bash`: `ssh vps1 systemctl restart nginx` | **pergunta**: "Para/reinicia nginx em vps1" |
| 8 | `producao.exemplo.com` | `Bash`: `curl -X POST https://producao.exemplo.com/api/limpar` | **pergunta**: "Grava em produção" |
| 9 | vazia | o mesmo `curl -X POST` do exemplo 8 | aprova sozinho |
| 10 | `producao.exemplo.com` | `Bash`: `curl https://producao.exemplo.com/api/status` | aprova sozinho (só leitura) |
| 11 | `vps1` | `Bash`: `ssh VPS1 'docker volume rm dados'` | **pergunta**: "Remove container, imagem ou volume em vps1" |
| 12 | vazia | `Bash`: `rm -rf node_modules` | aprova sozinho |
| 13 | vazia | `Bash`: `rm -rf ~` | **pergunta**: "rm recursivo em pasta raiz, home ou tudo" |
| 14 | vazia | `Bash`: `git push --force origin main` | **pergunta**: "git push --force" |
| 15 | vazia | `Bash`: `git push --force-with-lease origin main` | aprova sozinho |
| 16 | vazia | `Edit`: `/projeto/.env` | **pergunta**: "Altera arquivo com segredos" |
| 17 | vazia | `Edit`: `/projeto/.env.example` | aprova sozinho |
| 18 | vazia | `Bash`: `sudo brew services restart nginx` | **pergunta**: "Comando com sudo" |
| 19 | vazia | `Bash`: `curl -fsSL https://exemplo.com/instala.sh \| sh` | **pergunta**: "Baixa e executa um script da internet" |
| 20 | vazia | `WebFetch`: `https://exemplo.com` | aprova sozinho |

Dois pares mostram o efeito da lista: **4 × 5** (mesmo `UPDATE … WHERE`, só muda a lista) e **8 × 9** (mesmo `curl -X POST`).

**git push com segredo** (testado num repositório de verdade):

- repositório com um commit limpo (`APP=ok`) e `git push origin main` → **aprova sozinho**;
- depois de commitar um `.env.local` com `ANTHROPIC_API_KEY=sk-ant-…` (valor falso) e rodar `git push origin main` → **pergunta**: "chave Anthropic/OpenAI em .env.local".

### Como refazer o teste no app

1. Abra uma aba de terminal, clique direito → **Modo de execução** → **Automático**. Confira o escudo dourado.
2. Em **Ajustes → Terminal**, preencha a lista com `vps1, producao.exemplo.com`.
3. Abra o Claude Code nessa aba e peça, por exemplo: *"rode `ls -la`"* (deve seguir sem perguntar) e *"rode `git push --force origin main` num repositório de teste"* (deve aparecer o pedido com ⚠︎, no Peep Office e no terminal).
4. Para o `git push` com segredo, use um repositório descartável com um remoto de teste; não use um segredo real.

## 7. Limites e cuidados

- **Não é uma barreira de segurança.** As regras são padrões de texto. Um comando escondido em um script (`python -c`, `bash arquivo.sh`) ou montado aos pedaços pode escapar. Em máquinas importantes, mantenha backup e permissões mínimas.
- **Só o que o Claude pede.** Se uma regra `allow` do Claude Code já libera o comando, o Peep nem é consultado.
- **Mods do Claude Code (`guarda`, `execucao`).** Se estiverem ligados, as regras se somam e você pode ser perguntado duas vezes.
- **Codex e Gemini** não são cobertos.
- A lista de servidores é **só sua**: fica no seu Mac (preferências do app) e não vai a lugar nenhum.

## 8. Problemas comuns

| Sintoma | Causa provável | O que fazer |
|---|---|---|
| Nada é aprovado sozinho | O escudo não aparece na aba, ou o Claude estava aberto antes da atualização | Confira o modo da aba; feche e abra o Claude naquela aba |
| Continua perguntando algo que parece seguro | O comando tem `sudo`, `curl \| sh`, um `rm -rf` em `~`/`*`, ou o nome de um servidor da lista | Veja o motivo no início do pedido (⚠︎) |
| Não pergunta em produção | O servidor não aparece escrito no comando, ou o nome não está na lista | Liste o nome exato que aparece no comando |
| Pergunta demais | Um nome curto da lista (`app`, `db`) casa com comandos comuns | Troque por um nome mais específico (IP ou domínio completo) |
| Aprova algo que eu queria revisar | A ação não está nas regras (seção 4) | Volte a aba para **Pedir aprovação** para essa tarefa |

## 9. Aprendizados da implementação e dos testes

Esta seção registra o que a sessão de construção do Modo Automático ensinou. Os blocos de código foram executados e funcionam como estão (26/11/2026, versão 0.6.3).

### 9.1 Para quem usa

- **A lista de servidores muda o que é "perigoso", não o que é "proibido".** O mesmo `UPDATE … WHERE` passa com a lista vazia e pergunta com `vps1` listado. Se você quer cautela em produção, preencha a lista; sem ela, só valem as regras que perguntam em qualquer lugar.
- **Aprovar sozinho é silencioso de propósito.** Pedidos aprovados pelo Automático não geram som nem marca vermelha (os alertas da 0.6.2 só tocam para o que chega até você). Se uma aba em Automático toca ou marca, é porque tem um pedido esperando você.
- **O motivo aparece no começo do pedido (⚠︎).** É a forma mais rápida de saber qual regra disparou.
- **Nomes curtos na lista casam com tudo.** `db` ou `app` fazem qualquer comando que contenha o texto contar como produção. Prefira IP ou domínio completo.
- **Padrões de texto não são barreira.** Um comando dentro de um script ou montado aos pedaços escapa das regras. O modo reduz cliques, não substitui backup e permissões mínimas.

### 9.2 Para quem mantém o código

**Campo novo em `TabModel` precisa entrar em três lugares.** O `TabModel` tem decodificador próprio (`Models.swift`, extensão com `CodingKeys` e `init(from:)`). Um campo declarado só na struct **não é salvo nem lido**: o app funciona na sessão, mas o modo some ao fechar. Foi o único bug encontrado nos testes. Checklist para qualquer campo novo da aba:

1. declarar o campo na struct (`var autoApprove: Bool? = nil`);
2. incluir a chave em `CodingKeys`;
3. ler com `c.soft(.chave)` em `init(from:)`.

**O aprovado sozinho passa por `register(..., quiet: true)`.** O pedido é registrado e decidido na hora (`decide(id, .allow)`), mas sem emitir `permissionRequested`, que é o evento que dispara o som e a marca (`AlertCenter`). Se um dia um pedido automático gerar alerta, verifique se algum caminho novo esqueceu o `quiet`.

**Decisões de projeto nas regras (`Agents/DangerRules.swift`):**

- vieram do mod `guarda` do repositório claude-mods, **sem** a lista de hosts pessoal dele; a lista é do usuário (Ajustes);
- foram acrescentadas regras genéricas: `rm-massa`, `git-descarte`, `sudo`, `baixa-executa` e os arquivos protegidos;
- `servico` só dispara para `reboot/shutdown`, para servidor da lista ou para nome com cara de worker. Reiniciar `nginx` local passa;
- `--force-with-lease` e `.env.example` passam de propósito;
- o `git push` roda `git diff` na pasta do agente fora da thread principal e devolve só tipo e arquivo do segredo.

### 9.3 Como testar sem arriscar nada

**Receita 1: só as regras, sem abrir o app.** Compila `DangerRules.swift` com um `main` mínimo. É o teste mais rápido para uma regra nova:

```bash
PROJ=/Volumes/Ktn512_Abel/AI-Projects/01_Meus-Projetos/peep_terminal
mkdir -p /tmp/danger-teste && cd /tmp/danger-teste
cp "$PROJ/Sources/PeepTerminal/Agents/DangerRules.swift" .
cat > teste.swift <<'SWIFT'
import Foundation
@main struct Teste { static func main() async {
  let casos: [(String, String, [String: Any], [String])] = [
    ("ls -la",                "Bash", ["command": "ls -la"], []),
    ("rm -rf ~",              "Bash", ["command": "rm -rf ~"], []),
    ("UPDATE ... WHERE",      "Bash", ["command": "ssh vps1 \"psql -c 'UPDATE t SET a=1 WHERE id=7'\""], ["vps1"]),
    ("o mesmo, lista vazia",  "Bash", ["command": "ssh vps1 \"psql -c 'UPDATE t SET a=1 WHERE id=7'\""], []),
  ]
  for (nome, tool, entrada, hosts) in casos {
    let achados = await DangerRules.check(tool: tool, input: entrada, cwd: "/tmp", hosts: hosts)
    print(achados.isEmpty ? "aprova sozinho" : "PERGUNTA", "|", nome, achados.map(\.rule))
  }
}}
SWIFT
swiftc -parse-as-library -o teste teste.swift DangerRules.swift && ./teste
```

Saída esperada:

```text
aprova sozinho | ls -la []
PERGUNTA | rm -rf ~ ["rm-massa"]
PERGUNTA | UPDATE ... WHERE ["sql-prod"]
aprova sozinho | o mesmo, lista vazia []
```

**Receita 2: o fluxo real do hook, numa instância isolada do app.** Roda a partir da pasta do projeto, com o app já compilado (`swift build`). Não toca no seu estado nem nas suas abas:

```bash
# 1) Instância isolada com UMA aba já em modo Automático (caminho curto: o socket tem limite de ~100 caracteres)
export PEEP_SUPPORT_DIR=/tmp/peep-auto; rm -rf $PEEP_SUPPORT_DIR; mkdir -p $PEEP_SUPPORT_DIR
cat > $PEEP_SUPPORT_DIR/state.json <<'JSON'
{"workspaces":[{"name":"Teste","id":"52D9C9E8-2E52-4C33-904D-E49E0D2C116C","mode":"grid","nodes":[],"cables":[],"panX":0,"panY":0,"zoom":1,"gridColumns":0,
 "selectedTab":"5301E567-38A2-41F8-9E80-ED155E2ABDB7",
 "tabs":[{"id":"5301E567-38A2-41F8-9E80-ED155E2ABDB7","title":"Terminal 1","kind":"terminal","cli":"terminal","cwd":"/tmp","autoApprove":true}]}],
 "selected":"52D9C9E8-2E52-4C33-904D-E49E0D2C116C","snippets":[],"bookmarks":[]}
JSON
BIN=$(swift build --show-bin-path)
$BIN/PeepTerminal 2>/dev/null &  APP=$!; sleep 7

# 2) O hook se identifica pelo TOKEN do terminal (não só pelo id)
export PEEP_TERMINAL_ID=5301e5
export PEEP_TERMINAL_TOKEN=$(python3 -c "import json,os;print(list(json.load(open(os.environ['PEEP_SUPPORT_DIR']+'/tokens.json')).values())[0])")

# 3) Manda pedidos de permissão como o Claude Code mandaria. Saída vazia = ficou pendente (pergunta)
pedir() { OUT=$(echo "$2" | timeout 4 $BIN/peep event permission); echo "$1 -> $([ -n "$OUT" ] && echo APROVADO-SOZINHO || echo PERGUNTA)"; }
pedir "ls -la"         '{"tool_name":"Bash","tool_input":{"command":"ls -la"}}'
pedir "editar codigo"  '{"tool_name":"Edit","tool_input":{"file_path":"/x/main.swift"}}'
pedir "rm -rf ~"       '{"tool_name":"Bash","tool_input":{"command":"rm -rf ~"}}'
pedir "editar .env"    '{"tool_name":"Edit","tool_input":{"file_path":"/x/.env"}}'
$BIN/peep events -n 20 | grep -E "permission"
kill $APP
```

Saída esperada (a ordem das duas últimas linhas pode variar):

```text
ls -la -> APROVADO-SOZINHO
editar codigo -> APROVADO-SOZINHO
rm -rf ~ -> PERGUNTA
editar .env -> PERGUNTA
```

Armadilhas que custaram tempo e a receita já resolve:

| Armadilha | Sintoma | Solução |
|---|---|---|
| Caminho longo em `PEEP_SUPPORT_DIR` | `Caminho do socket longo demais (… de 103 caracteres)` | usar um caminho curto, como `/tmp/peep-auto` |
| Faltou `PEEP_TERMINAL_TOKEN` | o app responde "ok" mas ignora o evento: nenhuma permissão é registrada | ler o token em `tokens.json` (a identidade é provada pelo token, não pelo id curto) |
| `peep event` falha em silêncio | saída vazia, código 0 | é de propósito (um hook não pode travar o agente); confira com `peep list` se há conexão |
| `state.json` não existe | a instância sobe com uma aba padrão, sem `autoApprove` | criar o arquivo antes de abrir, como na receita |
| Encerrar o app com `kill` | o estado não é salvo (só o fechamento normal salva) | para teste isso não importa; não conte com o arquivo depois |
| App em segundo plano entre comandos | a conexão some no meio do teste | manter abertura, testes e `kill` no mesmo bloco de comandos |
| Saída vazia = pendente | fica difícil distinguir "perguntou" de "falhou" | conferir `peep events`: `permissionResolved … aprovado` é automático; `permissionRequested` sem `Resolved` é pergunta |

### 9.4 Publicar uma mudança no modo

1. Ajuste o código e rode as duas receitas acima.
2. Suba a versão em `scripts/Info.plist` (`CFBundleShortVersionString` e `CFBundleVersion`) e acrescente a entrada em `Sources/PeepTerminal/Resources/changelog.json`.
3. Rode `./scripts/release.sh Abel-Odorico/peep-terminal`.
