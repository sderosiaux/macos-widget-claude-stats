import Foundation

enum StatsService {
    /// The plugin cache keeps one directory per installed version and drops old
    /// ones on update; a pinned version left the widget silently at zero.
    private static var queryScript: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let base = "\(home)/.claude/plugins/cache/sderosiaux-claude-plugins/claude-warehouse"
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: base)) ?? []
        return versions
            .map { "\(base)/\($0)/scripts/query.py" }
            .filter { FileManager.default.isExecutableFile(atPath: $0) }
            .max { $0.compare($1, options: .numeric) == .orderedAscending }
    }

    private static var cachedData: WidgetData?

    private static func runQuery(_ sql: String) -> String? {
        guard let queryScript else {
            AppLog.write("claude-warehouse query.py not found")
            return nil
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        let rand = Int.random(in: 0...999_999)
        let tmpFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("claude-stats-\(pid)-\(rand).txt")

        var env = ProcessInfo.processInfo.environment
        env["PATH"] = ToolPath.searchPath.joined(separator: ":")

        let process = Process()
        process.environment = env
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", "\(queryScript) sql \"\(sql)\" > \(tmpFile.path) 2>&1"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
            let data = try Data(contentsOf: tmpFile)
            try? FileManager.default.removeItem(at: tmpFile)
            return String(data: data, encoding: .utf8)
        } catch {
            AppLog.write("query error: \(error)")
            try? FileManager.default.removeItem(at: tmpFile)
            return nil
        }
    }

    private static func parseRows(_ output: String) -> [[String]] {
        let lines = output.components(separatedBy: "\n")
            .filter { !$0.isEmpty }
        guard lines.count >= 2 else { return [] }

        // First line is header, second is separator (unicode dashes), rest are data
        let dataLines = lines.dropFirst(2)
        return dataLines.map { line in
            line.components(separatedBy: "  ")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
    }

    private static func fetchStats(_ range: TimeRange) -> (sessions: Int, tokens: Int) {
        let sql = """
            SELECT COUNT(*) as sessions, \
            COALESCE(SUM(total_input_tokens + total_output_tokens), 0) as tokens \
            FROM sessions WHERE \(range.sqlFilter)
            """
        guard let output = runQuery(sql) else { return (0, 0) }
        let rows = parseRows(output)
        guard let row = rows.first, row.count >= 2 else { return (0, 0) }
        return (Int(row[0]) ?? 0, Int(row[1]) ?? 0)
    }

    private static func fetchTopProjects(_ range: TimeRange) -> [ProjectStats] {
        let sql = """
            SELECT CASE WHEN cwd = '/' THEN '(root)' \
            WHEN cwd LIKE '%/sderosiaux' THEN '~' \
            ELSE regexp_extract(cwd, '[^/]+$') END as project, \
            COUNT(*) as sessions, \
            SUM(total_input_tokens + total_output_tokens) as tokens \
            FROM sessions WHERE \(range.sqlFilter) \
            GROUP BY 1 ORDER BY sessions DESC LIMIT 10
            """
        guard let output = runQuery(sql) else { return [] }
        let rows = parseRows(output)
        return rows.compactMap { row in
            guard row.count >= 3 else { return nil }
            return ProjectStats(
                projectName: row[0],
                sessionCount: Int(row[1]) ?? 0,
                totalTokens: Int(row[2]) ?? 0
            )
        }
    }

    private static func fetchDailyHistory(_ range: TimeRange) -> [DailyStats] {
        let sql = """
            SELECT CAST(created_at AS DATE) as day, COUNT(*) as sessions, \
            SUM(total_input_tokens + total_output_tokens) as tokens \
            FROM sessions WHERE \(range.sqlFilter) \
            GROUP BY 1 ORDER BY 1
            """
        guard let output = runQuery(sql) else { return [] }
        let rows = parseRows(output)
        return rows.compactMap { row in
            guard row.count >= 3 else { return nil }
            return DailyStats(
                date: row[0],
                sessionCount: Int(row[1]) ?? 0,
                totalTokens: Int(row[2]) ?? 0
            )
        }
    }

    private static func computeFocusScore(_ projects: [ProjectStats]) -> Double {
        let totalSessions = projects.reduce(0) { $0 + $1.sessionCount }
        guard totalSessions > 0 else { return 0.0 }

        // Herfindahl index: sum of squared shares
        let hhi = projects.reduce(0.0) { sum, project in
            let share = Double(project.sessionCount) / Double(totalSessions)
            return sum + share * share
        }
        return hhi
    }

    static func fetchAll(range: TimeRange) -> WidgetData {
        AppLog.write("fetch started range=\(range.rawValue)")

        let stats = fetchStats(range)
        let projects = fetchTopProjects(range)
        let daily = range == .today ? [] : fetchDailyHistory(range)
        let focus = computeFocusScore(projects)

        let data = WidgetData(
            sessions: stats.sessions,
            tokens: stats.tokens,
            cost: Double(stats.tokens) * 0.000015,
            topProjects: projects,
            dailyHistory: daily,
            focusScore: focus
        )

        AppLog.write("fetch done: \(stats.sessions) sessions, \(stats.tokens) tokens")
        cachedData = data
        return data
    }

    static func fetchCached() -> WidgetData? {
        cachedData
    }
}
