import SwiftUI
import AppKit

/// Diálogo "Novo terminal": escolhe a CLI, a pasta, o nome, quantos abrir e se a sessão deve persistir (tmux).
struct NewTerminalSheet: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @PState private var cli: LaunchCLI = .terminal
    @PState private var folder = NSHomeDirectory()
    @PState private var name = ""
    @PState private var count = 1
    @PState private var persist = true
    @PState private var mode: LaunchMode = .normal

    private var tmuxOK: Bool { Tmux.isInstalled }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("01 NOVO TERMINAL").font(ADLFont.label()).foregroundColor(.adlGold)
                Text("Abrir terminal").font(ADLFont.title(22)).foregroundColor(.adlText)
            }

            // CLI
            HStack(spacing: 8) {
                ForEach(LaunchCLI.allCases) { c in
                    Button { cli = c } label: {
                        VStack(spacing: 6) {
                            Image(systemName: c.symbol).font(.system(size: 18))
                            Text(c.label).font(ADLFont.label(12))
                        }
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .background(RoundedRectangle(cornerRadius: 10).fill(cli == c ? Color.adlGold.opacity(0.18) : Color.adlPanel))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(cli == c ? Color.adlGold : Color.adlStroke, lineWidth: 1))
                        .foregroundColor(cli == c ? .adlGold : .adlText)
                    }.buttonStyle(.plain)
                }
            }

            // Pasta
            VStack(alignment: .leading, spacing: 6) {
                Text("PASTA").font(ADLFont.label(10)).foregroundColor(.adlDim)
                HStack {
                    TextField("Pasta de trabalho", text: $folder).textFieldStyle(.roundedBorder)
                    Button("Escolher…") { chooseFolder() }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        chip("Início", NSHomeDirectory())
                        ForEach(settings.recentFolders, id: \.self) { chip(($0 as NSString).lastPathComponent, $0) }
                    }
                }
            }

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("NOME (OPCIONAL)").font(ADLFont.label(10)).foregroundColor(.adlDim)
                    TextField("Ex.: API, Front, Testes", text: $name).textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("QUANTOS").font(ADLFont.label(10)).foregroundColor(.adlDim)
                    Stepper("\(count)", value: $count, in: 1...8).frame(width: 90)
                }
            }

            if cli != .terminal {
                Picker("Permissões", selection: $mode) {
                    ForEach(LaunchMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                if mode == .skipPermissions {
                    Text("Sem aprovações: a CLI roda comandos e edita arquivos sem perguntar. Use só em pastas que você pode perder.")
                        .font(.caption).foregroundColor(.adlTerracotta)
                }
            }

            // Persistência
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Sessão persistente (tmux): continua viva se o app fechar ou cair", isOn: $persist)
                    .disabled(!tmuxOK)
                if !tmuxOK {
                    HStack {
                        Text("O tmux não está instalado.").font(.caption).foregroundColor(.adlDim)
                        Button("Instalar tmux") { dismiss(); state.installTmux() }.controlSize(.small)
                    }
                }
            }

            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(count > 1 ? "Abrir \(count) terminais" : "Abrir") { open() }
                    .buttonStyle(ADLButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .onAppear {
            persist = settings.tmuxEnabled && tmuxOK
            if let sel = state.currentWorkspace.selectedTab, let t = state.tab(sel), t.kind == .terminal { folder = t.cwd }
        }
    }

    private func chip(_ title: String, _ path: String) -> some View {
        Button { folder = path } label: {
            Text(title).font(ADLFont.label(11)).padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(folder == path ? Color.adlGold.opacity(0.18) : Color.adlPanel))
                .overlay(Capsule().stroke(folder == path ? Color.adlGold : Color.adlStroke, lineWidth: 1))
        }.buttonStyle(.plain).help(path)
    }

    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.directoryURL = URL(fileURLWithPath: folder)
        if p.runModal() == .OK, let url = p.url { folder = url.path }
    }

    private func open() {
        var dir = (folder as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        if !FileManager.default.fileExists(atPath: dir, isDirectory: &isDir) || !isDir.boolValue {
            state.flash("Pasta não encontrada, abrindo no início"); dir = NSHomeDirectory()
        }
        for i in 1...count {
            let title = name.isEmpty ? nil : (count > 1 ? "\(name) \(i)" : name)
            let t = state.newTab(cli: cli, title: title, cwd: dir, persistent: tmuxOK ? persist : false)
            if mode != .normal { state.updateTab(t.id) { $0.launchMode = mode } }
        }
        dismiss()
    }
}
