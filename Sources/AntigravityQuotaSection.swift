import SwiftUI

struct AntigravityQuotaSection: View {
    let personal: PlanQuota?
    let work: PlanQuota?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Antigravity quota")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            AccountQuota(account: "Personal", quota: personal)
            AccountQuota(account: "Work", quota: work)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct AccountQuota: View {
    let account: String
    let quota: PlanQuota?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(account)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                if case .available(let plan?, _) = quota {
                    Text("· \(plan)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        switch quota {
        case nil:
            Text("Checking…")
                .font(.caption)
                .foregroundStyle(.tertiary)
        case .unavailable(let reason):
            Label(reason, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(2)
                .textSelection(.enabled)
        case .available(_, let windows) where windows.isEmpty:
            Text("No quota window reported for this account")
                .font(.caption)
                .foregroundStyle(.tertiary)
        case .available(_, let windows):
            ForEach(windows) { window in
                QuotaRow(window: window)
            }
        }
    }
}

private struct QuotaRow: View {
    let window: QuotaWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(window.label)
                    .font(.callout)
                    .lineLimit(1)
                Spacer()
                Text(usedText)
                    .font(.callout)
                    .fontWeight(.semibold)
                    .monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.primary.opacity(0.08))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(levelColor)
                        .frame(width: geo.size.width * clampedUsed)
                }
            }
            .frame(height: 5)
            if let reset = window.resetsAt {
                Text("Resets \(reset.formatted(.relative(presentation: .numeric))) · \(resetDay(reset))")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func resetDay(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
    }

    private var clampedUsed: Double {
        min(max(window.used ?? 0, 0), 1)
    }

    private var usedText: String {
        guard window.used != nil else { return "n/a" }
        return "\(clampedUsed.formatted(.percent.precision(.fractionLength(0...1)))) used"
    }

    private var levelColor: Color {
        if clampedUsed >= 0.8 {
            return .red
        } else if clampedUsed >= 0.5 {
            return .orange
        }
        return .green
    }
}
