import Foundation

/// Versão SemVer (MAJOR.MINOR.PATCH[-pre][+build]). O build (+…) não entra na comparação.
struct SemVer: Comparable, CustomStringConvertible, Hashable {
    let major: Int, minor: Int, patch: Int
    let prerelease: [String]

    init?(_ text: String) {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        if let plus = s.firstIndex(of: "+") { s = String(s[..<plus]) }
        var pre: [String] = []
        if let dash = s.firstIndex(of: "-") {
            pre = s[s.index(after: dash)...].split(separator: ".").map(String.init)
            s = String(s[..<dash])
            if pre.isEmpty || pre.contains(where: \.isEmpty) { return nil }
        }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var nums: [Int] = []
        for p in parts {
            guard !p.isEmpty, p.allSatisfy(\.isASCII), let n = Int(p), n >= 0 else { return nil }
            nums.append(n)
        }
        while nums.count < 3 { nums.append(0) }
        major = nums[0]; minor = nums[1]; patch = nums[2]; prerelease = pre
    }

    var description: String {
        "\(major).\(minor).\(patch)" + (prerelease.isEmpty ? "" : "-" + prerelease.joined(separator: "."))
    }

    static func < (a: SemVer, b: SemVer) -> Bool {
        if a.major != b.major { return a.major < b.major }
        if a.minor != b.minor { return a.minor < b.minor }
        if a.patch != b.patch { return a.patch < b.patch }
        // Sem pré-release vale mais que com pré-release (1.0.0-beta < 1.0.0)
        switch (a.prerelease.isEmpty, b.prerelease.isEmpty) {
        case (true, true), (true, false): return false
        case (false, true): return true
        default: break
        }
        for (x, y) in zip(a.prerelease, b.prerelease) where x != y {
            switch (Int(x), Int(y)) {
            case let (i?, j?): return i < j
            case (.some, nil): return true      // numérico < texto
            case (nil, .some): return false
            default: return x < y
            }
        }
        return a.prerelease.count < b.prerelease.count
    }
}

enum AppVersion {
    /// Versão do Info.plist; rodando fora do .app (swift run), cai na última do changelog.
    static let current: String = {
        if let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String, SemVer(v) != nil { return v }
        return Changelog.shared.versions.first?.version ?? "0.0.0"
    }()

    static let build: String = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "dev"

    static var semver: SemVer { SemVer(current) ?? SemVer("0.0.0")! }

    /// true se `other` for maior que a versão atual.
    static func isNewer(_ other: String) -> Bool {
        guard let o = SemVer(other) else { return false }
        return o > semver
    }

    /// Compara duas strings de versão (inválidas ficam por último).
    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        switch (SemVer(a), SemVer(b)) {
        case let (x?, y?): return x < y ? .orderedAscending : (x == y ? .orderedSame : .orderedDescending)
        case (.some, nil): return .orderedDescending
        case (nil, .some): return .orderedAscending
        default: return .orderedSame
        }
    }
}
