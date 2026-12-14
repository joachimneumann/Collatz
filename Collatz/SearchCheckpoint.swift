import Darwin
import Foundation

/// The inclusive end of the consecutive range checked by the default search.
final class SearchCheckpoint {
    static let firstStart: UInt128 = 1

    static func fileURL(for rule: Collatz.Rule,
                        environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        let variable = rule == .kakutani ? "KAKUTANI_CHECKPOINT" : "COLLATZ_CHECKPOINT"
        if let path = environment[variable], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        // Each induction is valid only for the rule used to check the prefix.
        let prefix = rule == .kakutani ? "kakutani-" : ""
        return URL.applicationSupportDirectory.appending(path: "Collatz/\(prefix)last-checked-from-\(firstStart).txt")
    }

    private let url: URL
    private let lock: FileHandle
    private(set) var lastChecked: UInt128?

    var nextStart: UInt128? {
        guard let lastChecked else { return Self.firstStart }
        return lastChecked == .max ? nil : lastChecked + 1
    }

    init(url: URL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        // Atomic replacement changes the checkpoint's inode. Lock a separate
        // file so a second launch can't overwrite progress from the first.
        let fd = open(url.appendingPathExtension("lock").path,
                      O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        lock = FileHandle(fileDescriptor: fd, closeOnDealloc: true)

        do {
            let text = try String(contentsOf: url, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let value = UInt128(text), String(value) == text, value >= Self.firstStart else {
                throw CocoaError(.fileReadCorruptFile)
            }
            lastChecked = value
        } catch CocoaError.fileReadNoSuchFile {
            // First launch. Other read errors must surface to the user.
        }
    }

    func save(through checked: UInt128) throws {
        guard let nextStart, checked >= nextStart else { return }
        try "\(checked)\n".write(to: url, atomically: true, encoding: .utf8)
        lastChecked = checked
    }
}
