import SwiftUI
import AppKit

/// Tema da interface inteira: superfícies, texto, ação, assinatura e o esquema de terminal que combina.
/// "ADL Clássico" (sem paleta) segue o claro/escuro do sistema; os outros têm cara própria e modo fixo.
struct AppTheme: Identifiable, Hashable {
    struct Palette: Hashable {
        var bg: UInt32          // fundo da janela e do terminal
        var panel: UInt32       // barras e cabeçalhos
        var panel2: UInt32      // seleção, blocos de ícone, botões secundários
        var stroke: UInt32      // linhas e bordas
        var text: UInt32
        var dim: UInt32         // texto secundário
        var accent: UInt32      // ações (botão principal, seleção forte)
        var onAccent: UInt32    // texto sobre a ação
        var signature: UInt32   // detalhe da marca (números de seção, cabos, ícones ativos)
        var muted: UInt32       // apoio (selos, papéis)
        var canvas: UInt32      // fundo do canvas infinito
    }

    let id: String
    let name: String
    let tagline: String
    let terminalID: String
    let isDark: Bool?           // nil = segue o sistema (ADL Clássico)
    let palette: Palette?       // nil = tokens adaptativos ADL de sempre
    let preview: Palette        // cores usadas no cartão de escolha

    static let classic = AppTheme(
        id: "adl", name: "ADL Clássico", tagline: "Azul profundo, dourado e terracota. Segue o claro/escuro do Mac.",
        terminalID: "adl-dark", isDark: nil, palette: nil,
        preview: Palette(bg: ADL.deepBlue, panel: ADL.surfaceDark, panel2: ADL.surfaceDark2, stroke: ADL.lineDark,
                         text: ADL.warmWhite, dim: 0x9FB0C8, accent: ADL.terracotta, onAccent: ADL.warmWhite,
                         signature: ADL.gold, muted: ADL.sand, canvas: ADL.deepBlue))

    /// Noite de estúdio: preto quente, dourado escovado e texto marfim. Calmo para sessões longas.
    static let noir = AppTheme(
        id: "noir", name: "Meia-noite", tagline: "Preto quente com dourado escovado. Foco total, zero ruído.",
        terminalID: "noir", isDark: true,
        palette: Palette(bg: 0x0E0F13, panel: 0x15171D, panel2: 0x1E2129, stroke: 0x2B2F3A, text: 0xF2EEE6,
                         dim: 0x9C978C, accent: 0xD4A24C, onAccent: 0x17130A, signature: 0xE8C77A,
                         muted: 0xB9AF9D, canvas: 0x0A0B0E),
        preview: Palette(bg: 0x0E0F13, panel: 0x15171D, panel2: 0x1E2129, stroke: 0x2B2F3A, text: 0xF2EEE6,
                         dim: 0x9C978C, accent: 0xD4A24C, onAccent: 0x17130A, signature: 0xE8C77A,
                         muted: 0xB9AF9D, canvas: 0x0A0B0E))

    /// Céu polar: grafite azulado, violeta elétrico nas ações e verde-água nos detalhes.
    static let aurora = AppTheme(
        id: "aurora", name: "Aurora", tagline: "Grafite azulado com violeta elétrico e brilho verde-água.",
        terminalID: "aurora", isDark: true,
        palette: Palette(bg: 0x0F1420, panel: 0x151B2A, panel2: 0x1D2538, stroke: 0x29344E, text: 0xE6ECFF,
                         dim: 0x8D98B6, accent: 0x7A5CFA, onAccent: 0xFFFFFF, signature: 0x3DD9C4,
                         muted: 0xA9B6D8, canvas: 0x0A0E18),
        preview: Palette(bg: 0x0F1420, panel: 0x151B2A, panel2: 0x1D2538, stroke: 0x29344E, text: 0xE6ECFF,
                         dim: 0x8D98B6, accent: 0x7A5CFA, onAccent: 0xFFFFFF, signature: 0x3DD9C4,
                         muted: 0xA9B6D8, canvas: 0x0A0E18))

    /// Mata atlântica à noite: verde-musgo profundo, cobre nas ações e ouro-velho nos detalhes.
    static let musgo = AppTheme(
        id: "musgo", name: "Musgo", tagline: "Verde de floresta com cobre e ouro-velho. Orgânico e sereno.",
        terminalID: "musgo", isDark: true,
        palette: Palette(bg: 0x101915, panel: 0x16211C, panel2: 0x1E2C25, stroke: 0x2C3F35, text: 0xEAF0E5,
                         dim: 0x93A597, accent: 0xB8672F, onAccent: 0xFFF8F0, signature: 0xD9B26F,
                         muted: 0xB7C5AE, canvas: 0x0B130F),
        preview: Palette(bg: 0x101915, panel: 0x16211C, panel2: 0x1E2C25, stroke: 0x2C3F35, text: 0xEAF0E5,
                         dim: 0x93A597, accent: 0xB8672F, onAccent: 0xFFF8F0, signature: 0xD9B26F,
                         muted: 0xB7C5AE, canvas: 0x0B130F))

    /// Caderno de desenho: papel creme, tinta azul-marinho e vermelhão nas ações. Para trabalhar de dia.
    static let papel = AppTheme(
        id: "papel", name: "Papel", tagline: "Papel creme, tinta azul e vermelhão. Claro e editorial.",
        terminalID: "papel", isDark: false,
        palette: Palette(bg: 0xF6F1E7, panel: 0xEDE6D8, panel2: 0xE2D9C6, stroke: 0xD2C6AF, text: 0x1F2430,
                         dim: 0x6A6457, accent: 0xC23B24, onAccent: 0xFFFFFF, signature: 0x24508F,
                         muted: 0x8A7F6D, canvas: 0xF1EBDD),
        preview: Palette(bg: 0xF6F1E7, panel: 0xEDE6D8, panel2: 0xE2D9C6, stroke: 0xD2C6AF, text: 0x1F2430,
                         dim: 0x6A6457, accent: 0xC23B24, onAccent: 0xFFFFFF, signature: 0x24508F,
                         muted: 0x8A7F6D, canvas: 0xF1EBDD))

    static let all: [AppTheme] = [classic, noir, aurora, musgo, papel]
    static func theme(id: String) -> AppTheme { all.first { $0.id == id } ?? classic }
}

/// Tema ativo. Leitura síncrona para os provedores de cor (chamados na hora de desenhar).
enum ThemeStore {
    private static let key = "uiThemeID"
    nonisolated(unsafe) private(set) static var current = AppTheme.theme(id: UserDefaults.standard.string(forKey: key) ?? "adl")

    static func set(_ id: String) {
        current = AppTheme.theme(id: id)
        UserDefaults.standard.set(current.id, forKey: key)
    }
}

/// Avisa a interface quando o tema muda (a raiz recria as views e as cores dinâmicas se resolvem de novo).
@MainActor
final class ThemeCenter: ObservableObject {
    static let shared = ThemeCenter()
    @Published private(set) var themeID = ThemeStore.current.id

    func apply(_ theme: AppTheme, state: AppState) {
        ThemeStore.set(theme.id)
        themeID = theme.id
        // O terminal acompanha o tema: esquema combinando, aplicado em todos os abertos.
        state.settings.themeID = theme.terminalID
        if let dark = theme.isDark { state.settings.appearance = dark ? "dark" : "light" }
        NSApp.appearance = theme.isDark.map { NSAppearance(named: $0 ? .darkAqua : .aqua)! }
        state.applyAppearanceToAll()
    }
}
