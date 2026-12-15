import CoreFoundation
import Darwin
import Foundation

/// Persist only validated quotas from the Claude Code status line.
enum ClaudeLimits {
    private static let name = "claude-limits-v1.json"

    static func record(_ data: Data, at now: Date = Date(),
                       home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        guard data.count <= 1_048_576,
              let status = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let limits = status["rate_limits"] as? [String: Any] else { return }

        var samples: [Quota] = []
        for (key, minutes) in [("five_hour", 300), ("seven_day", 10_080)] {
            guard let window = limits[key] as? [String: Any],
                  let used = window["used_percentage"] as? NSNumber, CFGetTypeID(used) != CFBooleanGetTypeID(),
                  let reset = window["resets_at"] as? NSNumber, CFGetTypeID(reset) != CFBooleanGetTypeID(),
                  reset.doubleValue > 0, reset.doubleValue.rounded() == reset.doubleValue else { continue }
            let quota = Quota(agent: .claude, minutes: minutes, used: used.doubleValue,
                              reset: Date(timeIntervalSince1970: reset.doubleValue), observed: now)
            if quota.valid(at: now) { samples.append(quota) }
        }
        guard !samples.isEmpty else { return }

        // The directory lock survives file replacement. Concurrent sessions may each
        // supply only one window and finish in a different order from arrival.
        guard let directory = try openDirectory(home, create: true) else { throw CocoaError(.fileWriteUnknown) }
        defer { close(directory) }
        try lock(directory)
        guard fchmod(directory, 0o700) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        let quotas = try merged(samples, in: directory, at: now)
        let output = try JSONEncoder().encode(quotas)
        let temporary = ".claude-\(UUID().uuidString)"
        let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { unlinkat(directory, temporary, 0) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try file.write(contentsOf: output)
        try file.close()
        guard renameat(directory, temporary, directory, name) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    static func read(at now: Date = Date(), home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [Quota] {
        guard let directory = try? openDirectory(home, create: false) else { return [] }
        defer { close(directory) }
        return (try? merged([], in: directory, at: now)) ?? []
    }

    static func clear(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        guard let directory = try openDirectory(home, create: false) else { return }
        defer { close(directory) }
        try lock(directory)
        var info = stat()
        if fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return }
            throw CocoaError(.fileReadNoPermission)
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(), info.st_nlink == 1,
              unlinkat(directory, name, 0) == 0 else { throw CocoaError(.fileWriteNoPermission) }
    }

    // Keep status line execution bounded even if another process holds the lock.
    private static func lock(_ directory: Int32) throws {
        for _ in 0..<50 {
            if flock(directory, LOCK_EX | LOCK_NB) == 0 { return }
            guard errno == EWOULDBLOCK else { break }
            usleep(2_000)
        }
        throw CocoaError(.fileWriteUnknown)
    }

    private static func merged(_ samples: [Quota], in directory: Int32, at now: Date) throws -> [Quota] {
        var summary = Summary(updated: now, days: [])
        summary.merge(samples, at: now)
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0, errno == ENOENT { return summary.quotas }
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_nlink <= 1 else { throw CocoaError(.fileReadNoPermission) }
        if let bytes = try file.read(upToCount: 4097), bytes.count <= 4096,
           let cached = try? JSONDecoder().decode([Quota].self, from: bytes) {
            summary.merge(cached.filter { $0.agent == .claude }, at: now)
        }
        return summary.quotas
    }

    // Traverse relative to opened directories so even a swapped symlink cannot redirect a write.
    private static func openDirectory(_ home: URL, create: Bool) throws -> Int32? {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var directory = open(home.path, flags)
        if directory < 0, errno == ENOENT {
            guard create else { return nil }
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            directory = open(home.path, flags)
        }
        guard directory >= 0 else { throw CocoaError(.fileReadNoPermission) }
        for component in ["Library", "Application Support", "dev.agentmeter.mac"] {
            if create { _ = mkdirat(directory, component, 0o700) }
            let next = openat(directory, component, flags)
            let missing = next < 0 && errno == ENOENT
            close(directory)
            if missing { return nil }
            guard next >= 0 else { throw CocoaError(.fileReadNoPermission) }
            directory = next
        }
        var info = stat()
        guard fstat(directory, &info) == 0, info.st_uid == geteuid() else {
            close(directory)
            throw CocoaError(.fileReadNoPermission)
        }
        return directory
    }
}
