#if DEBUG
import Foundation

/// A plain text file in Documents, so it outlives force-quits and restarts, and can be opened in
/// Files, shared from the Lab or pulled off the phone with `devicectl`.
enum LabLog {
    static let fileURL = URL.documentsDirectory.appending(path: "alarm-lab.log")

    private static let timestamp = Date.ISO8601FormatStyle(timeZone: .current)
        .year().month().day().time(includingFractionalSeconds: true)

    static func record(_ event: String, _ detail: String = "") {
        let line = "\(Date.now.formatted(timestamp))  \(event)  \(detail)\n"
        let data = Data(line.utf8)
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: fileURL)
        }
    }

    static func lines() -> [String] {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
#endif
