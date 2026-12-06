import Foundation

/// Personal Google AI plan quota, read through `agy usage --json`.
///
/// A personal account's token sits in agy's own keychain entry, so asking agy
/// is the only way to read it without borrowing its OAuth client. The command
/// reflects a plan only while agy is signed in with a personal account: a
/// business sign-in reports per-model buckets with no window, which are
/// skipped rather than shown as an untouched quota.
enum AntigravityUsageService {
    private static let timeout: TimeInterval = 20

    static func fetch() async -> PlanQuota {
        guard let agy = ToolPath.find("agy") else {
            return .unavailable("Antigravity CLI (agy) not found")
        }
        do {
            // `--log-file` is a global flag: after `usage` agy rejects it, and
            // without it every poll leaves a log file behind.
            let output = try await run(agy, arguments: ["--log-file", "/dev/null", "usage", "--json"])
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let report = try decoder.decode(UsageReport.self, from: output)
            guard report.status == "SUCCESS" else {
                return .unavailable("agy usage: \(report.response ?? report.status ?? "no status")")
            }
            let windows = (report.command?.data?.groups ?? []).flatMap(windows(in:))
            guard !windows.isEmpty else {
                return .unavailable("agy is not signed in with a personal Google account")
            }
            return .available(plan: nil, windows: windows)
        } catch {
            AppLog.write("antigravity usage: \(error)")
            return .unavailable("agy usage failed: \(error.localizedDescription)")
        }
    }

    private static func windows(in group: UsageGroup) -> [QuotaWindow] {
        let family = group.name.replacingOccurrences(
            of: #"\s+models$"#, with: "", options: [.regularExpression, .caseInsensitive]
        )
        return (group.buckets ?? []).compactMap { bucket in
            guard let window = bucket.window else { return nil }
            // agy serialises this float with `omitempty`, so an exhausted
            // window arrives without the field rather than with 0.
            let remaining = bucket.remainingFraction ?? 0
            // An untouched window reports a reset of "now + window" that slides
            // on every poll (or the Unix epoch): no reset until something is used.
            return QuotaWindow(
                id: bucket.id,
                label: "\(family) · \(window)",
                used: 1 - remaining,
                resetsAt: remaining < 1 ? bucket.resetTime.flatMap(parseTimestamp) : nil
            )
        }
    }

    /// The Unix epoch stands for "no reset scheduled".
    private static func parseTimestamp(_ value: String) -> Date? {
        let wholeSeconds = value.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: wholeSeconds).flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
    }

    /// Output goes to a file rather than a pipe: agy starts a language server,
    /// and a child still holding a pipe would block the read after a timeout.
    private static func run(_ executable: String, arguments: [String]) async throws -> Data {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-usage-\(UUID().uuidString).json")
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: outputURL) }
        let output = try FileHandle(forWritingTo: outputURL)
        defer { try? output.close() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
            }
        }
        guard status == 0 else { throw AgyError.exit(status) }
        return try Data(contentsOf: outputURL)
    }
}

private enum AgyError: LocalizedError {
    case exit(Int32)

    var errorDescription: String? {
        switch self {
        case .exit(let status):
            return "exit status \(status)"
        }
    }
}

private struct UsageReport: Decodable {
    let status: String?
    let response: String?
    let command: UsageCommand?
}

private struct UsageCommand: Decodable {
    let data: UsageData?
}

private struct UsageData: Decodable {
    let groups: [UsageGroup]?
}

private struct UsageGroup: Decodable {
    let name: String
    let buckets: [UsageBucket]?
}

private struct UsageBucket: Decodable {
    let id: String
    /// "weekly" or "5h"; absent on the per-model buckets of a business sign-in.
    let window: String?
    let remainingFraction: Double?
    let resetTime: String?
}
