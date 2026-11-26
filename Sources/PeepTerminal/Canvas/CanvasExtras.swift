import SwiftUI
import AppKit

/// Fonte por nó de terminal do canvas (A− / A+). Fora do canvas vale a global.
@MainActor
enum NodeFont {
    static let range: ClosedRange<Double> = 9...28

    /// Aplica `size` (ou a global, se nil) na view do terminal, com a família das configurações.
    static func apply(_ size: Double?, to session: TerminalSession, settings: AppSettings) {
        let pt = CGFloat(size ?? settings.fontSize)
        let font = NSFont(name: settings.fontName, size: pt) ?? NSFont.monospacedSystemFont(ofSize: pt, weight: .regular)
        if session.view.font.pointSize != font.pointSize || session.view.font.fontName != font.fontName {
            session.view.font = font
        }
    }

    static func bumped(_ current: Double, by delta: Double) -> Double {
        min(range.upperBound, max(range.lowerBound, current.rounded() + delta))
    }
}

/// Imagens estáticas dos terminais para a visão de cima (zoom baixo). Referência fixa: não redesenha.
@MainActor
final class NodeSnapshots {
    private var images: [UUID: NSImage] = [:]

    /// Foto da view atual do terminal; tirada uma vez por entrada no modo de visão de cima.
    func image(for s: TerminalSession) -> NSImage? {
        if let i = images[s.tabID] { return i }
        let v = s.view
        let b = v.bounds
        guard b.width > 1, b.height > 1, let rep = v.bitmapImageRepForCachingDisplay(in: b) else { return nil }
        v.cacheDisplay(in: b, to: rep)
        let img = NSImage(size: b.size)
        img.addRepresentation(rep)
        images[s.tabID] = img
        return img
    }

    func clear() { images.removeAll() }
}

/// "Enquadrar tudo": zoom e pan para todos os nós caberem na viewport, com margem.
enum CanvasFit {
    static func fit(_ nodes: [CanvasNode], in view: CGSize, margin: CGFloat = 48, top: CGFloat = 44,
                    zoomRange: ClosedRange<CGFloat>) -> (zoom: CGFloat, pan: CGPoint)? {
        guard !nodes.isEmpty, view.width > 0, view.height > 0 else { return nil }
        let minX = nodes.map { CGFloat($0.x) }.min()!, minY = nodes.map { CGFloat($0.y) }.min()!
        let maxX = nodes.map { CGFloat($0.x + $0.w) }.max()!, maxY = nodes.map { CGFloat($0.y + $0.h) }.max()!
        let bw = max(1, maxX - minX), bh = max(1, maxY - minY)
        // Espaço útil: tira a margem dos lados e a barra de ferramentas no topo.
        let aw = max(1, view.width - margin * 2), ah = max(1, view.height - margin * 2 - top)
        let z = min(zoomRange.upperBound, max(zoomRange.lowerBound, min(aw / bw, ah / bh)))
        let cx = view.width / 2, cy = top + (view.height - top) / 2
        return (z, CGPoint(x: cx - (minX + bw / 2) * z, y: cy - (minY + bh / 2) * z))
    }
}

/// Corpo do nó na visão de cima: foto do terminal no lugar da view ao vivo.
struct SnapshotBody: View {
    let image: NSImage
    let background: Color
    var body: some View {
        ZStack {
            background
            Image(nsImage: image).resizable().interpolation(.medium).scaledToFit()
        }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8))
        .overlay(alignment: .topTrailing) {
            Image(systemName: "camera.fill").font(.system(size: 9)).foregroundColor(.adlDim)
                .padding(5).help("Imagem estática: clique no cabeçalho para ativar")
        }
    }
}
