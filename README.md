# Peep Terminal

![Peep Terminal](docs/brand/peep-terminal-2000x500.png)

Terminal nativo para macOS 14+ com identidade visual Abel Design Language (ADL).
Projeto original da PeepConnect, escrito em Swift/SwiftUI com [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT).

## Recursos

> Versão **0.6.3**. Novidades e roadmap: menu **Peep Terminal → Versão e roadmap**, ou `Sources/PeepTerminal/Resources/changelog.json`.

- Orquestração: ▶ numa nota monta o time com prévia; comandos `peep` (`ask`, `check`, `spawn`, `portal`, `folder`, `note`…) com entrega confirmada
- Peep Office (⌘⇧O): uma sala por agente, com estado ao vivo e histórico do time
- 5 temas (ADL Clássico, Meia-noite, Aurora, Musgo, Papel), cada um com interface e terminal combinando
- Grade até 6×6 com mesclagem e templates; editor de prompt (⌘⇧E); "Explicar saída" (⌘⇧X)
- Atualização dentro do app, com etapas e verificação de integridade

- Abas, workspaces, grade (1–6 colunas), zoom e foco
- Canvas infinito: terminais, notas, links, pastas e cabos
- Orquestração de agentes: comando `peep` + skill (`ask`, `read`, `list`, `new`, `broadcast`, `title`)
- Navegador embutido (WebKit), AutoFill com IA, Picture-in-Picture, transcrição de arquivos
- Peep AI (chat) e Image Studio com suas chaves (BYOK, qualquer API compatível com OpenAI)
- Ditado por voz (Whisper), snippets, favoritos e portais, credenciais no Keychain
- Acesso remoto pelo celular (desligado por padrão, com token)
- 8 esquemas de terminal, incluindo ADL Escuro e ADL Claro

## Compilar

Requer Xcode 15+ (ou Command Line Tools) em macOS 14+.

```bash
cd peep-terminal
./scripts/build-app.sh            # gera build/Peep Terminal.app
open "build/Peep Terminal.app"
./scripts/test.sh                 # testes rápidos (socket e regras do Modo Automático), sem Xcode
```

Para desenvolver no Xcode: `open Package.swift`, escolha o esquema `PeepTerminal` e rode.
Dentro do Xcode o comando `peep` fica ao lado do executável de debug e também é encontrado.

## Fontes da marca

Instale **Manrope** (títulos) e **Inter** (texto) do Google Fonts. Sem elas o app usa a fonte do sistema.
Fontes mono do terminal: JetBrains Mono, Fira Code, Hack, Cascadia Code etc. (instale as que quiser; senão cai em SF Mono).

## Segurança e privacidade

- Sem telemetria e sem servidor próprio.
- Chaves de API, senhas e token remoto ficam no Keychain.
- O socket do `peep` é Unix com permissão 0600.
- O AutoFill nunca envia campos de senha à IA.
- Acesso remoto é HTTP simples: use só em rede confiável ou VPN.

## Estrutura

```
Sources/PeepCore       protocolo e socket compartilhados (app + peep)
Sources/peep           comando de orquestração
Sources/PeepTerminal   o app (SwiftUI + SwiftTerm)
  Resources            manual.html e a skill peep-orchestration.md
scripts                build-app.sh, Info.plist, make-icon.swift
```

## Licença

Código novo, original, da PeepConnect. Não contém código nem assets do DANTE CLI.
SwiftTerm é MIT (© Miguel de Icaza). Respeite as licenças das fontes que instalar.
