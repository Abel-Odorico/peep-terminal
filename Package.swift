// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PeepTerminal",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.2.0")
    ],
    targets: [
        // Protocolo e socket compartilhados entre o app e o comando `peep`
        .target(name: "PeepCore"),
        // O app
        .executableTarget(
            name: "PeepTerminal",
            dependencies: [
                "PeepCore",
                .product(name: "SwiftTerm", package: "SwiftTerm")
            ],
            resources: [.copy("Resources")]
        ),
        // Comando de orquestração usado pelos agentes dentro dos terminais
        .executableTarget(name: "peep", dependencies: ["PeepCore"])
    ]
)
