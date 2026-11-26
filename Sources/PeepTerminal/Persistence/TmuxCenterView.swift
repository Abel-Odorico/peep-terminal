import SwiftUI
import AppKit
import PeepCore

/// "Sessões": explica o tmux em português claro e dá os botões do dia a dia (ir, reiniciar, encerrar, limpar sobras).
struct TmuxCenterView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @PState private var live: [String] = []
    @PState private var showCheats = false

    private struct Row: Identifiable { let ws: Workspace; let tab: TabModel; var id: UUID { tab.id } }
    private var rows: [Row] {
        state.workspaces.flatMap { ws in ws.tabs.filter { $0.kind == .terminal }.map { Row(ws: ws, tab: $0) } }
    }
    private var orphans: [String] {
        let known = Set(rows.map { Tmux.sessionName(for: $0.tab.id) })
        return live.filter { !known.contains($0) }
    }

    private let cheats: [(String, String)] = [
        ("Ver as sessões", "tmux -L peep ls"),
        ("Encerrar todas as sessões", "tmux -L peep kill-server"),
        ("Encerrar uma sessão", "tmux -L peep kill-session -t {{sessao}}"),
        ("Recarregar a configuração", "tmux -L peep source-file \"\(Tmux.configURL.path)\""),
        ("Rolar o histórico (sair com q)", "Ctrl+B depois ["),
        ("Dividir a tela em duas", "Ctrl+B depois %  (ou \")"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("01 SESSÕES").font(ADLFont.label()).foregroundColor(.adlGold)
                    Text("Terminais que não caem").font(ADLFont.title(22)).foregroundColor(.adlText)
                }
                explainer
                if !Tmux.isInstalled { installCard } else { sessionList }
                if Tmux.isInstalled { options; cheatSheet }
                HStack { Spacer(); Button("Fechar") { dismiss() }.keyboardShortcut(.cancelAction) }
            }
            .padding(24)
        }
        .onAppear { refresh() }
    }

    private var explainer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Como funciona").font(ADLFont.heading(13)).foregroundColor(.adlText)
            Text("Cada aba roda dentro de uma sessão do tmux, um programa que mantém o terminal vivo em segundo plano. Se o Peep Terminal fechar ou travar, ao abrir de novo cada aba reconecta na sessão dela, com tudo rodando (inclusive Claude e Codex). Você não digita nada do tmux: ele já está ligado.")
                .font(ADLFont.body(12)).foregroundColor(.adlDim).fixedSize(horizontal: false, vertical: true)
            Text("Fechar a aba (x) encerra a sessão de verdade. Sair do app só desconecta.")
                .font(ADLFont.body(12)).foregroundColor(.adlText).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12).background(Color.adlPanel).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var installCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("O tmux não está instalado neste Mac").font(ADLFont.heading(13))
                Text("Instale uma vez com o Homebrew; as abas novas já nascem persistentes.").font(ADLFont.body(12)).foregroundColor(.adlDim)
            }
            Spacer()
            Button("Instalar tmux") { dismiss(); state.installTmux() }.buttonStyle(ADLButtonStyle(prominent: true))
        }
        .padding(12).background(Color.adlPanel).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .foregroundColor(.adlText)
    }

    private var sessionList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Suas abas").font(ADLFont.heading(13)).foregroundColor(.adlText)
                Spacer()
                Button { refresh() } label: { Label("Atualizar", systemImage: "arrow.clockwise") }.buttonStyle(.plain).foregroundColor(.adlGold)
            }
            ForEach(rows) { r in
                let name = Tmux.sessionName(for: r.tab.id)
                let alive = live.contains(name)
                let persistent = r.tab.persistent ?? settings.tmuxEnabled
                HStack(spacing: 10) {
                    Circle().fill(!persistent ? Color.adlDim : (alive ? Color.green : Color.adlTerracotta)).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.tab.displayTitle).font(ADLFont.heading(12.5)).foregroundColor(.adlText).lineLimit(1)
                        Text("\(r.ws.name) · " + (!persistent ? "sem tmux (some ao fechar o app)" : (alive ? "sessão viva · \(name)" : "ainda não iniciada")))
                            .font(ADLFont.body(11)).foregroundColor(.adlDim).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button("Ir") { state.goTo(r.tab.id); dismiss() }
                    Button("Reiniciar") { restart(r.tab) }
                    Button("Fechar aba", role: .destructive) { state.closeTab(r.tab.id); refresh() }
                }
                .padding(10).background(Color.adlPanel).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            if !orphans.isEmpty {
                Text("Sobras (sessões sem aba)").font(ADLFont.heading(12)).foregroundColor(.adlText).padding(.top, 4)
                ForEach(orphans, id: \.self) { name in
                    HStack {
                        Text(name).font(.system(size: 11, design: .monospaced)).foregroundColor(.adlDim)
                        Spacer()
                        Button("Encerrar") { Tmux.killNow(name: name); refresh() }
                    }
                    .padding(8).background(Color.adlPanel).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Opções").font(ADLFont.heading(13)).foregroundColor(.adlText)
            Toggle("Novas abas rodam dentro do tmux (sessão persistente)", isOn: $settings.tmuxEnabled)
            Toggle("Rolar o histórico com a roda do mouse (desliga a seleção direta; use Shift + arrastar para copiar)", isOn: $settings.tmuxMouse)
                .onChange(of: settings.tmuxMouse) { _, _ in Tmux.reload(); }
            HStack {
                Button("Recarregar configuração") { Tmux.reload(); state.flash("Configuração do tmux recarregada") }
                Button("Remover sobras") { state.cleanOrphanTmuxSessions(); refresh() }
                Spacer()
                Button("Encerrar todas e recomeçar…", role: .destructive) { confirmKillAll() }
            }
        }
        .foregroundColor(.adlText)
        .padding(12).background(Color.adlPanel).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var cheatSheet: some View {
        DisclosureGroup(isExpanded: $showCheats) {
            VStack(spacing: 6) {
                ForEach(cheats, id: \.0) { c in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.0).font(ADLFont.heading(12)).foregroundColor(.adlText)
                            Text(c.1).font(.system(size: 10.5, design: .monospaced)).foregroundColor(.adlDim).lineLimit(2).textSelection(.enabled)
                        }
                        Spacer(minLength: 0)
                        if c.1.hasPrefix("tmux") {
                            Button("Colar no terminal") { state.activeSession?.typeText(c.1.replacingOccurrences(of: "{{sessao}}", with: "peep-XXXXXXXX")); dismiss() }
                            Button("Copiar") {
                                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(c.1, forType: .string)
                                state.flash("Copiado")
                            }
                        }
                    }
                    .padding(8).background(Color.adlPanel).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }.padding(.top, 6)
        } label: {
            Text("Comandos e atalhos do tmux").font(ADLFont.heading(13)).foregroundColor(.adlText)
        }
    }

    private func refresh() {
        Task {
            let r = await Task.detached { Tmux.sessions() }.value
            live = r
        }
    }

    private func restart(_ tab: TabModel) {
        let alert = NSAlert()
        alert.messageText = "Reiniciar \(tab.displayTitle)?"
        alert.informativeText = "O que estiver rodando nesta aba será encerrado e um terminal novo começa na mesma pasta."
        alert.addButton(withTitle: "Reiniciar"); alert.addButton(withTitle: "Cancelar")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        state.restartTerminal(tab.id); refresh()
    }

    private func confirmKillAll() {
        let alert = NSAlert()
        alert.messageText = "Encerrar todas as sessões?"
        alert.informativeText = "Tudo que roda nos terminais (Claude, Codex, servidores…) será encerrado. As abas continuam e começam do zero."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Encerrar todas"); alert.addButton(withTitle: "Cancelar")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        state.killAllTerminals(); refresh()
    }
}
