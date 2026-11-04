import Foundation

/// Token throughput over the last 24h, computed from the JSONL transcripts
/// Claude Code writes under ~/.claude/projects: the total, an hourly
/// histogram, and the split by model.
struct LocalActivity: Equatable {
    struct ModelShare: Equatable {
        var name: String
        var tokens: Int
    }

    var tokens: Int
    /// 24 hourly buckets, oldest first; the last one is the current hour.
    var hourly: [Int]
    /// Largest share first.
    var byModel: [ModelShare]

    static func build(samples: [(time: Date, model: String, tokens: Int)], now: Date) -> LocalActivity {
        var hourly = [Int](repeating: 0, count: 24)
        var perModel: [String: Int] = [:]
        var total = 0
        for sample in samples {
            let age = now.timeIntervalSince(sample.time)
            guard age >= 0, age < 24 * 3600 else { continue }
            let hoursAgo = Int(age / 3600)
            hourly[23 - hoursAgo] += sample.tokens
            perModel[displayName(forModel: sample.model), default: 0] += sample.tokens
            total += sample.tokens
        }
        let shares = perModel.map { ModelShare(name: $0.key, tokens: $0.value) }
            .sorted { $0.tokens != $1.tokens ? $0.tokens > $1.tokens : $0.name < $1.name }
        return LocalActivity(tokens: total, hourly: hourly, byModel: shares)
    }

    /// "claude-fable-5-1" → "Fable", "claude-opus-5-5" → "Opus", …
    static func displayName(forModel id: String) -> String {
        let lower = id.lowercased()
        for family in ["fable", "opus", "sonnet", "haiku", "mythos"] where lower.contains(family) {
            return family.prefix(1).uppercased() + family.dropFirst()
        }
        return id.isEmpty ? "Other" : id
    }
}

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

    static func activity(now: Date = Date()) -> LocalActivity? {
        let fm = FileManager.default
        let root = fm.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let cutoff = now.addingTimeInterval(-24 * 3600)
        var samples: [(time: Date, model: String, tokens: Int)] = []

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
                var tokens = 0
                for key in ["input_tokens", "output_tokens", "cache_creation_input_tokens"] {
                    tokens += (usage[key] as? NSNumber)?.intValue ?? 0
                }
                samples.append((ts, (message["model"] as? String) ?? "", tokens))
            }
        }
        return samples.isEmpty ? nil : LocalActivity.build(samples: samples, now: now)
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
