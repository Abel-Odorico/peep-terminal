import Foundation

/// Mini-framework de verificação: funciona só com as Command Line Tools (sem XCTest nem swift-testing).
var falhas = 0
var total = 0
func confere(_ ok: Bool, _ nome: String) {
    total += 1
    if !ok { falhas += 1; print("  FALHOU  \(nome)") }
}
func fim(_ suite: String) -> Never {
    print(falhas == 0 ? "✔ \(suite): \(total) verificações ok" : "✘ \(suite): \(falhas) de \(total) falharam")
    exit(falhas == 0 ? 0 : 1)
}
