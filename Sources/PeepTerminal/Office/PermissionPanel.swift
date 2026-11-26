import SwiftUI

/// Aprovações pendentes dos agentes: aprovar ou negar sem abrir o terminal.
/// O diálogo do terminal continua valendo; quem responder primeiro decide.
struct PermissionPanel: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var center = PermissionCenter.shared
    var terminal: String? = nil          // nil = todos
    var onFocus: ((String) -> Void)? = nil

    var body: some View {
        let list = terminal.map { center.pending(for: $0) } ?? center.pending
        if !list.isEmpty {
            let names = Dictionary(state.workspaces.flatMap(\.tabs).map { ($0.shortID, $0) }, uniquingKeysWith: { a, _ in a })
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "hand.raised.fill").foregroundColor(.adlTerracotta)
                    Text(list.count == 1 ? "1 AGENTE PEDE APROVAÇÃO" : "\(list.count) PEDIDOS DE APROVAÇÃO")
                        .font(ADLFont.label(10)).tracking(1).foregroundColor(.adlTerracotta)
                }
                ForEach(list) { r in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Circle().fill(Color(hex: names[r.terminal]?.colorHex ?? ADL.gold)).frame(width: 8, height: 8)
                            Text(names[r.terminal]?.displayTitle ?? r.terminal).font(ADLFont.heading(12)).foregroundColor(.adlText)
                            Text(r.tool).font(ADLFont.label(10)).foregroundColor(.adlGold)
                                .padding(.horizontal, 6).padding(.vertical, 1).overlay(Capsule().stroke(Color.adlGold.opacity(0.5)))
                            Spacer()
                            Text(ago(r.date, Date())).font(ADLFont.body(9)).foregroundColor(.adlDim)
                        }
                        if !r.preview.isEmpty {
                            Text(r.preview).font(.system(size: 10.5, design: .monospaced)).foregroundColor(.adlText)
                                .lineLimit(4).textSelection(.enabled)
                                .padding(7).frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.adlPanel2))
                        }
                        HStack(spacing: 6) {
                            Button { center.decide(r.id, .allow) } label: { Label("Aprovar", systemImage: "checkmark") }
                                .buttonStyle(ADLButtonStyle())
                            Button { center.decide(r.id, .deny) } label: { Label("Negar", systemImage: "xmark") }
                                .buttonStyle(ADLButtonStyle(prominent: false))
                            Spacer()
                            if let onFocus {
                                Button("No terminal") { center.decide(r.id, .terminal); onFocus(r.terminal) }
                                    .buttonStyle(.plain).font(ADLFont.label(10)).foregroundColor(.adlDim)
                                    .help("Deixa o diálogo do terminal decidir")
                            }
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.adlPanel))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.adlTerracotta.opacity(0.6)))
                }
            }
            .padding(12)
        }
    }
}
