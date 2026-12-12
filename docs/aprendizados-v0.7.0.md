# Aprendizados e Decisões Arquiteturais — Peep Terminal v0.7.0

Data: 2026-12-12

## 1. Benchmark analisado (DANTE CLI v2.28.28 → v2.28.30)

Ao comparar o pacote de atualização `2.28.28` → `2.28.30` do DANTE CLI com o estado do Peep Terminal v0.6.3, identificamos três frentes principais de evolução:

1. **Rateio mensal de assinaturas nos custos por projeto**:
   - Em vez de depender apenas de estimativa de API em USD, ratear a mensalidade real do usuário (Claude/Codex/Gemini) por `(provedor, mês)` proporcionalmente aos tokens registrados naquele Mac dá uma métrica muito mais próxima do custo real para quem usa plano mensal.
   - Sinalizar explicitamente histórico parcial (`partialHistory`) e registros sem data (`undatedProviders`) evita falsa precisão.
   - Separar **Tempo ativo** (união de intervalos sobrepostos) de **Tempo-agente** (soma de turnos individuais) evita inflar horas quando 3 agentes trabalham em paralelo.
2. **Observabilidade ao vivo entre agentes**:
   - Exibir no Office um HUD leve com contagem de agentes em atividade por projeto e flashes curtos (`Agente A → Agente B`) torna a orquestração legível sem precisar abrir o log completo.
3. **Resiliência da ponte de orquestração (`peep`)**:
   - Ler o **transcript real (JSONL)** da sessão do Claude Code em `peep check` e `peep context` elimina o ruído de TUI/ANSI que atrapalha o agente coordenador.
   - Um **fallback automático por mailbox em disco (`PEEP_BRIDGE_MAILBOX`)** garante que CLIs rodando em sandboxes que bloqueiam `AF_UNIX` continuem falando com o app sem pedir relaxamento de permissões.
   - Tarefas com chave idempotente e dependência (`peep task send|status|report|accept`) evitam duplicação de trabalho e eliminam espera manual entre etapas dependentes.

## 2. O que conscientemente NÃO trouxemos

- **Escritório em Node.js + WebView + Three.js (Habblaud)**: adiciona ~80 MB ao bundle, exige processo Node paralelo e consumo extra de GPU. Nosso **Peep Office nativo em SwiftUI** é mais rápido, mais leve e integrado diretamente ao `AgentEventBus` e ao `PermissionCenter`.
- **Binário `whisper.cpp` + modelo embutido no `.app`**: nossa integração com o **Handy** offline (`HandyBridge`) já entrega ditado local gratuito e leve sem inflar o instalador.

## 3. Aprendizados técnicos desta entrega

- **Raiz Git sem subprocesso**: subir a árvore de diretórios verificando `.git` é instantâneo, não bloqueia a UI e funciona tanto para repositórios comuns quanto worktrees (`.git` arquivo).
- **Hooks do Claude Code já entregam `transcript_path`**: capturar `transcript_path` no stdin de `peep event` evita heurísticas frágeis de busca de arquivo, mantendo a busca em `~/.claude/projects/<encoded-cwd>/` apenas como fallback.
- **Privacidade no Smart Skills**: passar o recorte da tela visível e manifests (`README.md`, `CLAUDE.md`, `AGENTS.md`) pelo `SecretMasker` antes de chamar a API BYOK mantém a coerência de segurança do Peep Terminal e permite informar ao usuário exatamente quantos segredos foram mascarados.
- **Ditado travado no terminal**: guardar `recordingTarget: Target?` no `VoiceRecorder` permite trocar de aba enquanto fala sem perder o destino da transcrição — e habilita o fluxo "Orquestrar por voz" direto para uma nota no Canvas.
