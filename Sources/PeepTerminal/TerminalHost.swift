import SwiftUI
import class SwiftTerm.TerminalView

/// Coloca a TerminalView (que vive na sessão) dentro do SwiftUI.
struct TerminalHost: NSViewRepresentable {
    let session: TerminalSession
    func makeNSView(context: Context) -> TerminalView {
        session.view.removeFromSuperview()
        return session.view
    }
    func updateNSView(_ nsView: TerminalView, context: Context) {}
}
