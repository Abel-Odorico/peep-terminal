import Foundation

/// Histórico de versões e roadmap, lidos de Resources/changelog.json.
struct Changelog: Decodable {
    struct Group: Decodable, Hashable {
        let title: String        // Novo, Melhorias, Correções, Segurança
        let items: [String]
    }
    struct Release: Decodable, Identifiable, Hashable {
        let version: String
        let date: String
        let title: String?
        let groups: [Group]
        var id: String { version }
    }
    struct RoadmapItem: Decodable, Identifiable, Hashable {
        enum Status: String, Decodable { case done, doing, next }
        let status: Status
        let title: String
        let detail: String?
        let version: String?
        var id: String { status.rawValue + ":" + title }
    }

    let versions: [Release]
    let roadmap: [RoadmapItem]

    static let empty = Changelog(versions: [], roadmap: [])

    static let shared: Changelog = {
        guard let url = Bundle.module.url(forResource: "changelog", withExtension: "json", subdirectory: "Resources"),
              let data = try? Data(contentsOf: url),
              let log = try? JSONDecoder().decode(Changelog.self, from: data) else { return .empty }
        // Cronológico reverso pela versão
        let sorted = log.versions.sorted { AppVersion.compare($0.version, $1.version) == .orderedDescending }
        return Changelog(versions: sorted, roadmap: log.roadmap)
    }()

    func release(_ version: String) -> Release? {
        versions.first { AppVersion.compare($0.version, version) == .orderedSame }
    }

    func roadmapItems(_ status: RoadmapItem.Status) -> [RoadmapItem] { roadmap.filter { $0.status == status } }
}

