import Foundation

enum SummaryFile {
    static let kind = "AgentMeterUsage"
    static var location: URL? {
        // NSHomeDirectory in a sandbox refers to the extension's container. The extension
        // has a read-only entitlement for exactly this aggregate file in the user's home.
        guard let entry = getpwuid(getuid()), let path = entry.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
            .appendingPathComponent("Library/Application Support/dev.agentmeter.mac/summary-v1.json")
    }

    static func write(_ summary: Summary, to url: URL? = location) throws {
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let directory = url.deletingLastPathComponent()
        let kind = try FileManager.default.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType
        guard kind == .typeDirectory else { throw CocoaError(.fileWriteNoPermission) }
        if directory.lastPathComponent == "dev.agentmeter.mac" {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }
        let data = try JSONEncoder().encode(summary)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func read(from url: URL? = location) -> Summary? {
        guard let url, let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 32_769), data.count <= 32_768,
              let summary = try? JSONDecoder().decode(Summary.self, from: data),
              summary.days.count == 7, Set(summary.days.map(\.date)).count == 7,
              summary.days.allSatisfy({ day in
                  Agent.allCases.allSatisfy { agent in
                      let t = day[agent]
                      return [t.input, t.cached, t.output].allSatisfy { (0...1_000_000_000_000_000).contains($0) }
                  }
              })
        else { return nil }
        return summary
    }
}
