import SwiftUI
import AppKit

extension View {
    /// Tamanho de sheet responsivo: abre no tamanho ideal, mas nunca passa da janela do app
    /// (nem da tela). O conteúdo de cada tela rola por dentro quando falta espaço.
    func peepSheet(_ width: CGFloat, _ height: CGFloat) -> some View {
        let win = NSApp.mainWindow ?? NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible }
        let room = win?.frame.size ?? NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 820)
        let maxW = max(480, room.width - 48)
        let maxH = max(360, room.height - 64)
        return frame(minWidth: min(480, maxW), idealWidth: min(width, maxW), maxWidth: maxW,
                     minHeight: min(360, maxH), idealHeight: min(height, maxH), maxHeight: maxH)
    }
}
