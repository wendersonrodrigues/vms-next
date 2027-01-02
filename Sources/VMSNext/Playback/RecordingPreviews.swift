import AppKit
import AVFoundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import VideoToolbox

/// Capas guardadas no Mac: um JPEG por vídeo. A data do arquivo é a do último uso.
final class CoverStore: @unchecked Sendable {
    private let folder: URL
    private let limitBytes: Int
    private let lock = NSLock()
    /// Tamanho da pasta; nil = ainda não somado. Só com a trava.
    private var total: Int?

    init(folder: URL, limitBytes: Int = 300_000_000) {
        self.folder = folder
        self.limitBytes = limitBytes
    }

    /// Lê a capa; conta como uso.
    func data(_ key: String) -> Data? {
        lock.withLock {
            let url = url(key)
            guard let data = try? Data(contentsOf: url) else { return nil }
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
            return data
        }
    }

    /// Se a capa existe; não conta como uso.
    func has(_ key: String) -> Bool {
        lock.withLock { FileManager.default.fileExists(atPath: url(key).path) }
    }

    /// Guarda a capa; acima do limite, saem as menos usadas.
    func save(_ jpeg: Data, key: String) {
        lock.withLock {
            let files = FileManager.default
            try? files.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = url(key)
            let old = (try? files.attributesOfItem(atPath: url.path))?[.size] as? Int ?? 0
            guard (try? jpeg.write(to: url, options: .atomic)) != nil else { return }
            total = total.map { $0 + jpeg.count - old }
            if total.map({ $0 > limitBytes }) ?? true { trim() }
        }
    }

    /// Com a trava.
    private func trim() {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        let list = urls.compactMap { url -> (url: URL, size: Int, used: Date)? in
            var url = url
            url.removeAllCachedResourceValues()
            guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
            return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
        var sum = list.reduce(0) { $0 + $1.size }
        for file in list.sorted(by: { $0.used < $1.used }) where sum > limitBytes {
            try? FileManager.default.removeItem(at: file.url)
            sum -= file.size
        }
        total = sum
    }

    /// Só minúsculas, números e "-" ficam como estão; o resto vira %XX. Assim duas chaves nunca dão o mesmo
    /// nome, nem num disco que não diferencia maiúsculas.
    private func url(_ key: String) -> URL {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        let name = key.addingPercentEncoding(withAllowedCharacters: plain) ?? key
        return folder.appendingPathComponent("\(name).jpg")
    }
}

/// Um quadro-chave do equipamento virando imagem.
enum KeyframeImage {
    /// O quadro-chave nos bytes guardados (bloco FC), pronto para decodificar.
    static func sample(from data: Data) -> CMSampleBuffer? {
        let parser = XMMediaParser()
        var found: XMMediaParser.Frame?
        parser.onFrame = { if found == nil, $0.isKeyframe { found = $0 } }
        parser.push(data)
        guard let found, let codec = parser.codec else { return nil }
        let builder = SampleBufferBuilder(track: SDPVideoTrack(codec: codec, payloadType: 0, control: "", parameterSets: []))
        return builder.makeSampleBuffer(nalus: found.nalus, corrupted: false)
    }

    /// Decodifica um quadro só e solta a sessão. Roda fora da principal.
    static func jpeg(from sample: CMSampleBuffer, maxPixels: Int = 320) async -> Data? {
        guard let format = CMSampleBufferGetFormatDescription(sample) else { return nil }
        let attributes = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA] as CFDictionary
        var created: VTDecompressionSession?
        guard VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil,
                                           imageBufferAttributes: attributes, outputCallback: nil,
                                           decompressionSessionOut: &created) == noErr,
            let session = created else { return nil }
        defer { VTDecompressionSessionInvalidate(session) }
        var decoded: CGImage?
        // Sem a opção assíncrona, a resposta vem antes de a chamada voltar.
        VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
            guard status == noErr, let image else { return }
            VTCreateCGImageFromCVPixelBuffer(image, options: nil, imageOut: &decoded)
        }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
        return decoded.flatMap { jpeg(from: $0, maxPixels: maxPixels) }
    }

    /// Reduz para caber em `maxPixels` e comprime.
    static func jpeg(from image: CGImage, maxPixels: Int = 320) -> Data? {
        let scale = min(Double(maxPixels) / Double(max(image.width, image.height, 1)), 1)
        let width = max(Int((Double(image.width) * scale).rounded()), 1)
        let height = max(Int((Double(image.height) * scale).rounded()), 1)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        guard let small = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, small, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Abre o JPEG já decodificado, para o desenho não fazer isso na principal.
    static func image(fromJPEG data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}

/// Só duas gerações a partir de MP4 ao mesmo tempo.
private actor Slots {
    private var free: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ count: Int) { free = count }

    func take() async {
        if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
    }

    func give() {
        // O que entrou por último é o que está à vista agora.
        if let next = waiting.popLast() { next.resume() } else { free += 1 }
    }
}

/// Capas dos vídeos e o quadro sob o mouse, só com o que já está no Mac: nunca abre conexão. Publica quando
/// chega uma capa; quem desenha recebe o que já está na memória.
@MainActor
final class RecordingPreviews: ObservableObject {
    enum Picture: Equatable { case frame(NSImage), cover(NSImage) }

    static let shared = RecordingPreviews(
        store: CoverStore(folder: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VMSNext/capas", isDirectory: true)),
        cache: .shared,
        savedPath: { DownloadedRecordings.shared.items[$0]?.path },
        savedTimes: { DownloadedRecordings.shared.items[$0]?.times })

    private static let remember = 60
    /// Até onde o último quadro-chave de um original ainda vale.
    private static let lastGOP: TimeInterval = 10

    private let store: CoverStore
    private let cache: PlaybackCache
    private let originals: OriginalFiles
    /// Onde o vídeo baixado está, pela chave; sem olhar o disco.
    private let savedPath: (String) -> String?
    private let savedTimes: (String) -> RecordingTimeMap?
    private let covers: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 500
        return cache
    }()
    /// Sem capa: true = já se tentou pelo MP4 também. Evita reler o disco a cada desenho.
    private var absent: [String: Bool] = [:]
    private var loading: [String: Task<NSImage?, Never>] = [:]
    private var saving: Set<String> = []
    /// Capas de `save` ainda a caminho do disco.
    private var writing: Set<String> = []
    private let slots = Slots(2)
    /// As últimas prévias, por vídeo e segundo; a mais recente no fim de `order`.
    private var frames: [String: NSImage] = [:]
    private var order: [String] = []

    init(store: CoverStore, cache: PlaybackCache, originals: OriginalFiles? = nil,
         savedPath: @escaping (String) -> String?, savedTimes: @escaping (String) -> RecordingTimeMap? = { _ in nil }) {
        self.originals = originals ?? .shared
        self.store = store
        self.cache = cache
        self.savedPath = savedPath
        self.savedTimes = savedTimes
    }

    // MARK: - Capas

    /// A capa que já está na memória; sem ela, pede a leitura e publica depois.
    func cover(of recording: Recording, camera: Camera) -> NSImage? {
        guard !recording.isPhoto else { return nil }
        let key = PlaybackCache.key(recording, camera)
        if let image = covers.object(forKey: key as NSString) { return image }
        _ = load(key)
        return nil
    }

    /// Os vídeos sem capa no Mac, na memória ou no disco.
    func missing(_ recordings: [Recording], camera: Camera) async -> [Recording] {
        func unknown(_ recording: Recording) -> Bool { !inMemory(PlaybackCache.key(recording, camera)) }
        let videos = recordings.filter { !$0.isPhoto && unknown($0) }
        let keys = videos.map { PlaybackCache.key($0, camera) }
        let store = store
        let onDisk = await Task.detached(priority: .utility) { Set(keys.filter(store.has)) }.value
        // Uma capa pode ter chegado enquanto se olhava o disco.
        return videos.filter { !onDisk.contains(PlaybackCache.key($0, camera)) && unknown($0) }
    }

    /// A capa a partir do disco ou do MP4 baixado, sem equipamento; true = ela existe.
    func localCover(of recording: Recording, camera: Camera) async -> Bool {
        guard !recording.isPhoto else { return false }
        let key = PlaybackCache.key(recording, camera)
        // Duas vezes: a leitura em curso pode ter começado antes de o download terminar.
        for _ in 0 ..< 2 where !inMemory(key) {
            guard let task = load(key) else { break }
            if await task.value != nil { return true }
        }
        return inMemory(key)
    }

    /// Guarda um quadro já pronto: vale na hora e vai para o disco por fora.
    func save(_ jpeg: Data, recording: Recording, camera: Camera) {
        guard !recording.isPhoto, let image = KeyframeImage.image(fromJPEG: jpeg) else { return }
        let key = PlaybackCache.key(recording, camera)
        writing.insert(key)
        keep(image, key: key)
        let store = store
        Task {
            await Task.detached(priority: .utility) { store.save(jpeg, key: key) }.value
            writing.remove(key)
        }
    }

    /// `writing`: a memória pode soltar a imagem antes de o disco tê-la.
    private func inMemory(_ key: String) -> Bool {
        covers.object(forKey: key as NSString) != nil || writing.contains(key)
    }

    /// O primeiro quadro mostrado de um vídeo aberto vira a capa dele, uma vez só.
    func videoShowed(_ sample: CMSampleBuffer, recording: Recording, camera: Camera) {
        let key = PlaybackCache.key(recording, camera)
        guard covers.object(forKey: key as NSString) == nil, saving.insert(key).inserted else { return }
        let store = store
        Task {
            let image = await Task.detached(priority: .utility) { () -> CGImage? in
                if let data = store.data(key) { return KeyframeImage.image(fromJPEG: data) }
                guard let jpeg = await KeyframeImage.jpeg(from: sample) else { return nil }
                store.save(jpeg, key: key)
                return KeyframeImage.image(fromJPEG: jpeg)
            }.value
            saving.remove(key)
            if let image { keep(image, key: key) }
        }
    }

    /// nil = não há o que procurar (já se sabe que não existe).
    private func load(_ key: String) -> Task<NSImage?, Never>? {
        if let task = loading[key] { return task }
        let path = savedPath(key)
        // Um download que terminou depois vale uma nova tentativa.
        if let tried = absent[key], tried || path == nil { return nil }
        let store = store, slots = slots
        let task = Task { () -> NSImage? in
            let image = await Task.detached(priority: .utility) { () -> CGImage? in
                if let data = store.data(key) { return KeyframeImage.image(fromJPEG: data) }
                guard let path else { return nil }
                await slots.take()
                let jpeg = await Self.cover(ofFile: path)
                await slots.give()
                guard let jpeg else { return nil }
                store.save(jpeg, key: key)
                return KeyframeImage.image(fromJPEG: jpeg)
            }.value
            loading[key] = nil
            if let image { return keep(image, key: key) }
            // O quadro do vídeo aberto pode ter chegado enquanto se procurava.
            if let known = covers.object(forKey: key as NSString) { return known }
            absent[key] = path != nil
            return nil
        }
        loading[key] = task
        return task
    }

    @discardableResult
    private func keep(_ image: CGImage, key: String) -> NSImage {
        let picture = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        covers.setObject(picture, forKey: key as NSString)
        absent[key] = nil
        objectWillChange.send()
        return picture
    }

    // MARK: - Quadro sob o mouse

    /// A prévia já guardada deste segundo, sem esperar.
    func remembered(_ recording: Recording, camera: Camera, at date: Date) -> Picture? {
        guard !recording.isPhoto else { return nil }
        return frames[frameKey(recording, camera, date)].map { .frame($0) }
    }

    /// Vídeo baixado, cache do vídeo assistido ou a capa; nil = nenhum.
    func preview(of recording: Recording, camera: Camera, at date: Date) async -> Picture? {
        guard !recording.isPhoto else { return nil }
        if let known = remembered(recording, camera: camera, at: date) { return known }
        let key = PlaybackCache.key(recording, camera)
        let second = frameKey(recording, camera, date)
        let offset = offset(of: date, in: recording)
        var found: CGImage?
        let time = recording.begin.addingTimeInterval(offset)
        if let path = savedPath(key), OriginalFile.isOriginal(URL(fileURLWithPath: path)) {
            // Baixado enquanto ainda gravava, o arquivo acaba antes do ponto.
            if let segment = await originals.segment(URL(fileURLWithPath: path), recordingEnd: recording.end),
               let last = segment.lastTime, time <= last.addingTimeInterval(Self.lastGOP) {
                found = await Self.keyframe(of: segment, at: time)
            }
        } else if let path = savedPath(key) {
            found = await Self.frame(ofFile: path, at: savedTimes(key)?.file(at: offset) ?? offset)
        }
        if found == nil, !Task.isCancelled {
            if let segment = cache.peek(key, covering: time) { found = await Self.keyframe(of: segment, at: time) }
        }
        if Task.isCancelled { return nil }
        if let found {
            let image = NSImage(cgImage: found, size: NSSize(width: found.width, height: found.height))
            frames[second] = image
            order.removeAll { $0 == second }
            order.append(second)
            if order.count > Self.remember { frames[order.removeFirst()] = nil }
            return .frame(image)
        }
        if let image = covers.object(forKey: key as NSString) { return .cover(image) }
        return await load(key)?.value.map { .cover($0) }
    }

    /// Segundos desde o início do vídeo, dentro dele.
    private func offset(of date: Date, in recording: Recording) -> TimeInterval {
        min(max(date.timeIntervalSince(recording.begin), 0), max(recording.end.timeIntervalSince(recording.begin) - 1, 0))
    }

    private func frameKey(_ recording: Recording, _ camera: Camera, _ date: Date) -> String {
        "\(PlaybackCache.key(recording, camera))@\(Int(offset(of: date, in: recording)))"
    }

    /// O quadro-chave do ponto, reduzido e decodificado.
    nonisolated private static func keyframe(of segment: CachedSegment, at time: Date) async -> CGImage? {
        await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let data = segment.keyframe(at: time), let sample = KeyframeImage.sample(from: data),
                  let jpeg = await KeyframeImage.jpeg(from: sample) else { return nil }
            return KeyframeImage.image(fromJPEG: jpeg)
        }.value
    }

    /// O primeiro quadro do vídeo baixado, em JPEG.
    nonisolated private static func cover(ofFile path: String) async -> Data? {
        let url = URL(fileURLWithPath: path)
        guard OriginalFile.isOriginal(url) else { return await frame(ofFile: path, at: 0).flatMap { KeyframeImage.jpeg(from: $0) } }
        guard let data = OriginalFile.firstKeyframe(of: url), let sample = KeyframeImage.sample(from: data) else { return nil }
        return await KeyframeImage.jpeg(from: sample)
    }

    /// Quadro do MP4; nil se o arquivo não abre ou acaba antes do ponto (baixado enquanto ainda gravava).
    nonisolated private static func frame(ofFile path: String, at offset: TimeInterval) async -> CGImage? {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        guard let duration = try? await asset.load(.duration), offset <= duration.seconds + 0.5 else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 320)
        let tolerance = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        return try? await generator.image(at: CMTime(seconds: offset, preferredTimescale: 600)).image
    }
}
