import SwiftUI
import ServiceManagement

@MainActor
final class NotchState: ObservableObject {
    @Published var expanded = false
    @Published var layout: NotchLayout
    /// Height of the expanded content for the current data (rows pin their
    /// heights, so this is computed rather than measured).
    @Published var expandedContentHeight: CGFloat = 164
    init(layout: NotchLayout) { self.layout = layout }
}

// MARK: - Root

struct NotchRootView: View {
    @EnvironmentObject var state: NotchState
    @EnvironmentObject var model: UsageModel
    @EnvironmentObject var sessions: SessionMonitor

    var body: some View {
        let layout = state.layout
        let expanded = state.expanded
        let expandedSize = layout.expandedWindowSize(contentHeight: state.expandedContentHeight)

        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                NotchShape(bottomRadius: expanded ? 24 : 9)
                    .fill(Color.black)
                    .overlay(
                        NotchShape(bottomRadius: expanded ? 24 : 9)
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(expanded ? 0.05 : 0.0), .clear],
                                    startPoint: .top, endPoint: .bottom
                                )
                            )
                    )
                    .overlay(
                        NotchShape(bottomRadius: expanded ? 24 : 9)
                            .stroke(Color.white.opacity(expanded ? 0.09 : 0.0), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(expanded ? 0.5 : 0), radius: 20, y: 8)

                if expanded {
                    ExpandedContent()
                        .padding(.top, layout.notchHeight + NotchLayout.expandedTopInset)
                        .padding(.horizontal, 20)
                        .padding(.bottom, NotchLayout.expandedBottomInset)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                } else {
                    CollapsedContent(snapshot: model.snapshot, sessions: sessions.sessions)
                        .padding(.top, layout.notchHeight)
                }
            }
            .frame(
                width: expanded ? expandedSize.width : layout.collapsedSize.width,
                height: expanded ? expandedSize.height : layout.collapsedSize.height,
                alignment: .top
            )
            .contentShape(Rectangle())
            .onHover { inside in
                withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                    state.expanded = inside
                }
                if inside { model.refreshIfStale() }
            }
            .onReceive(model.$snapshot) { snap in
                state.expandedContentHeight = ExpandedContent.contentHeight(for: snap, sessions: sessions.sessions)
            }
            .onReceive(sessions.$sessions) { live in
                state.expandedContentHeight = ExpandedContent.contentHeight(for: model.snapshot, sessions: live)
            }
            .contextMenu {
                Button("Refresh Now") { model.refresh() }
                Button("Sign In to Claude…") {
                    OAuthSignIn.begin { model.refresh() }
                }
                Toggle("Only Show in VS Code & Claude", isOn: Binding(
                    get: { FocusFilter.isEnabled },
                    set: { on in
                        FocusFilter.isEnabled = on
                        FullscreenMonitor.shared?.recheckNow()
                    }
                ))
                Button(launchAtLoginTitle) { toggleLaunchAtLogin() }
                Divider()
                Button("Quit Claude Notch") { NSApp.terminate(nil) }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    private var launchAtLoginTitle: String {
        SMAppService.mainApp.status == .enabled ? "Disable Launch at Login" : "Launch at Login"
    }

    private func toggleLaunchAtLogin() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            NSLog("Launch-at-login toggle failed: \(error)")
        }
    }
}

// MARK: - Collapsed

/// The strip shows the headline meter: the 5-hour window on Pro/Max, the
/// weekly window on a verified Ultra account (which has no 5-hour limit).
/// A dot on the left shows Claude Code activity (working / just finished);
/// the dot on the right watches every other usage window.
struct CollapsedContent: View {
    let snapshot: UsageSnapshot
    let sessions: [LiveSession]
    @State private var pulsing = false

    var body: some View {
        let headline = snapshot.headlineWindow
        let worst = snapshot.worstSecondaryPercent
        let warn = (worst ?? 0) >= 75
        let urgent = (worst ?? 0) >= 90
        let activity = activityCue

        VStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                if let activity {
                    Circle()
                        .fill(activity.color)
                        .frame(width: 4.5, height: 4.5)
                        .shadow(color: activity.color.opacity(0.9), radius: 2.5)
                        .opacity(activity.pulses && pulsing ? 0.35 : 1)
                }
                UsageStrip(percent: headline?.percent,
                           severity: headline?.severity,
                           overrideColor: paceOverrideColor)
                    .frame(height: 3)
                if warn, let worst {
                    Circle()
                        .fill(usageColor(worst))
                        .frame(width: 4.5, height: 4.5)
                        .opacity(urgent && pulsing ? 0.3 : 1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 2.5)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    pulsing = true
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// Cyan pulse while any session is working; a steady green for two
    /// minutes after one finishes, so a glance says "your turn".
    private var activityCue: (color: Color, pulses: Bool)? {
        if sessions.contains(where: { $0.state == .working }) { return (sessionWorkingColor, true) }
        let now = Date()
        if sessions.contains(where: { $0.state == .finished && now.timeIntervalSince($0.since) < 120 }) {
            return (usageGreen, false)
        }
        return nil
    }

    /// When the burn rate says the headline window caps out before reset,
    /// the strip warns by color even while the raw percentage is still low.
    private var paceOverrideColor: Color? {
        guard snapshot.headlineOnPaceToRunOut,
              let forecast = snapshot.headlineForecast,
              let reset = snapshot.headlineWindow?.resetsAt else { return nil }
        let gap = reset.timeIntervalSince(forecast.runsOutAt)
        // Red when it caps out well ahead of the reset: half an hour early
        // on a 5-hour window, six hours early on a weekly one.
        let redGap: TimeInterval = snapshot.headline == .week ? 6 * 3600 : 1800
        return gap > redGap ? usageRed : usageAmber
    }
}

// MARK: - Expanded

struct ExpandedContent: View {
    @EnvironmentObject var model: UsageModel
    @EnvironmentObject var sessions: SessionMonitor
    @State private var breathing = false

    // Row metrics. Every row pins its height so the panel can be sized
    // ahead of layout; keep these in step with the views below.
    static let headerHeight: CGFloat = 20
    static let ringColumnHeight: CGFloat = 100
    static let errorBlockHeight: CGFloat = 60
    static let rowSpacing: CGFloat = 8
    static let errorLineHeight: CGFloat = 12

    static func contentHeight(for snap: UsageSnapshot, sessions: [LiveSession]) -> CGFloat {
        var rows: [CGFloat] = []
        if snap.hasAnyWindow {
            for row in snap.secondaryMeters {
                rows.append(showsReset(row.meter, in: snap)
                    ? LabeledBar.heightWithReset : LabeledBar.heightWithoutReset)
            }
            if let credits = snap.credits, credits.isEnabled { rows.append(CreditsRow.height(for: credits)) }
            if let activity = snap.activity {
                rows.append(ActivityRow.height)
                if activity.byModel.count >= 2 { rows.append(ModelSplitRow.height) }
            }
            if forecastText(snap) != nil { rows.append(PaceRow.height) }
        }
        let rightHeight = rows.reduce(0, +) + CGFloat(max(0, rows.count - 1)) * rowSpacing
        let body = snap.hasAnyWindow ? max(ringColumnHeight, rightHeight) : errorBlockHeight
        let errorLine: CGFloat = snap.hasAnyWindow && snap.errorMessage != nil ? errorLineHeight + 6 : 0
        return headerHeight + 12 + body + errorLine + 10 + SessionsFooter.height(for: sessions)
    }

    /// Model-scoped weekly rows share the weekly reset, so their caption only
    /// earns its line when no all-models weekly row in the column shows it.
    static func showsReset(_ meter: Meter, in snap: UsageSnapshot) -> Bool {
        if case .scoped = meter {
            return !snap.secondaryMeters.contains { $0.meter == .week }
        }
        return true
    }

    var body: some View {
        let snap = model.snapshot
        let live = sessions.sessions
        let working = sessions.hasWorking

        VStack(alignment: .leading, spacing: 0) {
            header(snap, working: working)
                .frame(height: Self.headerHeight)
            Spacer().frame(height: 12)

            if !snap.hasAnyWindow {
                VStack(alignment: .leading, spacing: 10) {
                    Text(snap.errorMessage ?? "Loading usage…")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Retry") { model.refresh() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(height: Self.errorBlockHeight, alignment: .top)
            } else {
                HStack(alignment: .top, spacing: 20) {
                    HeroGauge(meter: snap.headline, window: snap.headlineWindow)
                        .frame(height: Self.ringColumnHeight, alignment: .top)
                    VStack(alignment: .leading, spacing: Self.rowSpacing) {
                        ForEach(Array(snap.secondaryMeters.enumerated()), id: \.offset) { _, row in
                            LabeledBar(title: row.title,
                                       window: row.window,
                                       marker: elapsedFraction(of: row.window, meter: row.meter),
                                       showReset: Self.showsReset(row.meter, in: snap))
                        }
                        if let credits = snap.credits, credits.isEnabled {
                            CreditsRow(credits: credits)
                        }
                        if let activity = snap.activity {
                            ActivityRow(activity: activity)
                            if activity.byModel.count >= 2 {
                                ModelSplitRow(shares: activity.byModel)
                            }
                        }
                        if let pace = forecastText(snap) {
                            PaceRow(text: pace.text, urgent: pace.urgent)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                if let err = snap.errorMessage {
                    Spacer().frame(height: 6)
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.orange.opacity(0.9))
                        .lineLimit(1)
                        .frame(height: Self.errorLineHeight)
                }
            }

            Spacer().frame(height: 10)
            SessionsFooter(sessions: live)
        }
        .onAppear { if working { startBreathing() } }
        .onChange(of: working) { on in
            if on { startBreathing() } else { stopBreathing() }
        }
    }

    private func header(_ snap: UsageSnapshot, working: Bool) -> some View {
        HStack(spacing: 7) {
            Text("✳")
                .font(.system(size: 14, weight: .heavy))
                .foregroundStyle(claudeCoral)
                .opacity(working && breathing ? 0.4 : 1)
                .scaleEffect(working && breathing ? 0.9 : 1)
            Text("Claude Usage")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
            if let plan = snap.plan {
                Text(plan.uppercased())
                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                    .tracking(0.5)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(claudeCoral.opacity(0.18)))
                    .foregroundStyle(claudeCoral)
            }
            if snap.hasNoSessionLimit {
                Text("no 5-hour limit")
                    .font(.system(size: 8.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.4))
            }
            Spacer()
            if let status = snap.serviceStatus {
                ServiceStatusBadge(status: status)
            }
            if let fetched = snap.fetchedAt {
                Text(fetched, style: .time)
                    .font(.system(size: 9, design: .rounded))
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
    }

    private func startBreathing() {
        withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
            breathing = true
        }
    }

    private func stopBreathing() {
        withAnimation(.easeOut(duration: 0.3)) { breathing = false }
    }
}

// MARK: - Components

/// The ring for the headline meter, with a tick at how far through the
/// window you are: usage past the tick means you're ahead of the budget line.
struct HeroGauge: View {
    let meter: Meter?
    let window: UsageWindowInfo?

    private var label: String {
        switch meter {
        case .session: return "5-hour"
        case .week: return "weekly"
        case .scoped(let name): return "\(name) weekly"
        case nil: return " "
        }
    }

    var body: some View {
        let pct = window?.percent
        VStack(spacing: 7) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.1), lineWidth: 7)
                if let pct {
                    let color = usageColor(pct, severity: window?.severity)
                    let fraction = min(pct, 100) / 100
                    Circle()
                        .trim(from: 0, to: CGFloat(fraction))
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: [color.opacity(0.5), color]),
                                center: .center,
                                startAngle: .degrees(0),
                                endAngle: .degrees(360 * fraction)
                            ),
                            style: StrokeStyle(lineWidth: 7, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .shadow(color: color.opacity(0.45), radius: 6)
                        .animation(.spring(response: 0.6), value: pct)
                }
                if let elapsed = elapsedFraction(of: window, meter: meter) {
                    Capsule()
                        .fill(Color.white.opacity(0.75))
                        .frame(width: 2, height: 11)
                        .offset(y: -37.5)
                        .rotationEffect(.degrees(elapsed * 360))
                }
                VStack(spacing: 0) {
                    Text(pct.map { "\(Int($0.rounded()))%" } ?? "—")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(label)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                }
            }
            .frame(width: 82, height: 82)

            Text(resetText(window?.resetsAt) ?? " ")
                .font(.system(size: 9, design: .rounded))
                .foregroundStyle(.white.opacity(0.5))
        }
    }
}

struct LabeledBar: View {
    let title: String
    let window: UsageWindowInfo?
    var marker: Double? = nil
    var showReset = true

    static let heightWithReset: CGFloat = 34
    static let heightWithoutReset: CGFloat = 21

    var body: some View {
        VStack(alignment: .leading, spacing: 3.5) {
            HStack {
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                Text(window.map { "\(Int($0.percent.rounded()))%" } ?? "—")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .frame(height: 12)
            UsageStrip(percent: window?.percent, severity: window?.severity, marker: marker)
                .frame(height: 5)
            if showReset, let reset = resetCaption(window?.resetsAt) {
                Text(reset)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.white.opacity(0.35))
                    .frame(height: 10)
            }
        }
        .frame(height: showReset ? Self.heightWithReset : Self.heightWithoutReset, alignment: .top)
    }
}

/// Pay-as-you-go spend past the plan limits, shown only while credits are on.
struct CreditsRow: View {
    let credits: UsageCredits

    static func height(for credits: UsageCredits) -> CGFloat {
        credits.monthlyLimitDollars != nil && credits.utilization != nil ? 21 : 12
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3.5) {
            HStack {
                Text("Usage credits")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                Text(creditsText(credits))
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .frame(height: 12)
            if let util = credits.utilization, credits.monthlyLimitDollars != nil {
                UsageStrip(percent: util)
                    .frame(height: 5)
            }
        }
        .frame(height: Self.height(for: credits), alignment: .top)
    }
}

/// Hourly token histogram for the last 24h beside the total.
struct ActivityRow: View {
    let activity: LocalActivity
    static let height: CGFloat = 18

    var body: some View {
        HStack(spacing: 8) {
            Histogram(values: activity.hourly)
                .frame(width: 72, height: 14)
            Text("\(tokenString(activity.tokens)) tokens · 24h")
                .font(.system(size: 9.5, design: .rounded))
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(height: Self.height, alignment: .bottom)
    }
}

struct Histogram: View {
    let values: [Int]

    var body: some View {
        GeometryReader { geo in
            let peak = max(1, values.max() ?? 1)
            let barWidth = max(1, (geo.size.width - CGFloat(max(0, values.count - 1))) / CGFloat(max(1, values.count)))
            HStack(alignment: .bottom, spacing: 1) {
                ForEach(values.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 0.75)
                        .fill(Color.white.opacity(i == values.count - 1 ? 0.85 : 0.35))
                        .frame(width: barWidth,
                               height: max(1.5, geo.size.height * CGFloat(values[i]) / CGFloat(peak)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
        }
    }
}

/// Which models the last 24h went to, as a stacked bar with a legend.
struct ModelSplitRow: View {
    let shares: [LocalActivity.ModelShare]
    static let height: CGFloat = 18
    static let palette: [Color] = [
        claudeCoral,
        Color(red: 0.62, green: 0.64, blue: 1.0),
        usageGreen,
        usageAmber,
    ]

    var body: some View {
        let shown = Array(shares.prefix(Self.palette.count))
        let total = max(1, shown.reduce(0) { $0 + $1.tokens })
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let usable = geo.size.width - 1.5 * CGFloat(max(0, shown.count - 1))
                HStack(spacing: 1.5) {
                    ForEach(shown.indices, id: \.self) { i in
                        Capsule()
                            .fill(Self.palette[i])
                            .frame(width: max(2, usable * CGFloat(shown[i].tokens) / CGFloat(total)))
                    }
                }
            }
            .frame(height: 4)
            HStack(spacing: 8) {
                ForEach(shown.indices, id: \.self) { i in
                    HStack(spacing: 3) {
                        Circle().fill(Self.palette[i]).frame(width: 4, height: 4)
                        Text("\(shown[i].name) \(Int((Double(shown[i].tokens) / Double(total) * 100).rounded()))%")
                            .font(.system(size: 8.5, design: .rounded))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
            .frame(height: 10)
        }
        .frame(height: Self.height, alignment: .top)
    }
}

struct PaceRow: View {
    let text: String
    let urgent: Bool
    static let height: CGFloat = 12

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: urgent ? "flame.fill" : "checkmark.circle")
                .font(.system(size: 8))
            Text(text)
                .font(.system(size: 9.5, design: .rounded))
                .lineLimit(1)
        }
        .foregroundStyle(urgent ? Color.orange.opacity(0.95) : Color.white.opacity(0.5))
        .frame(height: Self.height)
    }
}

/// Claude's status page, as a dot plus a word.
struct ServiceStatusBadge: View {
    let status: ServiceStatus

    var body: some View {
        let color = serviceStatusColor(status)
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
                .shadow(color: color.opacity(0.7), radius: status.isOperational ? 0 : 2)
            Text(status.isOperational ? "operational" : status.description.lowercased())
                .font(.system(size: 9, design: .rounded))
                .foregroundStyle(status.isOperational ? Color.white.opacity(0.35) : color)
                .lineLimit(1)
        }
    }
}

/// Running Claude Code sessions, read from Claude Code's own registry.
struct SessionsFooter: View {
    let sessions: [LiveSession]
    static let maxRows = 3
    static let rowHeight: CGFloat = 14
    static let rowSpacing: CGFloat = 3

    static func height(for sessions: [LiveSession]) -> CGFloat {
        let rows = min(sessions.count, maxRows)
        let list: CGFloat = rows == 0
            ? 12
            : CGFloat(rows) * rowHeight + CGFloat(rows - 1) * rowSpacing
        return 1 + 8 + list
    }

    var body: some View {
        let now = Date()
        let shown = Array(sessions.prefix(Self.maxRows))
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            Spacer().frame(height: 8)
            if shown.isEmpty {
                Text("no Claude Code sessions running")
                    .font(.system(size: 9, design: .rounded))
                    .foregroundStyle(.white.opacity(0.3))
                    .frame(height: 12)
            } else {
                VStack(alignment: .leading, spacing: Self.rowSpacing) {
                    ForEach(shown.indices, id: \.self) { i in
                        SessionRow(session: shown[i], now: now,
                                   trailing: i == shown.count - 1 && sessions.count > shown.count
                                       ? "+\(sessions.count - shown.count) more" : nil)
                    }
                }
            }
        }
    }
}

struct SessionRow: View {
    let session: LiveSession
    let now: Date
    var trailing: String? = nil

    var body: some View {
        let color = sessionColor(session.state)
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
                .shadow(color: color.opacity(0.8), radius: session.state == .working ? 2.5 : 0)
            Text(session.project)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
            Text(sessionStateText(session, now: now))
                .font(.system(size: 9, design: .rounded))
                .foregroundStyle(.white.opacity(0.4))
                .lineLimit(1)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 9, design: .rounded))
                    .foregroundStyle(.white.opacity(0.3))
            }
        }
        .frame(height: SessionsFooter.rowHeight)
    }
}

struct UsageStrip: View {
    let percent: Double?
    var severity: Severity? = nil
    var overrideColor: Color? = nil
    /// Budget-line tick (0...1): how far through the window you are.
    var marker: Double? = nil

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.13))
                if let percent {
                    let color = overrideColor ?? usageColor(percent, severity: severity)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [color.opacity(0.75), color],
                                startPoint: .leading, endPoint: .trailing
                            )
                        )
                        .frame(width: max(5, geo.size.width * CGFloat(min(percent, 100)) / 100))
                        .animation(.spring(response: 0.6), value: percent)
                }
                if let marker, marker > 0.02, marker < 0.98 {
                    Rectangle()
                        .fill(Color.white.opacity(0.65))
                        .frame(width: 1.5, height: geo.size.height + 4)
                        .position(x: geo.size.width * CGFloat(marker), y: geo.size.height / 2)
                }
            }
        }
    }
}

/// Black notch extension: flat top edge, rounded bottom corners.
struct NotchShape: Shape {
    var bottomRadius: CGFloat

    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = min(bottomRadius, rect.height / 2, rect.width / 2)
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + r, y: rect.maxY),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY - r),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Helpers

let claudeCoral = Color(red: 0.85, green: 0.47, blue: 0.34)
let usageGreen = Color(red: 0.25, green: 0.85, blue: 0.56)
let usageAmber = Color(red: 0.98, green: 0.75, blue: 0.24)
let usageRed = Color(red: 0.98, green: 0.35, blue: 0.35)
let sessionWorkingColor = Color(red: 0.4, green: 0.8, blue: 1.0)

/// Green → amber → red by percentage, escalated (never relaxed) by the
/// server's own severity when the payload carries one.
func usageColor(_ pct: Double, severity: Severity? = nil) -> Color {
    let local: Severity = pct < 50 ? .normal : (pct < 80 ? .warning : .critical)
    switch max(local, severity ?? .normal) {
    case .normal: return usageGreen
    case .warning: return usageAmber
    case .critical: return usageRed
    }
}

func sessionColor(_ state: LiveSession.State) -> Color {
    switch state {
    case .working: return sessionWorkingColor
    case .finished: return usageGreen
    case .idle: return Color.white.opacity(0.3)
    }
}

func serviceStatusColor(_ status: ServiceStatus) -> Color {
    switch status.level {
    case .operational: return usageGreen
    case .minor: return usageAmber
    case .major, .critical: return usageRed
    case .unknown: return Color.white.opacity(0.4)
    }
}

/// How far through a usage window we are (0...1), from its reset time and
/// its fixed length: five hours for the session window, seven days for the
/// weekly ones. Nil when the window has no reset or isn't running.
func elapsedFraction(of window: UsageWindowInfo?, meter: Meter?, now: Date = Date()) -> Double? {
    guard let reset = window?.resetsAt, let meter else { return nil }
    let length: TimeInterval = meter == .session ? 5 * 3600 : 7 * 86400
    let remaining = reset.timeIntervalSince(now)
    guard remaining > 0, remaining <= length else { return nil }
    return 1 - remaining / length
}

func resetText(_ date: Date?) -> String? {
    guard let date else { return nil }
    let secs = Int(date.timeIntervalSinceNow)
    guard secs > 0 else { return "resetting…" }
    let h = secs / 3600
    let m = (secs % 3600) / 60
    if h >= 24 { return "resets in \(h / 24)d \(h % 24)h" }
    if h > 0 { return "resets in \(h)h \(m)m" }
    return "resets in \(m)m"
}

/// Clock time of a reset ("3:10 PM"), with the weekday once it's not today
/// ("Fri 3:10 PM") — the form Claude Code's own limit messages use.
func resetClockText(_ date: Date?) -> String? {
    guard let date else { return nil }
    let f = DateFormatter()
    f.setLocalizedDateFormatFromTemplate(Calendar.current.isDateInToday(date) ? "jmm" : "EEE jmm")
    return f.string(from: date)
}

/// "resets in 2h 10m · 3:10 PM"
func resetCaption(_ date: Date?) -> String? {
    guard let countdown = resetText(date) else { return nil }
    guard let date, date.timeIntervalSinceNow > 0, let clock = resetClockText(date) else { return countdown }
    return "\(countdown) · \(clock)"
}

/// One pace line: the window that's on course to run out first, otherwise
/// the headline window's pace. Weekly pace reads per day, 5-hour per hour.
func forecastText(_ snap: UsageSnapshot) -> (text: String, urgent: Bool)? {
    if let f = snap.weekForecast, let reset = snap.week?.resetsAt, f.runsOutAt < reset {
        let perDay = max(1, Int((f.percentPerHour * 24).rounded()))
        let gap = reset.timeIntervalSince(f.runsOutAt)
        return ("weekly pace \(perDay)%/day · caps out \(shortDuration(gap)) before reset", true)
    }
    if let f = snap.sessionForecast, let session = snap.session {
        let rate = max(1, Int(f.percentPerHour.rounded()))
        if let reset = session.resetsAt, f.runsOutAt < reset {
            let gap = reset.timeIntervalSince(f.runsOutAt)
            return ("pace \(rate)%/h · caps out \(shortDuration(gap)) before reset", true)
        }
        return ("pace \(rate)%/h · clears the reset", false)
    }
    if let f = snap.weekForecast, snap.week != nil {
        let perDay = max(1, Int((f.percentPerHour * 24).rounded()))
        return ("weekly pace \(perDay)%/day · clears the reset", false)
    }
    return nil
}

func shortDuration(_ secs: TimeInterval) -> String {
    let minutes = Int(secs) / 60
    if minutes >= 24 * 60 { return "\(minutes / (24 * 60))d \((minutes % (24 * 60)) / 60)h" }
    if minutes >= 60 { return "\(minutes / 60)h \(minutes % 60)m" }
    return "\(minutes)m"
}

/// "working · 2m", "done · 1m ago", "idle · 3h 5m"
func sessionStateText(_ session: LiveSession, now: Date) -> String {
    let age = now.timeIntervalSince(session.since)
    let text = age < 60 ? "<1m" : shortDuration(age)
    switch session.state {
    case .working: return "working · \(text)"
    case .finished: return "done · \(text) ago"
    case .idle: return "idle · \(text)"
    }
}

func tokenString(_ n: Int) -> String {
    switch n {
    case 1_000_000...: return String(format: "%.1fM", Double(n) / 1_000_000)
    case 1_000...: return String(format: "%.0fK", Double(n) / 1_000)
    default: return "\(n)"
    }
}

/// "$12.50 of $200 this month" / "$3.25 this month · no limit"
func creditsText(_ credits: UsageCredits) -> String {
    let symbol = credits.currency == "USD" ? "$" : "\(credits.currency) "
    let used = symbol + String(format: "%.2f", credits.usedDollars)
    guard let limit = credits.monthlyLimitDollars else { return "\(used) this month · no limit" }
    let limitText = limit == limit.rounded()
        ? symbol + String(format: "%.0f", limit)
        : symbol + String(format: "%.2f", limit)
    return "\(used) of \(limitText) this month"
}
