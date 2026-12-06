import Foundation

enum TimeRange: String, CaseIterable {
    case today = "Today"
    case week = "7d"
    case month = "30d"

    var sqlFilter: String {
        switch self {
        case .today: return "created_at >= current_date"
        case .week: return "created_at >= current_date - INTERVAL '7 days'"
        case .month: return "created_at >= current_date - INTERVAL '30 days'"
        }
    }

}

struct DailyStats: Identifiable {
    let date: String
    let sessionCount: Int
    let totalTokens: Int

    var id: String { date }
}

struct ProjectStats: Identifiable {
    let projectName: String
    let sessionCount: Int
    let totalTokens: Int

    var id: String { projectName }

    var displayName: String { projectName }
}

struct QuotaWindow: Identifiable {
    let id: String
    let label: String
    /// Share of the window already consumed, 0...1. Nil when the bucket reports
    /// an absolute amount instead of a fraction.
    let used: Double?
    let resetsAt: Date?
}

/// One Google account's Antigravity quota. `plan` is nil when the source
/// does not name the subscription tier.
enum PlanQuota {
    case available(plan: String?, windows: [QuotaWindow])
    case unavailable(String)
}

struct WidgetData {
    let sessions: Int
    let tokens: Int
    let cost: Double
    let topProjects: [ProjectStats]
    let dailyHistory: [DailyStats]
    let focusScore: Double
}
