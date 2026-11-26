import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Corpo do nó de arquivo: ícone, nome, pasta, tamanho e abrir no app padrão.
struct FileNodeBody: View {
    let path: String
    @PState private var info: (icon: NSImage, size: String, exists: Bool)? = nil

    private var url: URL { URL(fileURLWithPath: path) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Arquivo").font(ADLFont.label(11)).foregroundColor(.adlDim)
            HStack(alignment: .top, spacing: 10) {
                if let i = info?.icon { Image(nsImage: i).resizable().frame(width: 40, height: 40) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(url.lastPathComponent).font(ADLFont.heading(13)).foregroundColor(.adlText)
                        .lineLimit(1).truncationMode(.middle)
                    Text(url.deletingLastPathComponent().path).font(ADLFont.body(11)).foregroundColor(.adlDim)
                        .lineLimit(1).truncationMode(.head)
                    Text(info.map { $0.exists ? $0.size : "Arquivo não encontrado" } ?? "")
                        .font(ADLFont.body(11))
                        .foregroundColor(info?.exists == false ? .adlTerracotta : .adlDim)
                }
            }
            HStack {
                Button("Abrir") { NSWorkspace.shared.open(url) }
                    .buttonStyle(ADLButtonStyle()).disabled(info?.exists != true)
                Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    .buttonStyle(ADLButtonStyle(prominent: false)).disabled(info?.exists != true)
            }
            AgentHint(command: "peep file read")
            Spacer(minLength: 0)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.adlPanel)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8))
        .onAppear(perform: load)
        .onChange(of: path) { _, _ in load() }
    }

    private func load() {
        let fm = FileManager.default
        let bytes = (try? fm.attributesOfItem(atPath: path))?[.size] as? Int64
        info = (NSWorkspace.shared.icon(forFile: path),
                bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "",
                fm.fileExists(atPath: path))
    }
}

/// Dica de como os agentes ligados por cabo acessam o nó.
struct AgentHint: View {
    let command: String
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "cable.connector").font(.system(size: 9))
            Text("agentes ligados leem com")
            Text(command).font(.system(size: 10, design: .monospaced)).foregroundColor(.adlGold)
        }
        .font(ADLFont.body(10)).foregroundColor(.adlDim)
    }
}

/// Selo de papel e aviso "sem aprovações" no cabeçalho do nó de terminal.
struct TabNodeBadges: View {
    let tab: TabModel
    var body: some View {
        HStack(spacing: 4) {
            if let role = tab.role, !role.isEmpty {
                Text(role).font(ADLFont.label(9)).lineLimit(1)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .foregroundColor(Color(hex: ADL.charcoal))
                    .background(Capsule().fill(Color.adlSand))
            }
            if tab.launchMode == .skipPermissions {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9))
                    .foregroundColor(.adlTerracotta).help("Sem aprovações")
            }
        }
    }
}

/// ▶ "Montar time" ou 🔄 "Atualizar o time" quando algum agente da nota está rodando.
struct TeamButton: View {
    let note: CanvasNode
    let state: AppState
    @PState private var tick = 0   // redesenha quando um terminal sobe ou cai

    var body: some View {
        let _ = tick
        let live = state.workspaces.lazy.flatMap(\.tabs)
            .contains { $0.teamNoteID == note.id && state.sessions[$0.id]?.running == true }
        Button { Orchestrator.launch(note: note, state: state) } label: {
            Label(live ? "Atualizar" : "Acionar", systemImage: live ? "arrow.triangle.2.circlepath" : "play.fill")
        }
        .buttonStyle(ADLButtonStyle())
        .help(live ? "Atualizar o time" : "Montar time")
        .onReceive(AgentEventBus.shared.$recent) { list in
            guard let k = list.last?.kind, k == .terminalStarted || k == .terminalEnded else { return }
            DispatchQueue.main.async { tick &+= 1 }
        }
    }
}

/// O que veio de um drop do Finder ou do navegador.
enum CanvasDrop {
    /// Converte os itens em nós (pasta, arquivo ou link) a partir de `origin`, já em coordenadas do canvas.
    static func load(_ providers: [NSItemProvider], at origin: CGPoint, add: @escaping (CanvasNode) -> Void) -> Bool {
        var accepted = false
        for (i, p) in providers.enumerated() where p.canLoadObject(ofClass: URL.self) {
            accepted = true
            let o = CGPoint(x: origin.x + CGFloat(i) * 30, y: origin.y + CGFloat(i) * 30)
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url, let node = node(for: url, at: o) else { return }
                DispatchQueue.main.async { add(node) }
            }
        }
        return accepted
    }

    private static func node(for url: URL, at o: CGPoint) -> CanvasNode? {
        var n: CanvasNode
        if url.isFileURL {
            var dir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) else { return nil }
            n = CanvasNode(kind: dir.boolValue ? .folder : .file, x: Double(o.x), y: Double(o.y))
            n.text = url.path
            n.w = 380; n.h = dir.boolValue ? 190 : 210
        } else if let s = url.scheme?.lowercased(), s == "http" || s == "https" {
            n = CanvasNode(kind: .link, x: Double(o.x), y: Double(o.y))
            n.text = url.absoluteString
            n.w = 380; n.h = 170
        } else { return nil }
        return n
    }
}
