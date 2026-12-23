import Darwin
import Foundation

enum WidgetUpdate {
    private static let identifier = "dev.agentmeter.mac.Widget"

    // After an atomic app update, WidgetKit can keep the previous executable
    // alive and reject every timeline it produces. Background extensions can
    // disappear from NSRunningApplication while still serving WidgetKit.
    static func retirePreviousBuild(in app: Bundle = .main) {
        guard let plugins = app.builtInPlugInsURL,
              let installed = Bundle(url: plugins.appendingPathComponent("AgentMeterWidget.appex"))?.executableURL,
              let matches = output("/usr/bin/pgrep", ["-x", "-u", String(getuid()), "AgentMeterWidget"])
        else { return }

        for line in matches.split(separator: "\n") {
            guard let pid = pid_t(line), pid > 1, let start = startTime(pid) else { continue }
            // ps comm gives the original executable path (no arguments).
            // proc_pidpath follows the binary when the old app is moved.
            var bytes = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
            let length = proc_pidpath(pid, &bytes, UInt32(bytes.count))
            guard length > 0, let path = String(bytes: bytes.prefix(Int(length)), encoding: .utf8),
                  path != installed.path,
                  output("/bin/ps", ["-ww", "-p", String(pid), "-o", "comm="]) == installed.path,
                  isOlderBuild(at: URL(fileURLWithPath: path), installed: installed),
                  startTime(pid) == start else { continue }
            kill(pid, SIGTERM)
        }
    }

    private static func startTime(_ pid: pid_t) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_uid == getuid() else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    private static func output(_ executable: String, _ arguments: [String]) -> String? {
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines)
    }

    static func isOlderBuild(at mapped: URL, installed: URL) -> Bool {
        guard mapped.path != installed.path, let previous = build(at: mapped), let current = build(at: installed)
        else { return false }
        return previous < current
    }

    private static func build(at executable: URL) -> Int? {
        let root = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let bundle = Bundle(url: root), bundle.bundleIdentifier == identifier,
              bundle.executableURL?.path == executable.path,
              let version = bundle.infoDictionary?["CFBundleVersion"] as? String
        else { return nil }
        return Int(version)
    }
}
