import CoreMedia
import Foundation

/// Em que formato a gravação é salva no Mac.
enum DownloadFormat: String, Codable, CaseIterable {
    /// Reempacotado, sem recomprimir: abre em qualquer programa.
    case mp4
    /// Os bytes como o equipamento mandou.
    case original

    /// O nome curto, junto da situação.
    var label: String {
        switch self {
        case .mp4: "MP4"
        case .original: String(localized: "Original")
        }
    }

    /// O botão e o menu de baixar um vídeo.
    var downloadTitle: String {
        switch self {
        case .mp4: String(localized: "Baixar em MP4")
        case .original: String(localized: "Baixar o original")
        }
    }

    /// Outra cópia de um vídeo que já está no Mac.
    var againTitle: String {
        switch self {
        case .mp4: String(localized: "Baixar de novo em MP4")
        case .original: String(localized: "Baixar de novo em H.264/H.265")
        }
    }

    /// nil = original de um vídeo que o app não reconhece: nenhuma extensão é inventada.
    func fileExtension(codec: VideoCodec?) -> String? {
        switch (self, codec) {
        case (.mp4, _): "mp4"
        case (.original, .h264): "h264"
        case (.original, .h265): "h265"
        case (.original, nil): nil
        }
    }
}

extension CachedSegment {
    /// O codec, pelo primeiro quadro-chave.
    var codec: VideoCodec? {
        guard let data = keyframe(at: .distantPast) else { return nil }
        let parser = XMMediaParser()
        parser.push(data)
        return parser.codec
    }
}

/// A imagem de vários trechos que vão para o mesmo arquivo.
enum MergeCheck {
    static var refused: DownloadFailure {
        .refused(String(localized: "A imagem muda de formato entre estes vídeos, e eles não cabem num arquivo só. Baixe os vídeos separados."))
    }

    /// O MP4 pede o mesmo codec e o mesmo tamanho do começo ao fim; o original, o mesmo codec, que é a extensão dele.
    /// Olha o primeiro e o último quadro-chave de cada trecho. Lê o disco: fora da principal.
    static func fits(_ segments: [CachedSegment], sizes: Bool) -> Bool {
        guard segments.count > 1 else { return true }
        let codecs = Set(segments.map(\.codec))
        guard codecs.count == 1 else { return false }
        guard sizes else { return true }
        // Um quadro que não abre não diz nada: fica fora da conta.
        let found = segments.flatMap { segment in
            [Date.distantPast, .distantFuture].compactMap { time in
                segment.keyframe(at: time).flatMap(KeyframeImage.sample).flatMap(CMSampleBufferGetFormatDescription)
                    .map(CMVideoFormatDescriptionGetDimensions)
            }
        }
        return Set(found.map { "\($0.width)x\($0.height)" }).count <= 1
    }
}

/// O que transforma um trecho inteiro em arquivo.
protocol SegmentExport: AnyObject, Sendable {
    /// Hora da gravação em cada ponto do arquivo; vazio quando o próprio arquivo a traz.
    var times: RecordingTimeMap { get }
    func cancel()
    /// `progress` (0 a 0,99) e `completion` (nil = deu certo) são chamados fora da principal.
    func start(progress: @escaping @Sendable (Double) -> Void, completion: @escaping @Sendable (DownloadFailure?) -> Void)
}

/// Copia os bytes dos trechos como estão, um depois do outro. Pela leitura dele, e não pelo arquivo: o cache pode apagá-lo no meio.
final class OriginalExport: SegmentExport, @unchecked Sendable {
    private static let piece = 4 * 1_048_576

    let times = RecordingTimeMap()
    private let segments: [CachedSegment]
    private let url: URL
    private let queue = DispatchQueue(label: "vmsnext.original-export", qos: .userInitiated)
    private let lock = NSLock()
    private var cancelled = false

    init(segments: [CachedSegment], url: URL) {
        self.segments = segments
        self.url = url
    }

    func cancel() { lock.withLock { cancelled = true } }

    func start(progress: @escaping @Sendable (Double) -> Void, completion: @escaping @Sendable (DownloadFailure?) -> Void) {
        queue.async { [self] in
            guard MergeCheck.fits(segments, sizes: false) else { return completion(MergeCheck.refused) }
            do {
                let whole = try copy(progress)
                if !whole { try? FileManager.default.removeItem(at: url) }
                completion(nil)
            } catch {
                try? FileManager.default.removeItem(at: url)
                completion(.disk(error.localizedDescription))
            }
        }
    }

    /// false = cancelado no meio.
    private func copy(_ progress: (Double) -> Void) throws -> Bool {
        if lock.withLock({ cancelled }) { return false }
        try Data().write(to: url, options: .withoutOverwriting)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        let total = segments.reduce(0) { $0 + $1.size }
        var done = 0
        for segment in segments {
            var offset = 0
            while offset < segment.size {
                if lock.withLock({ cancelled }) { return false }
                try autoreleasepool {
                    let data = segment.read(at: offset, count: Self.piece)
                    // Leitura que falhou no meio não vira um arquivo cortado.
                    guard !data.isEmpty else { throw CocoaError(.fileReadUnknown) }
                    try file.write(contentsOf: data)
                    offset += data.count
                    done += data.count
                }
                progress(min(Double(done) / Double(total), 0.99))
            }
        }
        try file.synchronize()
        return true
    }
}

/// Copia um trecho para outro, também trecho: a parte já assistida de um grupo.
final class SegmentCopy: SegmentExport, @unchecked Sendable {
    private static let piece = 4 * 1_048_576

    let times = RecordingTimeMap()
    private let source: CachedSegment
    private let target: CachedSegment
    private let queue = DispatchQueue(label: "vmsnext.segment-copy", qos: .userInitiated)
    private let lock = NSLock()
    private var cancelled = false

    init(from source: CachedSegment, to target: CachedSegment) {
        self.source = source
        self.target = target
    }

    func cancel() { lock.withLock { cancelled = true } }

    func start(progress: @escaping @Sendable (Double) -> Void, completion: @escaping @Sendable (DownloadFailure?) -> Void) {
        queue.async { [self] in
            let total = source.size
            var done = 0
            while done < total, !lock.withLock({ cancelled }) {
                let data = autoreleasepool { source.read(at: done, count: Self.piece) }
                target.append(data)
                done += data.count
                guard !data.isEmpty, target.size == done else {
                    target.finish(.stopped, recordingEnd: .distantPast)
                    return completion(.disk(String(localized: "Não foi possível guardar o vídeo no Mac.")))
                }
                progress(Double(done) / Double(total))
            }
            target.finish(.ended, recordingEnd: source.recordingEnd ?? .distantPast)
            completion(nil)
        }
    }
}
