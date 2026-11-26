import SwiftUI
import AppKit

// MARK: Peep AI (chat)

/// Pedaço de uma resposta: texto corrido ou bloco de código (com linguagem, se houver).
private enum ChatPart: Hashable {
    case text(String)
    case code(String, lang: String)

    static func parse(_ s: String) -> [ChatPart] {
        var parts: [ChatPart] = []
        var rest = Substring(s)
        while let open = rest.range(of: "```") {
            let before = rest[..<open.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if !before.isEmpty { parts.append(.text(before)) }
            let afterOpen = rest[open.upperBound...]
            guard let close = afterOpen.range(of: "```") else { rest = afterOpen; break }
            var block = String(afterOpen[..<close.lowerBound])
            var lang = ""
            if let nl = block.firstIndex(of: "\n") {
                lang = block[..<nl].trimmingCharacters(in: .whitespaces)
                block = String(block[block.index(after: nl)...])
            }
            parts.append(.code(block.trimmingCharacters(in: .newlines), lang: lang))
            rest = afterOpen[close.upperBound...]
        }
        let tail = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { parts.append(.text(tail)) }
        return parts
    }
}

struct AIChatView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    private static let system = ChatMessage(role: .system, content: "Você é o Peep AI, assistente dentro de um terminal macOS. Responda em português, de forma direta e precisa. Quando sugerir comandos, coloque cada um num bloco de código com a linguagem (```bash). Não invente saídas de comando.")
    @PState private var messages: [ChatMessage] = [AIChatView.system]
    @PState private var input = ""
    @PState private var busy = false
    @PState private var includeTerminal = false
    @PState private var failed: String?

    private var visible: [ChatMessage] { messages.filter { $0.role != .system } }
    private var activeTitle: String? {
        state.currentWorkspace.selectedTab.flatMap { state.tab($0) }.flatMap { $0.kind == .terminal ? $0.displayTitle : nil }
    }

    private let suggestions: [(icon: String, title: String, prompt: String, context: Bool)] = [
        ("exclamationmark.bubble", "Explicar o erro do terminal", "Explique o que deu errado na saída do terminal e qual o próximo passo.", true),
        ("terminal", "Montar um comando", "Escreva um comando de terminal que ", false),
        ("doc.text.magnifyingglass", "Revisar um script", "Revise este script e aponte erros e riscos:\n\n", false),
        ("arrow.triangle.branch", "Ajuda com git", "Como eu faço para ", false),
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Color.adlStroke).frame(height: 1)
            if visible.isEmpty { emptyState } else { conversation }
            composer
        }
        .background(Color.adlBG)
    }

    private var header: some View {
        HStack(spacing: 10) {
            SectionLabel(number: "04", title: "Peep AI")
            Text(settings.aiModel).font(.system(size: 10, design: .monospaced))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .foregroundColor(.adlDim).overlay(Capsule().stroke(Color.adlStroke))
                .help("Modelo e provedor: Ajustes → IA")
            Spacer()
            if !visible.isEmpty {
                Button { messages = [Self.system]; failed = nil } label: { Label("Nova conversa", systemImage: "square.and.pencil") }
                    .buttonStyle(ADLButtonStyle(prominent: false))
            }
            Button("Fechar") { dismiss() }.buttonStyle(ADLButtonStyle(prominent: false)).keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Color.adlPanel)
    }

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .font(.system(size: 28, weight: .light)).foregroundColor(.adlGold)
                    .padding(.top, 28)
                VStack(spacing: 4) {
                    Text("Pergunte sobre comandos, erros e código").font(ADLFont.title(17)).foregroundColor(.adlText)
                    Text("Usa a sua chave de IA (Ajustes → IA). A saída do terminal só vai junto se você ligar o contexto.")
                        .font(ADLFont.body(12)).foregroundColor(.adlDim).multilineTextAlignment(.center)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(suggestions, id: \.title) { s in
                        Button {
                            input = s.prompt
                            if s.context { includeTerminal = true; Task { await send() } }
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: s.icon).foregroundColor(.adlGold).frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.title).font(ADLFont.heading(12)).foregroundColor(.adlText)
                                    Text(s.context ? "usa a tela do terminal ativo" : "completa o texto para você")
                                        .font(ADLFont.body(10)).foregroundColor(.adlDim)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.adlPanel)
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.adlStroke))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(s.context && state.activeSession == nil)
                    }
                }
                .frame(maxWidth: 560)
            }
            .padding(20).frame(maxWidth: .infinity)
        }
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(visible) { m in bubble(m).id(m.id) }
                    if busy {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Pensando…").font(ADLFont.body(12)).foregroundColor(.adlDim)
                        }.id("busy")
                    }
                    if let failed { errorCard(failed) }
                }
                .padding(18)
            }
            .onChange(of: messages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(messages.last?.id, anchor: .bottom) }
            }
        }
    }

    @ViewBuilder private func bubble(_ m: ChatMessage) -> some View {
        if m.role == .user {
            HStack {
                Spacer(minLength: 60)
                Text(m.content).font(ADLFont.body(13)).foregroundColor(.adlText).textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Color.adlTerracotta.opacity(0.16))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.adlTerracotta.opacity(0.35)))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                MonogramView(size: 24)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(ChatPart.parse(m.content).enumerated()), id: \.offset) { _, part in
                        switch part {
                        case .text(let t):
                            Text(t).font(ADLFont.body(13)).foregroundColor(.adlText).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        case .code(let code, let lang): codeBlock(code, lang: lang)
                        }
                    }
                }
                Spacer(minLength: 30)
            }
        }
    }

    /// Bloco de código com ações: copiar e colar no terminal ativo (sem Enter, você revisa).
    private func codeBlock(_ code: String, lang: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(lang.isEmpty ? "código" : lang).font(ADLFont.label(10)).foregroundColor(.adlDim)
                Spacer()
                Button { copy(code) } label: { Label("Copiar", systemImage: "doc.on.doc") }
                    .buttonStyle(.plain).font(ADLFont.label(10)).foregroundColor(.adlDim)
                Button { paste(code) } label: { Label("Colar no terminal", systemImage: "text.insert") }
                    .buttonStyle(.plain).font(ADLFont.label(10)).foregroundColor(.adlGold)
                    .disabled(state.activeSession == nil)
                    .help(activeTitle.map { "Cola em \($0), sem Enter" } ?? "Nenhum terminal ativo")
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.adlPanel2)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code).font(.system(size: 12, design: .monospaced)).foregroundColor(.adlText)
                    .textSelection(.enabled).padding(10)
            }
        }
        .background(Color.adlPanel)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.adlStroke))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func errorCard(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.adlTerracotta)
            VStack(alignment: .leading, spacing: 6) {
                Text(text).font(ADLFont.body(12)).foregroundColor(.adlText).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Abrir Ajustes") { NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) }
                        .buttonStyle(ADLButtonStyle(prominent: false))
                    Button("Tentar de novo") { retry() }.buttonStyle(ADLButtonStyle(prominent: false))
                }
            }
        }
        .padding(12)
        .background(Color.adlTerracotta.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { includeTerminal.toggle() } label: {
                    Label(activeTitle.map { "Contexto: \($0) · 60 linhas" } ?? "Sem terminal ativo",
                          systemImage: includeTerminal ? "checkmark.square.fill" : "square")
                        .font(ADLFont.label(11))
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .foregroundColor(includeTerminal ? .adlGold : .adlDim)
                        .overlay(Capsule().stroke(includeTerminal ? Color.adlGold.opacity(0.6) : Color.adlStroke))
                }
                .buttonStyle(.plain).disabled(state.activeSession == nil)
                .help("Envia as últimas 60 linhas do terminal ativo ao provedor de IA junto com a pergunta")
                Spacer()
                Text("⌘↩ envia").font(ADLFont.body(10)).foregroundColor(.adlDim)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Pergunte algo…", text: $input, axis: .vertical)
                    .textFieldStyle(.plain).font(ADLFont.body(13)).lineLimit(1...6)
                    .padding(10)
                    .background(Color.adlPanel)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.adlStroke))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Button { Task { await send() } } label: {
                    Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold))
                        .frame(width: 34, height: 34)
                        .background(canSend ? Color.adlTerracotta : Color.adlPanel2)
                        .foregroundColor(.adlWarmWhite)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain).disabled(!canSend).keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(14)
        .background(Color.adlPanel.opacity(0.6))
        .overlay(alignment: .top) { Rectangle().fill(Color.adlStroke).frame(height: 1) }
    }

    private var canSend: Bool { !busy && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
        state.flash("Copiado")
    }

    private func paste(_ s: String) {
        guard let session = state.activeSession else { return }
        session.sendRaw(TerminalSession.sanitize(s)); session.focus()
        state.flash("Colado no terminal: revise e aperte Enter"); dismiss()
    }

    private func retry() {
        guard let last = messages.last(where: { $0.role == .user }) else { return }
        messages.removeAll { $0.id == last.id }
        input = last.content
        Task { await send() }
    }

    private func send() async {
        guard canSend else { return }
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = question
        if includeTerminal, let s = state.activeSession {
            text += "\n\n--- saída recente do terminal ---\n" + s.recentText(lines: 60)
        }
        messages.append(ChatMessage(role: .user, content: question)); input = ""; failed = nil
        busy = true; defer { busy = false }
        var ctx = messages; ctx[ctx.count - 1].content = text
        do {
            let reply = try await AIClient(settings: settings).chat(ctx)
            messages.append(ChatMessage(role: .assistant, content: reply))
        } catch { failed = error.localizedDescription }
    }
}

// MARK: Image Studio
struct ImageStudioView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @PState private var prompt = ""
    @PState private var size = "1024x1024"
    @PState private var history: [(id: UUID, prompt: String, data: Data, image: NSImage)] = []
    @PState private var selected: UUID?
    @PState private var busy = false
    @PState private var error: String?

    private let sizes: [(tag: String, label: String, icon: String)] = [
        ("1024x1024", "Quadrado", "square"), ("1024x1536", "Retrato", "rectangle.portrait"), ("1536x1024", "Paisagem", "rectangle"),
    ]
    private var current: (id: UUID, prompt: String, data: Data, image: NSImage)? {
        history.first { $0.id == selected } ?? history.first
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SectionLabel(number: "04", title: "Image Studio")
                Text(settings.imageModel).font(.system(size: 10, design: .monospaced))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .foregroundColor(.adlDim).overlay(Capsule().stroke(Color.adlStroke))
                Spacer()
                Button("Fechar") { dismiss() }.buttonStyle(ADLButtonStyle(prominent: false)).keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16).padding(.vertical, 12).background(Color.adlPanel)
            Rectangle().fill(Color.adlStroke).frame(height: 1)
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ScrollView { controls }.frame(width: min(320, max(240, geo.size.width * 0.36)))
                    Rectangle().fill(Color.adlStroke).frame(width: 1)
                    canvas
                }
            }
        }
        .background(Color.adlBG)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("DESCREVA A IMAGEM").font(ADLFont.label(10)).tracking(1).foregroundColor(.adlDim)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $prompt).font(ADLFont.body(13)).scrollContentBackground(.hidden)
                    .padding(6).frame(height: 140)
                if prompt.isEmpty {
                    Text("Ex.: ícone de app minimalista, monograma dourado sobre azul profundo, luz suave")
                        .font(ADLFont.body(12)).foregroundColor(.adlDim).padding(.horizontal, 11).padding(.vertical, 14)
                        .allowsHitTesting(false)
                }
            }
            .background(Color.adlPanel)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.adlStroke))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text("FORMATO").font(ADLFont.label(10)).tracking(1).foregroundColor(.adlDim)
            HStack(spacing: 6) {
                ForEach(sizes, id: \.tag) { s in
                    Button { size = s.tag } label: {
                        VStack(spacing: 4) {
                            Image(systemName: s.icon).font(.system(size: 14))
                            Text(s.label).font(ADLFont.label(10))
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .foregroundColor(size == s.tag ? .adlWarmWhite : .adlText)
                        .background(size == s.tag ? Color.adlTerracotta : Color.adlPanel)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            Button { Task { await generate() } } label: {
                HStack { if busy { ProgressView().controlSize(.small) }; Text(busy ? "Gerando…" : "Gerar imagem") }
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ADLButtonStyle()).disabled(busy || prompt.trimmingCharacters(in: .whitespaces).isEmpty)
            .keyboardShortcut(.return, modifiers: .command)

            if let error {
                Text(error).font(ADLFont.body(11)).foregroundColor(.adlTerracotta).fixedSize(horizontal: false, vertical: true)
            }

            if history.count > 1 {
                Text("NESTA SESSÃO").font(ADLFont.label(10)).tracking(1).foregroundColor(.adlDim)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(history, id: \.id) { h in
                            Button { selected = h.id } label: {
                                Image(nsImage: h.image).resizable().scaledToFill().frame(width: 52, height: 52)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(current?.id == h.id ? Color.adlGold : Color.clear, lineWidth: 2))
                            }
                            .buttonStyle(.plain).help(h.prompt)
                        }
                    }
                }
            }
            Spacer()
        }
        .padding(16)
    }

    private var canvas: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.adlPanel)
                if let c = current {
                    Image(nsImage: c.image).resizable().scaledToFit().padding(12)
                } else if busy {
                    ProgressView()
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "photo.on.rectangle.angled").font(.system(size: 30, weight: .light)).foregroundColor(.adlDim)
                        Text("A imagem gerada aparece aqui").font(ADLFont.body(12)).foregroundColor(.adlDim)
                    }
                }
            }
            if let c = current {
                HStack {
                    Text(c.prompt).font(ADLFont.body(11)).foregroundColor(.adlDim).lineLimit(1)
                    Spacer()
                    Button("Copiar") { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([c.image]) }
                        .buttonStyle(ADLButtonStyle(prominent: false))
                    Button("Salvar PNG…") { save(c.data) }.buttonStyle(ADLButtonStyle())
                }
            }
        }
        .padding(16)
    }

    private func generate() async {
        busy = true; error = nil; defer { busy = false }
        do {
            let d = try await AIClient(settings: settings).image(prompt: prompt, size: size)
            guard let img = NSImage(data: d) else { error = "O provedor devolveu algo que não é imagem."; return }
            let id = UUID()
            history.insert((id, prompt, d, img), at: 0); selected = id
        } catch { self.error = error.localizedDescription }
    }

    private func save(_ data: Data) {
        let p = NSSavePanel(); p.allowedContentTypes = [.png]; p.nameFieldStringValue = "peep-image.png"
        if p.runModal() == .OK, let url = p.url { try? data.write(to: url) }
    }
}
