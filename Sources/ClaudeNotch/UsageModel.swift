import Foundation
import Combine

/// The server's grade for a usage row, as sent in `limits[].severity`.
/// Anthropic's contract is that the server grades rows and clients only
/// render them, so this is honoured over the local percent thresholds
/// whenever it is more severe.
enum Severity: Int, Comparable {
    case normal = 0, warning = 1, critical = 2

    init?(serverValue: Any?) {
        switch (serverValue as? String)?.lowercased() {
        case "normal": self = .normal
        case "warning": self = .warning
        case "critical": self = .critical
        default: return nil
        }
    }

    static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }
}

struct UsageWindowInfo: Equatable {
    var percent: Double // 0...100
    var resetsAt: Date?
    /// The server's own grade for this window, when the payload carries one.
    var severity: Severity? = nil
}

struct ScopedUsage: Equatable {
    var name: String // model (or surface) display name, e.g. "Fable"
    var window: UsageWindowInfo
}

/// One of the usage meters a snapshot can carry.
enum Meter: Equatable {
    case session
    case week
    case scoped(String)
}

struct PaceForecast: Equatable {
    var percentPerHour: Double
    var runsOutAt: Date
}

/// Usage credits (pay-as-you-go past the plan limits), from `extra_usage`.
struct UsageCredits: Equatable {
    var isEnabled: Bool
    var usedDollars: Double
    /// Monthly spend limit; nil when the account has set it to unlimited.
    var monthlyLimitDollars: Double?
    var utilization: Double? // 0...100 against the monthly limit
    var currency: String
}

struct UsageSnapshot: Equatable {
    var session: UsageWindowInfo?
    var week: UsageWindowInfo?
    var scopedWeeks: [ScopedUsage] = []
    /// The row the server marked `is_active` in `limits[]`: its pick for a
    /// single-value indicator. Nil when it marked none.
    var serverHeadline: Meter?
    var sessionForecast: PaceForecast?
    var weekForecast: PaceForecast?
    var credits: UsageCredits?
    var plan: String?
    var activity: LocalActivity?
    var serviceStatus: ServiceStatus?
    var fetchedAt: Date?
    var errorMessage: String?
    var rateLimited = false

    var hasAnyWindow: Bool { session != nil || week != nil || !scopedWeeks.isEmpty }

    var tokensLast24h: Int? { activity?.tokens }

    /// Verified Ultra accounts have no 5-hour window: the API sends
    /// `five_hour: null` and no `session` row, and the weekly limit is the
    /// only cap that applies.
    var hasNoSessionLimit: Bool { session == nil && week != nil }

    /// The meter the collapsed strip and the expanded hero gauge show: the
    /// server's pick when it made one, otherwise the fastest-moving window
    /// the account has.
    var headline: Meter? {
        if let pick = serverHeadline, window(for: pick) != nil { return pick }
        if session != nil { return .session }
        if week != nil { return .week }
        if let first = scopedWeeks.first { return .scoped(first.name) }
        return nil
    }

    var headlineWindow: UsageWindowInfo? { headline.flatMap(window(for:)) }

    var headlineForecast: PaceForecast? {
        switch headline {
        case .session: return sessionForecast
        case .week: return weekForecast
        default: return nil
        }
    }

    func window(for meter: Meter) -> UsageWindowInfo? {
        switch meter {
        case .session: return session
        case .week: return week
        case .scoped(let name): return scopedWeeks.first { $0.name == name }?.window
        }
    }

    /// Every meter except the headline, in display order, with its label.
    var secondaryMeters: [(meter: Meter, title: String, window: UsageWindowInfo)] {
        var rows: [(meter: Meter, title: String, window: UsageWindowInfo)] = []
        if let s = session { rows.append((.session, "5-hour limit", s)) }
        if let w = week { rows.append((.week, "Weekly · all models", w)) }
        for scoped in scopedWeeks {
            rows.append((.scoped(scoped.name), "Weekly · \(scoped.name)", scoped.window))
        }
        let headline = self.headline
        return rows.filter { $0.meter != headline }
    }

    /// Highest utilization among the windows the collapsed strip doesn't
    /// show; drives the warning dot beside the strip.
    var worstSecondaryPercent: Double? {
        secondaryMeters.map(\.window.percent).max()
    }

    /// True when the headline window's burn rate exhausts it before it resets.
    var headlineOnPaceToRunOut: Bool {
        Self.onPace(headlineForecast, toRunOut: headlineWindow)
    }

    static func onPace(_ forecast: PaceForecast?, toRunOut window: UsageWindowInfo?) -> Bool {
        guard let forecast, let reset = window?.resetsAt else { return false }
        return forecast.runsOutAt < reset
    }
}

// MARK: - Burn-rate tracking

/// Samples one window's utilization over time and projects when it hits
/// 100%. Pure value type so the model can persist it and tests can drive it.
struct PaceTracker: Equatable {
    struct Sample: Equatable {
        var time: Date
        var percent: Double
    }

    private(set) var samples: [Sample] = []
    /// How far back samples are kept.
    let horizon: TimeInterval
    /// Minimum time between the oldest sample and now before projecting.
    let minSpan: TimeInterval
    /// Minimum rise over that span; anything less is noise.
    let minRise: Double
    /// Slopes below this (percent per hour) are ignored.
    let minRatePerHour: Double
    /// Samples closer together than this are thinned out.
    let minSampleGap: TimeInterval

    /// The 5-hour window moves fast: an hour of history, ten minutes of movement.
    static let session = PaceTracker(
        horizon: 3600, minSpan: 600, minRise: 0.5, minRatePerHour: 0.1, minSampleGap: 0)

    /// The weekly window creeps: three days of history (persisted across
    /// launches), a few hours of movement, one sample every five minutes.
    /// Averaging over days is the point: a weekly budget is spent in bursts,
    /// and the question is whether the average pace clears the reset.
    static let weekly = PaceTracker(
        horizon: 72 * 3600, minSpan: 3 * 3600, minRise: 1.0, minRatePerHour: 0.02, minSampleGap: 300)

    init(horizon: TimeInterval, minSpan: TimeInterval, minRise: Double,
         minRatePerHour: Double, minSampleGap: TimeInterval) {
        self.horizon = horizon
        self.minSpan = minSpan
        self.minRise = minRise
        self.minRatePerHour = minRatePerHour
        self.minSampleGap = minSampleGap
    }

    mutating func record(percent: Double, at now: Date) -> PaceForecast? {
        // A drop in utilization means the window rolled over.
        if let last = samples.last, percent < last.percent - 0.5 {
            samples = []
        }
        if let last = samples.last, now.timeIntervalSince(last.time) < minSampleGap {
            // Too soon after the last sample: evaluate, but don't store.
        } else if samples.last?.time != now {
            samples.append(Sample(time: now, percent: percent))
        }
        samples.removeAll { now.timeIntervalSince($0.time) > horizon }

        guard let first = samples.first else { return nil }
        let span = now.timeIntervalSince(first.time)
        guard span >= minSpan, percent > first.percent + minRise else { return nil }
        let rate = (percent - first.percent) / (span / 3600)
        guard rate > minRatePerHour else { return nil }
        let hoursLeft = (100 - percent) / rate
        return PaceForecast(percentPerHour: rate, runsOutAt: now.addingTimeInterval(hoursLeft * 3600))
    }

    mutating func reset() { samples = [] }

    // MARK: Persistence (UserDefaults-friendly shape)

    var storedSamples: [[Double]] {
        samples.map { [$0.time.timeIntervalSince1970, $0.percent] }
    }

    mutating func load(storedSamples: [[Double]]) {
        samples = storedSamples.compactMap { pair in
            guard pair.count == 2 else { return nil }
            return Sample(time: Date(timeIntervalSince1970: pair[0]), percent: pair[1])
        }
    }
}

// MARK: - Model

@MainActor
final class UsageModel: ObservableObject {
    @Published var snapshot = UsageSnapshot()
    private var timer: Timer?
    private var active = true

    private var sessionPace = PaceTracker.session
    private var weeklyPace = PaceTracker.weekly
    private static let weeklyPaceKey = "weeklyPaceSamples"

    init() {
        let stored = UserDefaults.standard.array(forKey: Self.weeklyPaceKey) as? [[Double]] ?? []
        weeklyPace.load(storedSamples: stored)
    }

    func startAutoRefresh() {
        refresh()
        startTimerIfNeeded()
    }

    /// Polling runs only while the notch is visible (allowed app frontmost,
    /// not fullscreen), which keeps total request volume low enough for the
    /// undocumented rate limit; 429s still degrade gracefully to stale data.
    private func startTimerIfNeeded() {
        guard active, timer == nil else { return }
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Called when the notch is shown or hidden by the focus filter /
    /// fullscreen fade. Hidden stops polling entirely; shown restarts it and
    /// refreshes right away (unless the data is under 30s old).
    func setActive(_ isActive: Bool) {
        guard isActive != active else { return }
        active = isActive
        if isActive {
            startTimerIfNeeded()
            refreshIfStale(olderThan: 30)
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    /// Refresh if the data is older than the given interval.
    func refreshIfStale(olderThan threshold: TimeInterval = 120) {
        guard let fetched = snapshot.fetchedAt else { return refresh() }
        if Date().timeIntervalSince(fetched) > threshold { refresh() }
    }

    private var statusFetchedAt: Date?

    func refresh() {
        Task { [weak self] in
            async let usage = UsageService.fetch()
            async let activity = Task.detached(priority: .utility) { LocalUsage.activity() }.value
            guard let self else { return }
            // The status page is slow-moving: one request per five minutes.
            var status = self.snapshot.serviceStatus
            if self.statusFetchedAt.map({ Date().timeIntervalSince($0) > 300 }) ?? true {
                self.statusFetchedAt = Date()
                status = await ServiceStatus.fetch() ?? status
            }
            var snap = await usage
            snap.activity = await activity
            snap.serviceStatus = status

            var merged = snap
            // If the fetch failed but we have older good data, keep showing it.
            if !snap.hasAnyWindow, self.snapshot.hasAnyWindow {
                merged = self.snapshot
                merged.errorMessage = snap.errorMessage
                merged.activity = snap.activity
                merged.serviceStatus = snap.serviceStatus
                // A rate-limit blip isn't worth a warning while we still have
                // recent data to show.
                if snap.rateLimited { merged.errorMessage = nil }
            }
            if merged.activity == nil {
                merged.activity = self.snapshot.activity
            }
            self.updateForecasts(for: &merged)
            self.snapshot = merged
            NotificationManager.check(merged)
        }
    }

    private func updateForecasts(for snap: inout UsageSnapshot) {
        let now = snap.fetchedAt ?? Date()
        if let pct = snap.session?.percent {
            snap.sessionForecast = sessionPace.record(percent: pct, at: now)
        } else {
            sessionPace.reset()
            snap.sessionForecast = nil
        }
        if let pct = snap.week?.percent {
            snap.weekForecast = weeklyPace.record(percent: pct, at: now)
            UserDefaults.standard.set(weeklyPace.storedSamples, forKey: Self.weeklyPaceKey)
        } else {
            snap.weekForecast = nil
        }
    }
}
