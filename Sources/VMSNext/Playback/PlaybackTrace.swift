import Foundation

/// Diagnóstico temporário da reprodução: guarda o fluxo bruto recebido e a hora em que cada quadro foi mostrado,
/// em ~/Library/Logs/VMS Next/. Fica ligado só com `defaults write <bundle> debug.tracePlayback -bool true`.
final class PlaybackTrace: @unchecked Sendable {
    private let raw: FileHandle
    private let log: FileHandle
    private let start = Date()
    private let lock = NSLock()

    static func make(name: String) -> PlaybackTrace? {
        guard UserDefaults.standard.bool(forKey: "debug.tracePlayback") else { return nil }
        let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/VMS Next", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let rawURL = dir.appendingPathComponent("\(name)-\(stamp).xm")
        let logURL = dir.appendingPathComponent("\(name)-\(stamp).log")
        FileManager.default.createFile(atPath: rawURL.path, contents: nil)
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        guard let raw = try? FileHandle(forWritingTo: rawURL), let log = try? FileHandle(forWritingTo: logURL) else { return nil }
        return PlaybackTrace(raw: raw, log: log)
    }

    private init(raw: FileHandle, log: FileHandle) {
        self.raw = raw
        self.log = log
    }

    func data(_ data: Data) {
        lock.lock(); defer { lock.unlock() }
        raw.write(data)
    }

    func note(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        let line = String(format: "%.4f ", Date().timeIntervalSince(start)) + text + "\n"
        log.write(Data(line.utf8))
    }
}
