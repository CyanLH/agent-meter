import Foundation

actor UsageScanner {
    private let home: URL
    private let roots: [Agent: [URL]]
    private var files: [URL: LogReader] = [:]
    private var windowStart: Date?
    private var lastScan: Date?

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser, codexHome: URL? = nil,
         claudeHome: URL? = nil) {
        self.home = home
        let codex = codexHome ?? home.appendingPathComponent(".codex")
        roots = [
            .codex: ["sessions", "archived_sessions"].map { codex.appendingPathComponent($0) },
            .claude: [(claudeHome ?? home.appendingPathComponent(".claude")).appendingPathComponent("projects")]
        ]
    }

    func scan(at now: Date = Date(), calendar: Calendar = .current) -> Summary {
        var summary = Summary.empty(at: now, calendar: calendar)
        guard let start = summary.days.first?.date else { return summary }
        if let windowStart, let lastScan, start < windowStart || now < lastScan {
            // Earlier events and expired quota samples may have been discarded.
            files.removeAll()
        }
        let advanced = windowStart.map { start > $0 } ?? false
        windowStart = start
        lastScan = now

        let manager = FileManager.default
        var liveFiles = Set<URL>()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        for agent in Agent.allCases {
            for root in roots[agent] ?? [] {
                guard manager.fileExists(atPath: root.path) else { continue }
                if !summary.found.contains(agent) { summary.found.append(agent) }
                var listingError = false
                guard let listing = manager.enumerator(
                    at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants],
                    errorHandler: { _, _ in listingError = true; return true }
                ) else { summary.incomplete = true; continue }
                for case let file as URL in listing where file.pathExtension == "jsonl" {
                    do {
                        let info = try file.resourceValues(forKeys: keys)
                        guard info.isRegularFile == true, info.isSymbolicLink != true else { continue }
                        // Event timestamps define the window. Copies and restored logs can have older mtimes.
                        var log = files.removeValue(forKey: file) ?? LogReader(agent: agent)
                        if advanced { log.events.removeAll { $0.time < start } }
                        try autoreleasepool { try log.update(file, since: start, at: now) }
                        if log.incomplete { summary.incomplete = true }
                        files[file] = log
                        liveFiles.insert(file)
                    } catch {
                        summary.incomplete = true
                    }
                }
                if listingError { summary.incomplete = true }
            }
        }
        if files.count != liveFiles.count { files = files.filter { liveFiles.contains($0.key) } }

        var legacyCodex = Set<UsageEvent.Key>()
        var codexEvents: [UsageEvent.Key: UsageEvent] = [:]
        var claudeMessages: [UsageEvent.Key: UsageEvent] = [:]
        var limits = ClaudeLimits.read(at: now, home: home)
        func add(_ event: UsageEvent, to agent: Agent) {
            guard let index = summary.days.lastIndex(where: { $0.date <= event.time }) else { return }
            let sum = summary.days[index][agent] + event.tokens
            // SummaryFile accepts counts up to this per-bucket limit.
            let ceiling = 1_000_000_000_000_000
            if max(sum.input, sum.cached, sum.output) > ceiling { summary.incomplete = true }
            summary.days[index][agent] = Tokens(input: min(sum.input, ceiling), cached: min(sum.cached, ceiling),
                                                output: min(sum.output, ceiling))
        }
        for log in files.values {
            limits += log.limits.values
            for event in log.events where event.time >= start && event.time <= now {
                switch event.key {
                case .codex, .codexSessionEvent:
                    if legacyCodex.insert(event.key).inserted { add(event, to: .codex) }
                case .codexSession:
                    if let old = codexEvents[event.key], old.time <= event.time { continue }
                    codexEvents[event.key] = event
                case .claude:
                    // Claude can repeat a message across content blocks and mirrored transcripts.
                    if let old = claudeMessages[event.key], old.tokens.total > event.tokens.total ||
                        (old.tokens.total == event.tokens.total && old.time <= event.time) { continue }
                    claudeMessages[event.key] = event
                }
            }
        }
        for event in codexEvents.values { add(event, to: .codex) }
        for event in claudeMessages.values { add(event, to: .claude) }
        summary.merge(limits, at: now)
        return summary
    }
}
