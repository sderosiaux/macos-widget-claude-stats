import Foundation

enum AppLog {
    private static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude-stats-widget.log")

    /// Claude stats and Gemini quota refresh on separate background tasks.
    private static let lock = NSLock()

    static func write(_ message: String) {
        let line = "\(Date()): \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        lock.lock()
        defer { lock.unlock() }
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(data)
            handle.closeFile()
        } else {
            FileManager.default.createFile(atPath: file.path, contents: data)
        }
    }
}
