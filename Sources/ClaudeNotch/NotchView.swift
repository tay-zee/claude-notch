import SwiftUI
import ServiceManagement

@MainActor
final class NotchState: ObservableObject {
    @Published var expanded = false
    @Published var layout: NotchLayout
    init(layout: NotchLayout) { self.layout = layout }
}

// MARK: - Root

struct NotchRootView: View {
    @EnvironmentObject var state: NotchState
    @EnvironmentObject var model: UsageModel

    var body: some View {
        let layout = state.layout
        let expanded = state.expanded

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
                        .padding(.top, layout.notchHeight + 6)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                } else {
                    CollapsedContent(snapshot: model.snapshot)
                        .padding(.top, layout.notchHeight)
                }
            }
            .frame(
                width: expanded ? layout.expandedWindowSize.width : layout.collapsedSize.width,
                height: expanded ? layout.expandedWindowSize.height : layout.collapsedSize.height,
                alignment: .top
            )
            .contentShape(Rectangle())
            .onHover { inside in
                withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                    state.expanded = inside
                }
                if inside { model.refreshIfStale() }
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

struct CollapsedContent: View {
    let snapshot: UsageSnapshot
    @State private var pulsing = false

    var body: some View {
        let worstWeekly = snapshot.worstWeeklyPercent
        let warn = (worstWeekly ?? 0) >= 75
        let urgent = (worstWeekly ?? 0) >= 90

        VStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                UsageStrip(percent: snapshot.session?.percent,
                           overrideColor: paceOverrideColor)
                    .frame(height: 3)
                if warn, let worstWeekly {
                    Circle()
                        .fill(usageColor(worstWeekly))
                        .frame(width: 4.5, height: 4.5)
                        .opacity(urgent && pulsing ? 0.3 : 1)
                        .onAppear {
                            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                                pulsing = true
                            }
                        }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 2.5)
        }
        .frame(maxHeight: .infinity)
    }

    /// When the burn rate says the session caps out before reset, the strip
    /// warns by color even while the raw percentage is still low.
    private var paceOverrideColor: Color? {
        guard snapshot.sessionOnPaceToRunOut,
              let forecast = snapshot.sessionForecast,
              let reset = snapshot.session?.resetsAt else { return nil }
        let gap = reset.timeIntervalSince(forecast.runsOutAt)
        return gap > 1800
            ? Color(red: 0.98, green: 0.35, blue: 0.35)
            : Color(red: 0.98, green: 0.75, blue: 0.24)
    }
}

// MARK: - Expanded

struct ExpandedContent: View {
    @EnvironmentObject var model: UsageModel

    var body: some View {
        let snap = model.snapshot
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Text("✳")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(claudeCoral)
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
                Spacer()
                if let fetched = snap.fetchedAt {
                    Text(fetched, style: .time)
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }

            if snap.session == nil && snap.week == nil {
                VStack(alignment: .leading, spacing: 10) {
                    Text(snap.errorMessage ?? "Loading usage…")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Retry") { model.refresh() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                HStack(alignment: .top, spacing: 20) {
                    SessionGauge(window: snap.session)
                    VStack(alignment: .leading, spacing: 10) {
                        LabeledBar(title: "Weekly · all models", window: snap.week)
                        ForEach(snap.scopedWeeks, id: \.name) { scoped in
                            LabeledBar(title: "Weekly · \(scoped.name)",
                                       window: scoped.window,
                                       showReset: false)
                        }
                        if let tokens = snap.tokensLast24h {
                            HStack(spacing: 4) {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 8))
                                    .foregroundStyle(.white.opacity(0.35))
                                Text("\(tokenString(tokens)) tokens · last 24h")
                                    .font(.system(size: 9.5, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                        }
                        if let pace = forecastText(snap) {
                            HStack(spacing: 4) {
                                Image(systemName: snap.sessionOnPaceToRunOut
                                    ? "flame.fill" : "checkmark.circle")
                                    .font(.system(size: 8))
                                Text(pace)
                                    .font(.system(size: 9.5, design: .rounded))
                            }
                            .foregroundStyle(snap.sessionOnPaceToRunOut
                                ? Color.orange.opacity(0.95)
                                : Color.white.opacity(0.5))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let err = snap.errorMessage {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.orange.opacity(0.9))
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 0)
        }
    }
}

// MARK: - Components

struct SessionGauge: View {
    let window: UsageWindowInfo?

    var body: some View {
        let pct = window?.percent
        VStack(spacing: 7) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.1), lineWidth: 7)
                if let pct {
                    Circle()
                        .trim(from: 0, to: CGFloat(min(pct, 100) / 100))
                        .stroke(
                            usageColor(pct),
                            style: StrokeStyle(lineWidth: 7, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(.spring(response: 0.6), value: pct)
                }
                VStack(spacing: 0) {
                    Text(pct.map { "\(Int($0.rounded()))%" } ?? "—")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("5-hour")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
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
    var showReset = true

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
            UsageStrip(percent: window?.percent)
                .frame(height: 5)
            if showReset, let reset = resetText(window?.resetsAt) {
                Text(reset)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
    }
}

struct UsageStrip: View {
    let percent: Double?
    var overrideColor: Color?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.13))
                if let percent {
                    let color = overrideColor ?? usageColor(percent)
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

func usageColor(_ pct: Double) -> Color {
    switch pct {
    case ..<50: return Color(red: 0.25, green: 0.85, blue: 0.56)
    case ..<80: return Color(red: 0.98, green: 0.75, blue: 0.24)
    default: return Color(red: 0.98, green: 0.35, blue: 0.35)
    }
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

func forecastText(_ snap: UsageSnapshot) -> String? {
    guard let forecast = snap.sessionForecast else { return nil }
    let rate = max(1, Int(forecast.percentPerHour.rounded()))
    if let reset = snap.session?.resetsAt, forecast.runsOutAt < reset {
        let gap = reset.timeIntervalSince(forecast.runsOutAt)
        return "pace \(rate)%/h · caps out \(shortDuration(gap)) before reset"
    }
    return "pace \(rate)%/h · clears the reset"
}

func shortDuration(_ secs: TimeInterval) -> String {
    let minutes = Int(secs) / 60
    if minutes >= 60 { return "\(minutes / 60)h \(minutes % 60)m" }
    return "\(minutes)m"
}

func tokenString(_ n: Int) -> String {
    switch n {
    case 1_000_000...: return String(format: "%.1fM", Double(n) / 1_000_000)
    case 1_000...: return String(format: "%.0fK", Double(n) / 1_000)
    default: return "\(n)"
    }
}
