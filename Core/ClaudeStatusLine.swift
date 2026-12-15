import Foundation

enum ClaudeStatusLine {
    /// Stream unmodified stdin to the pre-existing status line, even when it is
    /// too large to parse. Never print diagnostics or save the original payload.
    static func consume(input: FileHandle, forwardingTo output: FileHandle?,
                        home: URL = FileManager.default.homeDirectoryForCurrentUser,
                        isLinked: () -> Bool = { ClaudeIntegration.currentUser.isLinked }) {
        let observed = Date()
        var buffer = Data()
        var oversized = false
        do {
            while let chunk = try input.read(upToCount: 65_536), !chunk.isEmpty {
                try? output?.write(contentsOf: chunk)
                if !oversized {
                    if buffer.count + chunk.count <= 1_048_576 {
                        buffer.append(chunk)
                    } else {
                        oversized = true
                        buffer.removeAll()
                    }
                }
            }
            // A session can still hold an earlier command after the user turns linking off.
            if !oversized && isLinked() { try ClaudeLimits.record(buffer, at: observed, home: home) }
        } catch {
            // A local read or cache error must not replace the user's status line.
        }
    }
}
