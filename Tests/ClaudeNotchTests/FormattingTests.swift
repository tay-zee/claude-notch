import XCTest
import SwiftUI
@testable import ClaudeNotch

final class FormattingTests: XCTestCase {
    func testResetCountdown() {
        XCTAssertEqual(resetText(Date().addingTimeInterval(45 * 60 + 30)), "resets in 45m")
        XCTAssertEqual(resetText(Date().addingTimeInterval(2 * 3600 + 10 * 60 + 5)), "resets in 2h 10m")
        XCTAssertEqual(resetText(Date().addingTimeInterval(2 * 86400 + 14 * 3600 + 60)), "resets in 2d 14h")
        XCTAssertEqual(resetText(Date().addingTimeInterval(-5)), "resetting…")
        XCTAssertNil(resetText(nil))
    }

    func testResetClockAddsTheWeekdayOnceItIsNotToday() {
        let soon = Date().addingTimeInterval(3600)
        let later = Date().addingTimeInterval(3 * 86400)
        let weekday = DateFormatter(); weekday.dateFormat = "EEE"
        let soonText = resetClockText(soon)!
        let laterText = resetClockText(later)!
        XCTAssertEqual(soonText.hasPrefix(weekday.string(from: soon)),
                       !Calendar.current.isDateInToday(soon), "got \(soonText)")
        XCTAssertTrue(laterText.hasPrefix(weekday.string(from: later)), "got \(laterText)")
    }

    func testResetCaptionCombinesCountdownAndClock() {
        let caption = resetCaption(Date().addingTimeInterval(2 * 3600 + 5 * 60 + 30))!
        XCTAssertTrue(caption.hasPrefix("resets in 2h 5m · "), caption)
    }

    func testSeverityEscalatesColorButNeverRelaxesIt() {
        XCTAssertEqual(usageColor(20), usageGreen)
        XCTAssertEqual(usageColor(20, severity: .critical), usageRed)
        XCTAssertEqual(usageColor(60, severity: .normal), usageAmber)
        XCTAssertEqual(usageColor(85, severity: .normal), usageRed)
        XCTAssertEqual(usageColor(85, severity: .warning), usageRed)
    }

    func testForecastTextPrefersTheWindowThatRunsOutFirst() {
        let now = Date()
        var snap = UsageSnapshot()
        snap.session = UsageWindowInfo(percent: 50, resetsAt: now.addingTimeInterval(2 * 3600))
        snap.week = UsageWindowInfo(percent: 70, resetsAt: now.addingTimeInterval(3 * 86400))
        snap.sessionForecast = PaceForecast(percentPerHour: 10, runsOutAt: now.addingTimeInterval(5 * 3600))
        snap.weekForecast = PaceForecast(percentPerHour: 1, runsOutAt: now.addingTimeInterval(30 * 3600))

        let line = forecastText(snap)!
        XCTAssertTrue(line.urgent)
        XCTAssertTrue(line.text.hasPrefix("weekly pace 24%/day · caps out "), line.text)

        snap.weekForecast = nil
        let session = forecastText(snap)!
        XCTAssertFalse(session.urgent)
        XCTAssertEqual(session.text, "pace 10%/h · clears the reset")
    }

    func testHeadlineForecastFollowsTheHeadlineMeter() {
        let now = Date()
        var snap = UsageSnapshot()
        snap.week = UsageWindowInfo(percent: 70, resetsAt: now.addingTimeInterval(3 * 86400))
        snap.weekForecast = PaceForecast(percentPerHour: 1, runsOutAt: now.addingTimeInterval(30 * 3600))
        XCTAssertEqual(snap.headline, .week)
        XCTAssertTrue(snap.headlineOnPaceToRunOut)
    }

    func testExpandedPanelHeightFollowsItsRows() {
        var snap = UsageSnapshot()
        snap.session = UsageWindowInfo(percent: 10, resetsAt: nil)
        snap.week = UsageWindowInfo(percent: 10, resetsAt: nil)
        let base = ExpandedContent.contentHeight(for: snap, sessions: [])
        XCTAssertGreaterThan(base, 0)

        snap.scopedWeeks = [ScopedUsage(name: "Fable", window: UsageWindowInfo(percent: 1, resetsAt: nil))]
        let withFable = ExpandedContent.contentHeight(for: snap, sessions: [])
        XCTAssertEqual(withFable, base, "one short row still fits beside the ring")

        snap.credits = UsageCredits(isEnabled: true, usedDollars: 1, monthlyLimitDollars: 10, utilization: 10, currency: "USD")
        snap.activity = LocalActivity(tokens: 10, hourly: [Int](repeating: 1, count: 24),
                                      byModel: [.init(name: "Fable", tokens: 6), .init(name: "Opus", tokens: 4)])
        let full = ExpandedContent.contentHeight(for: snap, sessions: [])
        XCTAssertGreaterThan(full, withFable)

        let session = LiveSession(id: 1, project: "a", state: .working, since: Date(), startedAt: Date())
        let one = ExpandedContent.contentHeight(for: snap, sessions: [session])
        let four = ExpandedContent.contentHeight(for: snap, sessions: [session, session, session, session])
        XCTAssertGreaterThan(one, full)
        XCTAssertEqual(four, ExpandedContent.contentHeight(for: snap, sessions: [session, session, session]),
                       "the footer caps at three rows")
    }

    func testCreditsText() {
        XCTAssertEqual(creditsText(UsageCredits(isEnabled: true, usedDollars: 12.5, monthlyLimitDollars: 200, utilization: 6.25, currency: "USD")),
                       "$12.50 of $200 this month")
        XCTAssertEqual(creditsText(UsageCredits(isEnabled: true, usedDollars: 3.25, monthlyLimitDollars: nil, utilization: nil, currency: "USD")),
                       "$3.25 this month · no limit")
    }
}
