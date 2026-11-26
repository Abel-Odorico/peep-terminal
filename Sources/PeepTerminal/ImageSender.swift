import AppKit
import SwiftTerm
import UniformTypeIdentifiers
import PeepCore

/// Envia imagens e arquivos ao terminal como caminho (o jeito que Claude Code, Codex e Gemini reconhecem anexos).
enum ImageSender {
    static var folder: URL {
        let dir = PeepPaths.supportDirectory.appendingPathComponent("imagens", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Guarda os bytes de uma imagem como PNG e devolve o arquivo.
    static func save(data: Data) -> URL? {
        guard let rep = NSBitmapImageRep(data: data), let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let url = folder.appendingPathComponent("img-\(f.string(from: Date())).png")
        do { try png.write(to: url, options: .atomic); return url } catch { return nil }
    }

    static func save(image: NSImage) -> URL? {
        guard let tiff = image.tiffRepresentation else { return nil }
        return save(data: tiff)
    }

    /// Há uma imagem (e nenhum texto ou arquivo) na área de transferência?
    static func clipboardImageURL() -> URL? {
        let pb = NSPasteboard.general
        if pb.string(forType: .string)?.isEmpty == false { return nil }
        if pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) { return nil }
        guard let imgs = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage], let img = imgs.first else { return nil }
        return save(image: img)
    }

    /// Caminho com barras invertidas antes de caracteres especiais (como o Terminal do macOS faz ao arrastar).
    static func escape(_ path: String) -> String {
        var out = ""
        for ch in path {
            if "\\ ()[]{}<>\"'`!#$&;|*?\t~^=".contains(ch) { out.append("\\") }
            out.append(ch)
        }
        return out
    }

    // MARK: Receber arquivos arrastados

    final class URLBox: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [URL] = []
        func add(_ u: URL) { lock.lock(); items.append(u); lock.unlock() }
        var all: [URL] { lock.lock(); defer { lock.unlock() }; return items }
    }

    /// Arquivos ou imagens soltos sobre um terminal viram caminhos digitados nele.
    static func handleDrop(_ providers: [NSItemProvider], into session: TerminalSession) -> Bool {
        let box = URLBox()
        let group = DispatchGroup()
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    if let d = item as? Data, let u = URL(dataRepresentation: d, relativeTo: nil) { box.add(u) }
                    else if let u = item as? URL { box.add(u) }
                    group.leave()
                }
            } else if p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                group.enter()
                p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    if let data, let u = save(data: data) { box.add(u) }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            let urls = box.all
            if !urls.isEmpty { MainActor.assumeIsolated { session.insertPaths(urls) } }
        }
        return true
    }

    /// Botão Anexar: escolhe imagens (ou qualquer arquivo) e digita os caminhos no terminal.
    @MainActor static func pickAndInsert(into session: TerminalSession) {
        let p = NSOpenPanel()
        p.canChooseFiles = true; p.canChooseDirectories = true; p.allowsMultipleSelection = true
        p.message = "Escolha imagens ou arquivos para enviar ao terminal"
        if p.runModal() == .OK { session.insertPaths(p.urls) }
    }

    // MARK: ⌘V com imagem na área de transferência

    @MainActor private static var monitor: Any?

    /// Terminal em foco + imagem copiada (sem texto): ⌘V salva a imagem e digita o caminho, em vez de colar nada.
    @MainActor static func installPasteMonitor(_ state: AppState) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers == "v",
                  let tv = NSApp.keyWindow?.firstResponder as? TerminalView,
                  let session = state.sessions.values.first(where: { $0.view === tv }),
                  let url = clipboardImageURL() else { return event }
            session.insertPaths([url])
            state.flash("Imagem enviada ao terminal")
            return nil
        }
    }
}
