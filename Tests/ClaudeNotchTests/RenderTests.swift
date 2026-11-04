import XCTest
import SwiftUI
import AppKit
@testable import ClaudeNotch

/// Renders the notch for a few representative accounts to PNGs so layout
/// changes can be eyeballed. Skipped unless CLAUDE_NOTCH_RENDER_DIR is set.
final class RenderTests: XCTestCase {
    @MainActor
    func testRenderRepresentativeSnapshots() throws {
        guard let dir = ProcessInfo.processInfo.environment["CLAUDE_NOTCH_RENDER_DIR"] else {
            throw XCTSkip("set CLAUDE_NOTCH_RENDER_DIR to render the panels")
        }
        guard let screen = NSScreen.main else { throw XCTSkip("no screen available") }
        let now = Date()
        let weekReset = now.addingTimeInterval(2 * 86400 + 14 * 3600)

        // Verified Ultra: no 5-hour window, weekly is the headline, Fable scoped.
        var ultra = UsageSnapshot()
        ultra.week = UsageWindowInfo(percent: 71, resetsAt: weekReset, severity: .normal)
        ultra.scopedWeeks = [ScopedUsage(name: "Fable", window: UsageWindowInfo(percent: 12, resetsAt: weekReset, severity: .normal))]
        ultra.serverHeadline = .week
        ultra.credits = UsageCredits(isEnabled: false, usedDollars: 0, monthlyLimitDollars: 200, utilization: 0, currency: "USD")
        ultra.plan = "Ultra"
        ultra.fetchedAt = now
        ultra.weekForecast = PaceForecast(percentPerHour: 0.9, runsOutAt: now.addingTimeInterval(32 * 3600))

        // Max with usage credits on: session headline, three secondary rows.
        var max = UsageSnapshot()
        max.session = UsageWindowInfo(percent: 62, resetsAt: now.addingTimeInterval(2 * 3600 + 10 * 60), severity: .warning)
        max.week = UsageWindowInfo(percent: 38, resetsAt: now.addingTimeInterval(4 * 86400), severity: .normal)
        max.scopedWeeks = [ScopedUsage(name: "Fable", window: UsageWindowInfo(percent: 80, resetsAt: nil, severity: .critical))]
        max.serverHeadline = .session
        max.credits = UsageCredits(isEnabled: true, usedDollars: 12.5, monthlyLimitDollars: 200, utilization: 6.25, currency: "USD")
        max.plan = "Max"
        max.fetchedAt = now
        max.sessionForecast = PaceForecast(percentPerHour: 12, runsOutAt: now.addingTimeInterval(3 * 3600))

        // Pro: the original two-window layout.
        var pro = UsageSnapshot()
        pro.session = UsageWindowInfo(percent: 23, resetsAt: now.addingTimeInterval(4 * 3600 + 40 * 60))
        pro.week = UsageWindowInfo(percent: 55, resetsAt: now.addingTimeInterval(5 * 86400 + 3 * 3600))
        pro.plan = "Pro"
        pro.fetchedAt = now

        let hourly = (0..<24).map { i in [120, 80, 10, 0, 0, 0, 0, 5, 40, 90, 160, 210, 180, 95, 60, 130, 220, 260, 190, 140, 70, 30, 85, 150][i] * 1000 }
        let activity = LocalActivity(tokens: hourly.reduce(0, +), hourly: hourly,
                                     byModel: [.init(name: "Fable", tokens: 1_900_000), .init(name: "Opus", tokens: 480_000), .init(name: "Haiku", tokens: 95_000)])
        ultra.activity = activity
        max.activity = activity
        pro.activity = LocalActivity(tokens: 120_000, hourly: hourly.map { $0 / 20 }, byModel: [.init(name: "Sonnet", tokens: 120_000)])
        ultra.serviceStatus = ServiceStatus(level: .operational, description: "All Systems Operational")
        max.serviceStatus = ServiceStatus(level: .minor, description: "Partial System Outage")
        pro.serviceStatus = ServiceStatus(level: .operational, description: "All Systems Operational")

        let live = [
            LiveSession(id: 1, project: "Claude Notch", state: .working, since: now.addingTimeInterval(-125), startedAt: now.addingTimeInterval(-3600)),
            LiveSession(id: 2, project: "bigdayout-v2", state: .finished, since: now.addingTimeInterval(-70), startedAt: now.addingTimeInterval(-7200)),
            LiveSession(id: 3, project: "ember-and-ice-web", state: .idle, since: now.addingTimeInterval(-3 * 3600), startedAt: now.addingTimeInterval(-9000)),
            LiveSession(id: 4, project: "ali-invoice-scraper", state: .idle, since: now.addingTimeInterval(-9 * 3600), startedAt: now.addingTimeInterval(-90000)),
        ]
        let sessionsFor: [String: [LiveSession]] = ["ultra": live, "max-credits": Array(live.prefix(1)), "pro": []]

        for (name, snap) in [("ultra", ultra), ("max-credits", max), ("pro", pro)] {
            for expanded in [true, false] {
                let layout = NotchLayout(screen: screen)
                let state = NotchState(layout: layout)
                let monitor = SessionMonitor(sessions: sessionsFor[name] ?? [])
                state.expanded = expanded
                state.expandedContentHeight = ExpandedContent.contentHeight(for: snap, sessions: monitor.sessions)
                let model = UsageModel()
                model.snapshot = snap
                let size = expanded
                    ? layout.expandedWindowSize(contentHeight: state.expandedContentHeight)
                    : layout.collapsedSize
                let view = NotchRootView()
                    .environmentObject(model)
                    .environmentObject(monitor)
                    .environmentObject(state)
                    .frame(width: size.width + 40, height: size.height + 20, alignment: .top)
                    .background(Color(white: 0.35))
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                guard let image = renderer.nsImage,
                      let tiff = image.tiffRepresentation,
                      let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:])
                else { XCTFail("render failed for \(name)"); continue }
                let url = URL(fileURLWithPath: dir)
                    .appendingPathComponent("\(name)-\(expanded ? "expanded" : "collapsed").png")
                try png.write(to: url)
                print("rendered \(url.path) (\(Int(size.width))x\(Int(size.height)))")
            }
        }
    }
}
