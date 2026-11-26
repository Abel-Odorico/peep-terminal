import SwiftUI
import AppKit

struct FileEntry: Identifiable, Hashable {
    let url: URL
    let isDir: Bool
    var id: URL { url }
}

enum FileLister {
    /// Pastas primeiro, depois arquivos, em ordem natural. Limite para não travar em pastas enormes.
    static func list(_ dir: URL, hidden: Bool) -> [FileEntry] {
        let opts: FileManager.DirectoryEnumerationOptions = hidden ? [] : [.skipsHiddenFiles]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: opts) else { return [] }
        let entries = items.prefix(1500).map { u -> FileEntry in
            let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return FileEntry(url: u, isDir: isDir)
        }
        return entries.sorted {
            if $0.isDir != $1.isDir { return $0.isDir }
            return $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }
    }
}

/// Seção da barra lateral: pastas e arquivos do projeto do terminal ativo.
struct ProjectFilesSection: View {
    @EnvironmentObject var state: AppState
    @PState private var showHidden = false
    @PState private var refresh = 0

    private var root: URL {
        if let r = state.browserRoot { return URL(fileURLWithPath: r) }
        let cwd = state.currentWorkspace.selectedTab.flatMap { state.tab($0) }?.cwd ?? NSHomeDirectory()
        return URL(fileURLWithPath: cwd)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "folder.fill").foregroundColor(.adlGold)
                Text(root.lastPathComponent.isEmpty ? "/" : root.lastPathComponent)
                    .font(ADLFont.heading(12)).lineLimit(1).truncationMode(.middle).help(root.path)
                Spacer(minLength: 0)
                iconButton("arrow.up", "Subir uma pasta") { state.browserRoot = root.deletingLastPathComponent().path }
                iconButton("scope", "Seguir a pasta atual do terminal") { sync() }
                iconButton("folder.badge.plus", "Escolher outra pasta…") { choose() }
                iconButton(showHidden ? "eye" : "eye.slash", showHidden ? "Ocultar arquivos ocultos" : "Mostrar arquivos ocultos") { showHidden.toggle() }
                iconButton("arrow.clockwise", "Atualizar") { refresh += 1 }
            }
            .foregroundColor(.adlText)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let entries = FileLister.list(root, hidden: showHidden)
                    if entries.isEmpty {
                        Text("Pasta vazia ou sem acesso.").font(ADLFont.body(11)).foregroundColor(.adlDim).padding(.vertical, 4)
                    }
                    ForEach(entries) { e in
                        FileNodeRow(entry: e, depth: 0, showHidden: showHidden)
                    }
                }
                .id("\(root.path)-\(showHidden)-\(refresh)")
            }
            .frame(maxHeight: 280)
            Text("Duplo clique abre · arraste para o terminal para inserir o caminho · botão direito para mais.")
                .font(ADLFont.body(10)).foregroundColor(.adlDim).fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: state.currentWorkspace.selectedTab) { _, _ in state.browserRoot = nil }
    }

    private func iconButton(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 10)) }
            .buttonStyle(.plain).help(help)
    }

    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.directoryURL = root
        if p.runModal() == .OK, let u = p.url { state.browserRoot = u.path }
    }

    private func sync() {
        guard let s = state.activeSession else { return }
        Task {
            if let path = await s.currentDirectory() { state.browserRoot = path } else { state.flash("Não consegui ler a pasta do terminal") }
        }
    }
}

struct FileNodeRow: View {
    @EnvironmentObject var state: AppState
    let entry: FileEntry
    let depth: Int
    let showHidden: Bool
    @PState private var expanded = false
    @PState private var children: [FileEntry] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: entry.isDir ? (expanded ? "chevron.down" : "chevron.right") : "doc")
                    .font(.system(size: 9)).frame(width: 12).foregroundColor(.adlDim)
                Image(systemName: entry.isDir ? "folder" : icon(for: entry.url)).font(.system(size: 11))
                    .foregroundColor(entry.isDir ? .adlGold : .adlDim)
                Text(entry.url.lastPathComponent).font(ADLFont.body(11.5)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(depth) * 12).padding(.vertical, 2.5)
            .foregroundColor(.adlText)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { open() }
            .onTapGesture { if entry.isDir { toggle() } }
            .onDrag { NSItemProvider(object: entry.url as NSURL) }
            .contextMenu {
                Button("Abrir") { open() }
                Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
                Divider()
                Button("Inserir caminho no terminal") { state.activeSession?.insertPaths([entry.url]) }
                Button("Copiar caminho") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entry.url.path, forType: .string)
                    state.flash("Caminho copiado")
                }
                if entry.isDir {
                    Divider()
                    Button("Novo terminal nesta pasta") { state.newTab(cwd: entry.url.path) }
                    Button("Usar como raiz") { state.browserRoot = entry.url.path }
                } else if ["html", "htm"].contains(entry.url.pathExtension.lowercased()) {
                    Button("Abrir no navegador do app") { state.openWeb(entry.url.absoluteString) }
                }
            }
            if expanded {
                ForEach(children) { c in FileNodeRow(entry: c, depth: depth + 1, showHidden: showHidden) }
            }
        }
    }

    private func toggle() {
        expanded.toggle()
        if expanded { children = FileLister.list(entry.url, hidden: showHidden) }
    }

    private func open() {
        if entry.isDir { toggle() } else { NSWorkspace.shared.open(entry.url) }
    }

    private func icon(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg": return "photo"
        case "md", "txt": return "doc.text"
        case "swift", "js", "ts", "tsx", "jsx", "py", "php", "go", "rs", "sh", "json", "yml", "yaml", "html", "css": return "chevron.left.forwardslash.chevron.right"
        case "zip", "gz", "tar": return "archivebox"
        default: return "doc"
        }
    }
}
