import SwiftUI
import AppKit

// MARK: Integração

extension View {
    /// Anexa o popup de atualização, as Novidades e a tela Sobre (um sheet por vez).
    func peepUpdateSheets() -> some View { modifier(PeepUpdateSheets()) }
}

private struct PeepUpdateSheets: ViewModifier {
    @ObservedObject private var center = UpdateCenter.shared
    func body(content: Content) -> some View {
        content.sheet(item: $center.presented, onDismiss: { center.sheetDismissed() }) { kind in
            switch kind {
            case .update: UpdateSheet()
            case .whatsNew: WhatsNewSheet()
            case .about: AboutVersionView()
            }
        }
    }
}

/// Rótulo pequeno "v0.4.0"; clicado, abre a tela Sobre. Ganha um ponto dourado quando há atualização.
struct VersionBadge: View {
    @ObservedObject private var center = UpdateCenter.shared
    var body: some View {
        Button { center.openAbout() } label: {
            HStack(spacing: 4) {
                Text("v\(AppVersion.current)").font(ADLFont.label(10)).monospacedDigit()
                if center.availableVersion != nil {
                    Circle().fill(Color.adlGold).frame(width: 5, height: 5)
                }
            }
            .foregroundColor(.adlDim)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Color.adlPanel2))
            .overlay(Capsule().stroke(Color.adlStroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(center.availableVersion != nil ? "Nova versão disponível · Versão e roadmap" : "Versão e roadmap")
    }
}

/// Faixa fixa na barra lateral enquanto houver uma versão mais nova publicada: não some se o popup for fechado.
struct UpdateBanner: View {
    @ObservedObject private var center = UpdateCenter.shared
    var body: some View {
        if let v = center.availableVersion {
            Button { center.showUpdate = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 16))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Atualização disponível").font(ADLFont.heading(12))
                        Text("v\(AppVersion.current) → v\(v)").font(ADLFont.label(10)).monospacedDigit()
                    }
                    Spacer(minLength: 0)
                    Text("Ver").font(ADLFont.label(11))
                }
                .foregroundColor(.adlGold)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color.adlGold.opacity(0.12))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.adlGold.opacity(0.55), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14).padding(.top, 8)
            .help("Há uma versão mais nova. Clique para ver o que muda e atualizar.")
        }
    }
}

// MARK: Popup de atualização

struct UpdateSheet: View {
    @ObservedObject private var center = UpdateCenter.shared

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(number: "↑", title: "Atualização")
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    versions
                    if let notes = center.manifest?.notes, !notes.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            SectionLabel(number: "01", title: "O que será atualizado")
                            ForEach(Array(notes.enumerated()), id: \.offset) { _, n in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Circle().fill(Color.adlGold).frame(width: 5, height: 5).offset(y: -2)
                                    Text(n).font(ADLFont.body(12.5)).foregroundColor(.adlText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel(number: "02", title: "Etapas")
                        ForEach(UpdateStep.allCases) { StepRow(step: $0) }
                    }
                    notices
                }
                .padding(20)
            }
            Divider().overlay(Color.adlStroke)
            buttons.padding(16).background(Color.adlPanel)
        }
        .frame(width: 520, height: 600)
        .background(Color.adlBG)
        .interactiveDismissDisabled(center.isWorking || center.isInstalling)
        .onAppear { center.sheetAppeared() }
    }

    private var targetVersion: String { center.manifest?.version ?? center.prepared?.version ?? "?" }

    private var versions: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("ATUAL").font(ADLFont.label(9)).tracking(1).foregroundColor(.adlDim)
                Text("v\(AppVersion.current)").font(ADLFont.title(22)).foregroundColor(.adlDim)
            }
            Image(systemName: "arrow.right").font(.system(size: 16, weight: .semibold)).foregroundColor(.adlGold)
            VStack(alignment: .leading, spacing: 2) {
                Text("NOVA").font(ADLFont.label(9)).tracking(1).foregroundColor(.adlGold)
                Text("v\(targetVersion)").font(ADLFont.title(22)).foregroundColor(.adlText)
            }
            Spacer()
            if let date = center.manifest?.date {
                Text(date).font(ADLFont.body(11)).foregroundColor(.adlDim)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.adlPanel))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.adlStroke))
    }

    @ViewBuilder private var notices: some View {
        if let err = center.errorMessage {
            Notice(symbol: "exclamationmark.octagon.fill", tint: .adlTerracotta,
                   text: err + (center.prepared == nil ? " Nada foi instalado." : ""))
        } else if center.prepared == nil, !center.isWorking, let warn = center.installWarning {
            Notice(symbol: "lock.fill", tint: .adlTerracotta, text: warn)
        }
        if center.prepared != nil, !center.runningAgents.isEmpty, !center.isInstalling {
            VStack(alignment: .leading, spacing: 6) {
                Notice(symbol: "exclamationmark.triangle.fill", tint: .adlGold,
                       text: "Para trocar de versão o app precisa reabrir, e estes terminais com agentes serão encerrados:")
                ForEach(center.runningAgents, id: \.self) { a in
                    Text("• " + a).font(ADLFont.body(12)).foregroundColor(.adlText).padding(.leading, 26)
                }
            }
        }
        if let c = center.countdown {
            Notice(symbol: "timer", tint: .adlGold, text: "Tudo conferido. Reabrindo na nova versão em \(c) s…")
        }
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 8) {
            if center.isInstalling {
                ProgressView().controlSize(.small)
                Text("Reabrindo…").font(ADLFont.body(12)).foregroundColor(.adlDim)
                Spacer()
            } else if center.prepared != nil {
                Spacer()
                Button("Adiar") { center.postpone() }.buttonStyle(ADLButtonStyle(prominent: false))
                Button(center.runningAgents.isEmpty ? "Reabrir agora" : "Encerrar e atualizar") { center.installNow() }
                    .buttonStyle(ADLButtonStyle())
            } else if center.isWorking {
                ProgressView().controlSize(.small)
                Text(center.automatic ? "Atualizando automaticamente…" : "Atualizando…")
                    .font(ADLFont.body(12)).foregroundColor(.adlDim)
                Spacer()
            } else if center.errorMessage != nil {
                Spacer()
                Button("Fechar") { center.later() }.buttonStyle(ADLButtonStyle(prominent: false))
                Button("Tentar de novo") { center.startUpdate() }.buttonStyle(ADLButtonStyle())
                    .disabled(center.manifest == nil)
            } else {
                Button("Pular esta versão") { center.skipVersion() }.buttonStyle(ADLButtonStyle(prominent: false))
                Spacer()
                Button("Depois") { center.later() }.buttonStyle(ADLButtonStyle(prominent: false))
                Button("Atualizar agora") { center.startUpdate() }.buttonStyle(ADLButtonStyle())
                    .disabled(center.manifest == nil || center.installWarning != nil)
            }
        }
    }
}

private struct StepRow: View {
    @ObservedObject private var center = UpdateCenter.shared
    let step: UpdateStep

    var body: some View {
        let state = center.states[step] ?? .pending
        HStack(alignment: .top, spacing: 10) {
            icon(state).frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(step.title).font(ADLFont.heading(13))
                    .foregroundColor(state == .pending ? .adlDim : .adlText)
                Text(step.detail).font(ADLFont.body(11)).foregroundColor(.adlDim)
                if step == .downloading, state == .active || (state == .done && center.expectedBytes > 0) {
                    ProgressView(value: center.progress).tint(.adlGold).frame(maxWidth: 320)
                    Text(bytes).font(ADLFont.body(10.5)).foregroundColor(.adlDim).monospacedDigit()
                }
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }

    private var bytes: String {
        let f = ByteCountFormatter()
        let got = f.string(fromByteCount: center.receivedBytes)
        guard center.expectedBytes > 0 else { return got }
        return "\(got) de \(f.string(fromByteCount: center.expectedBytes)) · \(Int(center.progress * 100))%"
    }

    @ViewBuilder private func icon(_ s: UpdateStepState) -> some View {
        switch s {
        case .pending: Circle().stroke(Color.adlStroke, lineWidth: 1.5).frame(width: 12, height: 12)
        case .active: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundColor(.adlGold)
        case .failed: Image(systemName: "xmark.octagon.fill").foregroundColor(.adlTerracotta)
        }
    }
}

private struct Notice: View {
    let symbol: String
    let tint: Color
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).foregroundColor(tint)
            Text(text).font(ADLFont.body(12)).foregroundColor(.adlText).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(tint.opacity(0.35)))
    }
}

// MARK: Novidades

struct WhatsNewSheet: View {
    @ObservedObject private var center = UpdateCenter.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(number: "✦", title: "Novidades")
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let r = Changelog.shared.release(AppVersion.current) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Peep Terminal v\(r.version)").font(ADLFont.title(22)).foregroundColor(.adlText)
                            if let t = r.title { Text(t).font(ADLFont.body(13)).foregroundColor(.adlDim) }
                        }
                        ReleaseGroups(release: r)
                    } else {
                        Text("Peep Terminal v\(AppVersion.current)").font(ADLFont.title(22))
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider().overlay(Color.adlStroke)
            HStack {
                Button("Ver roadmap completo") { center.openRoadmap() }.buttonStyle(ADLButtonStyle(prominent: false))
                Spacer()
                Button("Continuar") { dismiss() }.buttonStyle(ADLButtonStyle())
            }
            .padding(16).background(Color.adlPanel)
        }
        .frame(width: 520, height: 560)
        .background(Color.adlBG)
    }
}

/// Grupos de uma versão (Novo, Melhorias, Correções, Segurança).
private struct ReleaseGroups: View {
    let release: Changelog.Release
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(release.groups, id: \.self) { g in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: Self.symbol(g.title)).font(.system(size: 10, weight: .bold))
                        Text(g.title.uppercased()).font(ADLFont.label(10)).tracking(1.1)
                    }
                    .foregroundColor(Self.tint(g.title))
                    ForEach(g.items, id: \.self) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("–").font(ADLFont.body(12)).foregroundColor(.adlDim)
                            Text(item).font(ADLFont.body(12.5)).foregroundColor(.adlText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    static func symbol(_ group: String) -> String {
        switch group.lowercased() {
        case "novo": "sparkles"
        case "melhorias": "arrow.up.right"
        case "correções": "wrench.and.screwdriver"
        case "segurança": "lock.shield"
        default: "circle"
        }
    }
    static func tint(_ group: String) -> Color {
        switch group.lowercased() {
        case "novo": .adlGold
        case "segurança": .adlTerracotta
        default: .adlDim
        }
    }
}

// MARK: Sobre / Versão e roadmap

struct AboutVersionView: View {
    @ObservedObject private var center = UpdateCenter.shared
    private let log = Changelog.shared

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(number: "v", title: "Versão e roadmap")
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    UpdateHealthView()
                    updaterSettings
                    roadmap
                    history
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 640, height: 680)
        .background(Color.adlBG)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            MonogramView(size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text("Peep Terminal").font(ADLFont.title(22)).foregroundColor(.adlText)
                Text("Versão \(AppVersion.current) · build \(AppVersion.build)")
                    .font(ADLFont.body(12)).foregroundColor(.adlDim).textSelection(.enabled)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                if center.prepared != nil {
                    Button("Reabrir e instalar") { center.reviewPrepared() }.buttonStyle(ADLButtonStyle())
                } else if center.manifest != nil, !center.isWorking {
                    Button("Ver atualização") { center.presented = .update }.buttonStyle(ADLButtonStyle())
                } else {
                    Button(center.isChecking ? "Procurando…" : "Procurar atualizações") { center.checkNow() }
                        .buttonStyle(ADLButtonStyle())
                        .disabled(center.isChecking || center.isWorking)
                }
                if let s = center.checkStatus {
                    Text(s).font(ADLFont.body(11)).foregroundColor(.adlDim)
                        .multilineTextAlignment(.trailing).frame(maxWidth: 260, alignment: .trailing)
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.adlPanel))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.adlStroke))
    }

    private var updaterSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(number: "01", title: "Atualizações")
            VStack(alignment: .leading, spacing: 4) {
                Text("Quando houver atualização").font(ADLFont.heading(12.5)).foregroundColor(.adlText)
                Picker("", selection: $center.mode) {
                    ForEach(UpdateCenter.Mode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.radioGroup).labelsHidden()
                Text(center.mode == .auto
                     ? "Baixa, confere o SHA-256 e a assinatura e instala sozinho. Antes de reabrir, mostra as etapas e 10 s para adiar. Com agentes rodando, pede confirmação."
                     : "Mostra o popup com o que muda e espera você clicar em Atualizar agora.")
                    .font(ADLFont.body(11)).foregroundColor(.adlDim).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Feed de atualizações").font(ADLFont.heading(12.5)).foregroundColor(.adlText)
                TextField("https://…/update.json  ou  file:///…/build/update.json", text: $center.feedURLString)
                    .textFieldStyle(.roundedBorder).font(.system(size: 11.5, design: .monospaced))
                Text(center.feedIsValid
                     ? "Verificado na abertura e a cada 6 h com o app aberto. Aceita só https:// e file:// (build local)."
                     : "Endereço inválido: use https:// ou file://.")
                    .font(ADLFont.body(11)).foregroundColor(center.feedIsValid ? .adlDim : .adlTerracotta)
            }
        }
    }

    private var roadmap: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(number: "02", title: "Roadmap")
            ForEach([Changelog.RoadmapItem.Status.doing, .next, .done], id: \.self) { status in
                let items = log.roadmapItems(status)
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Self.title(status).uppercased()).font(ADLFont.label(10)).tracking(1.1)
                            .foregroundColor(Self.tint(status))
                        ForEach(items) { RoadmapRow(item: $0) }
                    }
                }
            }
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(number: "03", title: "Versões")
            ForEach(log.versions) { r in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("v\(r.version)").font(ADLFont.title(16)).foregroundColor(.adlText)
                        if r.version == AppVersion.current {
                            Text("ATUAL").font(ADLFont.label(9)).tracking(1).foregroundColor(.adlBlue)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Color.adlGold))
                        }
                        if let t = r.title { Text(t).font(ADLFont.body(12)).foregroundColor(.adlDim) }
                        Spacer()
                        Text(r.date).font(ADLFont.body(11)).foregroundColor(.adlDim)
                    }
                    ReleaseGroups(release: r)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.adlPanel))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.adlStroke))
            }
        }
    }

    static func title(_ s: Changelog.RoadmapItem.Status) -> String {
        switch s { case .done: "Feito"; case .doing: "Em andamento"; case .next: "Próximos" }
    }
    static func tint(_ s: Changelog.RoadmapItem.Status) -> Color {
        switch s { case .done: .adlDim; case .doing: .adlGold; case .next: .adlTerracotta }
    }
}

private struct RoadmapRow: View {
    let item: Changelog.RoadmapItem
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundColor(AboutVersionView.tint(item.status)).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title).font(ADLFont.heading(12.5))
                        .foregroundColor(item.status == .done ? .adlDim : .adlText)
                    if let v = item.version {
                        Text("v\(v)").font(ADLFont.label(9.5)).foregroundColor(.adlDim)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().stroke(Color.adlStroke))
                    }
                }
                if let d = item.detail {
                    Text(d).font(ADLFont.body(11.5)).foregroundColor(.adlDim).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(item.status == .doing ? Color.adlGold.opacity(0.08) : Color.adlPanel))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(item.status == .doing ? Color.adlGold.opacity(0.4) : Color.adlStroke))
    }

    private var symbol: String {
        switch item.status {
        case .done: "checkmark.circle.fill"
        case .doing: "circle.lefthalf.filled"
        case .next: "circle.dashed"
        }
    }
}
