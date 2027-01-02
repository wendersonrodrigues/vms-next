import Foundation

/// O vídeo baixado como o equipamento mandou (.h264 ou .h265). O arquivo é do usuário: o app só lê.
enum OriginalFile {
    private static let chunk = 1_048_576

    static func isOriginal(_ url: URL) -> Bool { ["h264", "h265"].contains(url.pathExtension.lowercased()) }

    /// O primeiro quadro-chave, sem ler o resto do arquivo.
    static func firstKeyframe(of url: URL) -> Data? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        var index = CacheIndex()
        while index.keys.isEmpty {
            guard let data = try? file.read(upToCount: chunk), !data.isEmpty else { return nil }
            index.scan(data)
        }
        let key = index.keys[0]
        guard (try? file.seek(toOffset: UInt64(key.offset))) != nil else { return nil }
        return try? file.read(upToCount: 16 + key.length)
    }

    /// Lê o arquivo inteiro atrás dos quadros-chave.
    static func index(of file: Int32) -> CacheIndex? {
        var index = CacheIndex()
        var buffer = Data(count: chunk)
        while true {
            let n = buffer.withUnsafeMutableBytes { pread(file, $0.baseAddress, $0.count, off_t(index.bytes)) }
            if n < 0, errno == EINTR { continue }
            guard n >= 0 else { return nil }
            if n == 0 { return index.keys.isEmpty ? nil : index }
            index.scan(buffer.prefix(n))
        }
    }
}

/// Os últimos originais abertos: o mouse sobre a barra de tempo não lê o mesmo arquivo outra vez.
@MainActor
final class OriginalFiles {
    static let shared = OriginalFiles()
    private static let remember = 3

    /// Muda quando o arquivo é trocado por outro com o mesmo nome.
    private struct Stamp: Equatable {
        let url: URL
        let size: Int
        let modified: Date
    }

    private var opened: [(stamp: Stamp, task: Task<CachedSegment?, Never>)] = []

    /// O arquivo como um trecho inteiro; nil = não abriu ou não tem vídeo.
    func segment(_ url: URL, recordingEnd: Date) async -> CachedSegment? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int, let modified = attributes[.modificationDate] as? Date else { return nil }
        let stamp = Stamp(url: url, size: size, modified: modified)
        if let at = opened.firstIndex(where: { $0.stamp == stamp }) {
            let known = opened.remove(at: at)
            opened.append(known)
            return await known.task.value
        }
        opened.removeAll { $0.stamp.url == url }
        let task = Task.detached(priority: .userInitiated) { CachedSegment(original: url, recordingEnd: recordingEnd) }
        opened.append((stamp, task))
        if opened.count > Self.remember { opened.removeFirst() }
        return await task.value
    }
}
