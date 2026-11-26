import SwiftUI
import AppKit

/// Um cabo já resolvido em coordenadas de tela, com os ids curtos dos terminais nas pontas.
struct CableSeg: Identifiable, Equatable {
    let id: UUID
    let a: CGRect
    let b: CGRect
    let fromShort: String?
    let toShort: String?
}

/// Geometria do cabo: curva da porta (canto superior direito) de `a` até a borda esquerda de `b`.
enum CableGeometry {
    static func ends(_ a: CGRect, _ b: CGRect) -> (CGPoint, CGPoint, CGPoint, CGPoint) {
        let s = CGPoint(x: a.maxX, y: a.minY + 8)
        let e = CGPoint(x: b.minX, y: b.minY + 8)
        let dx = max(60, abs(e.x - s.x) / 2)
        return (s, CGPoint(x: s.x + dx, y: s.y), CGPoint(x: e.x - dx, y: e.y), e)
    }

    static func path(_ a: CGRect, _ b: CGRect) -> Path {
        let (s, c1, c2, e) = ends(a, b)
        var p = Path()
        p.move(to: s)
        p.addCurve(to: e, control1: c1, control2: c2)
        return p
    }

    /// Ponto da curva em t ∈ [0, 1] (Bézier cúbica).
    static func point(_ a: CGRect, _ b: CGRect, t: CGFloat) -> CGPoint {
        let (p0, p1, p2, p3) = ends(a, b)
        let u = 1 - t
        let w0 = u * u * u, w1 = 3 * u * u * t, w2 = 3 * u * t * t, w3 = t * t * t
        return CGPoint(x: w0 * p0.x + w1 * p1.x + w2 * p2.x + w3 * p3.x,
                       y: w0 * p0.y + w1 * p1.y + w2 * p2.y + w3 * p3.y)
    }
}

/// Pulsos ativos por cabo. Fica fora do CanvasView para que eventos do barramento só redesenhem os cabos.
@MainActor
final class CablePulses: ObservableObject {
    struct Pulse: Equatable { let start: Date; let forward: Bool }
    static let duration: TimeInterval = 1.6

    @Published private(set) var active: [UUID: Pulse] = [:]
    private var seen = Date()   // eventos de antes da view aparecer não animam

    func resetClock() { seen = Date() }

    func ingest(_ events: [AgentEvent], cables: [CableSeg]) {
        // Só o que chegou depois do último evento visto (o histórico cresce no fim).
        let fresh = events.reversed().prefix { $0.date > seen }
        guard let newest = fresh.first?.date else { return }
        seen = newest
        for ev in fresh where ev.kind == .delegated || ev.kind == .contextRead {
            guard let peer = ev.peer else { continue }
            for c in cables {
                let forward: Bool
                if c.fromShort == ev.terminal && c.toShort == peer { forward = true }
                else if c.toShort == ev.terminal && c.fromShort == peer { forward = false }
                else { continue }
                fire(c.id, forward: forward)
            }
        }
    }

    private func fire(_ id: UUID, forward: Bool) {
        let p = Pulse(start: Date(), forward: forward)
        active[id] = p
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration + 0.05) { [weak self] in
            if self?.active[id] == p { self?.active[id] = nil }
        }
    }
}

/// Camada de cabos: traço tracejado, brilho dourado e pulsos de quem agiu até o outro.
struct CableLayer: View {
    let cables: [CableSeg]
    let preview: (CGPoint, CGPoint)?   // cabo sendo puxado agora
    @StateObject private var pulses = CablePulses()

    var body: some View {
        Group {
            if pulses.active.isEmpty {
                Canvas { ctx, _ in draw(&ctx, now: Date()) }
            } else {
                TimelineView(.animation) { tl in
                    Canvas { ctx, _ in draw(&ctx, now: tl.date) }
                }
            }
        }
        .allowsHitTesting(false)
        .onAppear { pulses.resetClock() }
        .onReceive(AgentEventBus.shared.$recent) { pulses.ingest($0, cables: cables) }
    }

    private func draw(_ ctx: inout GraphicsContext, now: Date) {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for c in cables {
            let path = CableGeometry.path(c.a, c.b)
            ctx.stroke(path, with: .color(.adlGold), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 5]))
            guard let p = pulses.active[c.id] else { continue }
            let prog = min(1, max(0, now.timeIntervalSince(p.start) / CablePulses.duration))
            let glow = sin(.pi * prog)   // sobe e desce
            ctx.drawLayer { l in
                l.addFilter(.blur(radius: 5))
                l.stroke(path, with: .color(.adlGold.opacity(0.8 * glow)), style: StrokeStyle(lineWidth: 7, lineCap: .round))
            }
            ctx.stroke(path, with: .color(.adlGold.opacity(glow)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            if reduce { continue }
            // 3 pulsos escalonados correndo pelo cabo
            for k in 0..<3 {
                let t = prog * 1.5 - Double(k) * 0.25
                guard t >= 0, t <= 1 else { continue }
                let pt = CableGeometry.point(c.a, c.b, t: CGFloat(p.forward ? t : 1 - t))
                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 5, y: pt.y - 5, width: 10, height: 10)),
                         with: .color(.adlGold.opacity(0.45)))
                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 2.5, y: pt.y - 2.5, width: 5, height: 5)),
                         with: .color(.adlWarmWhite))
            }
        }
        if let (s, e) = preview {
            var p = Path(); p.move(to: s); p.addLine(to: e)
            ctx.stroke(p, with: .color(.adlTerracotta), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }
}

/// Posição do mouse no canvas, fora do estado do CanvasView (mover o mouse não redesenha os nós).
final class CanvasHover: ObservableObject {
    @Published var point: CGPoint? = nil
}

/// Tesouras no meio dos cabos: só aparecem com o mouse perto. Clique corta o cabo.
struct CableCutters: View {
    @ObservedObject var hover: CanvasHover
    let cables: [CableSeg]
    let cut: (UUID) -> Void

    var body: some View {
        ForEach(cables) { c in
            let mid = CableGeometry.point(c.a, c.b, t: 0.5)
            if let h = hover.point, hypot(h.x - mid.x, h.y - mid.y) < 28 {
                Button { cut(c.id) } label: {
                    Image(systemName: "scissors")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.adlWarmWhite)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.adlTerracotta))
                        .overlay(Circle().stroke(Color.adlGold, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .position(mid)
                .help("Cortar cabo")
            }
        }
    }
}
