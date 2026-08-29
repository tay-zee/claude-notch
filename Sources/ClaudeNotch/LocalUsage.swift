import Foundation

/// Approximate token throughput over the last 24h, computed from the JSONL
/// transcripts Claude Code writes under ~/.claude/projects.
enum LocalUsage {
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func tokensLast24h() -> Int? {
        let fm = FileManager.default
        let root = fm.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let cutoff = Date().addingTimeInterval(-24 * 3600)
        var total = 0
        var found = false

        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl",
                  let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let mtime = vals.contentModificationDate, mtime >= cutoff,
                  (vals.fileSize ?? 0) < 100_000_000,
                  let text = try? String(contentsOf: url, encoding: .utf8)
            else { continue }

            for line in text.split(separator: "\n") {
                guard line.contains("\"usage\""),
                      let ts = timestamp(in: line), ts >= cutoff,
                      let data = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let message = obj["message"] as? [String: Any],
                      let usage = message["usage"] as? [String: Any]
                else { continue }
                for key in ["input_tokens", "output_tokens", "cache_creation_input_tokens"] {
                    total += (usage[key] as? NSNumber)?.intValue ?? 0
                }
                found = true
            }
        }
        return found ? total : nil
    }

    /// Cheaply pulls the value of `"timestamp":"..."` out of a JSONL line
    /// without parsing the whole object.
    private static func timestamp(in line: Substring) -> Date? {
        guard let keyRange = line.range(of: "\"timestamp\":\"") else { return nil }
        let rest = line[keyRange.upperBound...]
        guard let endQuote = rest.firstIndex(of: "\"") else { return nil }
        let value = String(rest[..<endQuote])
        return isoFractional.date(from: value) ?? iso.date(from: value)
    }
}
