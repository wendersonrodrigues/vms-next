import AVFoundation
import Foundation

/// Baixa um arquivo de gravação e salva em MP4, sem recomprimir, ou como o equipamento mandou. O que chega do equipamento vai para um trecho em disco,
/// só deste download: se a conexão cair, o próximo pedido continua de onde parou. Com o vídeo inteiro, os quadros
/// H.264/H.265 são reempacotados (`CacheExport`), e o MP4 só vai para a pasta de downloads depois de pronto.
@MainActor
final class RecordingDownload: ObservableObject, Identifiable {
    enum State: Equatable {
        case waiting
        case running
        /// Caiu, e a fila vai tentar de novo daqui a pouco.
        case retrying(attempt: Int)
        case finished
        case failed(DownloadFailure)
        case cancelled

        /// Ainda na fila, baixando ou esperando para tentar de novo.
        var isPending: Bool {
            switch self {
            case .waiting, .running, .retrying: return true
            case .finished, .failed, .cancelled: return false
            }
        }
    }

    typealias MakeFetch = @MainActor (Recording, Camera, CachedSegment) -> any RecordingFetching

    /// O que o download usa do resto do app (nos testes, tudo falso).
    struct Services {
        /// O vídeo já assistido inteiro.
        var watched: @MainActor (Recording, Camera) -> CachedSegment? = {
            PlaybackCache.shared.complete(PlaybackCache.key($0, $1), recording: $0)
        }
        /// Pasta de downloads.
        var destination: @MainActor () -> URL = { AppPreferences.shared.downloadFolder }
        var mark: @MainActor (Recording, Camera, URL, RecordingTimeMap, DownloadFormat) -> Void = {
            DownloadedRecordings.shared.mark($0, camera: $1, url: $2, times: $3, format: $4)
        }
        var log: @MainActor (String, Camera) -> Void = { AppLog.shared.add(.file, $0, device: $1.displayName) }
        // O tempo ligado do Mac não conta o repouso nem muda quando o relógio é acertado.
        var now: @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
        /// De quanto em quanto tempo olhar se o equipamento parou de enviar.
        var checkEvery: Duration = .seconds(1)
    }

    /// O que chegou de cada download, até virar MP4.
    nonisolated static let temporaryFolder = FileManager.default.temporaryDirectory
        .appendingPathComponent("VMSNext-downloads", isDirectory: true)

    /// Parte do progresso que é receber; o resto é montar o MP4.
    private static let receiving = 0.97
    private static let reportEvery: TimeInterval = 0.25

    let id = UUID()
    let recording: Recording
    let camera: Camera
    /// "host:porta": um download por vez em cada um.
    let device: String
    /// Nome do arquivo, sem extensão.
    let title: String
    /// O que chega é igual nos dois: só muda antes de montar o arquivo.
    @Published private(set) var format: DownloadFormat
    /// Chamado cada vez que o download para (pronto, falha ou cancelado), só depois que a conexão fechou.
    /// `hold()` não chama: quem segura já espera por ele.
    var onEnd: (() -> Void)?
    /// A conexão com o equipamento acabou de fechar, antes do `onEnd`; o MP4 ainda pode estar por montar.
    var onRelease: (() -> Void)?
    /// Chegou vídeo que ainda não tinha vindo: uma vez por `start()`.
    var onAdvance: (() -> Void)?

    /// O grupo desta parte: o vídeo que chega fica guardado para ele, e nenhum arquivo é montado aqui.
    private(set) weak var group: MergeGroup?
    private var isPart = false

    /// Só existe no fim, com o arquivo pronto.
    @Published private(set) var url: URL?
    @Published private(set) var state = State.waiting
    @Published private(set) var progress: Double = 0
    /// Bytes por segundo vindos da rede; nil parado.
    @Published private(set) var speed: Double?

    /// A conexão está aberta ou ainda fechando, mesmo depois de cancelado.
    var usesDevice: Bool { fetch != nil || closing != nil }
    /// Quanto falta receber, pelo tamanho que o equipamento informou.
    var remainingBytes: Int { max(recording.sizeKB * 1024 - (segment?.size ?? 0), 0) }
    /// Falso com o vídeo já inteiro no Mac: falta só o MP4.
    var needsDevice: Bool { segment?.state != .ended && services.watched(recording, camera) == nil }

    /// O arquivo pronto, para tocar no app.
    var playable: PlayableFile? { url.map { PlayableFile(recording, camera: camera, url: $0, times: times) } }

    /// O vídeo inteiro de uma parte pronta.
    var collected: CachedSegment? { isPart && state == .finished ? segment : nil }

    private let folder: URL
    private let makeFetch: MakeFetch
    private let services: Services
    private let temporary: URL
    /// O que já chegou; fica guardado quando o download para.
    private var segment: CachedSegment?
    /// Só existe com o pedido ativo: o que vier de uma busca anterior é ignorado.
    private var fetch: (any RecordingFetching)?
    private var closing: Task<Void, Never>?
    private var next = Next.wait
    private var export: (any SegmentExport)?
    /// Hora da gravação em cada ponto do arquivo pronto.
    private var times: RecordingTimeMap?
    /// Arquivo já na pasta de downloads, ainda com nome oculto (em outro disco a cópia demora).
    private var staging: URL?
    /// Do arquivo sendo montado.
    private var fileExtension = ""

    /// O trecho não emendou e já recomeçou do início uma vez.
    private var startedOver = false
    /// O maior tamanho que o trecho já teve: o que se repete não é avanço.
    private var farthest = 0
    private var advanced = false
    private var logged = false
    /// Quando chegou o último dado, ou quando o pedido saiu.
    private var lastData: TimeInterval = 0
    private var meter = DownloadSpeed()
    private var measured = 0
    private var reported = -TimeInterval.infinity

    /// O que vem depois que a conexão fechar.
    private enum Next { case wait, startOver, export, fail(DownloadFailure) }

    init(recording: Recording, camera: Camera, format: DownloadFormat, folder: URL, makeFetch: @escaping MakeFetch,
         services: Services = Services())
    {
        self.recording = recording
        self.camera = camera
        self.format = format
        self.folder = folder
        self.makeFetch = makeFetch
        self.services = services
        device = DeviceTurns.key(camera)
        title = Self.baseName(recording, camera: camera)
        temporary = folder.appendingPathComponent("\(id.uuidString).mp4")
    }

    /// Do equipamento de verdade.
    convenience init(recording: Recording, camera: Camera, format: DownloadFormat) {
        self.init(recording: recording, camera: camera, format: format, folder: Self.temporaryFolder, makeFetch: { recording, camera, segment in
            RecordingFetch(recording: recording, camera: camera, segment: segment, trace: PlaybackTrace.make(name: "download"))
        })
    }

    /// Câmera, dia, horário e tipo.
    static func baseName(_ recording: Recording, camera: Camera) -> String {
        let extra = recording.stream == 1 ? " Extra" : ""
        return "\(camera.displayName) \(AppPreferences.stamp(recording.begin)) \(recording.kind.label)\(extra)"
    }

    /// Apaga o que sobrou da abertura anterior. Só ao abrir o app, antes do primeiro download.
    static func clearOnLaunch(_ folder: URL = temporaryFolder) {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Antes do primeiro `start()`.
    func join(_ group: MergeGroup) {
        self.group = group
        isPart = true
    }

    /// Começa, ou continua um que parou. Cancelado não volta.
    func start() {
        switch state {
        case .waiting, .retrying: break
        // Pedido outra vez depois de desistir: pode recomeçar do início de novo.
        case .failed: startedOver = false
        case .running, .finished, .cancelled: return
        }
        state = .running
        advanced = false
        if !logged {
            logged = true
            let kind = isPart ? "\(format.label), \(String(localized: "junto"))" : format.label
            services.log(String(localized: "Download de gravação: \(title) (\(kind))"), camera)
        }
        // Já assistido inteiro: sai do cache, sem falar com o equipamento (nem precisar da senha).
        if let watched = services.watched(recording, camera) { return export(watched) }
        // Já tinha chegado inteiro: faltou só o MP4.
        if let segment, segment.state == .ended { return export(segment) }
        connect()
    }

    /// Para e volta a esperar, com o que chegou guardado. Volta quando o equipamento soltou a conexão. Não interrompe o
    /// MP4 sendo montado, e uma falha que já tinha acontecido continua falha.
    func hold() async {
        letGo()
        await closing?.value
    }

    /// A parte do `hold()` que acontece já: a conexão é solta sem esperar o equipamento.
    func letGo() {
        if case .retrying = state { state = .waiting }
        if fetch != nil {
            release(then: .wait)
        } else if closing != nil, case .startOver = next {
            next = .wait
        }
    }

    /// Para e apaga o que chegou.
    func cancel() {
        guard state.isPending else { return }
        state = .cancelled
        if fetch != nil { release(then: .wait) }
        export?.cancel()
        export = nil
        if let staging { try? FileManager.default.removeItem(at: staging) }
        discard()
        // Fechando, o aviso vem depois.
        if closing == nil { onEnd?() }
    }

    /// Só a fila chama: caiu e vai tentar de novo daqui a pouco.
    func willRetry(attempt: Int) {
        guard case .failed = state else { return }
        state = .retrying(attempt: attempt)
    }

    /// Só a fila chama: quem esperava (ou acabou de falhar) para com este motivo, sem falar com o equipamento.
    func giveUp(_ failure: DownloadFailure) {
        switch state {
        case .waiting, .retrying, .failed: state = .failed(failure)
        case .running, .finished, .cancelled: break
        }
    }

    /// Pedido da pessoa: volta para a fila com o que já chegou, e pode recomeçar do início de novo. false = não se aplica.
    /// `format`: um pedido novo, no formato de agora; nil = o mesmo pedido.
    func requeue(as format: DownloadFormat? = nil) -> Bool {
        switch state {
        case .failed, .retrying: break
        case .waiting, .running, .finished, .cancelled: return false
        }
        startedOver = false
        if let format, format != self.format { self.format = format }
        state = .waiting
        return true
    }

    /// Apaga o que chegou. Só para quem sai da lista: o download não continua mais daqui.
    func discard() {
        segment?.discard()
        segment = nil
        try? FileManager.default.removeItem(at: temporary)
    }

    // MARK: - Receber

    private func connect() {
        // Sem quadro-chave não há onde emendar.
        if segment?.lastTime == nil { dropPart() }
        segment?.reopen()
        let from = segment?.lastTime
        if segment == nil { segment = newSegment() }
        guard let segment else {
            return release(then: .fail(.disk(String(localized: "Não foi possível guardar o vídeo no Mac."))))
        }
        _ = segment.claim()
        let fetch = makeFetch(recording, camera, segment)
        self.fetch = fetch
        fetch.onProgress = { [weak self, weak fetch] in
            guard let self, let fetch, self.fetch === fetch else { return }
            received()
        }
        fetch.onEnd = { [weak self, weak fetch] error in
            guard let self, let fetch, self.fetch === fetch else { return }
            fetchDidEnd(error)
        }
        fetch.onResumeFailed = { [weak self, weak fetch] in
            guard let self, let fetch, self.fetch === fetch else { return }
            resumeDidFail()
        }
        lastData = services.now()
        meter = DownloadSpeed()
        measured = 0
        watch(fetch)
        Task { [recording] in
            if let from {
                await fetch.start(from: max(from.addingTimeInterval(-PlaybackSession.resumeMargin), recording.begin), resuming: true)
            } else {
                await fetch.start(from: recording.begin, resuming: false)
            }
        }
    }

    private func received() {
        lastData = services.now()
        if checkSpace() { report() }
    }

    /// false = faltou espaço e o download parou.
    private func checkSpace() -> Bool {
        guard segment?.state == .noSpace else { return true }
        release(then: .fail(.disk(String(localized: "Sem espaço no Mac para baixar o vídeo. Libere espaço e tente de novo."))))
        return false
    }

    private func fetchDidEnd(_ error: Error?) {
        guard checkSpace() else { return }
        if let error { return release(then: .fail(DownloadFailure(error))) }
        guard segment?.lastTime != nil else {
            // Nada aproveitável: a próxima vez pede tudo outra vez.
            release(then: .fail(.refused(String(localized: "O equipamento não enviou vídeo para este arquivo."))))
            return dropPart()
        }
        release(then: .export)
        show(Self.receiving)
    }

    /// Passou do ponto sem emendar: recomeça do início, uma vez só.
    private func resumeDidFail() {
        guard checkSpace() else { return }
        guard !startedOver else { return release(then: .fail(.cut)) }
        startedOver = true
        release(then: .startOver)
        dropPart()
    }

    private func dropPart() {
        discard()
        progress = 0
    }

    /// Um equipamento que para de enviar sem fechar a conexão não pode segurar a fila.
    private func watch(_ fetch: any RecordingFetching) {
        let every = services.checkEvery
        Task { [weak self, weak fetch] in
            while true {
                try? await Task.sleep(for: every)
                guard let self, let fetch, self.fetch === fetch else { return }
                if DownloadStall.isStalled(lastData: lastData, now: services.now()) { return release(then: .fail(.stalled)) }
                // Sem dado novo, a velocidade cai.
                report()
            }
        }
    }

    /// Andamento e velocidade, no máximo 4 vezes por segundo: cada aviso redesenha a linha do download.
    private func report(now force: Bool = false) {
        guard let fetch, let segment else { return }
        let size = segment.size
        if size > farthest {
            farthest = size
            if !advanced {
                advanced = true
                onAdvance?()
            }
        }
        let time = services.now()
        guard force || time - reported >= Self.reportEvery else { return }
        reported = time
        let bytes = fetch.bytesReceived
        if bytes > measured {
            meter.add(bytes: bytes - measured, at: time)
            measured = bytes
        }
        // Na emenda o trecho encolhe um pouco antes de crescer.
        show(Self.receiving * min(Double(size) / max(Double(recording.sizeKB) * 1024, 1), 1))
        let speed = meter.perSecond(at: time)
        if speed != self.speed { self.speed = speed }
    }

    private func show(_ value: Double) {
        if value > progress { progress = value }
    }

    /// Para a busca na hora, espera o equipamento soltar a conexão e segue para `next`.
    private func release(then next: Next) {
        guard closing == nil else { return }
        self.next = next
        let fetch = fetch
        fetch?.stop()
        // Depois do `stop()` nada mais entra no trecho: o tamanho desta vez é o final.
        report(now: true)
        self.fetch = nil
        speed = nil
        closing = Task {
            await fetch?.stopAndWait()
            closing = nil
            released()
        }
    }

    private func released() {
        onRelease?()
        guard state == .running else {
            // Cancelado enquanto fechava.
            onEnd?()
            return
        }
        switch next {
        case .wait: state = .waiting
        case .startOver: connect()
        case .export: if let segment { export(segment) }
        case let .fail(failure):
            state = .failed(failure)
            onEnd?()
        }
    }

    // MARK: - Montar o arquivo

    private func export(_ source: CachedSegment) {
        if isPart { return source === segment ? collect() : copy(source) }
        guard let ext = format.fileExtension(codec: format == .mp4 ? nil : source.codec) else {
            return release(then: .fail(.refused(String(localized: "O app não reconheceu o formato deste vídeo."))))
        }
        fileExtension = ext
        let export: any SegmentExport
        do {
            switch format {
            case .mp4:
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                export = CacheExport(segments: [source], url: temporary, begin: recording.begin)
            case .original:
                // Direto na pasta de downloads, com nome oculto: uma cópia só.
                let hidden = hiddenURL()
                try FileManager.default.createDirectory(at: hidden.deletingLastPathComponent(), withIntermediateDirectories: true)
                staging = hidden
                export = OriginalExport(segments: [source], url: hidden)
            }
        } catch {
            return release(then: .fail(.disk(error.localizedDescription)))
        }
        self.export = export
        let base = progress
        export.start(progress: { [weak self] value in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.exported(base + (1 - base) * value) } }
        }, completion: { [weak self] error in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.exportDidEnd(error) } }
        })
    }

    /// Uma parte inteira no Mac: quem monta o arquivo é o grupo.
    private func collect() {
        progress = 1
        state = .finished
        onEnd?()
    }

    /// Parte já assistida: o cache pode apagar o vídeo antes de o grupo juntar tudo, então ela é copiada.
    private func copy(_ source: CachedSegment) {
        dropPart()
        guard let target = newSegment() else {
            return release(then: .fail(.disk(String(localized: "Não foi possível guardar o vídeo no Mac."))))
        }
        segment = target
        let export = SegmentCopy(from: source, to: target)
        self.export = export
        export.start(progress: { [weak self] value in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.exported(value) } }
        }, completion: { [weak self] error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.state == .running, self.export === export else { return }
                    self.export = nil
                    guard let error else { return self.collect() }
                    self.dropPart()
                    self.release(then: .fail(error))
                }
            }
        })
    }

    private func newSegment() -> CachedSegment? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return CachedSegment(url: folder.appendingPathComponent("\(UUID().uuidString).xm"), onGrow: { _ in }, onFinish: { _ in })
    }

    private func hiddenURL() -> URL {
        services.destination().appendingPathComponent(".\(id.uuidString).\(fileExtension)")
    }

    private func exported(_ value: Double) {
        let time = services.now()
        guard state == .running, time - reported >= Self.reportEvery else { return }
        reported = time
        show(value)
    }

    /// O arquivo está pronto: o MP4 ainda vai para a pasta de downloads com um nome oculto, fora da principal.
    private func exportDidEnd(_ failure: DownloadFailure?) {
        guard state == .running, let export else {
            try? FileManager.default.removeItem(at: temporary)
            return
        }
        if let failure { return exportFailed(failure) }
        let times = export.times
        if let staging {
            do { try publish(staging, times: times) } catch { exportFailed(.disk(error.localizedDescription)) }
            return
        }
        let staging = hiddenURL()
        let folder = staging.deletingLastPathComponent()
        self.staging = staging
        let temporary = temporary
        Task {
            do {
                try await Task.detached {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try FileManager.default.moveItem(at: temporary, to: staging)
                }.value
                try publish(staging, times: times)
            } catch {
                exportFailed(.disk(error.localizedDescription))
            }
        }
    }

    /// Dá o nome final. Na principal, para o nome livre valer até o arquivo tê-lo.
    private func publish(_ staging: URL, times: RecordingTimeMap) throws {
        guard state == .running else {
            // Cancelado durante a cópia.
            try? FileManager.default.removeItem(at: staging)
            return
        }
        let final = AppPreferences.freeURL(named: title, in: staging.deletingLastPathComponent(), extension: fileExtension)
        try FileManager.default.moveItem(at: staging, to: final)
        self.staging = nil
        export = nil
        self.times = times
        url = final
        progress = 1
        services.mark(recording, camera, final, times, format)
        discard()
        state = .finished
        onEnd?()
    }

    /// O vídeo que chegou fica guardado: tentar de novo só monta o MP4 outra vez.
    private func exportFailed(_ failure: DownloadFailure) {
        guard state == .running else { return }
        export = nil
        if let staging { try? FileManager.default.removeItem(at: staging) }
        staging = nil
        try? FileManager.default.removeItem(at: temporary)
        release(then: .fail(failure))
    }
}

/// Monta o MP4 a partir de trechos inteiros, um depois do outro, numa fila própria.
final class CacheExport: SegmentExport, @unchecked Sendable {
    private let segments: [CachedSegment]
    private let url: URL
    private let writer: MP4FrameWriter
    /// Pronto quando o `completion` é chamado.
    var times: RecordingTimeMap { writer.times }
    private let queue = DispatchQueue(label: "vmsnext.cache-export", qos: .userInitiated)
    private let lock = NSLock()
    private var cancelled = false

    /// `begin`: o início do primeiro vídeo, para guardar a hora de cada ponto do arquivo.
    init(segments: [CachedSegment], url: URL, begin: Date? = nil) {
        self.segments = segments
        self.url = url
        // Um vídeo sozinho descobre se há som pelo começo; juntos, o som pode estar só nos últimos.
        writer = MP4FrameWriter(url: url, begin: begin, hasAudio: segments.count > 1 && segments.contains(where: \.hasAudio))
    }

    /// A leitura para no próximo pedaço, e o MP4 incompleto é apagado.
    func cancel() { lock.withLock { cancelled = true } }

    /// `progress` (0 a 0,99) e `completion` (nil = deu certo) são chamados fora da principal.
    func start(progress: @escaping @Sendable (Double) -> Void, completion: @escaping @Sendable (DownloadFailure?) -> Void) {
        queue.async { [self] in
            guard MergeCheck.fits(segments, sizes: true) else { return completion(MergeCheck.refused) }
            let total = max(segments.reduce(0) { $0 + $1.size }, 1)
            var done = 0
            for segment in segments {
                let whole = append(segment) { count in
                    done += count
                    progress(min(Double(done) / Double(total), 0.99))
                }
                if whole { continue }
                // Cancelado, ou a leitura falhou no meio: não vira um MP4 cortado.
                writer.cancel()
                try? FileManager.default.removeItem(at: url)
                return completion(lock.withLock { cancelled } ? nil : .disk(String(localized: "Falha ao salvar o MP4.")))
            }
            writer.finish { completion($0.map { .disk($0) }) }
        }
    }

    /// Um trecho inteiro no fim do arquivo; false = não foi até o fim.
    private func append(_ segment: CachedSegment, progress: (Int) -> Void) -> Bool {
        let writer = writer
        let parser = XMMediaParser()
        let timer = GOPTimer()
        let joined = segments.count > 1
        if joined { writer.alignAudio() }
        let write: ([GOPTimer.Event]) -> Void = { events in
            var silent = true
            for event in events {
                switch event {
                case .video(let frame, let duration): writer.append(frame, codec: parser.codec, duration: duration)
                case .audio(let data, let codec):
                    writer.appendAudio(data, codec: codec)
                    silent = false
                }
            }
            // O som que vier depois continua junto da imagem dele.
            if joined, silent { writer.fillSilence() }
        }
        parser.onFrame = { write(timer.frame($0, headerFps: parser.fps)) }
        parser.onAudio = { data, codec in timer.audio(data, codec: codec) }
        var reader = SegmentReader(segment: segment, at: .distantPast)
        var more = true
        while more {
            if lock.withLock({ cancelled }) { return false }
            autoreleasepool {
                guard let data = reader.next() else { return more = false }
                parser.push(data)
                progress(data.count)
            }
        }
        guard reader.atEnd else { return false }
        write(timer.finish(headerFps: parser.fps))
        return true
    }
}

/// O equipamento parou de enviar sem fechar a conexão.
enum DownloadStall {
    private static let limit: TimeInterval = 60

    static func isStalled(lastData: TimeInterval, now: TimeInterval) -> Bool { now - lastData >= limit }
}

/// Escreve quadros em MP4 (vídeo sem recomprimir e, se houver, áudio G.711 convertido para AAC).
/// O arquivo só é criado depois de saber se há áudio: espera o primeiro bloco de áudio ou 2 s de vídeo.
/// Chamado sempre da mesma fila (a da conexão de mídia).
final class MP4FrameWriter: @unchecked Sendable {
    /// O áudio de 8 kHz é dobrado para 16 kHz, taxa que o codificador AAC aceita em qualquer Mac.
    private static let audioRate = 16000

    private let url: URL
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var audioFormat: CMAudioFormatDescription?
    private var builder: SampleBufferBuilder?
    private var videoFormat: CMFormatDescription?
    private var frameIndex: Int64 = 0
    private var fps: Int32 = 25
    private var cancelled = false

    private var audioSeen = false
    private var bufferedVideo: [CMSampleBuffer] = []
    private var pendingAudio: [Int16] = []
    private var audioSampleIndex: Int64 = 0
    /// Som a mais do vídeo anterior, a descontar do que vier.
    private var audioSurplus = 0
    private var lastVideoTime: CMTime?
    private var lastVideoDuration = CMTime(value: 1, timescale: 25)
    /// Soma das durações dos quadros já escritos (download, onde cada quadro traz a sua duração).
    private var videoSeconds: Double = 0
    /// Início da gravação baixada; nil na gravação ao vivo no Mac.
    private let begin: Date?
    private(set) var times = RecordingTimeMap()

    /// `hasAudio`: já se sabe que há som, mesmo que ele demore a aparecer.
    init(url: URL, begin: Date? = nil, hasAudio: Bool = false) {
        self.url = url
        self.begin = begin
        audioSeen = hasAudio
    }

    /// `time`: momento real do quadro (gravação ao vivo); sem ele, conta pelo fps do arquivo.
    func append(_ frame: XMMediaParser.Frame, codec: VideoCodec?, fps: Int, time: CMTime? = nil) {
        guard !cancelled, let codec else { return }
        if builder == nil {
            builder = SampleBufferBuilder(track: SDPVideoTrack(codec: codec, payloadType: 0, control: "", parameterSets: []))
            self.fps = Int32(max(fps, 1))
        }
        let pts = time ?? CMTime(value: frameIndex, timescale: self.fps)
        appendFrame(frame, pts: pts, duration: CMTime(value: 1, timescale: self.fps))
    }

    /// Quadro com a duração já conhecida (tirada do áudio do GOP): o tempo é a soma das durações anteriores.
    func append(_ frame: XMMediaParser.Frame, codec: VideoCodec?, duration: TimeInterval) {
        guard !cancelled, let codec else { return }
        if builder == nil {
            builder = SampleBufferBuilder(track: SDPVideoTrack(codec: codec, payloadType: 0, control: "", parameterSets: []))
        }
        let pts = CMTime(seconds: videoSeconds, preferredTimescale: 90000)
        videoSeconds += duration
        if let begin { times.add(keyTime: frame.timestamp, duration: duration, begin: begin) }
        appendFrame(frame, pts: pts, duration: CMTime(seconds: duration, preferredTimescale: 90000))
    }

    private func appendFrame(_ frame: XMMediaParser.Frame, pts: CMTime, duration: CMTime) {
        guard lastVideoTime == nil || pts > lastVideoTime! else { return }
        lastVideoTime = pts
        lastVideoDuration = duration
        let timing = CMSampleTimingInfo(
            duration: duration,
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
        guard let sample = builder?.makeSampleBuffer(nalus: frame.nalus, corrupted: false, timing: timing) else { return }
        frameIndex += 1

        guard writer != nil else {
            if videoFormat == nil { videoFormat = CMSampleBufferGetFormatDescription(sample) }
            bufferedVideo.append(sample)
            if audioSeen || bufferedVideo.count >= 50 { startWriter() }
            return
        }
        appendVideo(sample)
    }

    func appendAudio(_ data: Data, codec: AudioCodec) {
        guard !cancelled else { return }
        audioSeen = true
        var samples = Self.upsample(G711.decode(data, codec: codec))
        if audioSurplus > 0 {
            let extra = min(audioSurplus, samples.count)
            samples.removeFirst(extra)
            audioSurplus -= extra
        }
        guard writer != nil else {
            pendingAudio += samples
            return
        }
        appendAudioSamples(samples)
    }

    /// Começo de outro vídeo no mesmo arquivo: o som recomeça junto da imagem. Atrasado, completa com silêncio;
    /// adiantado, o que passou sai do som deste.
    func alignAudio() {
        fillSilence()
        audioSurplus = audioInput == nil ? 0 : max(Int(-missingAudio), 0)
    }

    /// Completa com silêncio até o tempo do vídeo.
    func fillSilence() {
        guard !cancelled, audioInput != nil else { return }
        while missingAudio > 0 {
            let before = audioSampleIndex
            appendAudioSamples([Int16](repeating: 0, count: Int(min(missingAudio, Int64(Self.audioRate)))))
            // O arquivo parou de aceitar: quem avisa é o `finish`.
            if audioSampleIndex == before { return }
        }
    }

    /// Amostras entre o som e o vídeo já escritos; negativo = o som está adiantado.
    private var missingAudio: Int64 { Int64(videoSeconds * Double(Self.audioRate)) - audioSampleIndex }

    func finish(_ completion: @escaping @Sendable (String?) -> Void) {
        if writer == nil, !bufferedVideo.isEmpty { startWriter() }
        guard !cancelled, let writer, let videoInput else {
            completion(cancelled ? nil : String(localized: "O equipamento não enviou vídeo para este arquivo."))
            return
        }
        videoInput.markAsFinished()
        audioInput?.markAsFinished()
        let videoEnd = lastVideoTime.map { $0 + lastVideoDuration } ?? .zero
        let audioEnd = CMTime(value: audioSampleIndex, timescale: Int32(Self.audioRate))
        writer.endSession(atSourceTime: CMTimeMaximum(videoEnd, audioEnd))
        writer.finishWriting {
            completion(writer.status == .completed ? nil : (writer.error?.localizedDescription ?? String(localized: "Falha ao salvar o MP4.")))
        }
    }

    func cancel() {
        cancelled = true
        writer?.cancelWriting()
    }

    // MARK: - Escrita

    private func startWriter() {
        guard let videoFormat, let newWriter = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: videoFormat)
        video.expectsMediaDataInRealTime = true
        newWriter.add(video)
        if audioSeen {
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: Self.audioRate,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 32000,
            ])
            audio.expectsMediaDataInRealTime = true
            if newWriter.canAdd(audio) {
                newWriter.add(audio)
                audioInput = audio
            }
        }
        guard newWriter.startWriting() else { return }
        newWriter.startSession(atSourceTime: .zero)
        writer = newWriter
        videoInput = video
        bufferedVideo.forEach(appendVideo)
        bufferedVideo.removeAll()
        if !pendingAudio.isEmpty {
            appendAudioSamples(pendingAudio)
            pendingAudio.removeAll()
        }
    }

    private func appendVideo(_ sample: CMSampleBuffer) {
        guard let videoInput else { return }
        Self.waitUntilReady(videoInput)
        videoInput.append(sample)
    }

    private func appendAudioSamples(_ samples: [Int16]) {
        guard let audioInput, !samples.isEmpty, let sample = makeAudioSample(samples) else { return }
        Self.waitUntilReady(audioInput)
        if audioInput.append(sample) { audioSampleIndex += Int64(samples.count) }
    }

    private static func waitUntilReady(_ input: AVAssetWriterInput) {
        var waited = 0
        while !input.isReadyForMoreMediaData, waited < 2000 {
            usleep(1000)
            waited += 1
        }
    }

    /// PCM 16 bits mono como CMSampleBuffer, com o tempo contado em amostras.
    private func makeAudioSample(_ samples: [Int16]) -> CMSampleBuffer? {
        if audioFormat == nil {
            var asbd = AudioStreamBasicDescription(
                mSampleRate: Float64(Self.audioRate), mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
                mBitsPerChannel: 16, mReserved: 0)
            CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
                                           magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                           formatDescriptionOut: &audioFormat)
        }
        guard let audioFormat else { return nil }
        let length = samples.count * 2
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: length, blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: length, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block) == noErr, let block else { return nil }
        let copied = samples.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: length)
        }
        guard copied == noErr else { return nil }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: audioFormat,
            sampleCount: samples.count,
            presentationTimeStamp: CMTime(value: audioSampleIndex, timescale: Int32(Self.audioRate)),
            packetDescriptions: nil, sampleBufferOut: &sample)
        return sample
    }

    /// 8 kHz → 16 kHz: repete cada amostra intercalando a média com a seguinte.
    private static func upsample(_ samples: [Int16]) -> [Int16] {
        var output: [Int16] = []
        output.reserveCapacity(samples.count * 2)
        for (index, value) in samples.enumerated() {
            output.append(value)
            let next = index + 1 < samples.count ? samples[index + 1] : value
            output.append(Int16((Int(value) + Int(next)) / 2))
        }
        return output
    }
}
