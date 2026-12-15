import Darwin
import Foundation

/// Only an explicit toggle edits Claude Code's user settings. Keep any previous
/// command inline so neither a separate copy of settings nor a backup is needed.
struct ClaudeIntegration {
    let settings: URL
    let executable: URL

    static var currentUser: Self {
        let location = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] ?? ""
        let directory = location.hasPrefix("/")
            ? URL(fileURLWithPath: location, isDirectory: true)
            : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        return Self(settings: directory.appendingPathComponent("settings.json"),
                    executable: Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
    }

    private struct Settings: Decodable {
        let statusLine: Line?
        let disableAllHooks: Bool?
        let allowManagedHooksOnly: Bool?
    }

    private struct Line: Decodable {
        let type: String
        let command: String
    }

    private enum Failure: Error { case unsupported, changed, unsafe }
    private static let byteLimit = 4_194_304

    private var invocation: String {
        let path = "'" + executable.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "if [ -x \(path) ]; then \(path) --claude-statusline"
    }

    private var standalone: String { invocation + "; fi" }
    private var prefix: String { invocation + "-pass; else /bin/cat; fi | (\n" }

    private func isWrapped(_ command: String) -> Bool {
        command.hasPrefix(prefix) && command.hasSuffix("\n)")
    }

    var isLinked: Bool {
        guard let bytes = try? current(), let line = try? JSONDecoder().decode(Settings.self, from: bytes).statusLine,
              line.type == "command" else { return false }
        return line.command == standalone || isWrapped(line.command)
    }

    func setLinked(_ enabled: Bool) throws {
        let before = try current()
        var data = before ?? Data("{}\n".utf8)
        let config = try JSONDecoder().decode(Settings.self, from: data)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              !enabled || (config.disableAllHooks != true && config.allowManagedHooksOnly != true),
              !enabled || FileManager.default.isExecutableFile(atPath: executable.path),
              executable.path.rangeOfCharacter(from: .newlines) == nil else { throw Failure.unsupported }

        if let line = config.statusLine {
            guard line.type == "command", !line.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let fields = object["statusLine"] as? [String: Any], fields["shell"] == nil else {
                throw Failure.unsupported
            }
            let command = line.command
            let replacement: String?
            if enabled {
                if command == standalone || isWrapped(command) { return }
                // Don't nest a second copy around a moved or manually edited installation.
                guard !command.contains("--claude-statusline") else { throw Failure.changed }
                replacement = prefix + command + "\n)"
            } else if isWrapped(command) {
                replacement = String(command.dropFirst(prefix.count).dropLast(2))
            } else if command == standalone && fields.count == 2 {
                replacement = nil
            } else {
                if command.contains("--claude-statusline") { throw Failure.changed }
                return // A user replacement always wins.
            }

            let lineMember = try Self.member("statusLine", in: data)
            if let replacement {
                let token = try Self.member("command", in: data[lineMember.value])
                data.replaceSubrange(token.value, with: try Self.encode(replacement))
            } else {
                data.removeSubrange(lineMember.whole)
            }
        } else {
            guard object["statusLine"] == nil else { throw Failure.unsupported }
            guard enabled else { return }
            guard let end = data.lastIndex(of: 125) else { throw Failure.unsupported }
            let line = try Self.encode(["type": "command", "command": standalone])
            let separator = object.isEmpty ? "" : ","
            data.insert(contentsOf: Data((separator + "\n  \"statusLine\": ").utf8) + line + Data([10]), at: end)
        }

        guard data.count <= Self.byteLimit else { throw Failure.unsupported }
        let result = try JSONDecoder().decode(Settings.self, from: data)
        if enabled {
            guard let line = result.statusLine, line.command == standalone || isWrapped(line.command) else {
                throw Failure.unsupported
            }
        }
        try replace(data, original: before)
    }

    private static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return try encoder.encode(value)
    }

    // Locate only a direct member of an already validated JSON object. Update its
    // bytes in place, leaving unrelated settings, number precision and formatting intact.
    private static func member(_ name: String, in bytes: Data) throws -> (value: Range<Int>, whole: Range<Int>) {
        var start: Int?
        var separator: Int?
        var previousComma: Int?
        var depth = 0
        var quoted = false
        var escaped = false
        var match: (Range<Int>, Range<Int>)?
        for i in bytes.indices {
            let byte = bytes[i]
            if quoted {
                if escaped { escaped = false }
                else if byte == 92 { escaped = true }
                else if byte == 34 { quoted = false }
                continue
            }
            if byte == 34 { quoted = true }
            if depth == 1 && byte == 58 { separator = i }
            if depth == 1, let start, byte == 44 || byte == 125 {
                let field = bytes[start..<i]
                if let colon = separator,
                   try JSONDecoder().decode(String.self, from: field[..<colon]) == name {
                    guard match == nil else { throw Failure.unsupported }
                    let whitespace: Set<UInt8> = [9, 10, 13, 32]
                    let value = field[(colon + 1)...]
                    guard let left = value.firstIndex(where: { !whitespace.contains($0) }),
                          let right = value.lastIndex(where: { !whitespace.contains($0) }) else {
                        throw Failure.unsupported
                    }
                    let end = previousComma == nil && byte == 44 ? i + 1 : i
                    match = (left..<(right + 1), (previousComma ?? start)..<end)
                }
                previousComma = i
                separator = nil
            }
            if byte == 123 || byte == 91 { depth += 1 }
            if byte == 125 || byte == 93 { depth -= 1 }
            if depth == 1 && (byte == 123 || byte == 44) { start = i + 1 }
        }
        guard let match else { throw Failure.unsupported }
        return match
    }

    private func current() throws -> Data? {
        let folder = settings.deletingLastPathComponent()
        var info = stat()
        guard lstat(folder.path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw Failure.unsafe
        }
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid() else { throw Failure.unsafe }
        let fd = open(settings.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw Failure.unsafe
        }
        defer { close(fd) }
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_uid == geteuid(), info.st_size <= Self.byteLimit else { throw Failure.unsafe }
        let data = try FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: Self.byteLimit + 1) ?? Data()
        guard data.count == info.st_size else { throw Failure.changed }
        return data
    }

    private func replace(_ data: Data, original: Data?) throws {
        let folder = settings.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let temporary = folder.appendingPathComponent(".agent-meter-\(UUID().uuidString)")
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.unsafe }
        defer { unlink(temporary.path) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try file.write(contentsOf: data)
        guard try current() == original else { throw Failure.changed }
        if original != nil {
            var info = stat()
            guard lstat(settings.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_mode & S_IWUSR != 0, fchmod(fd, info.st_mode & 0o777) == 0 else {
                throw Failure.unsafe
            }
        }
        try file.close()
        let flags = original == nil ? UInt32(RENAME_EXCL) : 0
        guard renamex_np(temporary.path, settings.path, flags) == 0 else { throw Failure.changed }
    }
}
