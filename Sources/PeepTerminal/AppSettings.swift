import SwiftUI

/// Preferências persistidas em UserDefaults. As chaves de API ficam no Keychain (ver Keychain.swift).
final class AppSettings: ObservableObject {
    private let d = UserDefaults.standard

    @Published var themeID: String { didSet { d.set(themeID, forKey: "themeID") } }
    @Published var fontName: String { didSet { d.set(fontName, forKey: "fontName") } }
    @Published var fontSize: Double { didSet { d.set(fontSize, forKey: "fontSize") } }
    @Published var appearance: String { didSet { d.set(appearance, forKey: "appearance") } } // system | light | dark
    @Published var canvasGrid: String { didSet { d.set(canvasGrid, forKey: "canvasGrid") } } // auto | light | dark
    @Published var aiBaseURL: String { didSet { d.set(aiBaseURL, forKey: "aiBaseURL") } }
    @Published var aiModel: String { didSet { d.set(aiModel, forKey: "aiModel") } }
    @Published var imageModel: String { didSet { d.set(imageModel, forKey: "imageModel") } }
    @Published var whisperURL: String { didSet { d.set(whisperURL, forKey: "whisperURL") } }
    @Published var whisperModel: String { didSet { d.set(whisperModel, forKey: "whisperModel") } }
    /// Quem faz o ditado: "handy" (offline, app Handy) ou "whisper" (API própria, BYOK).
    @Published var voiceEngine: String { didSet { d.set(voiceEngine, forKey: "voiceEngine") } }
    /// Alertas de agente: marca da aba ("off" | "marcar" | "trocar"), som e duração mínima do turno para tocar.
    @Published var alertMode: String { didSet { d.set(alertMode, forKey: "alertMode") } }
    @Published var alertSound: Bool { didSet { d.set(alertSound, forKey: "alertSound") } }
    @Published var alertMinSeconds: Int { didSet { d.set(alertMinSeconds, forKey: "alertMinSeconds") } }
    /// Servidores de produção (um por linha ou separados por vírgula) que deixam o modo Automático mais cauteloso.
    @Published var dangerHosts: String { didSet { d.set(dangerHosts, forKey: "dangerHosts") } }
    @Published var remoteEnabled: Bool { didSet { d.set(remoteEnabled, forKey: "remoteEnabled") } }
    static let defaultRemotePort = 47218   // alta e fora da faixa efêmera (49152+), rara em uso
    @Published var remotePort: Int { didSet { d.set(remotePort, forKey: "remotePort") } }
    // Orquestração: modelo do planner ("" = aiModel), escolha automática de modelo e mapa nível→modelo por CLI (JSON).
    @Published var orchestrationModel: String { didSet { d.set(orchestrationModel, forKey: "orchestrationModel") } }
    @Published var autoModel: Bool { didSet { d.set(autoModel, forKey: "autoModel") } }
    @Published var tierModelsJSON: String { didSet { d.set(tierModelsJSON, forKey: "tierModelsJSON") } }
    // Terminal: linhas de histórico (scrollback) e multiplicador da rolagem do mouse/trackpad.
    @Published var scrollbackLines: Int { didSet { d.set(scrollbackLines, forKey: "scrollbackLines") } }
    @Published var scrollSensitivity: Double { didSet { d.set(scrollSensitivity, forKey: "scrollSensitivity") } }

    // Sessões persistentes (tmux) e pastas recentes para o diálogo de novo terminal.
    @Published var tmuxEnabled: Bool { didSet { d.set(tmuxEnabled, forKey: "tmuxEnabled") } }
    @Published var tmuxMouse: Bool { didSet { d.set(tmuxMouse, forKey: "tmuxMouse") } }
    /// Para onde vão os links do terminal: "app" (navegador do Peep), "system" ou o bundle id de um navegador.
    @Published var linkTarget: String { didSet { d.set(linkTarget, forKey: "linkTarget") } }
    @Published var recentFolders: [String] { didSet { d.set(recentFolders, forKey: "recentFolders") } }
    // Custos dos projetos: acompanhamento global ou por raiz Git + mensalidades para rateio proporcional.
    @Published var monitorAllProjectCosts: Bool { didSet { d.set(monitorAllProjectCosts, forKey: "monitorAllProjectCosts") } }
    @Published var monitoredProjects: [String] { didSet { d.set(monitoredProjects, forKey: "monitoredProjects") } }
    @Published var claudePlanFee: Double { didSet { d.set(claudePlanFee, forKey: "claudePlanFee") } }
    @Published var codexPlanFee: Double { didSet { d.set(codexPlanFee, forKey: "codexPlanFee") } }
    @Published var geminiPlanFee: Double { didSet { d.set(geminiPlanFee, forKey: "geminiPlanFee") } }

    init() {
        tmuxEnabled = d.object(forKey: "tmuxEnabled") as? Bool ?? true
        tmuxMouse = d.bool(forKey: "tmuxMouse")
        linkTarget = d.string(forKey: "linkTarget") ?? "app"
        recentFolders = d.stringArray(forKey: "recentFolders") ?? []
        monitorAllProjectCosts = d.object(forKey: "monitorAllProjectCosts") as? Bool ?? true
        monitoredProjects = d.stringArray(forKey: "monitoredProjects") ?? []
        claudePlanFee = d.double(forKey: "claudePlanFee")
        codexPlanFee = d.double(forKey: "codexPlanFee")
        geminiPlanFee = d.double(forKey: "geminiPlanFee")
        themeID = d.string(forKey: "themeID") ?? "adl-dark"
        fontName = d.string(forKey: "fontName") ?? "JetBrains Mono"
        fontSize = d.object(forKey: "fontSize") as? Double ?? 13
        appearance = d.string(forKey: "appearance") ?? "dark"
        canvasGrid = d.string(forKey: "canvasGrid") ?? "auto"
        aiBaseURL = d.string(forKey: "aiBaseURL") ?? "https://api.openai.com/v1"
        aiModel = d.string(forKey: "aiModel") ?? "gpt-4o-mini"
        imageModel = d.string(forKey: "imageModel") ?? "gpt-image-1"
        whisperURL = d.string(forKey: "whisperURL") ?? "https://api.groq.com/openai/v1"
        whisperModel = d.string(forKey: "whisperModel") ?? "whisper-large-v3-turbo"
        voiceEngine = d.string(forKey: "voiceEngine") ?? (HandyBridge.isInstalled ? "handy" : "whisper")
        alertMode = d.string(forKey: "alertMode") ?? "marcar"
        alertSound = d.object(forKey: "alertSound") as? Bool ?? true
        alertMinSeconds = min(max(d.object(forKey: "alertMinSeconds") as? Int ?? 10, 0), 600)
        dangerHosts = d.string(forKey: "dangerHosts") ?? ""
        remoteEnabled = d.bool(forKey: "remoteEnabled")
        // 8765 era o padrão antigo e colide com servidores de desenvolvimento (Python, etc.): migra para uma porta incomum.
        let savedPort = d.object(forKey: "remotePort") as? Int
        remotePort = (savedPort == nil || savedPort == 8765) ? Self.defaultRemotePort : savedPort!
        orchestrationModel = d.string(forKey: "orchestrationModel") ?? ""
        autoModel = d.bool(forKey: "autoModel")
        tierModelsJSON = d.string(forKey: "tierModelsJSON") ?? Self.defaultTierModels
        scrollbackLines = min(max(d.object(forKey: "scrollbackLines") as? Int ?? 10_000, Self.scrollbackRange.lowerBound),
                              Self.scrollbackRange.upperBound)
        scrollSensitivity = min(max(d.object(forKey: "scrollSensitivity") as? Double ?? 1.0, Self.sensitivityRange.lowerBound),
                                Self.sensitivityRange.upperBound)
    }

    func addRecentFolder(_ path: String) {
        guard !path.isEmpty, path != NSHomeDirectory() else { return }
        recentFolders = Array(([path] + recentFolders.filter { $0 != path }).prefix(8))
    }

    func isCostMonitoringEnabled(forRoot root: String) -> Bool {
        monitorAllProjectCosts || monitoredProjects.contains(root)
    }

    func setCostMonitoring(_ on: Bool, forRoot root: String) {
        if on {
            if !monitoredProjects.contains(root) { monitoredProjects.append(root) }
        } else {
            monitoredProjects.removeAll { $0 == root }
        }
    }

    var theme: TerminalTheme { TerminalTheme.theme(id: themeID) }
    var colorScheme: ColorScheme? {
        switch appearance { case "light": return .light; case "dark": return .dark; default: return nil }
    }

    static let scrollbackRange = 5_000...250_000
    static let sensitivityRange = 0.25...2.0

    static let tiers = ["leve", "medio", "pesado"]
    /// "" = deixar a CLI usar o modelo padrão dela.
    static let defaultTierModels = #"{"claude":{"leve":"haiku","medio":"sonnet","pesado":"opus"},"codex":{"leve":"","medio":"","pesado":""},"gemini":{"leve":"","medio":"","pesado":""}}"#

    private var tierModels: [String: [String: String]] {
        get { (try? JSONDecoder().decode([String: [String: String]].self, from: Data(tierModelsJSON.utf8))) ?? [:] }
        set { if let data = try? JSONEncoder().encode(newValue) { tierModelsJSON = String(decoding: data, as: UTF8.self) } }
    }

    func tierModel(cli: LaunchCLI, tier: String) -> String { tierModels[cli.rawValue]?[tier] ?? "" }
    func setTierModel(_ model: String, cli: LaunchCLI, tier: String) {
        var m = tierModels; m[cli.rawValue, default: [:]][tier] = model; tierModels = m
    }

    static let monoFonts = ["JetBrains Mono", "Fira Code", "Hack", "Cascadia Code", "Source Code Pro",
                            "IBM Plex Mono", "Roboto Mono", "Ubuntu Mono", "Menlo", "SF Mono"]
}
