import AVFoundation
import AppKit
import Combine

/// Ditado: grava o microfone, transcreve via Whisper (BYOK) e digita o texto no terminal ativo.
@MainActor
final class VoiceRecorder: NSObject, ObservableObject {
    @Published var isRecording = false
    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private weak var state: AppState?

    init(state: AppState) { self.state = state }

    func toggle() {
        if state?.settings.voiceEngine == "handy" { toggleHandy(); return }
        isRecording ? stop() : start()
    }

    // MARK: Handy (ditado offline)

    /// Liga/desliga a gravação do Handy. O Handy cola o texto no app em foco, então o terminal ativo
    /// precisa estar com o foco no Peep. `isRecording` é uma estimativa: o Handy não avisa o estado.
    private func toggleHandy() {
        guard HandyBridge.isInstalled else {
            state?.flash("Handy não instalado. Instalando agora… (acompanhe em Ajustes → IA e voz → Ditado)")
            HandyInstaller.shared.install()
            return
        }
        state?.activeSession?.focus()
        guard HandyBridge.send(.toggle) else { state?.flash("Não consegui acionar o Handy"); return }
        isRecording.toggle()
        state?.flash(isRecording ? "Handy ouvindo… fale e clique no microfone de novo para terminar"
                                 : "Handy transcrevendo e colando no terminal…")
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

    private func start() {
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
                recorder = r; fileURL = url; isRecording = true
                state?.flash("Gravando… clique no microfone para parar")
            } catch {
                state?.flash("Não consegui gravar: \(error.localizedDescription)")
            }
        }
    }

    private func stop() {
        recorder?.stop(); recorder = nil; isRecording = false
        guard let url = fileURL, let state else { return }
        state.flash("Transcrevendo…")
        Task { @MainActor in
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                let text = try await AIClient(settings: state.settings).transcribe(fileURL: url)
                if let s = state.activeSession, !text.isEmpty {
                    s.sendRaw(text)          // sem Enter: você revisa antes de executar
                    s.focus()
                    state.flash("Texto inserido no terminal")
                }
            } catch { state.flash(error.localizedDescription) }
        }
    }
}
