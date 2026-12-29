import AVFoundation
import Combine

/// Reproduz o MP4 salvo no Mac. Sem `AVPlayerLayer`: cada quadro sai do `AVPlayerItemVideoOutput` e vai para a
/// mesma `VideoSurface` da reprodução do equipamento, então foto, zoom, lentes e ajuste continuam iguais.
@MainActor
final class LocalPlayback: ObservableObject {
    enum Failure: LocalizedError {
        case noVideo

        var errorDescription: String? { String(localized: "A cópia do Mac não tem vídeo.") }
    }

    @Published private(set) var status: PlaybackSession.Status = .idle { didSet { if status != oldValue { onProgress?() } } }
    @Published private(set) var recording: Recording?
    /// Fora do `@Published`: anda a cada quadro, e quem observa o player é a tela inteira (ver `PlaybackProgress`).
    private(set) var clock: Date? { didSet { if clock != oldValue { onProgress?() } } }
    /// O relógio ou o estado mudou.
    var onProgress: (() -> Void)?
    @Published private(set) var info = ""
    @Published private(set) var speed: Double = 1
    @Published private(set) var hasAudio = false
    @Published private(set) var videoSize: CGSize?
    /// Da gravação que está no MP4: com um buraco no meio, é maior que a do arquivo.
    @Published private(set) var duration: TimeInterval = 0
    /// Tamanho do MP4, lido uma vez ao abrir.
    private(set) var fileMB: Double?
    private(set) var camera: Camera?
    /// Hora da gravação em cada ponto do arquivo (nil = baixado antes de ela ser guardada).
    private var times: RecordingTimeMap?
    /// O item falhou depois de aberto: quem escolhe a origem segue no equipamento, a partir da posição dada.
    var onFailure: ((TimeInterval) -> Void)?

    private let surface: VideoSurface
    private var player: AVPlayer?
    private var item: AVPlayerItem?
    private var output: AVPlayerItemVideoOutput?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var statusObserver: NSKeyValueObservation?
    private var generation = 0
    private var audioOn = false
    /// Último quadro mostrado, para uma segunda camada criada depois.
    private var lastFrame: CVPixelBuffer?
    /// Um salto por vez: enquanto um não termina, só o último pedido fica guardado.
    private var seeking = false
    private var pendingSeek: TimeInterval?
    /// Até quando (CACurrentMediaTime) esperar o quadro de um salto com o vídeo parado. O `AVPlayer` pode não
    /// entregar quadro novo quando o ponto é o mesmo que já está na tela.
    private var frameDeadline: CFTimeInterval?
    /// Pausado antes de abrir ou de arrastar: continua pausado depois do salto.
    private var staysPaused = false
    private var scrubbing = false
    /// O relógio espera o quadro do passo.
    private var stepping = false

    init(surface: VideoSurface) {
        self.surface = surface
    }

    /// Segundos desde o início da gravação.
    var position: TimeInterval {
        guard let recording, let clock else { return 0 }
        return min(max(clock.timeIntervalSince(recording.begin), 0), duration)
    }

    /// Abre o MP4 e toca a partir de `start`. Lança se ele não abrir; um pedido abandonado só retorna.
    func play(_ recording: Recording, camera: Camera, url: URL, times: RecordingTimeMap? = nil, from start: Date?,
              paused: Bool = false) async throws {
        // Num salto a imagem espera na tela; a de outra câmera não pode ficar com o nome desta. Já parado, quem
        // parou decidiu o que fica na tela (pode ser a imagem que veio do equipamento).
        stop(keepImage: status == .idle || (start != nil && self.camera?.id == camera.id))
        let token = generation
        self.recording = recording
        self.camera = camera
        self.times = times
        staysPaused = paused
        status = .connecting
        clock = start ?? recording.begin

        let asset = AVURLAsset(url: url)
        let length: CMTime
        let video: AVAssetTrack
        let size: CGSize
        let rate: Float
        let formats: [CMFormatDescription]
        let sound: Bool
        do {
            length = try await asset.load(.duration)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noVideo }
            video = track
            (size, rate, formats) = try await video.load(.naturalSize, .nominalFrameRate, .formatDescriptions)
            sound = try await !asset.loadTracks(withMediaType: .audio).isEmpty
            guard length.seconds.isFinite, length.seconds > 0 else { throw Failure.noVideo }
        } catch {
            guard token == generation else { return }
            stop()
            throw error
        }
        guard token == generation else { return }

        duration = times?.real(at: length.seconds) ?? length.seconds
        videoSize = size
        hasAudio = sound
        let codec = formats.first.map(CMFormatDescriptionGetMediaSubType) == kCMVideoCodecType_HEVC ? "H.265" : "H.264"
        info = "\(codec) · \(Int(size.width))×\(Int(size.height)) · \(Int(rate.rounded())) fps"
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        fileMB = bytes.map { Double($0) / 1_000_000 }

        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        let item = AVPlayerItem(asset: asset)
        item.add(output)
        let player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause
        player.automaticallyWaitsToMinimizeStalling = false
        self.output = output
        self.item = item
        self.player = player
        updateMute()
        observe(item, token: token)

        let offset = min(max(start?.timeIntervalSince(recording.begin) ?? 0, 0), max(duration - 1, 0))
        clock = recording.begin.addingTimeInterval(offset)
        // Continua em `.connecting` até o primeiro salto terminar (em `seekDone`).
        requestSeek(offset)
    }

    func togglePause() {
        switch status {
        case .playing:
            status = .paused
            player?.pause()
        case .paused:
            stepping = false
            status = .playing
            // Num salto, quem solta o vídeo é o fim dele.
            if !seeking { player?.rate = Float(speed) }
            startTimer()
        default:
            break
        }
    }

    /// Salto exato. Tocando (ou no fim), toca; pausado, continua pausado na imagem do ponto.
    func seek(to offset: TimeInterval) {
        guard player != nil, status != .connecting else { return }
        if !scrubbing { staysPaused = status == .paused }
        scrubbing = false
        let next: PlaybackSession.Status = staysPaused ? .paused : .playing
        if status != next { status = next }
        move(to: offset)
    }

    /// Um quadro para a frente ou para trás, com o vídeo pausado.
    func step(forward: Bool) {
        guard let item, status == .paused, !seeking else { return }
        stepping = true
        item.step(byCount: forward ? 1 : -1)
        frameDeadline = CACurrentMediaTime() + 1
        startTimer()
    }

    /// Durante o arrasto na barra de tempo: só mostra o quadro, sem andar e sem som.
    func scrub(to offset: TimeInterval) {
        guard player != nil, status != .connecting else { return }
        if !scrubbing { staysPaused = status == .paused }
        scrubbing = true
        if status != .paused { status = .paused }
        move(to: offset)
    }

    func skip(by seconds: TimeInterval) {
        seek(to: position + seconds)
    }

    func setSpeed(_ value: Double) {
        speed = value
        updateMute()
        if status == .playing, !seeking { player?.rate = Float(value) }
    }

    func setAudio(_ on: Bool) {
        audioOn = on
        updateMute()
    }

    /// Reenvia o último quadro (segunda camada recém-criada).
    func refreshFrame() {
        if let lastFrame { show(lastFrame) }
    }

    func stop(keepImage: Bool = false) {
        generation += 1
        timer?.invalidate()
        timer = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        statusObserver?.invalidate()
        statusObserver = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        if let output { item?.remove(output) }
        player = nil
        item = nil
        output = nil
        lastFrame = nil
        seeking = false
        pendingSeek = nil
        frameDeadline = nil
        scrubbing = false
        stepping = false
        clock = nil
        duration = 0
        info = ""
        hasAudio = false
        fileMB = nil
        surface.fanout.flush(keepImage: keepImage)
        status = .idle
    }

    // MARK: - Saltos

    private func move(to offset: TimeInterval) {
        guard let recording else { return }
        let target = min(max(offset, 0), max(duration - 1, 0))
        // O relógio vai para o ponto já, sem esperar o salto (a barra de tempo não volta para trás).
        clock = recording.begin.addingTimeInterval(target)
        stepping = false
        player?.pause()
        requestSeek(target)
    }

    private func requestSeek(_ offset: TimeInterval) {
        pendingSeek = offset
        if !seeking { performSeek() }
    }

    private func performSeek() {
        guard let player, let target = pendingSeek else { return }
        pendingSeek = nil
        seeking = true
        let token = generation
        player.seek(to: CMTime(seconds: times?.file(at: target) ?? target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.seekDone(token: token) } }
        }
    }

    private func seekDone(token: Int) {
        // A resposta de um salto de um vídeo anterior não mexe no atual.
        guard token == generation else { return }
        seeking = false
        if pendingSeek != nil {
            performSeek()
            return
        }
        if status == .connecting { status = staysPaused ? .paused : .playing }
        if status == .playing { player?.rate = Float(speed) }
        frameDeadline = CACurrentMediaTime() + 1
        startTimer()
    }

    // MARK: - Quadros

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            MainActor.assumeIsolated { self.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        guard let item, let output, let recording else { return }
        let time = item.currentTime()
        if output.hasNewPixelBuffer(forItemTime: time),
           let frame = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
            lastFrame = frame
            frameDeadline = nil
            show(frame)
        }
        if status == .playing || stepping, !seeking, time.seconds.isFinite {
            let seconds = max(time.seconds, 0)
            clock = recording.begin.addingTimeInterval(min(times?.real(at: seconds) ?? seconds, duration))
        }
        // Parado e sem quadro a esperar: nenhum timer.
        let awaiting = frameDeadline.map { CACurrentMediaTime() < $0 } ?? false
        if status != .playing, !seeking, !awaiting {
            stepping = false
            timer?.invalidate()
            timer = nil
        }
    }

    private func show(_ frame: CVPixelBuffer) {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: frame, formatDescriptionOut: &format)
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var made: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: frame, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &made)
        guard let made, let list = CMSampleBufferGetSampleAttachmentsArray(made, createIfNecessary: true) as? [NSMutableDictionary]
        else { return }
        list.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        surface.fanout.enqueue(made)
    }

    // MARK: - Fim e falha

    private func observe(_ item: AVPlayerItem, token: Int) {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didReachEnd(token: token) }
        })
        observers.append(center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didFail(token: token) }
        })
        statusObserver = item.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.didFail(token: token) } }
        }
    }

    private func didReachEnd(token: Int) {
        guard token == generation, status == .playing, !seeking, let recording else { return }
        clock = recording.begin.addingTimeInterval(duration)
        status = .finished
    }

    private func didFail(token: Int) {
        guard token == generation else { return }
        if case .failed = status { return }
        let reached = position
        player?.pause()
        status = .failed(item?.error?.localizedDescription ?? String(localized: "A cópia do Mac não abriu."))
        onFailure?(reached)
    }

    private func updateMute() {
        // Som só na velocidade normal (acelerado ou lento sai distorcido).
        player?.isMuted = !(audioOn && speed == 1)
    }
}
