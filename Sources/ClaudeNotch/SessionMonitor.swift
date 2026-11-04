import Foundation
import Combine
import Darwin

/// A running Claude Code session, read hook-free from the registry Claude
/// Code keeps in `~/.claude/sessions/<pid>.json` (status busy/idle, working
/// directory, timestamps). Nothing is installed into the user's settings.
struct LiveSession: Equatable, Identifiable {
    enum State: Equatable {
        case working   // Claude is processing a turn
        case finished  // went idle within the last few minutes: your turn
        case idle      // open, waiting, nothing recent
    }

    var id: Int32 // pid
    var project: String
    var state: State
    /// When the state last changed.
    var since: Date
    var startedAt: Date
}

enum SessionRegistry {
    /// How long after a session goes idle it still counts as "just finished".
    static let finishedWindow: TimeInterval = 300

    /// Builds a session from one registry file. `isAlive` is injectable so
    /// tests can run without real processes.
    static func session(from json: [String: Any], now: Date, isAlive: (Int32) -> Bool) -> LiveSession? {
        guard let pid = (json["pid"] as? NSNumber)?.int32Value, isAlive(pid) else { return nil }
        let cwd = (json["cwd"] as? String) ?? ""
        let project = (cwd as NSString).lastPathComponent
        let statusAt = millis(json["statusUpdatedAt"]) ?? millis(json["updatedAt"]) ?? now
        let state: LiveSession.State
        if (json["status"] as? String) == "busy" {
            state = .working
        } else if now.timeIntervalSince(statusAt) < finishedWindow {
            state = .finished
        } else {
            state = .idle
        }
        return LiveSession(
            id: pid,
            project: project.isEmpty ? "session" : project,
            state: state,
            since: statusAt,
            startedAt: millis(json["startedAt"]) ?? statusAt
        )
    }

    /// Working first, then just-finished, then idle; most recent change first.
    static func sorted(_ sessions: [LiveSession]) -> [LiveSession] {
        func rank(_ s: LiveSession.State) -> Int {
            switch s { case .working: return 0; case .finished: return 1; case .idle: return 2 }
        }
        return sessions.sorted {
            let (a, b) = (rank($0.state), rank($1.state))
            return a != b ? a < b : $0.since > $1.since
        }
    }

    static func scan(now: Date = Date()) -> [LiveSession] {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/sessions")
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return [] }
        var found: [LiveSession] = []
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let session = session(from: json, now: now, isAlive: isClaudeProcess)
            else { continue }
            found.append(session)
        }
        return sorted(found)
    }

    /// True when `pid` is alive and is a Claude Code process (registry files
    /// outlive their processes, and pids get reused).
    static func isClaudeProcess(_ pid: Int32) -> Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return false }
        let comm = withUnsafePointer(to: &info.kp_proc.p_comm) { ptr in
            String(cString: UnsafeRawPointer(ptr).assumingMemoryBound(to: CChar.self))
        }
        return comm.lowercased().contains("claude")
    }

    private static func millis(_ any: Any?) -> Date? {
        guard let ms = (any as? NSNumber)?.doubleValue, ms > 0 else { return nil }
        return Date(timeIntervalSince1970: ms / 1000)
    }
}

/// Polls the session registry every few seconds while the notch is visible.
@MainActor
final class SessionMonitor: ObservableObject {
    @Published private(set) var sessions: [LiveSession] = []
    private var timer: Timer?
    private var active = true

    init(sessions: [LiveSession] = []) {
        self.sessions = sessions
    }

    var hasWorking: Bool { sessions.contains { $0.state == .working } }

    func start() {
        tick()
        startTimerIfNeeded()
    }

    func setActive(_ isActive: Bool) {
        guard isActive != active else { return }
        active = isActive
        if isActive {
            startTimerIfNeeded()
            tick()
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    private func startTimerIfNeeded() {
        guard active, timer == nil else { return }
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        Task.detached(priority: .utility) { [weak self] in
            let found = SessionRegistry.scan()
            await MainActor.run { [weak self] in
                guard let self, self.sessions != found else { return }
                self.sessions = found
            }
        }
    }
}
