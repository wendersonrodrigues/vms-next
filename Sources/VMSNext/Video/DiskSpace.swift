import Foundation

/// Espaço livre no disco do Mac.
enum DiskSpace {
    /// Em MB, no disco da pasta (ou da primeira pasta de cima que existir); 0 se não der para ler.
    static func freeMB(at folder: URL) -> Int {
        var url = folder
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
        }
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Int((values?.volumeAvailableCapacityForImportantUsage ?? 0) / 1_048_576)
    }
}
