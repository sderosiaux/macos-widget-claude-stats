import Foundation

/// A GUI app inherits launchd's bare PATH, which misses where the CLIs this
/// widget shells out to are installed (the warehouse's python, `agy`).
enum ToolPath {
    static var searchPath: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let inherited = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let extra = [
            "\(home)/.bun/bin",
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
        ]
        return extra + inherited.split(separator: ":").map(String.init)
    }

    static func find(_ name: String) -> String? {
        searchPath
            .map { "\($0)/\(name)" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
