import XCTest
@testable import ClaudeNotch

final class UsageParsingTests: XCTestCase {
    /// Captured from a verified Ultra account on 2026-11-03 (trimmed): no
    /// 5-hour window, weekly-all headline, model-scoped Fable row, credits off.
    static let ultraPayload = """
    {
      "five_hour": null,
      "seven_day": {"utilization": 71.0, "resets_at": "2026-11-07T02:59:59.662283+00:00",
                    "limit_dollars": null, "used_dollars": null, "remaining_dollars": null,
                    "locked_reason": null},
      "seven_day_oauth_apps": null, "seven_day_opus": null, "seven_day_sonnet": null,
      "extra_usage": {"is_enabled": false, "monthly_limit": 200, "used_credits": 0.0,
                      "utilization": 0.0, "currency": "USD", "decimal_places": 2,
                      "disabled_reason": "out_of_credits"},
      "limits": [
        {"kind": "weekly_all", "group": "weekly", "percent": 71, "severity": "normal",
         "resets_at": "2026-11-07T02:59:59.662283+00:00", "scope": null, "is_active": true},
        {"kind": "weekly_scoped", "group": "weekly", "percent": 0, "severity": "normal",
         "resets_at": "2026-11-07T03:00:00+00:00",
         "scope": {"model": {"id": null, "display_name": "Fable"}, "surface": null},
         "is_active": false}
      ]
    }
    """

    /// Pro/Max shape: both windows present, session is the headline.
    static let maxPayload = """
    {
      "five_hour": {"utilization": 82.0, "resets_at": "2026-11-04T15:00:00+00:00"},
      "seven_day": {"utilization": 15.0, "resets_at": "2026-11-07T02:59:59+00:00"},
      "extra_usage": {"is_enabled": true, "monthly_limit": 50, "used_credits": 12.5,
                      "utilization": 25.0, "currency": "USD", "decimal_places": 2},
      "limits": [
        {"kind": "session", "group": "session", "percent": 82, "severity": "warning",
         "resets_at": "2026-11-04T15:00:00+00:00", "scope": null, "is_active": true},
        {"kind": "weekly_all", "group": "weekly", "percent": 15, "severity": "normal",
         "resets_at": "2026-11-07T02:59:59+00:00", "scope": null, "is_active": false},
        {"kind": "weekly_scoped", "group": "weekly", "percent": 40, "severity": "normal",
         "resets_at": "2026-11-07T03:00:00+00:00",
         "scope": {"model": {"id": null, "display_name": "Fable"}, "surface": null},
         "is_active": false}
      ]
    }
    """

    private func json(_ s: String) -> [String: Any] {
        try! JSONSerialization.jsonObject(with: Data(s.utf8)) as! [String: Any]
    }

    func testUltraPayloadHasNoSessionAndWeeklyHeadline() {
        let snap = UsageService.parseUsage(json(Self.ultraPayload))
        XCTAssertNil(snap.session)
        XCTAssertEqual(snap.week?.percent, 71)
        XCTAssertEqual(snap.week?.severity, .normal)
        XCTAssertNotNil(snap.week?.resetsAt)
        XCTAssertEqual(snap.scopedWeeks.map(\.name), ["Fable"])
        XCTAssertEqual(snap.scopedWeeks.first?.window.percent, 0)
        XCTAssertEqual(snap.serverHeadline, .week)
        XCTAssertEqual(snap.headline, .week)
        XCTAssertEqual(snap.headlineWindow?.percent, 71)
        XCTAssertTrue(snap.hasNoSessionLimit)
        XCTAssertNil(snap.errorMessage, "a missing 5-hour window is a plan feature, not an error")
        XCTAssertEqual(snap.credits?.isEnabled, false)
        XCTAssertEqual(snap.credits?.monthlyLimitDollars, 200)
    }

    func testMaxPayloadKeepsSessionHeadlineAndServerSeverity() {
        let snap = UsageService.parseUsage(json(Self.maxPayload))
        XCTAssertEqual(snap.session?.percent, 82)
        XCTAssertEqual(snap.session?.severity, .warning, "severity from limits[] merges into the five_hour window")
        XCTAssertEqual(snap.week?.percent, 15)
        XCTAssertEqual(snap.headline, .session)
        XCTAssertFalse(snap.hasNoSessionLimit)
        XCTAssertEqual(snap.worstSecondaryPercent, 40, "the dot watches the windows the strip doesn't show")
        XCTAssertEqual(snap.credits?.isEnabled, true)
        XCTAssertEqual(snap.credits?.usedDollars, 12.5)
        XCTAssertEqual(snap.credits?.utilization, 25)
    }

    func testFallbackHeadlineWhenServerMarksNothingActive() {
        var j = json(Self.maxPayload)
        var limits = j["limits"] as! [[String: Any]]
        for i in limits.indices { limits[i]["is_active"] = false }
        j["limits"] = limits
        let snap = UsageService.parseUsage(j)
        XCTAssertNil(snap.serverHeadline)
        XCTAssertEqual(snap.headline, .session)
    }

    func testSessionPreferredWhenServerMarksSeveralActive() {
        var j = json(Self.maxPayload)
        var limits = j["limits"] as! [[String: Any]]
        for i in limits.indices { limits[i]["is_active"] = true }
        j["limits"] = limits
        XCTAssertEqual(UsageService.parseUsage(j).headline, .session)
    }

    func testLegacyOpusKeyStillProducesScopedRow() {
        let snap = UsageService.parseUsage(json("""
        {"five_hour": {"utilization": 10}, "seven_day": {"utilization": 20},
         "seven_day_opus": {"utilization": 33, "resets_at": "2026-11-07T03:00:00Z"}}
        """))
        XCTAssertEqual(snap.scopedWeeks.map(\.name), ["Opus"])
        XCTAssertEqual(snap.headline, .session)
    }

    func testUnlimitedCreditsHaveNoLimit() {
        let snap = UsageService.parseUsage(json("""
        {"seven_day": {"utilization": 5},
         "extra_usage": {"is_enabled": true, "monthly_limit": null, "used_credits": 3.25, "utilization": null}}
        """))
        XCTAssertEqual(snap.credits?.isEnabled, true)
        XCTAssertNil(snap.credits?.monthlyLimitDollars)
        XCTAssertEqual(snap.credits?.usedDollars, 3.25)
    }

    func testNoWindowsAtAllIsAnError() {
        let snap = UsageService.parseUsage(json("{\"five_hour\": null, \"seven_day\": null}"))
        XCTAssertNil(snap.headline)
        XCTAssertNotNil(snap.errorMessage)
    }

    // MARK: Plan names

    func testPlanNamesFollowTheOctober2026Rename() {
        XCTAssertEqual(UsageService.planDisplayName(subscriptionType: "max", rateLimitTier: "default_claude_max_20x"), "Ultra")
        XCTAssertEqual(UsageService.planDisplayName(subscriptionType: "max", rateLimitTier: "default_claude_max_5x"), "Max")
        XCTAssertEqual(UsageService.planDisplayName(subscriptionType: "max", rateLimitTier: nil), "Max")
        XCTAssertEqual(UsageService.planDisplayName(subscriptionType: "pro", rateLimitTier: "default_claude_pro"), "Pro")
        XCTAssertEqual(UsageService.planDisplayName(subscriptionType: "ultra", rateLimitTier: nil), "Ultra")
        XCTAssertEqual(UsageService.planDisplayName(subscriptionType: "team", rateLimitTier: nil), "Team")
        XCTAssertNil(UsageService.planDisplayName(subscriptionType: nil, rateLimitTier: nil))
        XCTAssertEqual(UsageService.planDisplayName(subscriptionType: nil, rateLimitTier: "default_claude_max_20x"), "Ultra")
    }

    func testOrganizationTypeMapsToSubscriptionType() {
        XCTAssertEqual(UsageService.subscriptionType(fromOrganizationType: "claude_max"), "max")
        XCTAssertEqual(UsageService.subscriptionType(fromOrganizationType: "claude_pro"), "pro")
        XCTAssertEqual(UsageService.subscriptionType(fromOrganizationType: "claude_enterprise"), "enterprise")
        XCTAssertNil(UsageService.subscriptionType(fromOrganizationType: nil))
        XCTAssertNil(UsageService.subscriptionType(fromOrganizationType: ""))
    }
}
