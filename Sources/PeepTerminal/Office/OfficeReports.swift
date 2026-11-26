import SwiftUI
import AppKit

/// Arquivo que o time gravou: relatórios e rascunhos .md nas pastas dos agentes e nas simulações.
struct TeamReport: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let modified: Date
    let isReport: Bool          // RELATORIO*/report*: destaque
    let fromSimulation: Bool
}

enum ReportScanner {
    /// Varre só o primeiro nível de cada pasta (rápido e sem descer em node_modules etc.), do mais novo ao mais velho.
    static func scan(folders: [URL], simulationRoot: URL) -> [TeamReport] {
        let fm = FileManager.default
        var out: [TeamReport] = []
        let week = Date().addingTimeInterval(-7 * 86_400)
        func add(_ dir: URL, sim: Bool) {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey],
                                                          options: [.skipsHiddenFiles]) else { return }
            for u in items where u.pathExtension.lowercased() == "md" {
                let name = u.lastPathComponent.lowercased()
                let mod = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let report = name.hasPrefix("relatorio") || name.hasPrefix("relatório") || name.hasPrefix("report")
                // README e afins não são do time; fora relatórios, só .md recentes.
                guard report || (mod > week && !["readme.md", "changelog.md", "license.md", "claude.md", "agents.md"].contains(name)) else { continue }
                out.append(TeamReport(url: u, modified: mod, isReport: report, fromSimulation: sim))
            }
        }
        // Pasta dentro de simulacoes/ é simulação mesmo quando também é o cwd dos agentes.
        let simPrefix = simulationRoot.standardizedFileURL.path + "/"
        for f in Set(folders) { add(f, sim: f.standardizedFileURL.path.hasPrefix(simPrefix)) }
        if let sims = try? fm.contentsOfDirectory(at: simulationRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for d in sims { add(d, sim: true) }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.id).inserted }
            .sorted { ($0.isReport ? 1 : 0, $0.modified) > ($1.isReport ? 1 : 0, $1.modified) }
            .prefix(40).map { $0 }
    }
}

/// Lista de relatórios do Office. Atualiza a cada 5 s fora da thread principal.
struct OfficeReportsPanel: View {
    @EnvironmentObject var state: AppState
    let workspaceIDs: [UUID]
    @PState private var reports: [TeamReport] = []
    @PState private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("RELATÓRIOS DO TIME").font(ADLFont.label(10)).tracking(1).foregroundColor(.adlDim)
                Spacer()
                Text("\(reports.count)").font(ADLFont.label(10)).foregroundColor(.adlDim)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Rectangle().fill(Color.adlStroke).frame(height: 1)
            if reports.isEmpty {
                Text(loaded ? "Quando um agente gravar RELATORIO.md (ou outro .md) na pasta em que trabalha, ele aparece aqui. Use “Simular um time” para ver um exemplo."
                            : "Procurando…")
                    .font(ADLFont.body(11)).foregroundColor(.adlDim).padding(14)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(reports) { r in row(r) }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .task(id: workspaceIDs) {
            while !Task.isCancelled {
                let folders = state.workspaces.filter { workspaceIDs.contains($0.id) }
                    .flatMap(\.tabs).filter { $0.kind == .terminal }.map { URL(fileURLWithPath: $0.cwd, isDirectory: true) }
                let root = DemoSimulator.folderRoot
                reports = await Task.detached(priority: .utility) { ReportScanner.scan(folders: folders, simulationRoot: root) }.value
                loaded = true
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func row(_ r: TeamReport) -> some View {
        HStack(spacing: 8) {
            Image(systemName: r.isReport ? "doc.richtext.fill" : "doc.text")
                .font(.system(size: 12)).foregroundColor(r.isReport ? .adlGold : .adlDim).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(r.url.lastPathComponent).font(ADLFont.heading(11)).foregroundColor(.adlText).lineLimit(1)
                    if r.fromSimulation {
                        Text("SIMULAÇÃO").font(ADLFont.label(7)).tracking(0.6)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .foregroundColor(.adlGold).overlay(Capsule().stroke(Color.adlGold.opacity(0.5)))
                    }
                }
                Text("\(r.url.deletingLastPathComponent().lastPathComponent) · \(ago(r.modified, Date()))")
                    .font(ADLFont.body(9)).foregroundColor(.adlDim).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { NSWorkspace.shared.open(r.url) } label: { Image(systemName: "arrow.up.forward.square") }
                .buttonStyle(.plain).foregroundColor(.adlGold).help("Abrir no app padrão")
            Button { NSWorkspace.shared.activateFileViewerSelecting([r.url]) } label: { Image(systemName: "folder") }
                .buttonStyle(.plain).foregroundColor(.adlDim).help("Mostrar no Finder")
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { NSWorkspace.shared.open(r.url) }
        .help(r.url.path)
    }
}
