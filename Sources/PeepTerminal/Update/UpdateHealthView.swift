import SwiftUI
import AppKit

/// Confere tudo de que a atualização automática precisa e corrige o que dá para corrigir por aqui.
struct UpdateHealthView: View {
    @ObservedObject private var center = UpdateCenter.shared
    @PState private var feedStatus: (ok: Bool, text: String)?
    @PState private var checking = false

    struct Check: Identifiable {
        let id: String
        let ok: Bool
        let title: String
        let detail: String
        var fix: (label: String, action: () -> Void)? = nil
    }

    private var checks: [Check] {
        let path = Bundle.main.bundlePath
        let fm = FileManager.default
        let parent = (path as NSString).deletingLastPathComponent
        let inApps = path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/")
        let translocated = path.contains("AppTranslocation")
        let writable = fm.isWritableFile(atPath: parent) && fm.isWritableFile(atPath: path)
        let https = center.feedURL?.scheme == "https"
        let tools = ["/usr/bin/ditto", "/usr/bin/codesign", "/usr/bin/shasum"].filter { !fm.isExecutableFile(atPath: $0) }
        var out: [Check] = [
            Check(id: "apps", ok: inApps, title: "App na pasta Aplicativos",
                  detail: inApps ? path : "Está em \(parent). A troca automática funciona melhor em /Applications.",
                  fix: inApps ? nil : ("Mostrar no Finder", { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) })),
            Check(id: "transloc", ok: !translocated, title: "Aberto do lugar real (sem quarentena)",
                  detail: translocated ? "O macOS abriu uma cópia temporária. Mova o app para Aplicativos e abra de lá." : "OK"),
            Check(id: "write", ok: writable, title: "Permissão para trocar o app",
                  detail: writable ? "A pasta aceita a nova versão." : "Sem permissão de escrita em \(parent)."),
            Check(id: "mode", ok: center.mode == .auto, title: "Modo automático",
                  detail: center.mode == .auto ? "Baixa e instala sozinho." : "Hoje só avisa e espera seu clique.",
                  fix: center.mode == .auto ? nil : ("Ligar", { center.mode = .auto })),
            Check(id: "feed", ok: https, title: "Feed oficial (GitHub)",
                  detail: https ? center.feedURLString : "O feed atual não é https.",
                  fix: (https || UpdateCenter.bundledFeed.isEmpty) ? nil : ("Usar o oficial", { center.feedURLString = UpdateCenter.bundledFeed })),
            Check(id: "tools", ok: tools.isEmpty, title: "Ferramentas do macOS (ditto, codesign, shasum)",
                  detail: tools.isEmpty ? "Todas presentes." : "Faltando: \(tools.joined(separator: ", ")). Rode xcode-select --install."),
        ]
        if let f = feedStatus {
            out.append(Check(id: "reach", ok: f.ok, title: "Feed responde", detail: f.text))
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel(number: "✓", title: "Diagnóstico da atualização")
                Spacer()
                Button(checking ? "Verificando…" : "Verificar agora") { verifyFeed() }
                    .buttonStyle(ADLButtonStyle(prominent: false)).disabled(checking)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(checks) { c in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: c.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundColor(c.ok ? .adlGold : .adlTerracotta)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.title).font(ADLFont.heading(12)).foregroundColor(.adlText)
                            Text(c.detail).font(ADLFont.body(10.5)).foregroundColor(.adlDim)
                                .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                        }
                        Spacer(minLength: 0)
                        if let fix = c.fix { Button(fix.label, action: fix.action).buttonStyle(ADLButtonStyle()) }
                    }
                    .padding(.vertical, 6).padding(.horizontal, 10)
                }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.adlPanel))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.adlStroke))
        }
        .onAppear { if feedStatus == nil { verifyFeed() } }
    }

    private func verifyFeed() {
        guard let url = center.feedURL else { feedStatus = (false, "Feed inválido"); return }
        checking = true
        Task {
            var result: (Bool, String) = (false, "Sem resposta")
            if let r = try? await URLSession.shared.data(from: url),
               (r.1 as? HTTPURLResponse).map({ $0.statusCode == 200 }) ?? url.isFileURL,
               let o = try? JSONSerialization.jsonObject(with: r.0) as? [String: Any],
               let v = o["version"] as? String {
                result = (true, v == AppVersion.current ? "Última versão publicada: \(v) (você já está nela)." : "Última versão publicada: \(v) · você está na \(AppVersion.current).")
            }
            feedStatus = result
            checking = false
        }
    }
}
