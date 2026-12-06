import Foundation
import Observation

@Observable
final class StatsStore {
    var data: WidgetData?
    var lastRefresh: Date?
    var selectedRange: TimeRange = .week {
        didSet {
            Task { await refresh() }
        }
    }

    @MainActor
    func refresh() async {
        let range = selectedRange
        let result = await Task.detached {
            StatsService.fetchAll(range: range)
        }.value
        self.data = result
        self.lastRefresh = Date()
    }

    /// Kept apart from `refresh()`: quota does not depend on the selected range,
    /// so switching range should not call Google again.
    var personalQuota: PlanQuota?
    var workQuota: PlanQuota?

    @MainActor
    func refreshQuota() async {
        async let personal = AntigravityUsageService.fetch()
        async let work = GeminiQuotaService.fetch()
        personalQuota = await personal
        workQuota = await work
    }
}
