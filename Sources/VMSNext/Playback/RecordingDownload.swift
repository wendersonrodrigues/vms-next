import AVFoundation
import Foundation

/// Baixa um arquivo de gravação e salva em MP4 sem recomprimir: os quadros H.264/H.265 do formato
/// da Xiongmai são reempacotados com AVAssetWriter (passthrough), com o tempo de cada quadro tirado do áudio; o áudio G.711,
/// se houver, vira AAC. Usa uma sessão DVRIP própria, para não interferir na reprodução em andamento.
/// O MP4 é escrito numa pasta temporária e só vai para a pasta de downloads depois de pronto.
@MainActor
final class RecordingDownload: ObservableObject, Identifiable {
    enum State: Equatable {
        case waiting
        case running
        case finished
        case failed(String)
        case cancelled

        /// Ainda na fila ou baixando.
        var isPending: Bool { self == .waiting || self == .running }
    }

    let id = UUID()
    let recording: Recording
    let camera: Camera
    /// "host:porta": um download por vez em cada um.
    let device: String
    /// Nome do arquivo, sem extensão.
    let title: String
    /// Chamado uma vez, em qualquer fim.
    var onEnd: (() -> Void)?

    /// Só existe no fim, com o arquivo pronto.
    @Published private(set) var url: URL?
    @Published private(set) var state = State.waiting
    @Published private(set) var progress: Double = 0

    private var client: DVRIPClient?
    private var media: DVRIPMediaConnection?
    private var writer: MP4FrameWriter?
    /// MP4 montado do cache, sem conexão.
    private var export: CacheExport?
    private let temporary: URL
    /// Arquivo já na pasta de downloads, ainda com nome oculto (em outro disco a cópia demora).
    private var staging: URL?

    init(recording: Recording, camera: Camera) {
        self.recording = recording
        self.camera = camera
        device = "\(camera.host):\(camera.dvripPort)"
        title = Self.baseName(recording, camera: camera)
        temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("VMSNext-downloads", isDirectory: true)
            .appendingPathComponent("\(id.uuidString).mp4")
    }

    /// Câmera, dia, horário e tipo.
    static func baseName(_ recording: Recording, camera: Camera) -> String {
        let extra = recording.stream == 1 ? " Extra" : ""
        return "\(camera.displayName) \(AppPreferences.stamp(recording.begin)) \(recording.kind.label)\(extra)"
    }

    func start() {
        guard state == .waiting else { return }
        state = .running
        AppLog.shared.add(.file, String(localized: "Download de gravação: \(title).mp4"), device: camera.displayName)
        Task { await run() }
    }

    func cancel() {
        guard state.isPending else { return }
        if let staging {
            try? FileManager.default.removeItem(at: staging)
        } else {
            stopMedia()
            export?.cancel()
        }
        end(.cancelled)
    }

    private func run() async {
        guard state == .running else { return }
        // Já assistido inteiro: sai do cache, sem falar com o equipamento (nem precisar da senha).
        if let segment = PlaybackCache.shared.complete(PlaybackCache.key(recording, camera), recording: recording) {
            return exportCached(segment)
        }
        guard let password = Vault.shared.password(for: camera.keychainAccount) else {
            end(.failed(String(localized: "Senha da câmera não definida.")))
            return
        }
        let writer = MP4FrameWriter(url: temporary, begin: recording.begin)
        self.writer = writer
        let expected = max(Double(recording.sizeKB) * 1024, 1)
        let recordingEnd = recording.end
        let parser = XMMediaParser()
        // A duração de cada quadro vem do áudio de cada GOP (o fps do cabeçalho às vezes vem errado).
        let timer = GOPTimer()
        let write: ([GOPTimer.Event]) -> Void = { events in
            for event in events {
                switch event {
                case .video(let frame, let duration): writer.append(frame, codec: parser.codec, duration: duration)
                case .audio(let data, let codec): writer.appendAudio(data, codec: codec)
                }
            }
        }
        // Hora do último quadro-chave: diz se uma conexão fechada sem aviso chegou até o fim.
        var lastKey: Date?
        parser.onFrame = { frame in
            if let time = frame.timestamp { lastKey = time }
            write(timer.frame(frame, headerFps: parser.fps))
        }
        parser.onAudio = { data, codec in timer.audio(data, codec: codec) }
        let stall = DownloadStall()

        do {
            try FileManager.default.createDirectory(at: temporary.deletingLastPathComponent(), withIntermediateDirectories: true)
            let client = DVRIPClient(host: camera.host, port: camera.dvripPort)
            self.client = client
            try await client.connect()
            try await client.login(username: camera.username, password: password)
            // Cancelado enquanto entrava: não abre a conexão de vídeo.
            guard state == .running else { return client.close() }

            let media = DVRIPMediaConnection(host: camera.host, port: camera.dvripPort, kind: .playback)
            self.media = media
            var received = 0
            var reported = 0
            let trace = PlaybackTrace.make(name: "download")
            var head = StreamHead(recording)
            media.onData = { [weak self] data in
                stall.received()
                trace?.data(data)
                parser.push(head.filter(data))
                received += data.count
                if received - reported > 256 * 1024 {
                    reported = received
                    let value = min(Double(received) / expected, 0.99)
                    DispatchQueue.main.async { self?.progress = value }
                }
            }
            media.onEnd = { [weak self, weak media] in
                // Daqui em diante não vem mais nada: terminar e mover o MP4 pode demorar.
                stall.stop()
                guard StreamEnd.isWhole(clean: media?.endedCleanly ?? false, lastKey: lastKey, recordingEnd: recordingEnd) else {
                    writer.cancel()
                    DispatchQueue.main.async { self?.end(.failed(String(localized: "A conexão caiu antes do fim. Baixe de novo."))) }
                    return
                }
                write(timer.finish(headerFps: parser.fps))
                writer.finish { error in
                    DispatchQueue.main.async { self?.writerDidFinish(error) }
                }
            }
            media.onFailure = { [weak self] error in
                writer.cancel()
                DispatchQueue.main.async { self?.end(.failed(error.localizedDescription)) }
            }

            let parameters: [String: Any] = [
                "Parameter": [
                    "PlayMode": "ByName", "FileName": recording.fileName, "StreamType": recording.stream,
                    "Value": 0, "TransMode": "TCP", "IntelligentPlayBack": 0,
                ] as [String: Any],
                "StartTime": DeviceTime.string(recording.begin),
                "EndTime": DeviceTime.string(recording.end),
            ]
            try await media.claim(session: client.sessionValue, sessionString: client.sessionString, parameters: parameters)
            guard state == .running else { return media.close() }
            var start = parameters
            start["Action"] = "DownloadStart"
            stall.start()
            watch(stall)
            try await client.command(code: 1420, name: "OPPlayBack", payload: start)
        } catch {
            guard state == .running else { return }
            stopMedia()
            end(.failed(error.localizedDescription))
        }
    }

    private func exportCached(_ segment: CachedSegment) {
        do {
            try FileManager.default.createDirectory(at: temporary.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            return end(.failed(error.localizedDescription))
        }
        let export = CacheExport(segment: segment, url: temporary, begin: recording.begin)
        self.export = export
        export.start(progress: { [weak self] value in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.progress = value } }
        }, completion: { [weak self] error in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.writerDidFinish(error) } }
        })
    }

    /// Um equipamento que para de enviar sem fechar a conexão não pode segurar a fila.
    private func watch(_ stall: DownloadStall) {
        Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(5))
                guard let self, state == .running else { return }
                if stall.isStalled {
                    stopMedia()
                    end(.failed(String(localized: "O equipamento parou de enviar. Baixe de novo.")))
                    return
                }
            }
        }
    }

    /// Fecha a conexão de vídeo e, na fila dela (onde os quadros são escritos), descarta o MP4.
    private func stopMedia() {
        guard let media, let writer else { return }
        let temporary = temporary
        media.abort {
            writer.cancel()
            try? FileManager.default.removeItem(at: temporary)
        }
    }

    /// O MP4 está pronto: leva para a pasta de downloads com um nome oculto, fora da principal.
    private func writerDidFinish(_ error: String?) {
        guard state == .running else {
            try? FileManager.default.removeItem(at: temporary)
            return
        }
        if let error { return end(.failed(error)) }
        let folder = AppPreferences.shared.downloadFolder
        let staging = folder.appendingPathComponent(".\(id.uuidString).mp4")
        self.staging = staging
        let temporary = temporary
        Task {
            do {
                try await Task.detached {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try FileManager.default.moveItem(at: temporary, to: staging)
                }.value
                try publish(staging, in: folder)
            } catch {
                try? FileManager.default.removeItem(at: staging)
                end(.failed(error.localizedDescription))
            }
        }
    }

    /// Dá o nome final. Na principal, para o nome livre valer até o arquivo tê-lo.
    private func publish(_ staging: URL, in folder: URL) throws {
        guard state == .running,
              let final = AppPreferences.shared.destination(named: title, in: folder, type: .mpeg4Movie, ask: false)
        else {
            // Cancelado durante a cópia.
            try? FileManager.default.removeItem(at: staging)
            return
        }
        try FileManager.default.moveItem(at: staging, to: final)
        url = final
        progress = 1
        DownloadedRecordings.shared.mark(recording, camera: camera, url: final, times: export?.times ?? writer?.times)
        end(.finished)
    }

    private func end(_ result: State) {
        guard state.isPending else { return }
        state = result
        if result != .finished { try? FileManager.default.removeItem(at: temporary) }
        client?.close()
        client = nil
        media = nil
        writer = nil
        export = nil
        onEnd?()
        onEnd = nil
    }
}

/// Monta o MP4 a partir de um trecho inteiro do cache, numa fila própria.
final class CacheExport: @unchecked Sendable {
    private let segment: CachedSegment
    private let url: URL
    private let writer: MP4FrameWriter
    /// Pronto quando o `completion` é chamado.
    var times: RecordingTimeMap { writer.times }
    private let queue = DispatchQueue(label: "vmsnext.cache-export", qos: .userInitiated)
    private let lock = NSLock()
    private var cancelled = false

    init(segment: CachedSegment, url: URL, begin: Date) {
        self.segment = segment
        self.url = url
        writer = MP4FrameWriter(url: url, begin: begin)
    }

    /// A leitura para no próximo pedaço, e o MP4 incompleto é apagado.
    func cancel() { lock.withLock { cancelled = true } }

    /// `progress` (0 a 0,99) e `completion` (nil = deu certo) são chamados fora da principal.
    func start(progress: @escaping @Sendable (Double) -> Void, completion: @escaping @Sendable (String?) -> Void) {
        queue.async { [self] in
            let writer = writer
            let parser = XMMediaParser()
            let timer = GOPTimer()
            let write: ([GOPTimer.Event]) -> Void = { events in
                for event in events {
                    switch event {
                    case .video(let frame, let duration): writer.append(frame, codec: parser.codec, duration: duration)
                    case .audio(let data, let codec): writer.appendAudio(data, codec: codec)
                    }
                }
            }
            parser.onFrame = { write(timer.frame($0, headerFps: parser.fps)) }
            parser.onAudio = { data, codec in timer.audio(data, codec: codec) }
            var reader = SegmentReader(segment: segment, at: .distantPast)
            let total = max(segment.size, 1)
            var done = 0
            var more = true
            while more {
                if lock.withLock({ cancelled }) {
                    writer.cancel()
                    try? FileManager.default.removeItem(at: url)
                    return completion(nil)
                }
                autoreleasepool {
                    guard let data = reader.next() else { return more = false }
                    parser.push(data)
                    done += data.count
                    progress(min(Double(done) / Double(total), 0.99))
                }
            }
            // Leitura que falhou no meio não vira um MP4 cortado.
            guard reader.atEnd else {
                writer.cancel()
                return completion(String(localized: "Falha ao salvar o MP4."))
            }
            write(timer.finish(headerFps: parser.fps))
            writer.finish(completion)
        }
    }
}

/// Há quanto tempo o equipamento não manda nada. Marcado na fila da conexão e conferido na principal.
final class DownloadStall: @unchecked Sendable {
    private static let limit: TimeInterval = 60
    private let lock = NSLock()
    /// nil antes do pedido e depois do fim da transmissão.
    private var lastData: TimeInterval?

    static func isStalled(lastData: TimeInterval?, now: TimeInterval) -> Bool {
        lastData.map { now - $0 >= limit } == true
    }

    // O tempo ligado do Mac não conta o repouso nem muda quando o relógio é acertado.
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func start() { lock.withLock { lastData = now } }
    func received() { lock.withLock { if lastData != nil { lastData = now } } }
    func stop() { lock.withLock { lastData = nil } }
    var isStalled: Bool { lock.withLock { Self.isStalled(lastData: lastData, now: now) } }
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
    private var lastVideoTime: CMTime?
    private var lastVideoDuration = CMTime(value: 1, timescale: 25)
    /// Soma das durações dos quadros já escritos (download, onde cada quadro traz a sua duração).
    private var videoSeconds: Double = 0
    /// Início da gravação baixada; nil na gravação ao vivo no Mac.
    private let begin: Date?
    private(set) var times = RecordingTimeMap()

    init(url: URL, begin: Date? = nil) {
        self.url = url
        self.begin = begin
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
        let samples = Self.upsample(G711.decode(data, codec: codec))
        guard writer != nil else {
            pendingAudio += samples
            return
        }
        appendAudioSamples(samples)
    }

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
