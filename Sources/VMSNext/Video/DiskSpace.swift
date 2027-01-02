import Foundation

/// Espaço livre no disco do Mac.
enum DiskSpace {
    /// Em MB, no disco da pasta (ou da primeira pasta de cima que existir); 0 se não der para ler.
    static func freeMB(at folder: URL) -> Int {
        let values = try? existing(folder).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Int((values?.volumeAvailableCapacityForImportantUsage ?? 0) / 1_048_576)
    }

    /// As duas pastas ficam no mesmo disco; sem dar para ler, conta como o mesmo.
    static func sameDisk(_ a: URL, _ b: URL) -> Bool {
        func volume(_ url: URL) -> URL? { try? existing(url).resourceValues(forKeys: [.volumeURLKey]).volume }
        guard let first = volume(a), let second = volume(b) else { return true }
        return first == second
    }

    private static func existing(_ folder: URL) -> URL {
        var url = folder
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
        }
        return url
    }
}
