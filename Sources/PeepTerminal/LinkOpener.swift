import AppKit

/// Para onde vão os links clicados no terminal (⌘ + clique): navegador do app, padrão do macOS ou outro navegador instalado.
enum LinkOpener {
    struct Browser: Identifiable, Hashable {
        let id: String      // bundle id
        let name: String
        let url: URL
    }

    static let inApp = "app"
    static let systemDefault = "system"

    /// Navegadores instalados (todo app que sabe abrir https://).
    static func browsers() -> [Browser] {
        guard let probe = URL(string: "https://example.com") else { return [] }
        let me = Bundle.main.bundleIdentifier
        var seen = Set<String>(), out: [Browser] = []
        for app in NSWorkspace.shared.urlsForApplications(toOpen: probe) {
            guard let bundle = Bundle(url: app), let id = bundle.bundleIdentifier, id != me, seen.insert(id).inserted else { continue }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? app.deletingPathExtension().lastPathComponent
            out.append(Browser(id: id, name: name, url: app))
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func open(_ url: URL, in browser: Browser) {
        NSWorkspace.shared.open([url], withApplicationAt: browser.url, configuration: NSWorkspace.OpenConfiguration())
    }

    static func openDefault(_ url: URL) { NSWorkspace.shared.open(url) }

    /// Abre conforme a preferência. Devolve false se for para abrir no navegador do app (quem chama cuida disso).
    @discardableResult
    static func open(_ url: URL, target: String) -> Bool {
        switch target {
        case inApp: return false
        case systemDefault: openDefault(url); return true
        default:
            if let b = browsers().first(where: { $0.id == target }) { open(url, in: b) } else { openDefault(url) }
            return true
        }
    }
}
