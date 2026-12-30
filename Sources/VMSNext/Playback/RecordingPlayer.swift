import AVFoundation
import Combine

/// A única interface de reprodução da tela de Gravações. Toca a cópia salva no Mac (`LocalPlayback`), quando ela
/// serve, ou direto do equipamento (`PlaybackSession`); as duas mostram na mesma superfície.
@MainActor
final class RecordingPlayer: ObservableObject {
    private let surface: VideoSurface
    private let session: PlaybackSession
    private let local: LocalPlayback
    private var forwarding: Set<AnyCancellable> = []
    /// Qual origem está em uso. Só ela recebe comandos, e só ela pode limpar a imagem.
    @Published private(set) var isLocal = false { didSet { if isLocal != oldValue { refreshProgress(); deviceMayChange() } } }
    /// Relógio e buffer, para quem os mostra. `clock` e `position` daqui são exatos, mas não avisam a tela.
    let progress = PlaybackProgress()
    /// Identifica o pedido: outro `play`, `seek` ou `stop` abandona o que ainda está lendo a cópia.
    private var generation = 0
    /// Lendo a duração do MP4, antes de escolher a origem.
    private var opening = false
    /// Identifica o player no AudioFocus (só um som por vez no app), igual nas duas origens.
    let audioID = UUID()
    /// Primeiro quadro que chegou do equipamento (ou do cache), para a capa.
    var onFirstFrame: ((CMSampleBuffer, Recording, Camera) -> Void)? {
        get { session.onFirstFrame }
        set { session.onFirstFrame = newValue }
    }
    /// Aviso para a tela (a cópia do Mac não abriu).
    var onNotice: ((String) -> Void)?
    /// O vídeo aberto vai voltar a pedir ao equipamento; chamado antes do pedido.
    var onWillUseDevice: ((Camera) -> Void)?
    /// De qual equipamento o vídeo está recebendo, conferido depois de cada mudança; nil = de nenhum.
    var onDevice: ((String?) -> Void)?
    private var checkingDevice = false

    /// `session` e a superfície dela só vêm de fora nos testes.
    init(surface: VideoSurface? = nil, session: PlaybackSession? = nil) {
        let surface = surface ?? VideoSurface()
        self.surface = surface
        self.session = session ?? PlaybackSession(surface: surface)
        let session = self.session
        local = LocalPlayback(surface: surface)
        for changes in [surface.objectWillChange, session.objectWillChange, local.objectWillChange] {
            changes.sink { [weak self] in
                self?.objectWillChange.send()
                self?.deviceMayChange()
            }.store(in: &forwarding)
        }
        session.onProgress = { [weak self] in if self?.isLocal == false { self?.refreshProgress() } }
        local.onProgress = { [weak self] in if self?.isLocal == true { self?.refreshProgress() } }
    }

    private func refreshProgress() {
        progress.update(clock: clock, bufferedStart: bufferedStart, bufferedEnd: bufferedEnd, playing: status == .playing)
    }

    var status: PlaybackSession.Status { isLocal ? local.status : session.status }
    var recording: Recording? { isLocal ? local.recording : session.recording }
    var camera: Camera? { isLocal ? local.camera : session.camera }
    var clock: Date? { isLocal ? local.clock : session.clock }
    /// Segundos desde o início do arquivo.
    var position: TimeInterval { isLocal ? local.position : session.position }
    var duration: TimeInterval { isLocal ? local.duration : session.duration }
    /// Parte do arquivo já recebida; a cópia do Mac está inteira.
    var bufferedStart: TimeInterval { isLocal ? 0 : session.bufferedStart }
    var wholeReceived: Bool { isLocal || session.wholeReceived }
    var bufferedEnd: TimeInterval { isLocal ? local.duration : session.bufferedEnd }
    var waiting: Bool { isLocal ? false : session.waiting }
    var speed: Double { isLocal ? local.speed : session.speed }
    /// O vídeo aberto está recebendo do equipamento.
    var usesDevice: Bool { Self.usesDevice(status, isLocal: isLocal, wholeReceived: wholeReceived) }
    nonisolated static func usesDevice(_ status: PlaybackSession.Status, isLocal: Bool, wholeReceived: Bool) -> Bool {
        switch status {
        case .connecting, .playing, .paused: !isLocal && !wholeReceived
        case .idle, .finished, .failed: false
        }
    }
    /// Repetir, tentar de novo ou saltar pede ao equipamento se o vídeo não está inteiro no Mac.
    nonisolated static func asksDevice(isLocal: Bool, wholeReceived: Bool) -> Bool { !isLocal && !wholeReceived }
    private func announceRequest() {
        if recording != nil, let camera, Self.asksDevice(isLocal: isLocal, wholeReceived: wholeReceived) { willUseDevice(camera) }
    }
    private func willUseDevice(_ camera: Camera) {
        onWillUseDevice?(camera)
        // Um pedido que falha na hora não muda mais nada: sem conferir, o equipamento ficaria marcado como em uso.
        deviceMayChange()
    }
    /// Confere na próxima volta, com os valores já trocados.
    private func deviceMayChange() {
        guard !checkingDevice else { return }
        checkingDevice = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.checkingDevice = false
                self.onDevice?(self.usesDevice ? self.camera.map(DeviceTurns.key) : nil)
            }
        }
    }
    var hasAudio: Bool { isLocal ? local.hasAudio : session.hasAudio }
    var info: String { isLocal ? local.info : session.info }
    var videoSize: CGSize? { isLocal ? local.videoSize : session.videoSize }
    /// Tamanho do MP4 que está tocando.
    var fileMB: Double? { isLocal ? local.fileMB : nil }
    /// Câmera dividida: alimenta também a segunda camada.
    var mirrored: Bool {
        get { surface.mirrorLayer != nil }
        set {
            guard newValue != mirrored else { return }
            surface.setMirrored(newValue)
            guard newValue else { return }
            if isLocal {
                local.refreshFrame()
            } else if session.status == .playing || session.status == .paused {
                // Uma camada nova só mostra imagem a partir de um quadro-chave: recomeça do ponto atual.
                announceRequest()
                session.seek(to: session.position)
            }
        }
    }
    var layer: AVSampleBufferDisplayLayer { surface.layer }
    var mirrorLayer: AVSampleBufferDisplayLayer? { surface.mirrorLayer }

    /// `paused`: abre no ponto sem tocar.
    func play(_ recording: Recording, camera: Camera, from start: Date? = nil, paused: Bool = false) async {
        generation += 1
        let token = generation
        opening = false
        let downloaded = DownloadedRecordings.shared
        let saved = downloaded.file(of: recording, camera: camera)
        let partial = downloaded.isPartial(recording, camera: camera)
        let times = downloaded.times(of: recording, camera: camera)
        var savedSeconds: TimeInterval?
        if let saved, !partial {
            // O vídeo de outra câmera para já, em vez de seguir tocando enquanto a cópia é lida.
            if self.camera?.id != camera.id { stopActive(keepImage: false) }
            opening = true
            let length = try? await AVURLAsset(url: saved).load(.duration)
            guard token == generation else { return }
            opening = false
            // Com um buraco na gravação o arquivo é mais curto, e ainda assim está inteiro.
            savedSeconds = length.map(\.seconds).flatMap { $0.isFinite && $0 > 0 ? times?.real(at: $0) ?? $0 : nil }
            if savedSeconds == nil { notifyCopyFailed(camera) }
        }
        let cached = PlaybackCache.shared.segment(PlaybackCache.key(recording, camera), covering: start ?? recording.begin) != nil
        let source = PlaybackSource.choose(saved: saved, isPartial: partial, savedSeconds: savedSeconds,
                                           expected: recording.end.timeIntervalSince(recording.begin), cached: cached)
        // Ao trocar de origem, a outra para antes de a nova mandar o primeiro quadro.
        let wantsLocal = if case .file = source { true } else { false }
        if wantsLocal != isLocal {
            stopActive(keepImage: start != nil && self.camera?.id == camera.id)
            isLocal = wantsLocal
        }
        guard case let .file(url) = source else {
            // Já inteiro no cache, o vídeo não pede nada.
            if PlaybackCache.shared.complete(PlaybackCache.key(recording, camera), recording: recording) == nil {
                willUseDevice(camera)
            }
            await session.play(recording, camera: camera, from: start, paused: paused)
            return
        }
        local.onFailure = { [weak self] reached in
            self?.fallBack(recording, camera: camera, from: reached > 0 ? recording.begin.addingTimeInterval(reached) : nil)
        }
        do {
            try await local.play(recording, camera: camera, url: url, times: times, from: start, paused: paused)
        } catch {
            guard token == generation else { return }
            notifyCopyFailed(camera)
            local.stop()
            isLocal = false
            await session.play(recording, camera: camera, from: start, paused: paused)
        }
    }

    /// A cópia falhou no meio: segue no equipamento. Não volta sozinho para o Mac, então não há laço.
    private func fallBack(_ recording: Recording, camera: Camera, from start: Date?) {
        guard isLocal else { return }
        generation += 1
        let token = generation
        notifyCopyFailed(camera)
        local.stop(keepImage: true)
        isLocal = false
        Task {
            guard token == generation else { return }
            await session.play(recording, camera: camera, from: start)
        }
    }

    private func notifyCopyFailed(_ camera: Camera) {
        // Daqui em diante toca do equipamento.
        willUseDevice(camera)
        onNotice?(String(localized: "A cópia do Mac não abriu; tocando do equipamento"))
    }

    private func stopActive(keepImage: Bool) {
        if isLocal { local.stop(keepImage: keepImage) } else { session.stop(keepImage: keepImage) }
    }

    /// Enquanto se lê a cópia de outra câmera, o vídeo anterior já parou e os comandos não podem revivê-lo.
    private var replaced: Bool { opening && status == .idle }
    /// Sem onde saltar: nem no vídeo já parado, nem na cópia que ainda está abrindo.
    private var canSeek: Bool { !replaced && !(isLocal && status == .connecting) }

    /// Toca ou pausa; no fim, recomeça do início; parado ou depois de uma falha, escolhe a origem de novo.
    func togglePlay() {
        guard !replaced else { return }
        switch status {
        case .finished:
            seek(to: 0)
        case .idle, .failed:
            guard let recording, let camera else { return }
            announceRequest()
            Task { await play(recording, camera: camera) }
        case .connecting, .playing, .paused:
            if isLocal { local.togglePause() } else { session.togglePause() }
        }
    }

    func seek(to offset: TimeInterval) {
        guard canSeek else { return }
        generation += 1
        opening = false
        announceRequest()
        if isLocal { local.seek(to: offset) } else { session.seek(to: offset) }
    }

    /// Durante o arrasto na barra de tempo, só na cópia do Mac: mostra o quadro do ponto.
    func scrub(to offset: TimeInterval) {
        guard isLocal, canSeek else { return }
        generation += 1
        opening = false
        local.scrub(to: offset)
    }

    /// Um quadro para a frente ou para trás. Tocando, primeiro pausa.
    func step(forward: Bool) {
        guard canSeek, status == .playing || status == .paused else { return }
        if status == .playing { togglePlay() }
        if isLocal { local.step(forward: forward) } else { session.step(forward: forward) }
    }

    func skip(by seconds: TimeInterval) { seek(to: position + seconds) }

    /// Velocidade e som valem para as duas origens (continuam de um vídeo para o outro).
    func setSpeed(_ value: Double) {
        session.setSpeed(value)
        local.setSpeed(value)
    }

    func setAudio(_ on: Bool) {
        session.setAudio(on)
        local.setAudio(on)
    }

    func stop() {
        generation += 1
        opening = false
        stopActive(keepImage: false)
    }
}
