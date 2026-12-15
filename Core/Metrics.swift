import Foundation

enum Agent: String, Codable, CaseIterable, Identifiable, Sendable {
    case codex = "Codex"
    case claude = "Claude"
    var id: Self { self }
}

/// The three buckets never overlap. Input excludes cached reads and includes cache writes.
struct Tokens: Codable, Hashable, Sendable {
    var input = 0
    var cached = 0
    var output = 0
    var total: Int { input + cached + output }

    static func + (a: Self, b: Self) -> Self {
        .init(input: a.input + b.input, cached: a.cached + b.cached, output: a.output + b.output)
    }
}

struct DayUsage: Codable, Equatable, Identifiable, Sendable {
    var date: Date
    var codex = Tokens()
    var claude = Tokens()
    var id: Date { date }
    var tokens: Tokens { codex + claude }

    subscript(agent: Agent) -> Tokens {
        get { agent == .codex ? codex : claude }
        set {
            switch agent {
            case .codex: codex = newValue
            case .claude: claude = newValue
            }
        }
    }
}

struct Quota: Codable, Equatable, Sendable {
    var agent: Agent
    var minutes: Int
    var used: Double
    var reset: Date
    var observed: Date

    var label: String { minutes == 300 ? "5시간" : "주간" }
    var percent: Int { Int(used.rounded()) }
    func valid(at now: Date) -> Bool {
        (minutes == 300 || minutes == 10_080) && (0...100).contains(used)
            && observed <= now.addingTimeInterval(60) && reset > now && reset > observed
            && reset.timeIntervalSince(observed) <= Double(minutes * 60 + 120)
    }
}

/// This is the entire exchange format. Never include paths, message IDs, account IDs or raw events.
struct Summary: Codable, Equatable, Sendable {
    var updated: Date
    var days: [DayUsage]
    var quotas: [Quota] = []
    var found: [Agent] = []
    var incomplete = false

    static func empty(at now: Date, calendar: Calendar = .current) -> Self {
        let today = calendar.startOfDay(for: now)
        let days = (-6...0).compactMap { n in
            calendar.date(byAdding: .day, value: n, to: today).map { DayUsage(date: $0) }
        }
        return Summary(updated: now, days: days)
    }

    var today: DayUsage { days.last ?? DayUsage(date: updated) }
    var week: DayUsage {
        days.reduce(DayUsage(date: updated)) { sum, day in
            DayUsage(date: updated, codex: sum.codex + day.codex, claude: sum.claude + day.claude)
        }
    }

    mutating func merge(_ samples: [Quota], at now: Date) {
        var result: [Quota] = []
        for agent in Agent.allCases {
            for duration in [300, 10_080] {
                let valid = (quotas + samples).filter {
                    $0.agent == agent && $0.minutes == duration && $0.valid(at: now)
                }
                if let latest = valid.max(by: { $0.observed < $1.observed }) { result.append(latest) }
            }
        }
        quotas = result
    }

    func windows(_ agent: Agent, at now: Date) -> [Quota] {
        quotas.filter { $0.agent == agent && $0.valid(at: now) }
    }

    func isCurrent(at now: Date, calendar: Calendar = .current) -> Bool {
        calendar.startOfDay(for: now) == today.date &&
            (-60...900).contains(now.timeIntervalSince(updated))
    }

    func hasSameMetrics(as other: Self) -> Bool {
        days == other.days && quotas == other.quotas && found == other.found && incomplete == other.incomplete
    }
}

extension Date {
    static func sampleTime(_ string: String) -> Date? {
        (try? Date(string, strategy: .iso8601.time(includingFractionalSeconds: true)))
            ?? (try? Date(string, strategy: .iso8601))
    }
}
