# CLAUDE.md — Regras de Engenharia do Peep Terminal

Este arquivo orienta agentes de código trabalhando no repositório `peep_terminal`.

## Arquitetura e Stack
- **100% nativo macOS 14+** em Swift 5.9+ / SwiftUI + SwiftTerm (`Package.swift`).
- Três targets:
  - `PeepCore`: protocolo JSON (`Protocol.swift`) e transporte (`Socket.swift` — Unix socket `0600` + fallback `PEEP_BRIDGE_MAILBOX`).
  - `peep`: CLI de orquestração embutida em `Contents/MacOS/peep` e injetada no `PATH` dos terminais.
  - `PeepTerminal`: app SwiftUI com identidade visual **Abel Design Language (ADL)**.

## Regras inegociáveis
1. **Código 100% original**: nunca copiar código, assets ou textos de terceiros (ex.: DANTE CLI). Referências de mercado servem apenas como inspiração funcional/UX.
2. **Leveza nativa**: não embarcar Node.js, Electron ou binários pesados de ML dentro do `.app`. Prefira Swift/SwiftUI nativo ou pontes opcionais leves (ex.: `HandyBridge`, `Tmux`).
3. **Privacidade e segurança (BYOK)**:
   - Zero telemetria e zero backend próprio.
   - Chaves de API, credenciais e tokens ficam exclusivamente no Keychain (`Keychain.swift`).
   - Qualquer envio de texto do terminal ou arquivos do projeto a um provedor de IA (ex.: `ExplainOutputView`, `SmartSkillsView`) DEVE passar antes por `SecretMasker.mask(...)`.
   - `skipPermissions` / `autoApprove` nunca podem ser ativados pelo socket/CLI `peep` — apenas por ação humana na UI.
4. **Compatibilidade de estado**: novos campos em `TabModel`, `CanvasNode`, `Workspace` ou `Snippet` devem ser opcionais com leitura tolerante (`soft(...)`) para não quebrar `state.json` de versões anteriores.
5. **Protocolo `peep` retrocompatível**: campos novos em `PeepRequest`/`PeepResponse` devem ser opcionais (`?`).

## Fluxo de versionamento e release (auto-update)
1. Atualizar `CFBundleShortVersionString` (SemVer, ex.: `0.7.0`) e `CFBundleVersion` (ex.: `700`) em `scripts/Info.plist`.
2. Registrar as novidades no topo de `Sources/PeepTerminal/Resources/changelog.json` com a mesma versão exata.
3. Se comandos do `peep` mudarem, atualizar `Sources/PeepTerminal/Resources/peep-orchestration.md` e sincronizar `~/.claude/skills/peep-orchestration/SKILL.md`.
4. Validar com `swift build`.
5. Publicar release com `./scripts/release.sh` (gera `build/PeepTerminal-<versao>.zip`, calcula SHA-256 em `build/update.json` e publica no GitHub Releases para o `UpdateCenter` detectar dentro do app).
