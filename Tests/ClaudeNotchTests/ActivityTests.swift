import XCTest
@testable import ClaudeNotch

final class ActivityTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: Local activity

    func testHourlyBucketsAndModelSplit() {
        let activity = LocalActivity.build(samples: [
            (now.addingTimeInterval(-30), "claude-fable-5-1", 700),
            (now.addingTimeInterval(-3700), "claude-opus-5-5", 200),
            (now.addingTimeInterval(-3800), "claude-fable-5-1", 100),
            (now.addingTimeInterval(-25 * 3600), "claude-haiku-5-5", 999), // too old
            (now.addingTimeInterval(60), "claude-haiku-5-5", 5),            // future clock skew: dropped
        ], now: now)
        XCTAssertEqual(activity.tokens, 1000)
        XCTAssertEqual(activity.hourly.count, 24)
        XCTAssertEqual(activity.hourly[23], 700, "the current hour is the last bucket")
        XCTAssertEqual(activity.hourly[22], 300)
        XCTAssertEqual(activity.byModel.map(\.name), ["Fable", "Opus"])
        XCTAssertEqual(activity.byModel.first?.tokens, 800)
    }

    func testModelDisplayNames() {
        XCTAssertEqual(LocalActivity.displayName(forModel: "claude-fable-5-1"), "Fable")
        XCTAssertEqual(LocalActivity.displayName(forModel: "claude-opus-5-5"), "Opus")
        XCTAssertEqual(LocalActivity.displayName(forModel: "claude-sonnet-5-5"), "Sonnet")
        XCTAssertEqual(LocalActivity.displayName(forModel: "claude-haiku-5-5"), "Haiku")
        XCTAssertEqual(LocalActivity.displayName(forModel: ""), "Other")
    }

    // MARK: Session registry

    private func registry(pid: Int, status: String, statusAgo: TimeInterval, cwd: String = "/Users/me/Development/Claude Notch") -> [String: Any] {
        [
            "pid": pid,
            "sessionId": "abc",
            "cwd": cwd,
            "startedAt": (now.timeIntervalSince1970 - 3600) * 1000,
            "status": status,
            "statusUpdatedAt": (now.timeIntervalSince1970 - statusAgo) * 1000,
            "updatedAt": (now.timeIntervalSince1970 - statusAgo) * 1000,
        ]
    }

    func testBusySessionIsWorking() {
        let s = SessionRegistry.session(from: registry(pid: 10, status: "busy", statusAgo: 5), now: now, isAlive: { _ in true })!
        XCTAssertEqual(s.state, .working)
        XCTAssertEqual(s.project, "Claude Notch")
        XCTAssertEqual(s.id, 10)
    }

    func testRecentlyIdleSessionIsFinishedThenIdle() {
        let fresh = SessionRegistry.session(from: registry(pid: 11, status: "idle", statusAgo: 60), now: now, isAlive: { _ in true })!
        XCTAssertEqual(fresh.state, .finished)
        let stale = SessionRegistry.session(from: registry(pid: 12, status: "idle", statusAgo: 3600), now: now, isAlive: { _ in true })!
        XCTAssertEqual(stale.state, .idle)
    }

    func testDeadProcessIsSkipped() {
        XCTAssertNil(SessionRegistry.session(from: registry(pid: 13, status: "busy", statusAgo: 1), now: now, isAlive: { _ in false }))
    }

    func testSortingPutsWorkingFirstThenMostRecent() {
        let idle = LiveSession(id: 1, project: "a", state: .idle, since: now.addingTimeInterval(-5000), startedAt: now)
        let done = LiveSession(id: 2, project: "b", state: .finished, since: now.addingTimeInterval(-100), startedAt: now)
        let workOld = LiveSession(id: 3, project: "c", state: .working, since: now.addingTimeInterval(-300), startedAt: now)
        let workNew = LiveSession(id: 4, project: "d", state: .working, since: now.addingTimeInterval(-10), startedAt: now)
        XCTAssertEqual(SessionRegistry.sorted([idle, done, workOld, workNew]).map(\.id), [4, 3, 2, 1])
    }

    func testSessionStateText() {
        let working = LiveSession(id: 1, project: "a", state: .working, since: now.addingTimeInterval(-125), startedAt: now)
        XCTAssertEqual(sessionStateText(working, now: now), "working · 2m")
        let done = LiveSession(id: 2, project: "b", state: .finished, since: now.addingTimeInterval(-30), startedAt: now)
        XCTAssertEqual(sessionStateText(done, now: now), "done · <1m ago")
        let idle = LiveSession(id: 3, project: "c", state: .idle, since: now.addingTimeInterval(-3 * 3600 - 300), startedAt: now)
        XCTAssertEqual(sessionStateText(idle, now: now), "idle · 3h 5m")
    }

    // MARK: Status page

    func testServiceStatusParsing() {
        let ok = ServiceStatus.parse(["status": ["indicator": "none", "description": "All Systems Operational"]])!
        XCTAssertEqual(ok.level, .operational)
        XCTAssertTrue(ok.isOperational)
        let degraded = ServiceStatus.parse(["status": ["indicator": "minor", "description": "Partial System Outage"]])!
        XCTAssertEqual(degraded.level, .minor)
        XCTAssertEqual(degraded.description, "Partial System Outage")
        XCTAssertNil(ServiceStatus.parse(["page": [:]]))
    }

    // MARK: Budget line

    func testElapsedFractionUsesTheWindowLength() {
        let session = UsageWindowInfo(percent: 50, resetsAt: now.addingTimeInterval(2 * 3600))
        XCTAssertEqual(elapsedFraction(of: session, meter: .session, now: now)!, 0.6, accuracy: 0.0001)
        let week = UsageWindowInfo(percent: 50, resetsAt: now.addingTimeInterval(7 * 86400 * 0.25))
        XCTAssertEqual(elapsedFraction(of: week, meter: .week, now: now)!, 0.75, accuracy: 0.0001)
        XCTAssertNil(elapsedFraction(of: UsageWindowInfo(percent: 1, resetsAt: nil), meter: .week, now: now))
        XCTAssertNil(elapsedFraction(of: UsageWindowInfo(percent: 1, resetsAt: now.addingTimeInterval(-5)), meter: .week, now: now))
    }
}
