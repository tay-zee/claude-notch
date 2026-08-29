import Foundation
import Combine

struct UsageWindowInfo: Equatable {
    var percent: Double // 0...100
    var resetsAt: Date?
}

struct ScopedUsage: Equatable {
    var name: String // model display name, e.g. "Fable", "Opus"
    var window: UsageWindowInfo
}

struct SessionForecast: Equatable {
    var percentPerHour: Double
    var runsOutAt: Date
}

struct UsageSnapshot: Equatable {
    var session: UsageWindowInfo?
    var week: UsageWindowInfo?
    var scopedWeeks: [ScopedUsage] = []
    var sessionForecast: SessionForecast?
    var plan: String?
    var tokensLast24h: Int?
    var fetchedAt: Date?
    var errorMessage: String?
    var rateLimited = false

    /// Highest weekly-window utilization (all-models + model-scoped),
    /// used for the collapsed warning dot.
    var worstWeeklyPercent: Double? {
        ([week?.percent].compactMap { $0 } + scopedWeeks.map(\.window.percent)).max()
    }

    /// True when the current burn rate would exhaust the 5-hour session
    /// before it resets.
    var sessionOnPaceToRunOut: Bool {
        guard let forecast = sessionForecast, let reset = session?.resetsAt else { return false }
        return forecast.runsOutAt < reset
    }
}

@MainActor
final class UsageModel: ObservableObject {
    @Published var snapshot = UsageSnapshot()
    private var timer: Timer?

    private var active = true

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

    func refresh() {
        Task { [weak self] in
            var snap = await UsageService.fetch()
            snap.tokensLast24h = await Task.detached(priority: .utility) {
                LocalUsage.tokensLast24h()
            }.value
            guard let self else { return }
            var merged = snap
            // If the fetch failed but we have older good data, keep showing it.
            if snap.session == nil, snap.week == nil,
               self.snapshot.session != nil || self.snapshot.week != nil {
                merged = self.snapshot
                merged.errorMessage = snap.errorMessage
                merged.tokensLast24h = snap.tokensLast24h
                // A rate-limit blip isn't worth a warning while we still have
                // recent data to show.
                if snap.rateLimited { merged.errorMessage = nil }
            }
            if merged.tokensLast24h == nil {
                merged.tokensLast24h = self.snapshot.tokensLast24h
            }
            self.updateForecast(for: &merged)
            self.snapshot = merged
            NotificationManager.check(merged)
        }
    }

    // MARK: - Burn-rate forecast

    private var sessionSamples: [(time: Date, percent: Double)] = []

    private func updateForecast(for snap: inout UsageSnapshot) {
        guard let pct = snap.session?.percent else {
            sessionSamples = []
            return
        }
        let now = snap.fetchedAt ?? Date()

        // A drop in utilization means the 5-hour window rolled over.
        if let last = sessionSamples.last, pct < last.percent - 0.5 {
            sessionSamples = []
        }
        if sessionSamples.last?.time != now {
            sessionSamples.append((now, pct))
        }
        sessionSamples.removeAll { now.timeIntervalSince($0.time) > 3600 }

        // Need at least 10 minutes of movement for a meaningful slope.
        guard let first = sessionSamples.first,
              now.timeIntervalSince(first.time) >= 600,
              pct > first.percent + 0.5
        else {
            snap.sessionForecast = nil
            return
        }
        let rate = (pct - first.percent) / (now.timeIntervalSince(first.time) / 3600)
        guard rate > 0.1 else {
            snap.sessionForecast = nil
            return
        }
        let hoursLeft = (100 - pct) / rate
        snap.sessionForecast = SessionForecast(
            percentPerHour: rate,
            runsOutAt: now.addingTimeInterval(hoursLeft * 3600)
        )
    }
}
