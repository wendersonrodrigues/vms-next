import AppKit
import ImageIO

/// Fotos dos alertas lidas fora da tarefa principal, com as miniaturas guardadas na memória.
@MainActor
final class AlertImages: ObservableObject {
    static let shared = AlertImages(url: { AlarmPhotos.url(for: $0) })

    private let url: (UUID) -> URL
    private let cache = NSCache<NSUUID, NSImage>()
    private var loading: Set<UUID> = []
    /// Fotos que não abriram, para não reler o disco a cada desenho da lista.
    private var missing: Set<UUID> = []
    /// Esquecidas durante a leitura: se ela falhar, não marca como falta.
    private var forgotten: Set<UUID> = []

    init(url: @escaping (UUID) -> URL, limit: Int = 300) {
        self.url = url
        cache.countLimit = limit
    }

    /// A miniatura que está na memória; se não está, pede e avisa quando chegar. Pode ser chamada no `body`.
    func thumbnail(_ id: UUID) -> NSImage? {
        if let image = cache.object(forKey: id as NSUUID) { return image }
        guard !missing.contains(id), loading.insert(id).inserted else { return nil }
        let file = url(id)
        Task {
            let image = await Self.load(file, maxPixels: 320)
            loading.remove(id)
            let retry = forgotten.remove(id) != nil
            if let image {
                cache.setObject(image, forKey: id as NSUUID)
            } else if !retry {
                missing.insert(id)
                return
            }
            objectWillChange.send()
        }
        return nil
    }

    /// A foto no tamanho guardado, para o painel e a ampliação; não fica na memória.
    func full(_ id: UUID) async -> NSImage? {
        await Self.load(url(id), maxPixels: 4096)
    }

    /// A foto pode ter sido gravada depois do primeiro pedido: tenta ler de novo. Não chamar no `body`.
    func forget(_ id: UUID) {
        if loading.contains(id) { forgotten.insert(id) }
        if missing.remove(id) != nil { objectWillChange.send() }
    }

    func isLoading(_ id: UUID) -> Bool { loading.contains(id) }

    private static func load(_ url: URL, maxPixels: Int) async -> NSImage? {
        let image = await Task.detached(priority: .utility) { read(url, maxPixels: maxPixels) }.value
        return image.map { NSImage(cgImage: $0, size: .zero) }
    }

    /// Lê a foto já reduzida ao lado maior de `maxPixels` (nunca amplia).
    nonisolated static func read(_ url: URL, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
