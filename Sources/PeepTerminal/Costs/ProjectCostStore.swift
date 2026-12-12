import Foundation
import SwiftUI

/// Provedor de CLI reconhecido pelo monitor de custos.
enum CostProvider: String, CaseIterable, Codable, Identifiable {
    case claude, codex, gemini
    var id: String { rawValue }
    var label: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        }
    }
}

struct TokenBucket: Equatable {
    var input: Int = 0
    var output: Int = 0
    var cacheRead: Int = 0
    var cacheWrite: Int = 0
    var apiUSD: Double = 0

    var totalTokens: Int { input + output + cacheRead + cacheWrite }

    mutating func add(_ other: TokenBucket) {
        input += other.input
        output += other.output
        cacheRead += other.cacheRead
        cacheWrite += other.cacheWrite
        apiUSD += other.apiUSD
    }
}

struct ModelCostRow: Identifiable, Equatable {
    let provider: CostProvider
    let model: String
    let bucket: TokenBucket
    var id: String { "\(provider.rawValue):\(model)" }
}

struct MonthCostRow: Identifiable, Equatable {
    let month: String          // "YYYY-MM"
    let tokens: Int
    let apiUSD: Double
    let planShareUSD: Double
    var id: String { month }
}

struct ProjectCostReport: Equatable {
    let projectRoot: String
    let projectName: String
    let activeSeconds: TimeInterval      // intervalos simultâneos contam 1x
    let agentSeconds: TimeInterval       // soma de todos os turnos por agente
    let totalTokens: Int
    let apiEquivalentUSD: Double
    let planShareToDateUSD: Double
    let byModel: [ModelCostRow]
    let byMonth: [MonthCostRow]
    let partialHistory: Bool
    let undatedProviders: [CostProvider]
    let updatedAt: Date
    let hasRecords: Bool
}

/// Motor de leitura dos logs locais das CLIs (Claude Code e Codex) com consolidação por raiz Git,
/// cálculo de tempo ativo vs tempo-agente e rateio proporcional da mensalidade do plano por mês.
final class ProjectCostStore: ObservableObject {
    static let shared = ProjectCostStore()

    @Published private(set) var isRefreshing = false
    @Published private(set) var reportsByRoot: [String: ProjectCostReport] = [:]
    @Published private(set) var lastUpdated: Date?

    private var cachedRawEntries: [RawUsageEntry] = []
    private var cachedPartialHistory = false
    private let queue = DispatchQueue(label: "peep.costs", qos: .utility)

    private struct RawUsageEntry {
        let projectRoot: String
        let provider: CostProvider
        let model: String
        let sessionID: String
        let timestamp: Date?
        let usageMonth: String?   // "YYYY-MM"
        let bucket: TokenBucket
        let turnInterval: DateInterval?
    }

    // MARK: Resolução de raiz Git (sem subprocesso)

    static func projectRoot(for path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        let std = URL(fileURLWithPath: expanded).standardizedFileURL.path
        let fm = FileManager.default
        var cur = URL(fileURLWithPath: std)
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: cur.path, isDirectory: &isDir), !isDir.boolValue {
            cur.deleteLastPathComponent()
        }
        while cur.path != "/" && !cur.path.isEmpty {
            let git = cur.appendingPathComponent(".git").path
            if fm.fileExists(atPath: git) { return cur.path }
            let parent = cur.deletingLastPathComponent()
            if parent.path == cur.path { break }
            cur = parent
        }
        return std
    }

    // MARK: API pública

    func report(for cwd: String) -> ProjectCostReport? {
        reportsByRoot[Self.projectRoot(for: cwd)]
    }

    func refresh(settings: AppSettings, forceRescan: Bool = true) {
        let fees = PlanFees(
            claude: settings.claudePlanFee,
            codex: settings.codexPlanFee,
            gemini: settings.geminiPlanFee
        )
        if !forceRescan, !cachedRawEntries.isEmpty {
            let built = Self.aggregate(entries: cachedRawEntries, partial: cachedPartialHistory, fees: fees)
            DispatchQueue.main.async {
                self.reportsByRoot = built
                self.lastUpdated = Date()
            }
            return
        }
        DispatchQueue.main.async { self.isRefreshing = true }
        queue.async {
            let scan = Self.scanAllLogs()
            let built = Self.aggregate(entries: scan.entries, partial: scan.partial, fees: fees)
            DispatchQueue.main.async {
                self.cachedRawEntries = scan.entries
                self.cachedPartialHistory = scan.partial
                self.reportsByRoot = built
                self.lastUpdated = Date()
                self.isRefreshing = false
            }
        }
    }

    func recomputeShares(settings: AppSettings) {
        guard !cachedRawEntries.isEmpty else {
            refresh(settings: settings, forceRescan: true)
            return
        }
        refresh(settings: settings, forceRescan: false)
    }

    // MARK: Scanner de logs locais

    private struct PlanFees {
        let claude: Double
        let codex: Double
        let gemini: Double
        func fee(for p: CostProvider) -> Double {
            switch p {
            case .claude: return max(0, claude)
            case .codex: return max(0, codex)
            case .gemini: return max(0, gemini)
            }
        }
    }

    private static func scanAllLogs() -> (entries: [RawUsageEntry], partial: Bool) {
        var entries: [RawUsageEntry] = []
        var partial = false

        let claude = scanClaudeLogs()
        entries.append(contentsOf: claude.entries)
        if claude.partial { partial = true }

        let codex = scanCodexLogs()
        entries.append(contentsOf: codex.entries)
        if codex.partial { partial = true }

        return (entries, partial)
    }

    /// Lê ~/.claude/projects/*/*.jsonl
    private static func scanClaudeLogs() -> (entries: [RawUsageEntry], partial: Bool) {
        let base = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/projects")
        let fm = FileManager.default
        guard fm.fileExists(atPath: base.path) else { return ([], false) }

        var entries: [RawUsageEntry] = []
        var partial = false
        var rootCache: [String: String] = [:]

        guard let dirs = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return ([], true)
        }

        let isoWithFrac = ISO8601DateFormatter()
        isoWithFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]
        let monthFmt = DateFormatter()
        monthFmt.calendar = Calendar(identifier: .gregorian)
        monthFmt.locale = Locale(identifier: "en_US_POSIX")
        monthFmt.dateFormat = "yyyy-MM"

        for dir in dirs {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for file in files where file.pathExtension == "jsonl" {
                guard let data = try? Data(contentsOf: file),
                      let text = String(data: data, encoding: .utf8) else {
                    partial = true
                    continue
                }
                let sessionID = file.deletingPathExtension().lastPathComponent
                var lastUserDate: Date?
                var fallbackCwd: String?

                for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
                    guard rawLine.contains("\"usage\"") || rawLine.contains("\"user\"") || rawLine.contains("\"cwd\"") else { continue }
                    guard let obj = try? JSONSerialization.jsonObject(with: Data(rawLine.utf8)) as? [String: Any] else { continue }
                    if let cwd = obj["cwd"] as? String, !cwd.isEmpty { fallbackCwd = cwd }

                    let tsStr = obj["timestamp"] as? String
                    let date: Date? = tsStr.flatMap { isoWithFrac.date(from: $0) ?? isoPlain.date(from: $0) }
                    let type = obj["type"] as? String ?? ""

                    if type == "user" {
                        if let d = date { lastUserDate = d }
                        continue
                    }

                    guard let msg = obj["message"] as? [String: Any],
                          let usage = msg["usage"] as? [String: Any] else { continue }

                    let input = usage["input_tokens"] as? Int ?? 0
                    let output = usage["output_tokens"] as? Int ?? 0
                    let cacheRead = usage["cache_read_input_tokens"] as? Int ?? 0
                    let cacheWrite = usage["cache_creation_input_tokens"] as? Int ?? 0
                    guard input + output + cacheRead + cacheWrite > 0 else { continue }

                    let model = (msg["model"] as? String) ?? "claude-unknown"
                    let cwd = (obj["cwd"] as? String) ?? fallbackCwd ?? NSHomeDirectory()
                    let root: String
                    if let cached = rootCache[cwd] { root = cached }
                    else { let r = projectRoot(for: cwd); rootCache[cwd] = r; root = r }

                    var bucket = TokenBucket(input: input, output: output, cacheRead: cacheRead, cacheWrite: cacheWrite, apiUSD: 0)
                    bucket.apiUSD = estimateAPIUSD(provider: .claude, model: model, bucket: bucket)

                    var interval: DateInterval?
                    if let start = lastUserDate, let end = date, end >= start {
                        let dur = end.timeIntervalSince(start)
                        if dur <= 1200 { interval = DateInterval(start: start, end: end) }
                        lastUserDate = nil
                    }

                    entries.append(RawUsageEntry(
                        projectRoot: root,
                        provider: .claude,
                        model: model,
                        sessionID: sessionID,
                        timestamp: date,
                        usageMonth: date.map { monthFmt.string(from: $0) },
                        bucket: bucket,
                        turnInterval: interval
                    ))
                }
            }
        }
        return (entries, partial)
    }

    /// Lê ~/.codex/sessions/**/*.jsonl
    private static func scanCodexLogs() -> (entries: [RawUsageEntry], partial: Bool) {
        let base = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex/sessions")
        let fm = FileManager.default
        guard fm.fileExists(atPath: base.path) else { return ([], false) }

        var entries: [RawUsageEntry] = []
        var partial = false
        var rootCache: [String: String] = [:]

        let isoWithFrac = ISO8601DateFormatter()
        isoWithFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]
        let monthFmt = DateFormatter()
        monthFmt.calendar = Calendar(identifier: .gregorian)
        monthFmt.locale = Locale(identifier: "en_US_POSIX")
        monthFmt.dateFormat = "yyyy-MM"

        guard let enumerator = fm.enumerator(at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return ([], true)
        }
        for case let file as URL in enumerator where file.pathExtension == "jsonl" {
            guard let data = try? Data(contentsOf: file),
                  let text = String(data: data, encoding: .utf8) else {
                partial = true
                continue
            }
            let sessionID = file.deletingPathExtension().lastPathComponent
            var sessionCwd = NSHomeDirectory()
            var currentModel = "codex"
            var lastUserDate: Date?

            for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
                guard let obj = try? JSONSerialization.jsonObject(with: Data(rawLine.utf8)) as? [String: Any] else { continue }
                let type = obj["type"] as? String ?? ""
                let payload = obj["payload"] as? [String: Any]
                let tsStr = obj["timestamp"] as? String
                let date = tsStr.flatMap { isoWithFrac.date(from: $0) ?? isoPlain.date(from: $0) }

                if type == "session_meta", let cwd = payload?["cwd"] as? String, !cwd.isEmpty {
                    sessionCwd = cwd
                    continue
                }
                if type == "turn_context" {
                    if let cwd = payload?["cwd"] as? String, !cwd.isEmpty { sessionCwd = cwd }
                    if let m = payload?["model"] as? String, !m.isEmpty { currentModel = m }
                    if let d = date { lastUserDate = d }
                    continue
                }
                if type == "event_msg", let p = payload, (p["type"] as? String) == "token_count" {
                    guard let info = p["info"] as? [String: Any],
                          let last = info["last_token_usage"] as? [String: Any] else { continue }
                    let input = last["input_tokens"] as? Int ?? 0
                    let output = last["output_tokens"] as? Int ?? 0
                    let cached = last["cached_input_tokens"] as? Int ?? 0
                    guard input + output + cached > 0 else { continue }

                    let root: String
                    if let c = rootCache[sessionCwd] { root = c }
                    else { let r = projectRoot(for: sessionCwd); rootCache[sessionCwd] = r; root = r }

                    var bucket = TokenBucket(input: max(0, input - cached), output: output, cacheRead: cached, cacheWrite: 0, apiUSD: 0)
                    bucket.apiUSD = estimateAPIUSD(provider: .codex, model: currentModel, bucket: bucket)

                    var interval: DateInterval?
                    if let start = lastUserDate, let end = date, end >= start, end.timeIntervalSince(start) <= 1200 {
                        interval = DateInterval(start: start, end: end)
                        lastUserDate = nil
                    }

                    entries.append(RawUsageEntry(
                        projectRoot: root,
                        provider: .codex,
                        model: currentModel,
                        sessionID: sessionID,
                        timestamp: date,
                        usageMonth: date.map { monthFmt.string(from: $0) },
                        bucket: bucket,
                        turnInterval: interval
                    ))
                }
            }
        }
        return (entries, partial)
    }

    // MARK: Agregação e Rateio Mensal

    private static func aggregate(entries: [RawUsageEntry], partial: Bool, fees: PlanFees) -> [String: ProjectCostReport] {
        // Total de tokens neste Mac por (provedor, mês) — base do rateio proporcional.
        struct PMKey: Hashable { let provider: CostProvider; let month: String }
        var macMonthlyTokens: [PMKey: Int] = [:]
        var groupedByRoot: [String: [RawUsageEntry]] = [:]

        for e in entries {
            groupedByRoot[e.projectRoot, default: []].append(e)
            if let m = e.usageMonth {
                macMonthlyTokens[PMKey(provider: e.provider, month: m), default: 0] += e.bucket.totalTokens
            }
        }

        var result: [String: ProjectCostReport] = [:]
        let now = Date()

        for (root, list) in groupedByRoot {
            var totalTokens = 0
            var totalAPI = 0.0
            var intervals: [DateInterval] = []
            var byModelMap: [String: (CostProvider, String, TokenBucket)] = [:]
            var byMonthTokens: [String: Int] = [:]
            var byMonthAPI: [String: Double] = [:]
            var byMonthProviderTokens: [PMKey: Int] = [:]
            var undatedSet = Set<CostProvider>()

            for e in list {
                totalTokens += e.bucket.totalTokens
                totalAPI += e.bucket.apiUSD
                if let iv = e.turnInterval { intervals.append(iv) }

                let mk = "\(e.provider.rawValue):\(e.model)"
                var cur = byModelMap[mk]?.2 ?? TokenBucket()
                cur.add(e.bucket)
                byModelMap[mk] = (e.provider, e.model, cur)

                if let m = e.usageMonth {
                    byMonthTokens[m, default: 0] += e.bucket.totalTokens
                    byMonthAPI[m, default: 0] += e.bucket.apiUSD
                    byMonthProviderTokens[PMKey(provider: e.provider, month: m), default: 0] += e.bucket.totalTokens
                } else {
                    undatedSet.insert(e.provider)
                }
            }

            // Rateio da mensalidade por (provedor, mês)
            var byMonthPlanShare: [String: Double] = [:]
            var totalPlanShare = 0.0
            for (pm, projTokens) in byMonthProviderTokens {
                let fee = fees.fee(for: pm.provider)
                guard fee > 0, let macTotal = macMonthlyTokens[pm], macTotal > 0 else { continue }
                let share = fee * (Double(projTokens) / Double(macTotal))
                byMonthPlanShare[pm.month, default: 0] += share
                totalPlanShare += share
            }

            let agentSeconds = intervals.reduce(0.0) { $0 + $1.duration }
            let activeSeconds = mergedDuration(intervals)

            let modelRows = byModelMap.values
                .map { ModelCostRow(provider: $0.0, model: $0.1, bucket: $0.2) }
                .sorted { $0.bucket.apiUSD > $1.bucket.apiUSD }

            let monthRows = byMonthTokens.keys.sorted(by: >).map { m in
                MonthCostRow(
                    month: m,
                    tokens: byMonthTokens[m] ?? 0,
                    apiUSD: byMonthAPI[m] ?? 0,
                    planShareUSD: byMonthPlanShare[m] ?? 0
                )
            }

            result[root] = ProjectCostReport(
                projectRoot: root,
                projectName: URL(fileURLWithPath: root).lastPathComponent,
                activeSeconds: activeSeconds,
                agentSeconds: agentSeconds,
                totalTokens: totalTokens,
                apiEquivalentUSD: totalAPI,
                planShareToDateUSD: totalPlanShare,
                byModel: modelRows,
                byMonth: monthRows,
                partialHistory: partial,
                undatedProviders: Array(undatedSet).sorted { $0.rawValue < $1.rawValue },
                updatedAt: now,
                hasRecords: !list.isEmpty
            )
        }

        return result
    }

    /// Mescla intervalos sobrepostos para calcular o tempo ativo real do projeto.
    private static func mergedDuration(_ intervals: [DateInterval]) -> TimeInterval {
        guard !intervals.isEmpty else { return 0 }
        let sorted = intervals.sorted { $0.start < $1.start }
        var total: TimeInterval = 0
        var curStart = sorted[0].start
        var curEnd = sorted[0].end
        for iv in sorted.dropFirst() {
            if iv.start <= curEnd {
                if iv.end > curEnd { curEnd = iv.end }
            } else {
                total += curEnd.timeIntervalSince(curStart)
                curStart = iv.start
                curEnd = iv.end
            }
        }
        total += curEnd.timeIntervalSince(curStart)
        return total
    }

    // MARK: Tabela de tarifas API (USD por 1M tokens — contexto curto padrão)

    private static func estimateAPIUSD(provider: CostProvider, model: String, bucket: TokenBucket) -> Double {
        let m = model.lowercased()
        let (inRate, outRate, cacheReadRate, cacheWriteRate): (Double, Double, Double, Double)
        switch provider {
        case .claude:
            if m.contains("opus") {
                (inRate, outRate, cacheReadRate, cacheWriteRate) = (15.0, 75.0, 1.5, 18.75)
            } else if m.contains("haiku") {
                (inRate, outRate, cacheReadRate, cacheWriteRate) = (0.80, 4.0, 0.08, 1.0)
            } else {
                // Sonnet padrão
                (inRate, outRate, cacheReadRate, cacheWriteRate) = (3.0, 15.0, 0.30, 3.75)
            }
        case .codex:
            if m.contains("mini") {
                (inRate, outRate, cacheReadRate, cacheWriteRate) = (0.25, 2.0, 0.025, 0.0)
            } else if m.contains("o3") || m.contains("gpt-5") || m.contains("codex") {
                (inRate, outRate, cacheReadRate, cacheWriteRate) = (2.0, 8.0, 0.50, 0.0)
            } else {
                (inRate, outRate, cacheReadRate, cacheWriteRate) = (2.5, 10.0, 1.25, 0.0)
            }
        case .gemini:
            if m.contains("flash") {
                (inRate, outRate, cacheReadRate, cacheWriteRate) = (0.15, 0.60, 0.0375, 0.0)
            } else {
                (inRate, outRate, cacheReadRate, cacheWriteRate) = (1.25, 10.0, 0.31, 0.0)
            }
        }
        let m1 = 1_000_000.0
        return (Double(bucket.input) * inRate
                + Double(bucket.output) * outRate
                + Double(bucket.cacheRead) * cacheReadRate
                + Double(bucket.cacheWrite) * cacheWriteRate) / m1
    }

    // MARK: Formatação

    static func formatDuration(_ sec: TimeInterval) -> String {
        let s = Int(sec.rounded())
        if s < 60 { return "\(s)s" }
        let m = s / 60
        if m < 60 { return "\(m)m" }
        let h = m / 60
        let rem = m % 60
        return rem == 0 ? "\(h)h" : "\(h)h \(rem)m"
    }

    static func formatUSD(_ v: Double) -> String {
        if v == 0 { return "$0.00" }
        if v < 0.01 { return "< $0.01" }
        return String(format: "$%.2f", v)
    }

    static func formatTokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000.0) }
        if n >= 1_000 { return String(format: "%.1fk", Double(n) / 1_000.0) }
        return "\(n)"
    }
}
