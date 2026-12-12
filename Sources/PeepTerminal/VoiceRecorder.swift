import AVFoundation
import AppKit
import Combine

/// Ditado: grava o microfone, transcreve via Handy (offline) ou Whisper (BYOK) e entrega no terminal ativo,
/// num terminal travado específico ou numa nova nota de orquestração no Canvas.
@MainActor
final class VoiceRecorder: NSObject, ObservableObject {
    enum Target: Equatable {
        case activeTerminal
        case terminal(UUID)
        case orchestrationNote
    }

    @Published var isRecording = false
    @Published var recordingTarget: Target? = nil
    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private var handyBaselineText: String? = nil
    private weak var state: AppState?

    init(state: AppState) { self.state = state }

    func isRecording(for target: Target) -> Bool {
        isRecording && recordingTarget == target
    }

    func toggle(target: Target = .activeTerminal) {
        if state?.settings.voiceEngine == "handy" { toggleHandy(target: target); return }
        if isRecording { stop() } else { start(target: target) }
    }

    // MARK: Handy (ditado offline)

    /// Liga/desliga a gravação do Handy. Quando `target` é `.terminal(id)`, foca aquele terminal antes
    /// de começar e antes de colar; quando é `.orchestrationNote`, captura a transcrição e cria uma nota no Canvas.
    private func toggleHandy(target: Target) {
        guard HandyBridge.isInstalled else {
            state?.flash("Handy não instalado. Instalando agora… (acompanhe em Ajustes → IA e voz → Ditado)")
            HandyInstaller.shared.install()
            return
        }
        let effectiveTarget = isRecording ? (recordingTarget ?? target) : target
        switch effectiveTarget {
        case .terminal(let id):
            state?.sessions[id]?.focus()
        case .activeTerminal:
            state?.activeSession?.focus()
        case .orchestrationNote:
            break
        }

        if !isRecording && effectiveTarget == .orchestrationNote {
            Task { @MainActor in
                self.handyBaselineText = await HandyBridge.lastTranscription()
            }
        }

        guard HandyBridge.send(.toggle) else { state?.flash("Não consegui acionar o Handy"); return }
        isRecording.toggle()
        if isRecording {
            recordingTarget = target
            let msg: String = {
                switch target {
                case .orchestrationNote: return "Handy ouvindo briefing… fale e clique de novo para criar a nota"
                case .terminal(let id):
                    let name = state?.tab(id)?.displayTitle ?? "terminal"
                    return "Handy ouvindo para \(name)… clique de novo para terminar"
                case .activeTerminal:
                    return "Handy ouvindo… fale e clique no microfone de novo para terminar"
                }
            }()
            state?.flash(msg)
        } else {
            let finishedTarget = recordingTarget ?? .activeTerminal
            recordingTarget = nil
            if finishedTarget == .orchestrationNote {
                state?.flash("Handy transcrevendo briefing para nota do Canvas…")
                let baseline = handyBaselineText
                handyBaselineText = nil
                Task { @MainActor in
                    for _ in 0..<24 {
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        if let text = await HandyBridge.lastTranscription(), !text.isEmpty, text != baseline {
                            self.deliverToOrchestrationNote(text)
                            return
                        }
                    }
                    self.state?.flash("Não recebi a transcrição do Handy. Use ⌃⌘V ou cole na nota manualmente.")
                }
            } else {
                state?.flash("Handy transcrevendo e colando no terminal…")
            }
        }
    }

    /// Copia o último texto ditado no Handy para a área de transferência.
    func copyLastDictation() {
        Task { @MainActor in
            guard let text = await HandyBridge.lastTranscription() else {
                state?.flash("Nenhum ditado do Handy encontrado"); return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            state?.flash("Último ditado copiado")
        }
    }

    /// Cola o último texto ditado no terminal ativo (sem Enter: você revisa antes de executar).
    func pasteLastDictation() {
        Task { @MainActor in
            guard let s = state?.activeSession else { state?.flash("Abra um terminal primeiro"); return }
            guard let text = await HandyBridge.lastTranscription() else {
                state?.flash("Nenhum ditado do Handy encontrado"); return
            }
            s.typeText(TerminalSession.sanitize(text))
            s.focus()
            state?.flash("Último ditado colado no terminal")
        }
    }

    private func start(target: Target) {
        Task { @MainActor in
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            guard granted else {
                state?.flash("Permita o microfone em Ajustes do Sistema → Privacidade")
                return
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("peep-voice-\(UUID().uuidString).m4a")
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC,
                                           AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
                                           AVEncoderBitRateKey: 32000]
            do {
                let r = try AVAudioRecorder(url: url, settings: settings)
                r.record()
                recorder = r; fileURL = url; isRecording = true; recordingTarget = target
                switch target {
                case .orchestrationNote:
                    state?.flash("Gravando briefing… clique de novo para criar a nota no Canvas")
                case .terminal(let id):
                    let name = state?.tab(id)?.displayTitle ?? "terminal"
                    state?.flash("Gravando para \(name)… (pode trocar de aba)")
                case .activeTerminal:
                    state?.flash("Gravando… clique no microfone para parar")
                }
            } catch {
                state?.flash("Não consegui gravar: \(error.localizedDescription)")
            }
        }
    }

    private func stop() {
        recorder?.stop(); recorder = nil; isRecording = false
        let target = recordingTarget ?? .activeTerminal
        recordingTarget = nil
        guard let url = fileURL, let state else { return }
        state.flash("Transcrevendo…")
        Task { @MainActor in
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                let text = try await AIClient(settings: state.settings).transcribe(fileURL: url)
                guard !text.isEmpty else { return }
                switch target {
                case .orchestrationNote:
                    self.deliverToOrchestrationNote(text)
                case .terminal(let id):
                    if let tab = state.tab(id) {
                        let s = state.session(for: tab)
                        s.sendRaw(text)
                        state.flash("Texto inserido em \(tab.displayTitle)")
                    } else if let s = state.activeSession {
                        s.sendRaw(text); s.focus()
                        state.flash("Texto inserido no terminal ativo")
                    }
                case .activeTerminal:
                    if let s = state.activeSession {
                        s.sendRaw(text)          // sem Enter: você revisa antes de executar
                        s.focus()
                        state.flash("Texto inserido no terminal")
                    }
                }
            } catch { state.flash(error.localizedDescription) }
        }
    }

    private func deliverToOrchestrationNote(_ text: String) {
        guard let state else { return }
        let wsID = state.selectedWorkspaceID
        state.setMode(.canvas)
        state.showOffice = false
        state.mutateWorkspace(wsID) { ws in
            let offset = Double(ws.nodes.count % 5) * 32
            var node = CanvasNode(kind: .note, x: 80 + offset, y: 80 + offset, w: 380, h: 240, text: text)
            node.cli = .claude
            ws.nodes.append(node)
        }
        state.flash("Briefing criado na nota do Canvas. Revise e clique ▶ para montar o time.")
    }
}
