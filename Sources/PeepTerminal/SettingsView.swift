import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var handyInstaller = HandyInstaller.shared
    @PState private var tmuxCount = 0
    @PState private var aiKey = Keychain.get(account: AIClient.aiKeyAccount) ?? ""
    @PState private var whisperKey = Keychain.get(account: AIClient.whisperKeyAccount) ?? ""

    var body: some View {
        TabView {
            appearance.tabItem { Label("Aparência", systemImage: "paintpalette") }
            terminal.tabItem { Label("Terminal", systemImage: "terminal") }
            ai.tabItem { Label("IA e voz", systemImage: "sparkles") }
            orchestration.tabItem { Label("Orquestração", systemImage: "person.3") }
            about.tabItem { Label("Sobre", systemImage: "info.circle") }
        }
        .frame(width: 560, height: 580)
    }

    private var appearance: some View {
        Form {
            Picker("Janela", selection: $settings.appearance) {
                Text("Sistema").tag("system"); Text("Claro").tag("light"); Text("Escuro").tag("dark")
            }.pickerStyle(.segmented)
            Picker("Esquema do terminal", selection: $settings.themeID) {
                ForEach(TerminalTheme.all) { Text($0.name).tag($0.id) }
            }
            Picker("Fonte", selection: $settings.fontName) {
                ForEach(AppSettings.monoFonts, id: \.self) { Text($0).tag($0) }
            }
            Stepper("Tamanho: \(Int(settings.fontSize)) pt", value: $settings.fontSize, in: 9...28)
            Picker("Grade do canvas", selection: $settings.canvasGrid) {
                Text("Automática").tag("auto"); Text("Clara").tag("light"); Text("Escura").tag("dark")
            }
            Text("Dica: instale as fontes Manrope e Inter (Google Fonts) para ver a tipografia completa da marca. Sem elas, o macOS usa a fonte do sistema.")
                .font(.caption).foregroundColor(.secondary)
        }.padding(20)
    }

    private var terminal: some View {
        Form {
            Section("Sessões persistentes (tmux)") {
                Toggle("Novos terminais rodam dentro do tmux", isOn: $settings.tmuxEnabled)
                    .disabled(!Tmux.isInstalled)
                if Tmux.isInstalled {
                    Text("Se o app fechar ou travar, as sessões continuam vivas num servidor tmux separado (-L peep) e o terminal reanexa ao reabrir. Fechar a aba encerra a sessão. Use Ctrl-B [ ou o scroll do mouse para rolar o histórico do tmux.")
                        .font(.caption).foregroundColor(.secondary)
                    HStack {
                        Text("Sessões ativas: \(tmuxCount)").font(.caption).foregroundColor(.secondary)
                        Spacer()
                        Button("Painel de sessões") { state.showTmuxCenter = true }
                        Button("Atualizar") { tmuxCount = Tmux.sessions().count }
                        Button("Remover órfãs") { state.cleanOrphanTmuxSessions(); tmuxCount = Tmux.sessions().count }
                    }
                } else {
                    HStack {
                        Text("O tmux não está instalado neste Mac.").font(.caption).foregroundColor(.secondary)
                        Spacer()
                        Button("Instalar tmux (Homebrew)") { state.installTmux() }
                    }
                }
            }
            Section("Alertas dos agentes") {
                Picker("Aba que precisa de você", selection: $settings.alertMode) {
                    Text("Desligado").tag("off")
                    Text("Só marcar em vermelho").tag("marcar")
                    Text("Marcar e trocar para ela").tag("trocar")
                }
                Toggle("Tocar um som", isOn: $settings.alertSound)
                Stepper("Som só se o turno durou \(settings.alertMinSeconds) s ou mais",
                        value: $settings.alertMinSeconds, in: 0...600, step: 5)
                HStack {
                    Text("Vale para o Claude Code (por hooks): ao terminar uma resposta ou pedir permissão. A troca automática só acontece com você parado há \(Int(AlertCenter.idleSeconds)) s, e nunca no meio da digitação. Codex e Gemini não enviam esses avisos.")
                        .font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Button("Testar som") { AlertCenter.shared.test() }
                }
            }
            Section("Modo Automático dos agentes") {
                TextField("Servidores de produção (separe por vírgula)", text: $settings.dangerHosts)
                Text("Clique direito na aba → Modo de execução → Automático. O agente Claude passa a ter aprovadas sozinhas as ações seguras e o Peep pergunta (no Peep Office e no terminal) sobre: SQL sem WHERE ou DROP, rm -rf em pasta raiz ou home, docker rm/volume rm, git push --force ou com segredo, git reset --hard, sudo, baixar e executar script, editar .env, chaves SSH ou arquivos do sistema, e ações em servidores listados acima.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("Links (⌘ + clique no terminal)") {
                Picker("Abrir em", selection: $settings.linkTarget) {
                    Text("Navegador do Peep Terminal").tag(LinkOpener.inApp)
                    Text("Navegador padrão do macOS").tag(LinkOpener.systemDefault)
                    ForEach(LinkOpener.browsers()) { Text($0.name).tag($0.id) }
                }
            }
            Section("Histórico (scrollback)") {
                Slider(value: Binding(get: { Double(settings.scrollbackLines) },
                                      set: { settings.scrollbackLines = Int($0) }),
                       in: Double(AppSettings.scrollbackRange.lowerBound)...Double(AppSettings.scrollbackRange.upperBound),
                       step: 5_000) {
                    Text("Linhas guardadas")
                } minimumValueLabel: { Text("5 mil") } maximumValueLabel: { Text("250 mil") }
                Text("\(settings.scrollbackLines.formatted()) linhas por terminal. Mais histórico usa mais memória; ao diminuir, as linhas mais antigas são descartadas.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("Rolagem") {
                Slider(value: $settings.scrollSensitivity, in: AppSettings.sensitivityRange, step: 0.05) {
                    Text("Sensibilidade")
                } minimumValueLabel: { Text("25%") } maximumValueLabel: { Text("200%") }
                HStack {
                    Text("\(Int((settings.scrollSensitivity * 100).rounded()))% da velocidade do sistema (mouse e trackpad).")
                        .font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Button("Padrão") { settings.scrollSensitivity = 1.0 }
                }
            }
            Text("Vale para todos os terminais na hora, inclusive os já abertos.")
                .font(.caption).foregroundColor(.secondary)
        }.padding(20)
    }

    private var ai: some View {
        Form {
            Section("Provedor de chat e imagens (compatível com OpenAI)") {
                TextField("URL base", text: $settings.aiBaseURL)
                TextField("Modelo de chat", text: $settings.aiModel)
                TextField("Modelo de imagem", text: $settings.imageModel)
                SecureField("Chave de API", text: $aiKey)
                Button("Salvar chave no Keychain") { Keychain.set(aiKey, account: AIClient.aiKeyAccount); state.flash("Chave de IA salva") }
            }
            Section("Ditado") {
                Picker("Motor do ditado", selection: $settings.voiceEngine) {
                    Text("Handy (offline)").tag("handy")
                    Text("Whisper (API)").tag("whisper")
                }
                if settings.voiceEngine == "handy" {
                    if HandyBridge.isInstalled {
                        Text("Handy encontrado\(HandyBridge.isRunning ? " e aberto" : " (abre ao ditar)"). O microfone do Peep liga e desliga a gravação; o texto cola no terminal ativo. Para o texto ficar na área de transferência, ajuste isso nos Ajustes do Handy.")
                            .font(.caption).foregroundColor(.secondary)
                    } else {
                        HStack {
                            Button(handyInstaller.isWorking ? "Instalando…" : "Instalar Handy") { handyInstaller.install() }
                                .disabled(handyInstaller.isWorking)
                            if handyInstaller.isWorking { ProgressView().controlSize(.small) }
                        }
                        switch handyInstaller.status {
                        case .working(let msg):
                            Text(msg).font(.caption).foregroundColor(.secondary)
                        case .failed(let msg):
                            Text(msg).font(.caption).foregroundColor(.red)
                        default:
                            Text("O Handy é gratuito (MIT), roda offline e é baixado da release oficial, com a assinatura do autor conferida. Depois de instalado, dê a ele as permissões de microfone e acessibilidade quando o macOS pedir; o Handy baixa o modelo de voz na primeira abertura.")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
            }
            Section("Voz (Whisper)") {
                TextField("URL base", text: $settings.whisperURL)
                TextField("Modelo", text: $settings.whisperModel)
                SecureField("Chave de API", text: $whisperKey)
                Button("Salvar chave no Keychain") { Keychain.set(whisperKey, account: AIClient.whisperKeyAccount); state.flash("Chave de voz salva") }
            }
            Section("Custos dos projetos") {
                Toggle("Monitorar custos em todos os projetos", isOn: $settings.monitorAllProjectCosts)
                HStack(spacing: 10) {
                    TextField("Claude (USD/mês)", value: $settings.claudePlanFee, format: .number)
                    TextField("Codex (USD/mês)", value: $settings.codexPlanFee, format: .number)
                    TextField("Gemini (USD/mês)", value: $settings.geminiPlanFee, format: .number)
                }
                Text("Informe a mensalidade atual para estimar o rateio de cada projeto por mês, proporcional aos tokens registrados neste Mac. Deixe 0 se não tiver assinatura.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Text("BYOK: as chaves ficam só no Keychain deste Mac e são enviadas apenas ao provedor que você configurou.")
                .font(.caption).foregroundColor(.secondary)
        }.padding(20)
    }

    private var orchestration: some View {
        Form {
            Section("Orquestração (planner do ▶)") {
                TextField("Modelo do planner (vazio = modelo de chat)", text: $settings.orchestrationModel)
                Toggle("Deixar o Peep escolher o modelo de cada agente pelo nível", isOn: $settings.autoModel)
            }
            Section("Modelo por nível (vazio = padrão da CLI)") {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                    GridRow {
                        Text("")
                        ForEach(AppSettings.tiers, id: \.self) { Text($0.capitalized).font(ADLFont.label(11)) }
                    }
                    ForEach([LaunchCLI.claude, .codex, .gemini]) { cli in
                        GridRow {
                            Text(cli.label).font(ADLFont.body(12))
                            ForEach(AppSettings.tiers, id: \.self) { tier in
                                TextField("padrão", text: Binding(get: { settings.tierModel(cli: cli, tier: tier) },
                                                                  set: { settings.setTierModel($0, cli: cli, tier: tier) }))
                                    .labelsHidden()
                            }
                        }
                    }
                }
            }
            Text("O nível de cada agente vem do plano e pode ser trocado no preview. O modelo vira `--model` (Claude) ou `-m` (Codex, Gemini).")
                .font(.caption).foregroundColor(.secondary)
        }.padding(20)
    }

    private var about: some View {
        VStack(spacing: 12) {
            MonogramView(size: 72)
            Text("Peep Terminal").font(ADLFont.title(22))
            Text("Versão \(AppVersion.current) · PeepConnect").font(ADLFont.body(12)).foregroundColor(.secondary)
            Text("Sofisticação. Precisão. Autoridade.").font(ADLFont.body(12))
            Text("Terminal nativo para macOS com canvas, navegador, IA e orquestração de agentes.")
                .font(ADLFont.body(12)).multilineTextAlignment(.center).padding(.horizontal, 40)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
