import AppKit
import SwiftTerm

/// Esquemas de cores do terminal. O primeiro é a identidade ADL.
struct TerminalTheme: Identifiable, Hashable {
    let id: String
    let name: String
    let background: UInt32
    let foreground: UInt32
    let cursor: UInt32
    let ansi: [UInt32]   // 16 cores: 8 normais + 8 brilhantes

    func apply(to view: TerminalView) {
        view.nativeBackgroundColor = NSColor(hex: background)
        view.nativeForegroundColor = NSColor(hex: foreground)
        view.caretColor = NSColor(hex: cursor)
        view.installColors(ansi.map { SwiftTerm.Color(hex: $0) })
    }

    static let all: [TerminalTheme] = [adlDark, adlLight, noir, aurora, musgo, papel, nord, tokyoNight, dracula, gruvbox, solarizedDark, catppuccin]
    static func theme(id: String) -> TerminalTheme { all.first { $0.id == id } ?? adlDark }

    static let adlDark = TerminalTheme(
        id: "adl-dark", name: "ADL Escuro",
        background: 0x0B1F3B, foreground: 0xFAF8F5, cursor: 0xC9A961,
        ansi: [0x16304F, 0xB85C4E, 0x7FA38A, 0xC9A961, 0x4D8FA3, 0xA8546A, 0x3FA7B5, 0xD4C4B0,
               0x2B4A73, 0xD2796A, 0x9BC3A6, 0xE0C98A, 0x6FB0C4, 0xC87A8E, 0x62C4D1, 0xFAF8F5])

    static let adlLight = TerminalTheme(
        id: "adl-light", name: "ADL Claro",
        background: 0xFAF8F5, foreground: 0x2D3436, cursor: 0xB85C4E,
        ansi: [0x2D3436, 0xB85C4E, 0x5E7A66, 0x9A7B2F, 0x0A4D5C, 0x6B2E3E, 0x2A7F8F, 0xD4C4B0,
               0x636E72, 0xCF7767, 0x7A8B7F, 0xC9A961, 0x2B6F80, 0x8C4458, 0x3FA7B5, 0xFAF8F5])

    // Esquemas dos temas do app (Theme/AppTheme.swift): mesmo fundo da interface, ANSI afinado ao clima.
    static let noir = TerminalTheme(
        id: "noir", name: "Meia-noite",
        background: 0x0E0F13, foreground: 0xEDE7DA, cursor: 0xE8C77A,
        ansi: [0x1A1C22, 0xD0675A, 0x8DB07A, 0xE0B15C, 0x6F95C9, 0xB98BC2, 0x6CB8B0, 0xD8D1C3,
               0x3A3D47, 0xE6826F, 0xA7C893, 0xF0CB7F, 0x8DB0DE, 0xD0A6D6, 0x8ED2C8, 0xF7F2E8])

    static let aurora = TerminalTheme(
        id: "aurora", name: "Aurora",
        background: 0x0F1420, foreground: 0xDCE3FA, cursor: 0x3DD9C4,
        ansi: [0x1B2233, 0xFF6B8B, 0x5FE3A1, 0xF5C76B, 0x7AA7FF, 0xA88BFF, 0x3DD9C4, 0xC6CEE8,
               0x3A4562, 0xFF8FA6, 0x86F0BA, 0xFFDA8E, 0x9FC0FF, 0xC2ABFF, 0x6FE9D8, 0xF2F5FF])

    static let musgo = TerminalTheme(
        id: "musgo", name: "Musgo",
        background: 0x101915, foreground: 0xE2EADC, cursor: 0xD9B26F,
        ansi: [0x1A2621, 0xD06A4E, 0x8FBF7F, 0xD9B26F, 0x6E9DA8, 0xB2839A, 0x6FB3A0, 0xCBD5C3,
               0x34473D, 0xE48A6E, 0xABD69B, 0xEACB8E, 0x8DB8C2, 0xC9A0B4, 0x8FCBB9, 0xF2F6EE])

    static let papel = TerminalTheme(
        id: "papel", name: "Papel",
        background: 0xF6F1E7, foreground: 0x1F2430, cursor: 0xC23B24,
        ansi: [0x1F2430, 0xC23B24, 0x3E7A3A, 0x9A6A12, 0x24508F, 0x8A3A73, 0x1F7A80, 0xD9D0BE,
               0x6A6457, 0xD8553C, 0x55934F, 0xB8861F, 0x3A6DB5, 0xA6528C, 0x2E959C, 0xFFFFFF])

    static let nord = TerminalTheme(
        id: "nord", name: "Nord",
        background: 0x2E3440, foreground: 0xD8DEE9, cursor: 0xD8DEE9,
        ansi: [0x3B4252, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x88C0D0, 0xE5E9F0,
               0x4C566A, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x8FBCBB, 0xECEFF4])

    static let tokyoNight = TerminalTheme(
        id: "tokyo-night", name: "Tokyo Night",
        background: 0x1A1B26, foreground: 0xC0CAF5, cursor: 0xC0CAF5,
        ansi: [0x15161E, 0xF7768E, 0x9ECE6A, 0xE0AF68, 0x7AA2F7, 0xBB9AF7, 0x7DCFFF, 0xA9B1D6,
               0x414868, 0xF7768E, 0x9ECE6A, 0xE0AF68, 0x7AA2F7, 0xBB9AF7, 0x7DCFFF, 0xC0CAF5])

    static let dracula = TerminalTheme(
        id: "dracula", name: "Dracula",
        background: 0x282A36, foreground: 0xF8F8F2, cursor: 0xF8F8F2,
        ansi: [0x21222C, 0xFF5555, 0x50FA7B, 0xF1FA8C, 0xBD93F9, 0xFF79C6, 0x8BE9FD, 0xF8F8F2,
               0x6272A4, 0xFF6E6E, 0x69FF94, 0xFFFFA5, 0xD6ACFF, 0xFF92DF, 0xA4FFFF, 0xFFFFFF])

    static let gruvbox = TerminalTheme(
        id: "gruvbox", name: "Gruvbox Dark",
        background: 0x282828, foreground: 0xEBDBB2, cursor: 0xEBDBB2,
        ansi: [0x282828, 0xCC241D, 0x98971A, 0xD79921, 0x458588, 0xB16286, 0x689D6A, 0xA89984,
               0x928374, 0xFB4934, 0xB8BB26, 0xFABD2F, 0x83A598, 0xD3869B, 0x8EC07C, 0xEBDBB2])

    static let solarizedDark = TerminalTheme(
        id: "solarized-dark", name: "Solarized Dark",
        background: 0x002B36, foreground: 0x839496, cursor: 0x93A1A1,
        ansi: [0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5,
               0x002B36, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0xFDF6E3])

    static let catppuccin = TerminalTheme(
        id: "catppuccin", name: "Catppuccin Mocha",
        background: 0x1E1E2E, foreground: 0xCDD6F4, cursor: 0xF5E0DC,
        ansi: [0x45475A, 0xF38BA8, 0xA6E3A1, 0xF9E2AF, 0x89B4FA, 0xF5C2E7, 0x94E2D5, 0xBAC2DE,
               0x585B70, 0xF38BA8, 0xA6E3A1, 0xF9E2AF, 0x89B4FA, 0xF5C2E7, 0x94E2D5, 0xA6ADC8])
}

extension SwiftTerm.Color {
    convenience init(hex: UInt32) {
        self.init(red: UInt16((hex >> 16) & 0xFF) * 257,
                  green: UInt16((hex >> 8) & 0xFF) * 257,
                  blue: UInt16(hex & 0xFF) * 257)
    }
}
