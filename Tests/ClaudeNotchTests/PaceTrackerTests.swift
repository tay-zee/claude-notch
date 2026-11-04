import XCTest
@testable import ClaudeNotch

final class PaceTrackerTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testSessionNeedsTenMinutesOfMovement() {
        var tracker = PaceTracker.session
        XCTAssertNil(tracker.record(percent: 10, at: t0))
        XCTAssertNil(tracker.record(percent: 12, at: t0.addingTimeInterval(300)))
        let forecast = tracker.record(percent: 14, at: t0.addingTimeInterval(600))
        XCTAssertNotNil(forecast)
        // 4% over 10 minutes = 24%/h; 86% left → 3h35m from now.
        XCTAssertEqual(forecast!.percentPerHour, 24, accuracy: 0.01)
        XCTAssertEqual(forecast!.runsOutAt.timeIntervalSince(t0.addingTimeInterval(600)),
                       86.0 / 24.0 * 3600, accuracy: 1)
    }

    func testFlatUsageGivesNoForecast() {
        var tracker = PaceTracker.session
        _ = tracker.record(percent: 10, at: t0)
        XCTAssertNil(tracker.record(percent: 10, at: t0.addingTimeInterval(1200)))
    }

    func testRolloverClearsSamples() {
        var tracker = PaceTracker.session
        _ = tracker.record(percent: 50, at: t0)
        _ = tracker.record(percent: 60, at: t0.addingTimeInterval(900))
        XCTAssertNil(tracker.record(percent: 2, at: t0.addingTimeInterval(1000)))
        XCTAssertEqual(tracker.samples.count, 1)
    }

    func testWeeklyPaceAveragesOverHoursAndThinsSamples() {
        var tracker = PaceTracker.weekly
        _ = tracker.record(percent: 40, at: t0)
        _ = tracker.record(percent: 40, at: t0.addingTimeInterval(60))   // too soon: thinned
        XCTAssertEqual(tracker.samples.count, 1)
        XCTAssertNil(tracker.record(percent: 41, at: t0.addingTimeInterval(3600)))
        let forecast = tracker.record(percent: 43, at: t0.addingTimeInterval(3 * 3600))
        XCTAssertNotNil(forecast, "three hours and a 3% rise is enough for a weekly pace")
        XCTAssertEqual(forecast!.percentPerHour, 1, accuracy: 0.001)
    }

    func testWeeklySamplesRoundTripThroughStorage() {
        var tracker = PaceTracker.weekly
        _ = tracker.record(percent: 40, at: t0)
        _ = tracker.record(percent: 42, at: t0.addingTimeInterval(7200))
        let stored = tracker.storedSamples
        var restored = PaceTracker.weekly
        restored.load(storedSamples: stored)
        XCTAssertEqual(restored.samples, tracker.samples)
    }

    func testOldSamplesFallOffTheHorizon() {
        var tracker = PaceTracker.session
        _ = tracker.record(percent: 10, at: t0)
        _ = tracker.record(percent: 20, at: t0.addingTimeInterval(4000))
        XCTAssertEqual(tracker.samples.count, 1, "samples older than an hour are dropped")
    }
}
