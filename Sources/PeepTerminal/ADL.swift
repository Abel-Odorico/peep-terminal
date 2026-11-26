import SwiftUI
import AppKit

/// Abel Design Language — tokens de cor e tipografia.
enum ADL {
    // Paleta principal
    static let deepBlue  : UInt32 = 0x0B1F3B   // azul profundo
    static let teal      : UInt32 = 0x0A4D5C   // petróleo
    static let terracotta: UInt32 = 0xB85C4E   // ações
    static let gold      : UInt32 = 0xC9A961   // dourado fosco (assinatura)
    static let warmWhite : UInt32 = 0xFAF8F5   // branco quente
    static let sand      : UInt32 = 0xD4C4B0   // areia
    // Apoio
    static let charcoal  : UInt32 = 0x2D3436
    static let olive     : UInt32 = 0x7A8B7F
    static let burgundy  : UInt32 = 0x6B2E3E

    // Derivados de superfície (modo escuro)
    static let surfaceDark   : UInt32 = 0x102847
    static let surfaceDark2  : UInt32 = 0x16335A
    static let lineDark      : UInt32 = 0x23406A
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
    // Cada token resolve pelo tema ativo (Theme/AppTheme.swift); no ADL Clássico, o valor de sempre.
    static let adlBlue = themed(\.canvas, ADL.deepBlue)
    static let adlTeal = Color(hex: ADL.teal)
    static let adlTerracotta = themed(\.accent, ADL.terracotta)
    static let adlGold = themed(\.signature, ADL.gold)
    static let adlWarmWhite = themed(\.onAccent, ADL.warmWhite)
    static let adlSand = themed(\.muted, ADL.sand)
    static let adlSurface = themed(\.panel, ADL.surfaceDark)
    static let adlSurface2 = themed(\.panel2, ADL.surfaceDark2)
    static let adlLine = themed(\.stroke, ADL.lineDark)

    static func themed(_ key: KeyPath<AppTheme.Palette, UInt32>, _ classic: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { _ in NSColor(hex: ThemeStore.current.palette?[keyPath: key] ?? classic) })
    }
}

/// Manrope para títulos, Inter para texto. Se as fontes não estiverem instaladas,
/// o macOS cai automaticamente na fonte do sistema.
enum ADLFont {
    static func title(_ size: CGFloat) -> Font { .custom("Manrope", size: size).weight(.bold) }
    static func heading(_ size: CGFloat) -> Font { .custom("Manrope", size: size).weight(.semibold) }
    static func body(_ size: CGFloat = 13) -> Font { .custom("Inter", size: size) }
    static func label(_ size: CGFloat = 11) -> Font { .custom("Inter", size: size).weight(.semibold) }
}

/// Marca do app: o olho com o prompt ">_" (brand kit) sobre o azul do tema. Sem o recurso, cai no monograma "AD".
struct MonogramView: View {
    var size: CGFloat = 28
    static let symbol: NSImage? = Brand.image("symbol-gold")

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color.adlBlue)
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .stroke(Color.adlGold.opacity(0.35), lineWidth: 1)
            if let img = Self.symbol {
                Image(nsImage: img).resizable().interpolation(.high).scaledToFit().padding(size * 0.12)
            } else {
                Text("AD")
                    .font(.custom("Manrope", size: size * 0.42).weight(.heavy))
                    .foregroundColor(.adlGold)
                VStack { Spacer(); Rectangle().fill(Color.adlTerracotta).frame(width: size * 0.5, height: 2) }
                    .padding(.bottom, size * 0.14)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Artes da marca em Resources/brand (do Peep_Terminal_Brand_Kit).
enum Brand {
    static func url(_ name: String, _ ext: String = "png") -> URL? {
        Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Resources/brand")
    }
    static func image(_ name: String) -> NSImage? { url(name).flatMap(NSImage.init(contentsOf:)) }
}

/// Botão de ação padrão (rótulo curto, terracota).
struct ADLButtonStyle: ButtonStyle {
    var prominent = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ADLFont.label(12))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(prominent ? Color.adlTerracotta : Color.adlSurface2)
            // Secundário usa o texto do tema: no Papel, branco sobre bege ficava ilegível (visto na validação).
            .foregroundColor(prominent ? .adlWarmWhite : .adlText)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.2), value: configuration.isPressed)
    }
}

// MARK: Tokens adaptativos (claro/escuro)
extension NSColor {
    static func adaptive(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        }
    }
}

extension NSColor {
    /// Cor do tema ativo; no ADL Clássico, adaptativa claro/escuro como antes.
    static func themedAdaptive(_ key: KeyPath<AppTheme.Palette, UInt32>, light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            if let p = ThemeStore.current.palette { return NSColor(hex: p[keyPath: key]) }
            return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        }
    }
}

extension Color {
    static let adlBG     = Color(nsColor: .themedAdaptive(\.bg, light: ADL.warmWhite, dark: ADL.deepBlue))
    static let adlPanel  = Color(nsColor: .themedAdaptive(\.panel, light: 0xF1ECE4, dark: ADL.surfaceDark))
    static let adlPanel2 = Color(nsColor: .themedAdaptive(\.panel2, light: 0xE7DFD3, dark: ADL.surfaceDark2))
    static let adlStroke = Color(nsColor: .themedAdaptive(\.stroke, light: 0xD9CDBD, dark: ADL.lineDark))
    static let adlText   = Color(nsColor: .themedAdaptive(\.text, light: ADL.charcoal, dark: ADL.warmWhite))
    static let adlDim    = Color(nsColor: .themedAdaptive(\.dim, light: 0x636E72, dark: 0x9FB0C8))
}

/// Rótulo de seção numerado ("01 Workspaces"), como no manual da marca.
struct SectionLabel: View {
    let number: String
    let title: String
    var body: some View {
        HStack(spacing: 6) {
            Text(number).font(ADLFont.label(10)).foregroundColor(.adlGold)
            Text(title.uppercased()).font(ADLFont.label(10)).tracking(1.2).foregroundColor(.adlDim)
        }
    }
}
