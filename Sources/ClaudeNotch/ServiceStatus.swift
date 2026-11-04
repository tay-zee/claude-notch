import Foundation

/// Claude's public status page (status.claude.com, a Statuspage site).
struct ServiceStatus: Equatable {
    enum Level: Equatable {
        case operational, minor, major, critical, unknown
    }

    var level: Level
    var description: String

    var isOperational: Bool { level == .operational }

    /// Parses the Statuspage `/api/v2/status.json` body.
    static func parse(_ json: [String: Any]) -> ServiceStatus? {
        guard let status = json["status"] as? [String: Any],
              let indicator = status["indicator"] as? String else { return nil }
        let level: Level
        switch indicator.lowercased() {
        case "none": level = .operational
        case "minor": level = .minor
        case "major": level = .major
        case "critical": level = .critical
        default: level = .unknown
        }
        let description = (status["description"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ServiceStatus(level: level, description: description.isEmpty ? indicator : description)
    }

    static func fetch() async -> ServiceStatus? {
        var request = URLRequest(url: URL(string: "https://status.claude.com/api/v2/status.json")!)
        request.timeoutInterval = 10
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return parse(json)
    }
}
