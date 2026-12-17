import Foundation
import os

/// Writes to the system log and to ~/Library/Logs/Tidy.log, so a bug report can include it.
enum Log {
    private static let logger = Logger(subsystem: "io.github.kelvinofoli.Tidy", category: "app")
    private static let queue = DispatchQueue(label: "tidy.log")
    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Tidy.log")

    static func write(_ message: String) {
        logger.notice("\(message, privacy: .public)")
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        queue.async {
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }
}
