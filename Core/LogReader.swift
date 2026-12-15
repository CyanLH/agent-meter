import CoreFoundation
import CryptoKit
import Darwin
import Foundation

struct UsageEvent: Sendable {
    enum Key: Hashable, Sendable {
        case codex(Date, Int, Tokens)
        case codexSession(String, Int)
        case codexSessionEvent(String, Date, Tokens)
        case claude(String)
    }
    let key: Key
    var time: Date
    var tokens: Tokens
}

private func count(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
          (0...1_000_000_000_000).contains(number.intValue),
          number.doubleValue == Double(number.intValue) else { return nil }
    return number.intValue
}

private typealias Object = [String: Any]

/// The on-disk log remains the source of truth. Complete records are parsed only once per file version.
struct LogReader {
    private struct FileVersion: Equatable {
        let device: dev_t
        let inode: UInt64
        let size: UInt64
        let seconds: Int
        let nanos: Int
        let changeSeconds: Int
        let changeNanos: Int

        init(_ info: stat) throws {
            guard info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0 else {
                throw CocoaError(.fileReadUnknown)
            }
            device = info.st_dev
            inode = info.st_ino
            size = UInt64(info.st_size)
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
            changeSeconds = info.st_ctimespec.tv_sec
            changeNanos = info.st_ctimespec.tv_nsec
        }
    }

    let agent: Agent
    var offset: UInt64 = 0
    var modified: Date = .distantPast
    var inode: UInt64 = 0
    var events: [UsageEvent] = []
    var limits: [Int: Quota] = [:]
    var incomplete = false
    private var version: FileVersion?
    private var fingerprint: SHA256.Digest?
    private var lineStart: UInt64 = 0
    private var partialHasMarker = false
    private var partialMarkerMatch = 0
    private var session: String?
    private var previous: Int?
    private var currentLimits: [Int: [Date: Quota]] = [:]
    private var futureLimits: [Quota] = []
    private var marker: Data { agent == .codex ? Self.markerCodex : Self.markerClaude }
    private static let markerCodex = Data("\"token_count\"".utf8)
    private static let markerClaude = Data("\"usage\"".utf8)
    private static let sessionMarker = Data("\"session_meta\"".utf8)
    private static let chunkSize = 512 * 1024
    private static let maxLineSize: UInt64 = 8 * 1024 * 1024

    init(agent: Agent) { self.agent = agent }

    mutating func update(_ url: URL, since start: Date) throws {
        try update(url, since: start, at: Date())
    }

    mutating func update(_ url: URL, since start: Date, at now: Date) throws {
        var completed = false
        defer {
            if !completed { self = LogReader(agent: agent) }
        }
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
        let listed = try FileVersion(info)
        if listed != version {
            let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard descriptor >= 0 else { throw CocoaError(.fileReadUnknown) }
            let stream = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? stream.close() }
            guard fstat(descriptor, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
            let opened = try FileVersion(info)
            if opened != version {
                if let version {
                    if opened.inode != version.inode || opened.device != version.device || opened.size <= offset {
                        self = LogReader(agent: agent)
                    } else if try fileFingerprint(stream, through: offset) != fingerprint {
                        // Truncation followed by a fast rewrite can grow past the old cursor.
                        self = LogReader(agent: agent)
                    }
                }
                let snapshot = try fileFingerprint(stream, through: opened.size)
                try read(stream, through: opened.size, since: start, at: now)
                guard fstat(descriptor, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
                let afterRead = try FileVersion(info)
                if afterRead != opened {
                    guard afterRead.size > opened.size,
                          try fileFingerprint(stream, through: opened.size) == snapshot else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                }
                version = opened
                fingerprint = snapshot
                inode = opened.inode
                modified = Date(timeIntervalSince1970: Double(opened.seconds) + Double(opened.nanos) / 1e9)
            }
        }
        refreshLimits(at: now)
        completed = true
    }

    private func fileFingerprint(_ stream: FileHandle, through end: UInt64) throws -> SHA256.Digest {
        let sampleSize = 512
        let headSize = Int(min(end, UInt64(sampleSize)))
        let tailSize = Int(min(end - UInt64(headSize), UInt64(sampleSize)))
        var hash = SHA256()
        hash.update(data: try readExactly(stream, at: 0, count: headSize))
        hash.update(data: try readExactly(stream, at: end - UInt64(tailSize), count: tailSize))
        return hash.finalize()
    }

    private func readExactly(_ stream: FileHandle, at position: UInt64, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        try stream.seek(toOffset: position)
        guard let bytes = try stream.read(upToCount: count), bytes.count == count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return bytes
    }

    private mutating func read(_ stream: FileHandle, through size: UInt64, since start: Date, at now: Date) throws {
        while offset < size {
            try autoreleasepool {
                let length = Int(min(size - offset, UInt64(Self.chunkSize)))
                let chunk = try readExactly(stream, at: offset, count: length)
                var begin = 0
                try chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                    guard let base = raw.baseAddress else { return }
                    while let delimiter = memchr(base + begin, 10, raw.count - begin) {
                        let end = UnsafeRawPointer(delimiter) - base
                        let lineSize = offset + UInt64(end) - lineStart
                        let piece = chunk[begin..<end]
                        if lineSize > Self.maxLineSize {
                            inspectPartial(piece)
                            if partialHasMarker { incomplete = true }
                        } else if lineStart == offset + UInt64(begin) {
                            parse(piece, since: start, at: now)
                        } else {
                            let line = try readExactly(stream, at: lineStart, count: Int(lineSize))
                            parse(line, since: start, at: now)
                        }
                        lineStart = offset + UInt64(end + 1)
                        partialMarkerMatch = 0
                        partialHasMarker = false
                        begin = end + 1
                    }
                }
                offset += UInt64(length)
                if begin < chunk.count { inspectPartial(chunk[begin...]) }
                if offset - lineStart > Self.maxLineSize && partialHasMarker { incomplete = true }
            }
        }
    }

    // Keep only the marker match across reads. An unfinished row is parsed when its newline arrives.
    private mutating func inspectPartial(_ piece: Data) {
        guard !partialHasMarker, !piece.isEmpty else { return }
        let marker = self.marker
        let edge = marker.count - 1
        let prefix = marker.prefix(partialMarkerMatch)
        if piece.range(of: marker) != nil || (prefix + piece.prefix(edge)).range(of: marker) != nil {
            partialHasMarker = true
            return
        }
        let tail = (prefix + piece.suffix(edge)).suffix(edge)
        partialMarkerMatch = (1...tail.count).reversed().first { tail.suffix($0).elementsEqual(marker.prefix($0)) } ?? 0
    }

    private mutating func parse(_ line: Data, since start: Date, at now: Date) {
        let hasMetrics = line.range(of: marker) != nil
        guard hasMetrics || (agent == .codex && session == nil && line.range(of: Self.sessionMarker) != nil) else { return }
        guard let row = try? JSONSerialization.jsonObject(with: line) as? Object else {
            if hasMetrics { incomplete = true }
            return
        }
        switch agent {
        case .codex:
            guard let payload = row["payload"] as? Object else { return }
            if row["type"] as? String == "session_meta", session == nil,
               let id = payload["id"] as? String, !id.isEmpty, id.utf8.count <= 512 {
                session = id
                return
            }
            guard row["type"] as? String == "event_msg", payload["type"] as? String == "token_count" else { return }
            guard let stamp = row["timestamp"] as? String, let time = Date.sampleTime(stamp) else {
                incomplete = true
                return
            }
            readLimits(payload["rate_limits"], observed: time, at: now)
            // A quota-only event can legitimately omit info or explicitly set it to null.
            guard let rawInfo = payload["info"], !(rawInfo is NSNull) else { return }
            guard let info = rawInfo as? Object else {
                if time >= start { incomplete = true }
                return
            }
            let cumulative = count((info["total_token_usage"] as? Object)?["total_tokens"])
            guard let last = info["last_token_usage"] as? Object,
                  let input = count(last["input_tokens"]), let output = count(last["output_tokens"]) else {
                if time >= start { incomplete = true }
                return
            }
            let duplicate = cumulative != nil && cumulative == previous
            if let cumulative { previous = cumulative }
            guard !duplicate, time >= start else { return }
            let cached = min(count(last["cached_input_tokens"]) ?? 0, input)
            // Reasoning tokens are included in output. Cache hits are already included in input.
            let usage = Tokens(input: input - cached, cached: cached, output: output)
            let key: UsageEvent.Key
            if let session {
                key = cumulative.map { .codexSession(session, $0) } ?? .codexSessionEvent(session, time, usage)
            } else {
                key = .codex(time, cumulative ?? -1, usage)
            }
            events.append(.init(key: key, time: time, tokens: usage))
        case .claude:
            guard row["type"] as? String == "assistant", let message = row["message"] as? Object,
                  message["model"] as? String != "<synthetic>", let stats = message["usage"] as? Object else { return }
            guard let stamp = row["timestamp"] as? String, let time = Date.sampleTime(stamp) else {
                incomplete = true
                return
            }
            guard time >= start else { return }
            guard let id = message["id"] as? String, !id.isEmpty, id.utf8.count <= 512,
                  let input = count(stats["input_tokens"]), let output = count(stats["output_tokens"]) else {
                incomplete = true
                return
            }
            let usage = Tokens(input: input + (count(stats["cache_creation_input_tokens"]) ?? 0),
                               cached: count(stats["cache_read_input_tokens"]) ?? 0, output: output)
            events.append(.init(key: .claude(id), time: time, tokens: usage))
        }
    }

    private mutating func readLimits(_ value: Any?, observed: Date, at now: Date) {
        guard let limit = value as? Object,
              limit["limit_id"] == nil || limit["limit_id"] as? String == "codex" else { return }
        for key in ["primary", "secondary"] {
            guard let window = limit[key] as? Object, let duration = count(window["window_minutes"]),
                  let percent = window["used_percent"] as? NSNumber, CFGetTypeID(percent) != CFBooleanGetTypeID(),
                  let reset = count(window["resets_at"]) else { continue }
            let sample = Quota(agent: agent, minutes: duration, used: percent.doubleValue,
                               reset: Date(timeIntervalSince1970: Double(reset)), observed: observed)
            guard sample.valid(at: observed), sample.reset > now else { continue }
            if observed > now.addingTimeInterval(60) {
                futureLimits.append(sample)
            } else {
                saveLimit(sample)
            }
        }
    }

    private mutating func saveLimit(_ sample: Quota) {
        if let old = currentLimits[sample.minutes]?[sample.reset], old.observed > sample.observed { return }
        currentLimits[sample.minutes, default: [:]][sample.reset] = sample
    }

    private mutating func refreshLimits(at now: Date) {
        let latestObservation = now.addingTimeInterval(60)
        if !futureLimits.isEmpty {
            let ready = futureLimits.filter { $0.observed <= latestObservation && $0.reset > now }
            futureLimits.removeAll { $0.observed <= latestObservation || $0.reset <= now }
            for sample in ready { saveLimit(sample) }
        }
        limits.removeAll(keepingCapacity: true)
        for duration in [300, 10_080] {
            guard var windows = currentLimits.removeValue(forKey: duration) else { continue }
            windows = windows.filter { $0.key > now }
            limits[duration] = windows.values.max {
                $0.observed == $1.observed ? $0.reset < $1.reset : $0.observed < $1.observed
            }
            if !windows.isEmpty { currentLimits[duration] = windows }
        }
    }
}
