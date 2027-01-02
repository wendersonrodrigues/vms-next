import AVFoundation
import Foundation

/// Vídeo já recebido e ainda não mostrado (os quadros na fila), para a barra de tempo.
struct PlaybackBuffer {
    private(set) var seconds: TimeInterval = 0

    mutating func add(_ duration: TimeInterval) { seconds += duration }
    mutating func remove(_ duration: TimeInterval) { seconds = max(seconds - duration, 0) }
    mutating func reset() { seconds = 0 }

    /// Até onde o arquivo já chegou, em segundos desde o início dele.
    func end(position: TimeInterval, duration: TimeInterval, streamEnded: Bool) -> TimeInterval {
        streamEnded ? duration : min(position + seconds, duration)
    }
}

/// Reproduz um arquivo de gravação do equipamento: cada quadro fica na tela pelo tempo tirado do áudio do seu GOP
/// (com velocidade ajustável). O que chega (`RecordingFetch`) é gravado no `PlaybackCache` e lido de lá; o que já
/// foi recebido não é buscado de novo. Sem espaço no cache, os quadros vêm direto da rede.
///
/// Para pular para um ponto fora do recebido, a transmissão recomeça pedindo o arquivo a partir dele. A exibição
/// começa no quadro-chave (I) mais próximo antes do ponto, e o que vier antes dele é descartado.
@MainActor
final class PlaybackSession: ObservableObject {
    enum Status: Equatable {
        case idle
        case connecting
        case playing
        case paused
        case finished
        case failed(String)
    }

    /// Para onde a busca manda o que recebe: um trecho do cache, ou a própria reprodução.
    enum FetchTarget {
        case segment(CachedSegment)
        case direct(@MainActor (Data) -> Void)
    }

    typealias MakeFetch = @MainActor (Recording, Camera, FetchTarget) -> any RecordingFetching

    @Published private(set) var status: Status = .idle { didSet { if status != oldValue { onProgress?() } } }
    @Published private(set) var recording: Recording?
    /// O relógio e o buffer ficam fora do `@Published`: quem observa o player é a tela inteira (ver `PlaybackProgress`).
    private(set) var clock: Date? { didSet { if clock != oldValue { onProgress?() } } }
    @Published private(set) var info = ""
    @Published private(set) var speed: Double = 1
    /// Parte do arquivo já recebida (segundos desde o início dele).
    private(set) var bufferedStart: TimeInterval = 0 { didSet { if bufferedStart != oldValue { onProgress?() } } }
    private(set) var bufferedEnd: TimeInterval = 0 { didSet { if bufferedEnd != oldValue { onProgress?() } } }
    /// O relógio, o buffer ou o estado mudou.
    var onProgress: (() -> Void)?
    /// O cache tem o vídeo do início ao fim.
    @Published private(set) var wholeReceived = false
    /// A imagem está esperando dados: fila vazia há um tempo, ou procurando o ponto de um salto.
    @Published private(set) var waiting = false
    @Published private(set) var videoSize: CGSize?

    private let fanout: RendererFanout
    private let cache: PlaybackCache
    private let makeFetch: MakeFetch
    /// Diagnóstico dos quadros; desligado com busca injetada (testes), que não lê as preferências.
    private let traced: Bool

    private(set) var camera: Camera?
    /// O original baixado que está tocando, no lugar do cache e do equipamento.
    private(set) var original: CachedSegment?
    /// O original parou de responder (o disco saiu, o arquivo mudou): quem escolhe a origem segue no equipamento.
    var onOriginalFailed: (() -> Void)?
    /// O primeiro quadro mostrado depois de abrir ou saltar (um quadro-chave): vira a capa do vídeo.
    var onFirstFrame: ((CMSampleBuffer, Recording, Camera) -> Void)?
    /// Salto cuja busca, se terminar sem nenhum quadro-chave, é repetida um pouco antes (uma vez só).
    private var retryPoint: Date?
    /// Quanto a busca pode ficar sem mandar nada, com a fila vazia, antes de recomeçar.
    private let stallAfter: TimeInterval
    /// O mesmo para a busca que ainda não mandou byte nenhum: conectar e fazer login demora mais.
    private let connectAfter: TimeInterval
    /// Hora (CACurrentMediaTime) do último pedaço da busca atual; nil = nenhum ainda.
    private var receivedAt: CFTimeInterval?
    /// Recomeços seguidos sem um quadro novo, e o relógio de quando parou.
    private var stalls = 0
    private var stallPoint: Date?
    private static let maxStalls = 2
    /// No máximo uma busca viva: `stopFetch` sempre antes de criar outra.
    private var fetch: (any RecordingFetching)?
    /// Identifica a busca atual: o que chega de uma anterior é ignorado.
    private var fetchNumber = 0
    private var fetchEnded = false
    private var fetchRecording: Recording?
    /// Trecho em que a busca grava.
    private var writing: CachedSegment?
    /// De onde os quadros saem; nil = direto da rede.
    private var reader: SegmentReader?
    /// Lendo o cache até encher a fila outra vez.
    private var refilling = false
    private var pumpScheduled = false
    /// Erro da busca: aparece depois que o que já chegou for mostrado.
    private var streamError: String?
    /// O cache não deu um trecho para continuar: no fim deste, segue direto.
    private var cacheLost = false
    private var bufferPublished: CFTimeInterval = 0
    /// Outro `play`, `seek` ou `stop` abandona o salto que ainda não começou.
    private var requests = 0
    private var parser = XMMediaParser()
    private var builder: SampleBufferBuilder?
    /// Quadro de vídeo com o áudio que veio logo antes dele no arquivo (toca junto, mantendo a sincronia).
    private struct Queued {
        let frame: XMMediaParser.Frame
        var audio: [(Data, AudioCodec)] = []
        /// Quanto tempo o quadro fica na tela (velocidade normal).
        var duration: TimeInterval = 1.0 / 8
    }

    private var queue: [Queued] = []
    private var pendingAudio: [(Data, AudioCodec)] = []
    private var buffer = PlaybackBuffer()
    /// Hora (CACurrentMediaTime) em que a fila foi encontrada vazia.
    private var emptySince: CFTimeInterval?
    private let audio = AudioOutput()
    private var audioOn = false
    @Published private(set) var hasAudio = false
    private var pacer: Timer?
    /// Hora (CACurrentMediaTime) em que o próximo quadro deve aparecer. Contar por prazo, e não com um Timer
    /// de intervalo fixo, evita que o vídeo atrase quando a tela demora a desenhar.
    private var nextDeadline: CFTimeInterval = 0
    /// Duração de cada quadro, GOP a GOP, pelo áudio (o fps do cabeçalho às vezes vem errado).
    private var gopTimer = GOPTimer()
    private var framesShown = 0
    private var lastKeyTime: Date?
    private var secondsSinceKey: TimeInterval = 0
    private static let longestStep: TimeInterval = 0.5
    /// O que ainda falta do quadro que está na tela.
    private var hold: TimeInterval = 0
    /// Pausado, mas ainda procurando a imagem a mostrar.
    private enum Settling {
        /// O quadro que está na tela neste momento da gravação.
        case at(Date)
        case next
    }
    private var settling: Settling?
    /// Quadros já mostrados, com o horário de cada um: o quadro anterior sai daqui, sem pedir nada de novo.
    private struct Past {
        let item: Queued
        let keyTime: Date
        let sinceKey: TimeInterval
        var time: Date { keyTime.addingTimeInterval(sinceKey) }
    }
    private var past: [Past] = []
    private static let pastGOPs = 3
    private var streamEnded = false
    private var generation = 0
    /// Ponto pedido num salto; quadros anteriores ao GOP que o contém são descartados.
    private var seekTarget: Date?
    /// Ponto pedido ao abrir: o vídeo recomeça no quadro-chave anterior, mas o relógio não volta para antes dele.
    private var clockFloor: Date?
    /// Quadros desde o último quadro-chave, guardados enquanto se procura o ponto do salto.
    private var gop: [XMMediaParser.Frame] = []
    private var trace: PlaybackTrace?

    var duration: TimeInterval {
        guard let recording else { return 0 }
        return max(recording.end.timeIntervalSince(recording.begin), 1)
    }

    /// Segundos desde o início do arquivo, pelo relógio do vídeo.
    var position: TimeInterval {
        guard let recording, let clock else { return 0 }
        return min(max(clock.timeIntervalSince(recording.begin), 0), duration)
    }

    /// Quanto antes do ponto pedir ao retomar: o equipamento começa a mandar no meio de um quadro, e o primeiro
    /// quadro-chave inteiro chega com hora entre −3 e +6 s do pedido (medido no NVR).
    static let resumeMargin: TimeInterval = 7
    private let maxQueued = 300
    private let resumeBelow = 100
    /// Tempo de fila vazia a partir do qual a tela é avisada da espera.
    private let waitingAfter: CFTimeInterval = 0.3

    init(surface: VideoSurface, cache: PlaybackCache? = nil, stallAfter: TimeInterval = 6, connectAfter: TimeInterval = 15,
         makeFetch: MakeFetch? = nil) {
        fanout = surface.fanout
        self.stallAfter = stallAfter
        self.connectAfter = connectAfter
        self.cache = cache ?? .shared
        traced = makeFetch == nil
        self.makeFetch = makeFetch ?? { recording, camera, target in
            let trace = PlaybackTrace.make(name: "fetch")
            switch target {
            case .segment(let segment):
                return RecordingFetch(recording: recording, camera: camera, segment: segment, deliver: nil, trace: trace)
            case .direct(let deliver):
                return RecordingFetch(recording: recording, camera: camera, segment: nil, deliver: deliver, trace: trace)
            }
        }
    }

    /// `paused`: só mostra a imagem do ponto, sem tocar.
    /// `original`: toca este arquivo baixado, sem pedir nada ao equipamento.
    func play(_ recording: Recording, camera: Camera, from start: Date? = nil, paused: Bool = false,
              original: CachedSegment? = nil) async {
        self.original = original
        stalls = 0
        stallPoint = nil
        await open(recording, camera: camera, from: start, paused: paused)
    }

    private func open(_ recording: Recording, camera: Camera, from start: Date?, paused: Bool) async {
        requests += 1
        let key = PlaybackCache.key(recording, camera)
        let at = start ?? recording.begin
        var found = original ?? cache.segment(key, covering: at)
        // O arquivo começa um pouco depois do horário do nome: pedir o início vale o trecho inteiro.
        if found == nil, let whole = cache.complete(key, recording: recording), let first = whole.firstTime, at < first {
            found = whole
        }
        // O ponto está no trecho que a busca viva alimenta: ela continua.
        let keep = found != nil && found === writing && !fetchEnded && fetchRecording == recording

        // Num salto a imagem espera na tela; a de outra câmera não pode ficar com o nome desta. Já parado, quem
        // parou decidiu o que fica na tela.
        reset(keepImage: status == .idle || (start != nil && self.camera?.id == camera.id))
        if !keep { stopFetch() }
        let token = generation
        self.recording = recording
        self.camera = camera
        if start == nil {
            info = ""
            hasAudio = false
        }
        seekTarget = start
        clockFloor = start
        settling = paused ? .at(at) : nil
        setWaiting(start != nil)
        // Já começa no ponto pedido (ou no início do trecho), para a linha da linha do tempo não sumir no salto.
        clock = at
        newInput()
        trace = traced ? PlaybackTrace.make(name: "play") : nil
        trace?.note("play \(recording.fileName) from \(String(describing: start))")
        cache.pin(key)

        var cached = found
        var resumeFrom: Date?
        if !keep, let segment = found {
            // Só vale como inteiro se vai até o fim atual: a gravação de hoje cresce.
            let complete = segment.isOriginal || segment.recordingEnd.map { recording.end.timeIntervalSince($0) <= 2 } == true
            if segment.state == .receiving {
                // Outra janela está gravando nele.
                cached = nil
            } else if !complete, segment.state != .noSpace {
                if segment.claim() { resumeFrom = segment.lastTime.map { early($0, in: recording) } } else { cached = nil }
            }
        }

        if let segment = cached {
            // Com imagem no cache, sem "Abrindo gravação…".
            reader = SegmentReader(segment: segment, at: at)
            let resuming = resumeFrom == nil ? nil : connect(to: segment)
            status = paused ? .paused : .playing
            publishBuffer(force: true)
            startPacer()
            pump()
            if let resuming, let resumeFrom { await resuming.start(from: resumeFrom, resuming: true) }
            return
        }

        status = .connecting
        let fetch: any RecordingFetching
        if let segment = cache.begin(key), segment.claim() {
            reader = SegmentReader(segment: segment, at: at)
            fetch = connect(to: segment)
        } else {
            fetch = connectDirect(from: at)
        }
        if start != nil, at > recording.begin { retryPoint = at }
        await fetch.start(from: at, resuming: false)
        if token == generation { startPlaying() }
    }

    /// Liga ou desliga o som da reprodução.
    func setAudio(_ on: Bool) {
        audioOn = on
        if !on { audio.stop() }
    }

    func togglePause() {
        switch status {
        case .playing:
            status = .paused
            pacer?.invalidate()
            audio.stop()
            emptySince = nil
            setWaiting(seekTarget != nil)
        case .paused:
            settling = nil
            status = .playing
            startPacer()
        default:
            break
        }
    }

    /// Pula para `offset` segundos do início do arquivo. Pausado, continua pausado, na imagem do ponto.
    func seek(to offset: TimeInterval) {
        guard let recording, let camera else { return }
        let paused = status == .paused || settling != nil
        let clamped = min(max(offset, 0), max(duration - 1, 0))
        let target = recording.begin.addingTimeInterval(clamped)
        // O relógio vai para o ponto já, sem esperar a transmissão recomeçar (a barra de tempo não volta para trás).
        pacer?.invalidate()
        clock = target
        requests += 1
        let request = requests
        Task {
            guard request == requests else { return }
            await play(recording, camera: camera, from: target, paused: paused, original: original)
        }
    }

    /// Um quadro para a frente ou para trás, com o vídeo pausado.
    func step(forward: Bool) {
        guard status == .paused, settling == nil else { return }
        if forward {
            settling = .next
            startPacer()
        } else if past.count > 1 {
            let current = past.removeLast()
            queue.insert(current.item, at: 0)
            buffer.add(current.item.duration)
            redraw()
        } else if let first = past.first?.time ?? clock {
            // Antes do que está guardado: o último quadro do trecho anterior.
            seek(to: first.timeIntervalSince(recording?.begin ?? first) - 0.02)
        }
    }

    /// Mostra o último de `past`: decodifica escondido desde o quadro-chave dele.
    private func redraw() {
        guard let last = past.last, let builder,
              let key = past.lastIndex(where: { $0.item.frame.isKeyframe }) else { return }
        for index in key ..< past.count {
            guard let sample = builder.makeSampleBuffer(nalus: past[index].item.frame.nalus, corrupted: false) else { continue }
            if index < past.count - 1 { sample.hide() }
            fanout.enqueue(sample)
        }
        hold = 0
        clockFloor = nil
        lastKeyTime = last.keyTime
        secondsSinceKey = last.sinceKey
        updateClock()
        secondsSinceKey += last.item.duration
    }

    func skip(by seconds: TimeInterval) {
        seek(to: position + seconds)
    }

    func stop(keepImage: Bool = false) {
        stalls = 0
        stallPoint = nil
        requests += 1
        stopFetch()
        reset(keepImage: keepImage)
        cache.pin(nil)
        original = nil
        status = .idle
    }

    /// Zera a exibição; a busca no equipamento não é tocada.
    private func reset(keepImage: Bool) {
        generation += 1
        pacer?.invalidate()
        pacer = nil
        queue.removeAll()
        pendingAudio.removeAll()
        audio.stop()
        builder = nil
        framesShown = 0
        lastKeyTime = nil
        secondsSinceKey = 0
        hold = 0
        settling = nil
        past.removeAll()
        streamEnded = false
        streamError = nil
        retryPoint = nil
        seekTarget = nil
        clockFloor = nil
        reader = nil
        refilling = false
        pumpScheduled = false
        cacheLost = false
        buffer.reset()
        bufferedStart = 0
        bufferedEnd = 0
        wholeReceived = false
        emptySince = nil
        setWaiting(false)
        gop.removeAll()
        gopTimer = GOPTimer()
        clock = nil
        fanout.flush(keepImage: keepImage)
    }

    func setSpeed(_ value: Double) {
        speed = value
        if status == .playing { startPacer() }
    }

    // MARK: - Busca no equipamento

    private func connect(to segment: CachedSegment) -> any RecordingFetching {
        writing = segment
        return bind { _ in .segment(segment) }
    }

    /// Caminho direto: a fila segura o equipamento (pausa da rede), e nada é guardado.
    private func connectDirect(from start: Date) -> any RecordingFetching {
        writing = nil
        bufferedStart = recording.map { max(start.timeIntervalSince($0.begin), 0) } ?? 0
        return bind { number in
            .direct { [weak self] data in
                guard let self, number == fetchNumber else { return }
                parser.push(data)
            }
        }
    }

    private func bind(_ target: (Int) -> FetchTarget) -> any RecordingFetching {
        fetchNumber += 1
        receivedAt = nil
        let number = fetchNumber
        let fetch = makeFetch(recording!, camera!, target(number))
        fetch.onProgress = { [weak self] in
            guard let self, number == fetchNumber else { return }
            receivedAt = CACurrentMediaTime()
            releaseFullFetch()
            startPlaying()
            pump()
            publishBuffer()
        }
        fetch.onEnd = { [weak self] error in
            guard let self, number == fetchNumber else { return }
            fetchDidEnd(error.map(RecordingFetch.text))
        }
        fetch.onResumeFailed = { [weak self] in
            guard let self, number == fetchNumber else { return }
            replaceSegment()
        }
        self.fetch = fetch
        fetchRecording = recording
        fetchEnded = false
        return fetch
    }

    private func stopFetch() {
        fetchNumber += 1
        fetch?.stop()
        fetch = nil
        writing = nil
        fetchRecording = nil
        fetchEnded = false
    }

    /// Sem espaço no trecho, o resto do arquivo seria baixado para ser jogado fora: a busca para já. O leitor segue
    /// no que chegou e, no fim, passa para o caminho direto.
    private func releaseFullFetch() {
        guard let writing, writing.state == .noSpace, let fetch else { return }
        // Um trecho novo que não guardou nada não leva o leitor a lugar nenhum: no fim do antigo, direto.
        if writing.size == 0 { cacheLost = true }
        // O fim ou o erro desta busca já não interessa.
        fetchNumber += 1
        fetch.stop()
        self.fetch = nil
        fetchEnded = true
    }

    /// `margin` antes do momento, sem passar do início da gravação.
    private func early(_ time: Date, in recording: Recording) -> Date {
        max(time.addingTimeInterval(-Self.resumeMargin), recording.begin)
    }

    private func fetchDidEnd(_ error: String?) {
        let point = retryPoint
        retryPoint = nil
        // Salto para o último GOP: só veio o resto de um quadro, nenhuma chave.
        if error == nil, let point, writing.map({ $0.lastTime == nil }) ?? (seekTarget != nil && gop.isEmpty) {
            return retryEarlier(point)
        }
        fetchEnded = true
        streamError = error
        guard reader != nil else { return streamDidEnd() }
        // Chegou alguma coisa: toca antes de mostrar o erro.
        if (writing?.size ?? 0) > 0 { startPlaying() }
        pump()
        publishBuffer(force: true)
    }

    /// A retomada não emendou: a continuação vai para um trecho novo, do mesmo ponto.
    private func replaceSegment() {
        guard let recording, let camera, let old = writing else { return }
        // Não foi falta de emenda, e sim de espaço: não há outro trecho a buscar.
        if old.state == .noSpace {
            releaseFullFetch()
            return pumpSoon()
        }
        let from = early(old.lastTime ?? clock ?? recording.begin, in: recording)
        stopFetch()
        if let segment = cache.begin(PlaybackCache.key(recording, camera)), segment.claim() {
            let fetch = connect(to: segment)
            Task { await fetch.start(from: from, resuming: false) }
        } else {
            cacheLost = true
        }
        pumpSoon()
    }

    /// Pede outra vez, um pouco antes; o relógio e o ponto procurado ficam, e a tela segue em "Carregando".
    private func retryEarlier(_ point: Date) {
        guard let recording, let camera else { return }
        let from = early(point, in: recording)
        let cached = reader != nil
        stopFetch()
        newInput()
        let next: any RecordingFetching
        if cached, let segment = cache.begin(PlaybackCache.key(recording, camera)), segment.claim() {
            reader = SegmentReader(segment: segment, at: point)
            next = connect(to: segment)
        } else {
            reader = nil
            next = connectDirect(from: point)
        }
        let number = fetchNumber
        let request = requests
        Task {
            // Outro `play`, `seek` ou `stop` no meio: não busca mais.
            guard request == requests, number == fetchNumber else { return }
            await next.start(from: from, resuming: false)
        }
    }

    /// O cache não recebe mais: continua direto do equipamento, do ponto atual, sem apagar a imagem.
    private func goDirect() {
        guard let recording else { return }
        let from = clock ?? recording.begin
        stopFetch()
        reader = nil
        cacheLost = false
        newInput()
        seekTarget = from
        clockFloor = from
        lastKeyTime = nil
        secondsSinceKey = 0
        setWaiting(true)
        let fetch = connectDirect(from: from)
        Task { await fetch.start(from: from, resuming: false) }
    }

    /// O equipamento às vezes manda um começo e silencia, sem fechar a conexão: recomeça do ponto atual, como um
    /// clique ali. Depois de `maxStalls` recomeços sem quadro novo, desiste.
    private func restartStalled() {
        guard let recording, let camera else { return }
        // Nada do que estava agendado continua: a leitura não pode dar o fim antes do recomeço.
        pacer?.invalidate()
        generation += 1
        stopFetch()
        guard stalls < Self.maxStalls else {
            return fail(String(localized: "O equipamento parou de enviar. Toque o vídeo de novo."))
        }
        stalls += 1
        stallPoint = clock
        let paused = settling != nil
        let from = clock.flatMap { $0 > recording.begin ? $0 : nil }
        let request = requests
        Task {
            guard request == requests else { return }
            await open(recording, camera: camera, from: from, paused: paused)
        }
    }

    private func startPlaying() {
        guard status == .connecting else { return }
        status = settling == nil ? .playing : .paused
        startPacer()
    }

    // MARK: - Leitura do cache

    /// Repõe a fila, um pedaço por passo da principal (mais que isso travaria a tela).
    private func pump() {
        guard var next = reader, !streamEnded else { return }
        if queue.count < resumeBelow { refilling = true }
        if queue.count >= maxQueued { refilling = false }
        guard refilling else { return }
        if let data = next.next() {
            reader = next
            parser.push(data)
            pumpSoon()
        } else {
            exhausted(next)
        }
    }

    private func pumpSoon() {
        guard reader != nil, !pumpScheduled else { return }
        pumpScheduled = true
        let token = generation
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, token == self.generation else { return }
                self.pumpScheduled = false
                self.pump()
            }
        }
    }

    /// Não há o que ler agora: espera mais, passa adiante ou é o fim.
    private func exhausted(_ reader: SegmentReader) {
        let segment = reader.segment
        if segment.state == .noSpace || cacheLost {
            if reader.atEnd, queue.isEmpty, status == .playing || settling != nil { goDirect() }
            return
        }
        if let writing, writing !== segment, segment.state != .receiving {
            // O trecho novo começa antes do fim do antigo: só passa para ele quando alcançar esse ponto.
            let last = segment.lastTime ?? clock ?? .distantPast
            if writing.lastTime.map({ $0 >= last }) == true {
                // O último GOP do trecho antigo ainda não saiu do `gopTimer`: o novo começa nele, sem repetir nada.
                self.reader = SegmentReader(segment: writing, at: last)
                newInput()
                pumpSoon()
                return
            }
            if !fetchEnded { return }
            // Faltou espaço antes de alcançar: não é o fim, segue direto.
            if writing.state == .noSpace {
                cacheLost = true
                return
            }
        }
        // A busca viva ainda alimenta o trecho (numa retomada, ele só volta a receber depois de emendar).
        if writing === segment, fetch != nil, !fetchEnded { return }
        if reader.atEnd {
            streamDidEnd()
        } else if segment.isOriginal {
            onOriginalFailed?()
        }
    }

    // MARK: - Recebimento e exibição

    /// Parser e tempo dos quadros novos; a fila não muda.
    private func newInput() {
        let token = generation
        let parser = XMMediaParser()
        self.parser = parser
        gopTimer = GOPTimer()
        gop.removeAll()
        pendingAudio.removeAll()
        parser.onFrame = { [weak self] frame in
            MainActor.assumeIsolated { self?.enqueue(frame, token: token) }
        }
        parser.onAudio = { [weak self] data, codec in
            MainActor.assumeIsolated {
                guard let self, self.generation == token, self.seekTarget == nil else { return }
                self.gopTimer.audio(data, codec: codec)
                if !self.hasAudio { self.hasAudio = true }
            }
        }
    }

    private func enqueue(_ frame: XMMediaParser.Frame, token: Int) {
        guard token == generation else { return }
        if let target = seekTarget {
            // Procurando o ponto do salto: guarda o GOP atual e começa quando o próximo I passar do alvo.
            if frame.isKeyframe, let time = frame.timestamp {
                if time >= target {
                    let start = (time == target || gop.isEmpty) ? [frame] : gop + [frame]
                    gop.removeAll()
                    seekTarget = nil
                    // Tocando, a espera só acaba quando o primeiro quadro aparece (em `tick`).
                    if status == .paused { setWaiting(false) }
                    for item in start { receive(gopTimer.frame(item, headerFps: parser.fps)) }
                } else {
                    gop = [frame]
                }
            } else if !gop.isEmpty {
                gop.append(frame)
            }
            return
        }
        receive(gopTimer.frame(frame, headerFps: parser.fps))
    }

    /// Quadros com a duração já conhecida entram na fila, cada um com o áudio que veio antes dele.
    private func receive(_ events: [GOPTimer.Event]) {
        for event in events {
            switch event {
            case .audio(let data, let codec):
                pendingAudio.append((data, codec))
            case .video(let frame, let duration):
                queue.append(Queued(frame: frame, audio: pendingAudio, duration: duration))
                buffer.add(duration)
                pendingAudio.removeAll()
            }
        }
        if reader == nil, queue.count > maxQueued { fetch?.pause() }
        publishBuffer()
    }

    /// Publica a parte recebida só quando muda o bastante (não a cada quadro); `force` publica qualquer mudança.
    private func publishBuffer(force: Bool = false) {
        if let reader {
            publishCached(reader.segment, force: force)
            return
        }
        let end = buffer.end(position: position, duration: duration, streamEnded: streamEnded && streamError == nil)
        guard end != bufferedEnd, force || end == 0 || abs(end - bufferedEnd) > 0.25 else { return }
        bufferedEnd = end
    }

    /// Do primeiro quadro-chave guardado ao último (ou ao fim), no máximo 4 vezes por segundo.
    private func publishCached(_ segment: CachedSegment, force: Bool) {
        guard let recording else { return }
        let now = CACurrentMediaTime()
        guard force || now - bufferPublished >= 0.25 else { return }
        bufferPublished = now
        let finished = segment.recordingEnd
        let toEnd = finished.map { recording.end.timeIntervalSince($0) <= 2 } == true
        func offset(_ date: Date?) -> TimeInterval {
            min(max(date?.timeIntervalSince(recording.begin) ?? 0, 0), duration)
        }
        let start = offset(segment.firstTime)
        let end = toEnd ? duration : offset(finished ?? segment.lastTime)
        if bufferedStart != start { bufferedStart = start }
        if bufferedEnd != end { bufferedEnd = end }
        let whole = toEnd && start <= 15
        if wholeReceived != whole { wholeReceived = whole }
    }

    private func setWaiting(_ value: Bool) {
        if waiting != value { waiting = value }
    }

    private func startPacer() {
        pacer?.invalidate()
        nextDeadline = CACurrentMediaTime()
        trace?.note("pacer speed=\(speed)")
        schedule(after: 0)
    }

    private func schedule(after delay: TimeInterval) {
        let timer = Timer(timeInterval: max(delay, 0.001), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pacer = timer
    }

    private func tick() {
        guard status == .playing || settling != nil else { return }
        guard hold <= 0 || settling != nil else { return holdFrame() }
        // Para saber se um quadro é o do ponto pedido, é preciso conhecer a hora do seguinte.
        let looksAhead = if case .at = settling { true } else { false }
        guard !queue.isEmpty, !looksAhead || queue.count > 1 || streamEnded else {
            if streamEnded {
                // Pausado no último quadro: não há seguinte, e o vídeo só acaba quando voltar a tocar.
                if settling != nil, framesShown > 0 { return settled() }
                conclude()
                return
            }
            pumpSoon()
            // Ainda chegando: espera um pouco e recomeça a contar a partir de agora.
            nextDeadline = CACurrentMediaTime()
            let since = emptySince ?? nextDeadline
            emptySince = since
            if nextDeadline - since > waitingAfter { setWaiting(true) }
            let limit = receivedAt == nil ? connectAfter : stallAfter
            if fetch != nil, !fetchEnded, nextDeadline - max(since, receivedAt ?? 0) >= limit { return restartStalled() }
            schedule(after: 0.02)
            return
        }
        // Pausado, nada espera a hora certa.
        if settling != nil {
            secondsSinceKey += hold
            hold = 0
            schedule(after: 0)
        }
        let item = queue.removeFirst()
        let frame = item.frame
        buffer.remove(item.duration)
        // Fila vazia: zera também o resto de arredondamento da soma.
        if queue.isEmpty { buffer.reset() }
        emptySince = nil
        setWaiting(false)
        // No fim do tick, com o relógio já no quadro mostrado.
        // No caminho do cache vale o limite de 4 por segundo.
        defer { publishBuffer(force: reader == nil && queue.isEmpty) }
        if queue.count < resumeBelow {
            if reader == nil { fetch?.resume() } else { pumpSoon() }
        }
        if frame.isKeyframe, let time = frame.timestamp {
            lastKeyTime = time
            secondsSinceKey = 0
        }
        // Procurando um ponto com o vídeo pausado: o que vem antes dele só é decodificado.
        let hidden = isBeforeTarget(item)
        // Som só na velocidade normal (acelerado ou lento sai distorcido).
        if audioOn, speed == 1, settling == nil {
            for (data, codec) in item.audio { audio.play(G711.decode(data, codec: codec), sampleRate: 8000) }
        }

        if builder == nil, let codec = parser.codec {
            builder = SampleBufferBuilder(track: SDPVideoTrack(codec: codec, payloadType: 0, control: "", parameterSets: []))
        }
        // Próximo quadro: prazo pela duração deste. Se ficou muito para trás (tela travou), recomeça de agora.
        let now = CACurrentMediaTime()
        // Um quadro de vários segundos (câmera falhando) espera em passos, para o relógio não parar.
        let step = settling == nil ? min(item.duration, Self.longestStep) : item.duration
        if settling == nil {
            hold = item.duration - step
            nextDeadline += step / speed
            if nextDeadline < now - 0.5 { nextDeadline = now }
            schedule(after: nextDeadline - now)
        }
        guard let builder else { return }
        if let lastKeyTime { remember(Past(item: item, keyTime: lastKeyTime, sinceKey: secondsSinceKey)) }

        if let sample = builder.makeSampleBuffer(nalus: frame.nalus, corrupted: false) {
            if let size = sample.videoSize {
                if videoSize != size { videoSize = size }
                if framesShown == 0 {
                    info = "\(parser.codec == .h265 ? "H.265" : "H.264") · \(Int(size.width))×\(Int(size.height)) · \(Int((1 / item.duration).rounded())) fps"
                }
            }
            if hidden { sample.hide() }
            fanout.enqueue(sample)
            if framesShown == 0, !hidden, let recording, let camera { onFirstFrame?(sample, recording, camera) }
            framesShown += 1
            trace?.note("frame \(framesShown) key=\(frame.isKeyframe) ts=\(frame.timestamp.map { "\($0.timeIntervalSince1970)" } ?? "-") dur=\(item.duration) audio=\(item.audio.reduce(0) { $0 + $1.0.count }) queue=\(queue.count)")
        }

        if settling != nil, !hidden {
            clockFloor = nil
            settled()
        }
        updateClock()
        secondsSinceKey += step
    }

    /// Pausado, e a imagem pedida já está na tela.
    private func settled() {
        settling = nil
        pacer?.invalidate()
        setWaiting(false)
    }

    /// O quadro seguinte ao `item` (já fora da fila) ainda não passa do ponto pedido.
    private func isBeforeTarget(_ item: Queued) -> Bool {
        guard case let .at(target) = settling, let next = queue.first, let key = lastKeyTime else { return false }
        return (next.frame.timestamp ?? key.addingTimeInterval(secondsSinceKey + item.duration)) <= target
    }

    private func remember(_ shown: Past) {
        past.append(shown)
        guard shown.item.frame.isKeyframe else { return }
        let keys = past.indices.filter { past[$0].item.frame.isKeyframe }
        if keys.count > Self.pastGOPs { past.removeFirst(keys[keys.count - Self.pastGOPs]) }
    }

    /// Mais um passo do quadro que já está na tela.
    private func holdFrame() {
        let step = min(hold, Self.longestStep)
        hold -= step
        nextDeadline += step / speed
        schedule(after: nextDeadline - CACurrentMediaTime())
        updateClock()
        secondsSinceKey += step
    }

    private func updateClock() {
        if let key = lastKeyTime {
            let time = key.addingTimeInterval(secondsSinceKey)
            if let floor = clockFloor, time >= floor { clockFloor = nil }
            clock = clockFloor ?? time
            // Passou de onde tinha parado: é quadro novo, e não o que já estava guardado.
            if stallPoint.map({ clock! > $0.addingTimeInterval(0.05) }) == true {
                stalls = 0
                stallPoint = nil
            }
        }
    }

    /// Não vem mais nada: solta o que estava retido e, com a fila vazia, encerra.
    private func streamDidEnd() {
        guard !streamEnded else { return }
        streamEnded = true
        if seekTarget != nil {
            // O ponto ficou no último GOP do arquivo.
            for item in gop { receive(gopTimer.frame(item, headerFps: parser.fps)) }
            gop.removeAll()
            seekTarget = nil
            if status == .paused { setWaiting(false) }
        }
        receive(gopTimer.finish(headerFps: parser.fps))
        publishBuffer(force: true)
        if queue.isEmpty { conclude() }
    }

    private func conclude() {
        if let streamError { fail(streamError) } else { finish() }
    }

    private func finish() {
        pacer?.invalidate()
        pacer = nil
        // O vídeo acabou: o som que ainda estava na fila não continua tocando sozinho.
        audio.stop()
        setWaiting(false)
        // Salto para os últimos segundos: não sobrou quadro para mandar, e isso é o fim, não uma falha.
        let soughtEnd = if let clock, let recording {
            clock > recording.begin && recording.end.timeIntervalSince(clock) <= 5
        } else { false }
        status = framesShown > 0 || soughtEnd ? .finished : .failed(String(localized: "O equipamento não enviou vídeo para este arquivo."))
    }

    private func fail(_ message: String) {
        pacer?.invalidate()
        pacer = nil
        audio.stop()
        setWaiting(false)
        status = .failed(message)
    }
}

private extension CMSampleBuffer {
    /// Decodificado sem aparecer: os quadros antes do ponto só servem para montar o seguinte.
    func hide() {
        let list = CMSampleBufferGetSampleAttachmentsArray(self, createIfNecessary: true) as? [NSMutableDictionary]
        list?.first?[kCMSampleAttachmentKey_DoNotDisplay] = true
        list?.first?.removeObject(forKey: kCMSampleAttachmentKey_DisplayImmediately)
    }
}
