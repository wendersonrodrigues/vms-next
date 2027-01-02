import Foundation
import Testing
@testable import VMSNext

private let nvr = "192.0.2.1:34567"
private let cam = "192.0.2.2:34567"

private func slot(_ device: String, _ state: RecordingDownload.State = .waiting) -> DownloadOrder.Slot {
    DownloadOrder.Slot(id: UUID(), device: device, state: state)
}

struct DownloadQueueTests {
    @Test func positions() {
        let slots = [slot(nvr, .running), slot(nvr), slot(nvr, .cancelled), slot(cam), slot(nvr), slot(nvr)]
        #expect(DownloadOrder.position(of: slots[1].id, in: slots) == 1)
        #expect(DownloadOrder.position(of: slots[4].id, in: slots) == 2)
        #expect(DownloadOrder.position(of: slots[5].id, in: slots) == 3)
        #expect(DownloadOrder.position(of: slots[3].id, in: slots) == 1)
        #expect(DownloadOrder.position(of: slots[0].id, in: slots) == nil)
        #expect(DownloadOrder.position(of: slots[2].id, in: slots) == nil)
        #expect(DownloadOrder.position(of: UUID(), in: slots) == nil)
    }

    @Test func cutStreamIsNotWhole() {
        let end = Date(timeIntervalSince1970: 1000)
        #expect(!StreamEnd.isWhole(clean: false, lastKey: end.addingTimeInterval(-60), recordingEnd: end))
        #expect(StreamEnd.isWhole(clean: false, lastKey: end.addingTimeInterval(-10), recordingEnd: end))
        #expect(StreamEnd.isWhole(clean: true, lastKey: end.addingTimeInterval(-60), recordingEnd: end))
        #expect(StreamEnd.isWhole(clean: true, lastKey: nil, recordingEnd: end))
        #expect(!StreamEnd.isWhole(clean: false, lastKey: nil, recordingEnd: end))
    }

    // MARK: - Textos e botões da tela

    private let brazil = Locale(identifier: "pt_BR")

    private func row(_ state: RecordingDownload.State, progress: Double = 0, speed: Double? = nil, remaining: Int = 0,
                     seconds: Int? = nil, position: Int? = nil, video: Bool = false,
                     canRetry: Bool = false) -> DownloadRowContent
    {
        DownloadRowContent.of(state, progress: progress, speed: speed, remainingBytes: remaining, seconds: seconds,
                              position: position, waitsForVideo: video, canRetry: canRetry, locale: brazil)
    }

    @Test func lineShowsPercentAndSpeed() {
        let running = row(.running, progress: 0.43, speed: 3.2 * 1_048_576, remaining: 80 * 1_048_576)
        #expect(running.text == "43% · 3,2 MB/s · falta 25 s")
        #expect(running.hasBar)
        #expect(running.actions == [.cancel])
        // O VoiceOver ouve de 10 em 10, sem a velocidade.
        #expect(running.spoken == "Baixando 40%")
        // Montando o MP4: só a porcentagem, e nunca 100% antes do fim.
        #expect(row(.running, progress: 0.97).text == "97%")
        #expect(row(.running, progress: 1).text == "99%")

        let one = DownloadLine.Transfer(progress: 0.43, speed: 3.2 * 1_048_576, bytes: 100)
        let states: [RecordingDownload.State] = [.running, .waiting, .waiting, .waiting, .waiting]
        #expect(DownloadLine.text(states, running: [one], locale: brazil) == "Baixando 1 de 5 · 43% · 3,2 MB/s")
        // Dois ao mesmo tempo: velocidades somadas e a porcentagem dos bytes dos dois.
        let two = [DownloadLine.Transfer(progress: 0.2, speed: 1_048_576, bytes: 300),
                   DownloadLine.Transfer(progress: 0.6, speed: 2 * 1_048_576, bytes: 100)]
        #expect(DownloadLine.text([.running, .running], running: two, locale: brazil) == "Baixando 2 de 2 · 30% · 3,0 MB/s")
        let mounting = DownloadLine.Transfer(progress: 0.98, speed: nil, bytes: 100)
        #expect(DownloadLine.text([.running], running: [mounting], locale: brazil) == "Baixando 1 de 1 · 98%")
    }

    @Test func lineOffersRetry() {
        let dropped = row(.retrying(attempt: 2), progress: 0.61, seconds: 15)
        #expect(dropped.text == "Caiu em 61%. Tenta de novo em 15 s (2 de 5)")
        #expect(dropped.actions == [.retryNow, .cancel])
        #expect(dropped.hasBar && dropped.tone == .warning)
        #expect(!dropped.spoken.contains("15 s"))

        let gaveUp = row(.failed(.connection("x")), progress: 0.12, canRetry: true)
        #expect(gaveUp.text == "Sem conexão depois de 5 tentativas. Parou em 12%.")
        #expect(gaveUp.actions == [.retry] && gaveUp.tone == .warning && !gaveUp.hasBar)
        #expect(row(.failed(.connection("x")), canRetry: true).text == "Sem conexão depois de 5 tentativas.")
        let other = row(.failed(.disk("Sem espaço")), canRetry: true)
        #expect(other.text == "Sem espaço" && other.actions == [.retry])

        #expect(row(.waiting, position: 2).text == "Na fila, 2º")
        let video = row(.waiting, position: 1, video: true)
        #expect(video.text == "Espera o vídeo que está tocando" && video.actions == [.cancel])
        #expect(row(.finished).actions == [.play, .showInFinder])
        #expect(row(.cancelled).actions.isEmpty)

        // Embaixo da linha do tempo, o botão só com nada mais na fila.
        #expect(DownloadLine.offersRetry([.finished, .failed(.cut)], retryable: 1))
        #expect(!DownloadLine.offersRetry([.running, .failed(.cut)], retryable: 1))
        #expect(!DownloadLine.offersRetry([.failed(.password)], retryable: 0))
    }

    @Test func passwordRowHasNoRetry() {
        let refused = row(.failed(.password), progress: 0.3)
        #expect(refused.text == "Senha recusada. Os downloads deste equipamento pararam; corrija a senha em Dispositivos.")
        #expect(refused.actions.isEmpty && refused.tone == .warning)
        let changed = row(.failed(.password), canRetry: true)
        #expect(changed.text == "A senha mudou. Tente de novo.")
        #expect(changed.actions == [.retry])
        // Outro erro numa conta recusada também não oferece o botão.
        #expect(row(.failed(.disk("x"))).actions.isEmpty)
    }

    @Test func silentDeviceIsStalled() {
        #expect(!DownloadStall.isStalled(lastData: 100, now: 159))
        #expect(DownloadStall.isStalled(lastData: 100, now: 160))
    }
}

/// Equipamento de mentira: pede a sessão de verdade (`DeviceSessions`, com login falso) e fica aberto até o teste decidir.
@MainActor
final class QueueFetch: RecordingFetching {
    let recording: Recording
    let camera: Camera
    private let bench: QueueBench
    private let gate: FetchGate
    var onProgress: (() -> Void)?
    var onEnd: ((Error?) -> Void)?
    var onResumeFailed: (() -> Void)?
    var bytesReceived: Int { gate.bytesReceived }
    private(set) var opened = false
    private(set) var stopped = false
    private var closed = false
    private var answered = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(recording: Recording, camera: Camera, segment: CachedSegment, bench: QueueBench) {
        self.recording = recording
        self.camera = camera
        self.bench = bench
        gate = FetchGate(segment: segment, head: StreamHead(recording))
        bench.sending(camera, 1)
    }

    func start(from: Date, resuming: Bool) async {
        gate.setResuming(resuming)
        do {
            _ = try await bench.sessions.client(for: camera)
            opened = true
        } catch { onEnd?(error) }
    }

    func pause() {}
    func resume() {}

    func stop() {
        stopped = true
        gate.close(.stopped, recordingEnd: recording.end)
    }

    func stopAndWait() async {
        stop()
        if bench.slowStop, !answered { await withCheckedContinuation { waiting.append($0) } }
        if !closed { bench.sending(camera, -1) }
        closed = true
    }

    func answerStop() {
        answered = true
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func deliver(_ data: Data) {
        if case .taken = gate.write(data) { onProgress?() }
    }

    func fail(_ error: Error) { onEnd?(error) }

    /// Chegou até o fim.
    func finish() {
        gate.close(.ended, recordingEnd: recording.end)
        onEnd?(nil)
    }
}

@MainActor
final class QueueBench {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("vmsnext-fila-\(UUID().uuidString)", isDirectory: true)
    let a = Camera(name: "A", host: "192.0.2.1")
    let b = Camera(name: "B", host: "192.0.2.2")
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var sleeps = 0
    var slowStop = false
    var watched: Set<Recording.ID> = []
    /// Gravações marcadas como "No Mac".
    private(set) var marked: [Recording.ID] = []
    var hasRoom = true
    /// Bytes das partes e do arquivo, a cada conferência de espaço.
    private(set) var roomAsked: [(parts: Int, file: Int)] = []
    /// A pasta de downloads.
    var output: URL { root.appendingPathComponent("baixados", isDirectory: true) }
    /// O que as partes guardam enquanto esperam.
    var partFiles: [String] { (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("partes").path)) ?? [] }
    /// Contas ("usuário@endereço") com a senha errada.
    var wrong: Set<String> = []
    private(set) var logins: [String] = []
    private(set) var fetches: [QueueFetch] = []
    /// Envios abertos em cada equipamento, e o máximo ao mesmo tempo.
    private var open: [String: Int] = [:]
    private(set) var most = 0
    private(set) var sessions: DeviceSessions!
    private(set) var queue: DownloadQueue!
    let saved: DownloadedRecordings

    init() {
        saved = DownloadedRecordings(fileURL: root.appendingPathComponent("baixados.json"))
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        sessions = DeviceSessions(password: { _ in "teste" }, login: { [self] camera, _ in
            logins.append(camera.keychainAccount)
            await Task.yield()
            if wrong.contains(camera.keychainAccount) { throw DVRIPError.authFailed }
            return DVRIPClient(host: camera.host, port: camera.dvripPort)
        })
        var services = DownloadQueue.Services()
        services.make = { [self] in make($0, $1, $2) }
        services.saved = { [saved] in saved }
        services.isRejected = { [sessions] in sessions!.isRejected($0) }
        services.now = { [self] in now }
        services.sleep = { [weak self] seconds in
            guard let until = self?.now.addingTimeInterval(seconds) else { return }
            self?.sleeps += 1
            while !Task.isCancelled, let now = self?.now, now < until { try? await Task.sleep(for: .milliseconds(1)) }
        }
        services.merging.destination = { [root] in root.appendingPathComponent("baixados", isDirectory: true) }
        services.merging.log = { _, _ in }
        services.merging.hasRoom = { [self] parts, file in
            roomAsked.append((parts, file))
            return hasRoom
        }
        queue = DownloadQueue(services: services)
        sessions.onAccept = { [weak queue] _ in queue?.passwordChanged() }
    }

    /// Nada continua depois do teste (a bancada e a fila se seguram).
    func close() {
        queue.cancelAll()
        try? FileManager.default.removeItem(at: root)
    }

    private func make(_ recording: Recording, _ camera: Camera, _ format: DownloadFormat) -> RecordingDownload {
        var services = RecordingDownload.Services()
        services.watched = { [self] recording, _ in watched.contains(recording.id) ? whole() : nil }
        services.destination = { [root] in root.appendingPathComponent("baixados", isDirectory: true) }
        services.mark = { [self] recording, _, _, _, _ in marked.append(recording.id) }
        services.log = { _, _ in }
        services.now = { [self] in now.timeIntervalSince1970 }
        services.checkEvery = .seconds(60)
        return RecordingDownload(recording: recording, camera: camera, format: format, folder: root.appendingPathComponent("partes", isDirectory: true),
                                 makeFetch: { [self] recording, camera, segment in
                                     let fetch = QueueFetch(recording: recording, camera: camera, segment: segment, bench: self)
                                     fetches.append(fetch)
                                     return fetch
                                 }, services: services)
    }

    /// Vídeo já assistido inteiro.
    private func whole() -> CachedSegment? {
        let segment = CachedSegment(url: root.appendingPathComponent("\(UUID().uuidString).xm"), onGrow: { _ in }, onFinish: { _ in })
        segment?.append(FakeStream.gops(0, 4))
        segment?.finish(.ended, recordingEnd: FakeStream.time(4))
        return segment
    }

    func sending(_ camera: Camera, _ change: Int) {
        open[DeviceTurns.key(camera), default: 0] += change
        most = max(most, open.values.max() ?? 0)
    }

    /// Põe na fila e devolve os itens novos.
    @discardableResult
    func add(_ count: Int, _ camera: Camera, from first: Int = 0, format: DownloadFormat = .mp4) -> [RecordingDownload] {
        let before = queue.jobs.count
        queue.add((first ..< first + count).map { video($0) }, camera: camera, format: format)
        return Array(queue.jobs[before...])
    }

    func video(_ number: Int) -> Recording {
        Recording(fileName: "/\(number)[R].h264", begin: FakeStream.time(0), end: FakeStream.time(40), sizeKB: 4, channel: 0)
    }

    /// O último pedido, já com a sessão aberta.
    func opened(_ count: Int, at place: SourceLocation = #_sourceLocation) async throws -> QueueFetch {
        try await wait(at: place) { self.fetches.count == count && self.fetches[count - 1].opened }
        return fetches[count - 1]
    }

    /// Deixa rodar o que já podia rodar.
    func settle() async { for _ in 0 ..< 10 { try? await Task.sleep(for: .milliseconds(2)) } }

    func advance(_ seconds: TimeInterval) async {
        // O que está fechando agora fecha antes de o tempo andar.
        await settle()
        now += seconds
        await settle()
    }

    func wait(at place: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async throws {
        for _ in 0 ..< 1000 where !condition() { try await Task.sleep(for: .milliseconds(2)) }
        try #require(condition(), sourceLocation: place)
    }
}

@MainActor
private func gaveUp(_ job: RecordingDownload) -> Bool {
    if case .failed(.connection) = job.state { true } else { false }
}

private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])

/// Foto baixada, com a resposta na mão do teste.
@MainActor
private final class FakePhoto {
    private(set) var asked = 0
    private(set) var results: [Result<Data, Error>] = []
    private var answer: CheckedContinuation<Data, Error>?

    func add(_ bench: QueueBench, _ camera: Camera) {
        bench.queue.addPhoto(camera: camera, fetch: { [self] in
            asked += 1
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { answer = $0 }
            } onCancel: {
                Task { @MainActor in reply(.failure(CancellationError())) }
            }
        }, done: { [self] in results.append($0) })
    }

    func reply(_ result: Result<Data, Error>) {
        answer?.resume(with: result)
        answer = nil
    }

    var waiting: Bool { answer != nil }
    var succeeded: Bool { if case .success? = results.first { true } else { false } }
}

@MainActor
struct DownloadTurnTests {
    // MARK: - Formato

    /// Trocar o formato vale para os pedidos seguintes.
    @Test func queuedKeepsItsFormat() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.add(2, bench.a)
        _ = try await bench.opened(1)
        bench.add(1, bench.a, from: 2, format: .original)
        #expect(bench.queue.jobs.map(\.format) == [.mp4, .mp4, .original])
        // Pedir outra vez um que já espera não muda o dele.
        bench.queue.add([bench.video(1)], camera: bench.a, format: .original)
        #expect(bench.queue.jobs.map(\.format) == [.mp4, .mp4, .original])
        let second = FileRequest(bench.video(2), camera: bench.a, queue: bench.queue).situation(saved: false, partial: false)
        #expect(second.text == "Na fila, 2º · Original")
    }

    /// "Tentar de novo" é o mesmo pedido; um pedido novo do que falhou já vale no formato de agora.
    @Test func failedTakesTheNewFormatOnlyWhenAskedAgain() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let job = bench.add(1, bench.a)[0]
        try await bench.opened(1).fail(DVRIPError.unsupported)
        try await bench.wait { !job.state.isPending }
        bench.queue.retry(job)
        #expect(job.format == .mp4)
        await bench.advance(3)
        try await bench.opened(2).fail(DVRIPError.unsupported)
        try await bench.wait { !job.state.isPending }
        bench.queue.add([bench.video(0)], camera: bench.a, format: .original)
        #expect(bench.queue.jobs.count == 1)
        #expect(job.format == .original)
        #expect(job.state.isPending)
    }

    // MARK: - Uma vez por equipamento

    @Test func nvrChannelsShareTheTurn() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        var other = bench.a
        other.id = UUID()
        other.channel = 2
        bench.add(1, bench.a)
        bench.add(1, other, from: 1)
        _ = try await bench.opened(1)
        await bench.settle()
        #expect(bench.fetches.count == 1)
        #expect(bench.queue.jobs.map(\.state) == [.running, .waiting])
    }

    @Test func twoCamerasTogether() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.add(2, bench.a)
        bench.add(1, bench.b)
        try await bench.wait { bench.fetches.count == 2 }
        #expect(bench.queue.jobs.map(\.state) == [.running, .waiting, .running])
    }

    @Test func waitsForClosedConnection() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.slowStop = true
        let jobs = bench.add(2, bench.a)
        try await bench.opened(1).fail(DVRIPError.device(1))
        await bench.advance(60)
        #expect(bench.fetches.count == 1)
        bench.fetches[0].answerStop()
        try await bench.wait { !jobs[0].state.isPending }
        await bench.advance(1.9)
        #expect(bench.fetches.count == 1)
        await bench.advance(0.1)
        _ = try await bench.opened(2)
        #expect(jobs[1].state == .running)
        #expect(bench.most == 1)
    }

    /// Cancelado ainda fechando a conexão, e já tirado da lista: o próximo espera do mesmo jeito.
    @Test func clearedItemStillHoldsUntilClosed() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.slowStop = true
        let jobs = bench.add(2, bench.a)
        _ = try await bench.opened(1)
        bench.queue.cancel(jobs[0])
        bench.queue.clearFinished()
        #expect(bench.queue.jobs.count == 1)
        await bench.advance(10)
        #expect(bench.fetches.count == 1)
        bench.fetches[0].answerStop()
        await bench.settle()
        #expect(bench.fetches.count == 1)
        await bench.advance(2)
        #expect(bench.fetches.count == 2)
    }

    /// Montar o MP4 não usa o equipamento: o próximo já pode pedir.
    @Test func mp4FreesTheDevice() {
        let bench = QueueBench()
        defer { bench.close() }
        bench.watched = [bench.video(0).id]
        let jobs = bench.add(2, bench.a)
        #expect(jobs.map(\.state) == [.running, .running])
        #expect(jobs.map(\.usesDevice) == [false, true])
    }

    // MARK: - Tentar de novo

    @Test func retryHoldsTheDevice() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let jobs = bench.add(2, bench.a)
        try await bench.opened(1).fail(DVRIPError.closed)
        try await bench.wait { jobs[0].state == .retrying(attempt: 1) }
        #expect(bench.queue.secondsToRetry(jobs[0]) == 5)
        #expect(bench.queue.secondsToRetry(jobs[1]) == nil)
        await bench.advance(4)
        #expect(bench.queue.secondsToRetry(jobs[0]) == 1)
        #expect(bench.fetches.count == 1)
        await bench.advance(1)
        #expect(try await bench.opened(2).recording == jobs[0].recording)
        #expect(jobs.map(\.state) == [.running, .waiting])
        #expect(bench.most == 1)
    }

    @Test func givesUpWholeDevice() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let jobs = bench.add(3, bench.a)
        let other = bench.add(1, bench.b)[0]
        let photo = FakePhoto()
        photo.add(bench, bench.a)
        try await bench.wait { bench.fetches.count == 2 }
        func last() -> QueueFetch { bench.fetches.last { $0.camera == bench.a }! }
        for (index, wait) in DownloadRetry.waits.enumerated() {
            last().fail(DVRIPError.connection("x"))
            try await bench.wait { jobs[0].state == .retrying(attempt: index + 1) }
            await bench.advance(wait - 0.5)
            #expect(bench.fetches.count == 2 + index)
            await bench.advance(0.5)
            try await bench.wait { bench.fetches.count == 3 + index }
        }
        // A última cai de outro jeito: para a tela, ainda é "sem conexão".
        last().fail(DVRIPError.closed)
        try await bench.wait { !jobs[0].state.isPending }
        #expect(jobs.allSatisfy(gaveUp))
        #expect(photo.asked == 0)
        #expect(photo.results.count == 1)
        #expect(other.state == .running)
        await bench.advance(1000)
        #expect(bench.fetches.count == 7)
        #expect(bench.queue.retryable.map(\.id) == jobs.map(\.id))

        // Tentar um só: os outros continuam parados, e a conta recomeça.
        bench.queue.retry(jobs[1])
        try await bench.wait { bench.fetches.count == 8 }
        #expect(jobs.map(\.state.isPending) == [false, true, false])
        last().fail(DVRIPError.closed)
        try await bench.wait { jobs[1].state == .retrying(attempt: 1) }
        // Tentar todos: na ordem da lista, atrás de quem segura a vez.
        bench.queue.retryAll()
        #expect(jobs.map(\.state) == [.waiting, .retrying(attempt: 1), .waiting])
    }

    @Test func newVideoResetsTheCount() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let job = bench.add(1, bench.a)[0]
        for attempt in 1 ... 2 {
            try await bench.opened(attempt).fail(DVRIPError.closed)
            try await bench.wait { job.state == .retrying(attempt: attempt) }
            await bench.advance(DownloadRetry.waits[attempt - 1])
        }
        let third = try await bench.opened(3)
        third.deliver(FakeStream.gops(0, 5))
        third.fail(DVRIPError.closed)
        try await bench.wait { job.state == .retrying(attempt: 1) }
        #expect(bench.queue.secondsToRetry(job) == 5)
    }

    @Test func cancelWhileWaitingToRetry() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let jobs = bench.add(2, bench.a)
        try await bench.opened(1).fail(DVRIPError.closed)
        try await bench.wait { jobs[0].state == .retrying(attempt: 1) }
        await bench.advance(2)
        bench.queue.cancel(jobs[0])
        // O equipamento já estava livre: o outro começa sem esperar os 5 s.
        _ = try await bench.opened(2)
        #expect(jobs.map(\.state) == [.cancelled, .running])
        await bench.advance(1000)
        #expect(jobs[0].state == .cancelled)
        #expect(bench.fetches.count == 2)
        bench.queue.retry(jobs[0])
        #expect(jobs[0].state == .cancelled)
    }

    @Test func tryNow() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let jobs = bench.add(2, bench.a)
        try await bench.opened(1).fail(DVRIPError.closed)
        try await bench.wait { jobs[0].state == .retrying(attempt: 1) }
        bench.queue.retry(jobs[0])
        await bench.settle()
        // Os 2 s depois de fechar continuam valendo.
        #expect(bench.fetches.count == 1)
        await bench.advance(2)
        #expect(try await bench.opened(2).recording == jobs[0].recording)
        bench.fetches[1].fail(DVRIPError.closed)
        try await bench.wait { jobs[0].state == .retrying(attempt: 1) }
    }

    /// Uma espera marcada não vira laço apertado.
    @Test func oneAlarm() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let jobs = bench.add(3, bench.a)
        try await bench.opened(1).fail(DVRIPError.closed)
        try await bench.wait { jobs[0].state == .retrying(attempt: 1) }
        await bench.settle()
        #expect(bench.sleeps <= 2)
    }

    // MARK: - Senha

    @Test func wrongPasswordLogsInOnce() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.wrong = [bench.a.keychainAccount]
        let jobs = bench.add(3, bench.a)
        let photo = FakePhoto()
        photo.add(bench, bench.a)
        try await bench.wait { jobs.allSatisfy { $0.state == .failed(.password) } }
        #expect(bench.queue.retryable.isEmpty)
        bench.queue.retry(jobs[1])
        bench.queue.retryAll()
        bench.queue.add([bench.video(0), bench.video(9)], camera: bench.a, format: .mp4)
        await bench.advance(1000)
        #expect(bench.queue.jobs.count == 4)
        #expect(bench.queue.jobs.allSatisfy { $0.state == .failed(.password) })
        #expect(photo.asked == 0)
        #expect(photo.results.count == 1)
        #expect(bench.fetches.count == 1)
        #expect(bench.logins.count == 1)
    }

    /// A senha foi recusada em outra tela, antes ou durante a espera.
    @Test func refusalElsewhereBlocksTheQueue() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.wrong = [bench.a.keychainAccount]
        _ = try? await bench.sessions.client(for: bench.a)
        let job = bench.add(1, bench.a)[0]
        #expect(job.state == .failed(.password))
        #expect(bench.fetches.isEmpty)
        #expect(bench.logins.count == 1)

        let other = bench.add(1, bench.b)[0]
        try await bench.opened(1).fail(DVRIPError.closed)
        try await bench.wait { other.state == .retrying(attempt: 1) }
        bench.wrong.insert(bench.b.keychainAccount)
        bench.sessions.invalidate(account: bench.b.keychainAccount)
        _ = try? await bench.sessions.client(for: bench.b)
        let before = bench.logins.count
        await bench.advance(5)
        #expect(other.state == .failed(.password))
        #expect(bench.logins.count == before)
    }

    @Test func otherAccountOfTheDeviceContinues() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        var guest = bench.a
        guest.id = UUID()
        guest.username = "visita"
        bench.wrong = [bench.a.keychainAccount]
        let refused = bench.add(2, bench.a)
        let good = bench.add(1, guest, from: 5)[0]
        try await bench.wait { refused.allSatisfy { $0.state == .failed(.password) } }
        #expect(good.state == .waiting)
        await bench.advance(2)
        _ = try await bench.opened(2)
        #expect(good.state == .running)
        #expect(bench.logins == [bench.a.keychainAccount, guest.keychainAccount])
    }

    @Test func newPasswordAllowsRetry() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.wrong = [bench.a.keychainAccount]
        let jobs = bench.add(2, bench.a)
        try await bench.wait { jobs.allSatisfy { $0.state == .failed(.password) } }
        bench.wrong = []
        bench.sessions.invalidate(account: bench.a.keychainAccount)
        await bench.advance(100)
        // Quem tenta é a pessoa.
        #expect(bench.fetches.count == 1)
        #expect(bench.queue.retryable.count == 2)
        bench.queue.retryAll()
        #expect(try await bench.opened(2).recording == jobs[0].recording)
        #expect(jobs.map(\.state) == [.running, .waiting])
        #expect(bench.logins.count == 2)
    }

    /// O vídeo já está no Mac: não precisa da senha.
    @Test func watchedVideoNeedsNoPassword() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.wrong = [bench.a.keychainAccount]
        _ = try? await bench.sessions.client(for: bench.a)
        bench.watched = [bench.video(0).id]
        #expect(bench.add(1, bench.a)[0].state == .running)
        #expect(bench.logins.count == 1)
    }

    // MARK: - O vídeo tem a vez

    @Test func playingPausesSameDeviceOnly() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.slowStop = true
        let jobs = bench.add(2, bench.a)
        let other = bench.add(1, bench.b)[0]
        try await bench.wait { bench.fetches.count == 2 && bench.fetches[1].opened }
        bench.queue.setPlaying(device: DeviceTurns.key(bench.a))
        // Na mesma volta: o vídeo não espera.
        #expect(bench.fetches[0].stopped)
        bench.fetches[0].answerStop()
        try await bench.wait { jobs[0].state == .waiting }
        #expect(bench.queue.waitsForVideo(jobs[0]))
        #expect(bench.queue.waitsForVideo(jobs[1]))
        #expect(!bench.queue.waitsForVideo(other))
        await bench.advance(1000)
        #expect(bench.fetches.count == 2)
        #expect(!bench.fetches[1].stopped)

        // Outro equipamento no vídeo: o primeiro volta, e o segundo para.
        bench.queue.setPlaying(device: DeviceTurns.key(bench.b))
        #expect(bench.fetches[1].stopped)
        await bench.advance(1.9)
        #expect(bench.fetches.count == 2)
        await bench.advance(0.1)
        #expect(try await bench.opened(3).recording == jobs[0].recording)
        bench.fetches[1].answerStop()
        bench.queue.setPlaying(device: nil)
        await bench.advance(2)
        #expect(other.state == .running)
        #expect(!bench.queue.waitsForVideo(other))
    }

    /// Volta ao começo da fila do equipamento, sem gastar tentativa.
    @Test func pausedGoesFirst() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let jobs = bench.add(3, bench.a)
        try await bench.opened(1).fail(DVRIPError.device(1))
        await bench.advance(2)
        try await bench.opened(2).fail(DVRIPError.closed)
        try await bench.wait { jobs[1].state == .retrying(attempt: 1) }
        await bench.advance(5)
        _ = try await bench.opened(3)
        // O primeiro da lista pede de novo, mas quem baixava é o segundo.
        bench.queue.retry(jobs[0])
        bench.queue.setPlaying(device: DeviceTurns.key(bench.a))
        try await bench.wait { jobs[1].state == .waiting }
        #expect(bench.queue.position(of: jobs[1]) == 1)
        #expect(bench.queue.position(of: jobs[0]) == 2)
        bench.queue.setPlaying(device: nil)
        await bench.advance(2)
        let again = try await bench.opened(4)
        #expect(again.recording == jobs[1].recording)
        again.fail(DVRIPError.closed)
        try await bench.wait { jobs[1].state == .retrying(attempt: 2) }
    }

    @Test func playingWhileWaitingToRetry() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let job = bench.add(1, bench.a)[0]
        try await bench.opened(1).fail(DVRIPError.closed)
        try await bench.wait { job.state == .retrying(attempt: 1) }
        bench.queue.setPlaying(device: DeviceTurns.key(bench.a))
        #expect(job.state == .waiting)
        #expect(bench.queue.secondsToRetry(job) == nil)
        await bench.advance(1000)
        #expect(bench.fetches.count == 1)
        bench.queue.setPlaying(device: nil)
        await bench.advance(2)
        try await bench.opened(2).fail(DVRIPError.closed)
        try await bench.wait { job.state == .retrying(attempt: 2) }
    }

    /// Cai enquanto o vídeo já toca: espera o vídeo, e não a hora marcada.
    @Test func failureWhilePlayingWaitsForTheVideo() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.slowStop = true
        let job = bench.add(1, bench.a)[0]
        try await bench.opened(1).fail(DVRIPError.closed)
        bench.queue.setPlaying(device: DeviceTurns.key(bench.a))
        bench.fetches[0].answerStop()
        try await bench.wait { job.state == .waiting }
        await bench.advance(1000)
        #expect(bench.fetches.count == 1)
    }

    @Test func screenPhotoCountsAsPlaying() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let job = bench.add(1, bench.a)[0]
        _ = try await bench.opened(1)
        var answer: CheckedContinuation<Data, Never>?
        let photo = Task {
            try await bench.queue.openPhoto(camera: bench.a) { await withCheckedContinuation { answer = $0 } }
        }
        try await bench.wait { answer != nil && job.state == .waiting }
        #expect(bench.queue.waitsForVideo(job))
        // O vídeo da tela fechar não solta a foto que ainda chega.
        bench.queue.setPlaying(device: DeviceTurns.key(bench.a))
        bench.queue.setPlaying(device: nil)
        await bench.advance(100)
        #expect(bench.fetches.count == 1)
        answer?.resume(returning: jpeg)
        #expect(try await photo.value == jpeg)
        await bench.advance(2)
        #expect(bench.fetches.count == 2)
    }

    // MARK: - Fotos

    @Test func photosWaitForVideo() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.add(1, bench.a)
        let photos = [FakePhoto(), FakePhoto()]
        photos.forEach { $0.add(bench, bench.a) }
        let later = bench.add(1, bench.a, from: 1)[0]
        _ = try await bench.opened(1)
        await bench.advance(100)
        #expect(photos.map { $0.asked } == [0, 0])
        #expect(bench.queue.position(of: later) == 3)
        bench.fetches[0].fail(DVRIPError.device(1))
        try await bench.wait { !bench.queue.jobs[0].state.isPending }
        await bench.advance(2)
        #expect(photos.map { $0.asked } == [1, 0])
        photos[0].reply(.success(jpeg))
        try await bench.wait { photos[0].succeeded }
        await bench.settle()
        #expect(photos[1].asked == 0)
        await bench.advance(2)
        #expect(photos[1].asked == 1)
        // O vídeo pedido depois espera as fotos; uma que falha não para as outras.
        #expect(later.state == .waiting)
        photos[1].reply(.failure(DVRIPError.timeout))
        try await bench.wait { photos[1].results.count == 1 }
        await bench.advance(2)
        #expect(later.state == .running)
    }

    @Test func addPhotoTellsWhenItHasToWait() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let fetch: @MainActor () async throws -> Data = { jpeg }
        #expect(!bench.queue.addPhoto(camera: bench.b, fetch: fetch, done: { _ in }))
        bench.add(1, bench.a)
        #expect(bench.queue.addPhoto(camera: bench.a, fetch: fetch, done: { _ in }))
    }

    @Test func videoOnScreenPausesPhoto() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let photo = FakePhoto()
        photo.add(bench, bench.a)
        try await bench.wait { photo.waiting }
        bench.queue.setPlaying(device: DeviceTurns.key(bench.a))
        try await bench.wait { !photo.waiting }
        await bench.advance(100)
        #expect(photo.asked == 1)
        #expect(photo.results.isEmpty)
        bench.queue.setPlaying(device: nil)
        await bench.advance(2)
        #expect(photo.asked == 2)
        photo.reply(.success(jpeg))
        try await bench.wait { photo.succeeded }
    }

    // MARK: - Pedir de novo, fechar o app e avisar

    @Test func addRetriesTheFailedItem() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let job = bench.add(1, bench.a)[0]
        try await bench.opened(1).fail(DVRIPError.device(1))
        try await bench.wait { !job.state.isPending }
        await bench.advance(2)
        bench.queue.add([bench.video(0)], camera: bench.a, format: .mp4)
        #expect(bench.queue.jobs.count == 1)
        #expect(job.state == .running)

        // Outra cópia de um que já está no Mac: item novo.
        try await bench.opened(2).fail(DVRIPError.device(1))
        try await bench.wait { !job.state.isPending }
        let file = bench.root.appendingPathComponent("ja.mp4")
        try Data([1]).write(to: file)
        bench.saved.mark(bench.video(0), camera: bench.a, url: file)
        bench.queue.add([bench.video(0)], camera: bench.a, format: .mp4)
        #expect(bench.queue.jobs.count == 1)
        #expect(!job.state.isPending)
        bench.queue.add([bench.video(0)], camera: bench.a, format: .mp4, again: true)
        #expect(bench.queue.jobs.count == 2)
    }

    @Test func closingTheAppStopsForGood() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let jobs = bench.add(2, bench.a)
        let other = bench.add(1, bench.b)[0]
        let photo = FakePhoto()
        photo.add(bench, bench.a)
        try await bench.wait { bench.fetches.count == 2 && bench.fetches[1].opened }
        bench.fetches[1].fail(DVRIPError.closed)
        try await bench.wait { other.state == .retrying(attempt: 1) }
        bench.queue.cancelAll()
        #expect((jobs + [other]).allSatisfy { $0.state == .cancelled })
        bench.queue.setPlaying(device: nil)
        bench.add(1, bench.b, from: 7)
        await bench.advance(1000)
        #expect(bench.fetches.count == 2)
        #expect(photo.asked == 0)
    }

    /// Miniaturas e medição ouvem `turns`: a espera e a nova tentativa também chegam a elas.
    @Test func turnsTellEveryChange() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        var seen: [RecordingDownload.State] = []
        let watching = bench.queue.$turns.sink { if let state = $0.first?.state { seen.append(state) } }
        defer { watching.cancel() }
        let job = bench.add(1, bench.a)[0]
        try await bench.opened(1).fail(DVRIPError.closed)
        try await bench.wait { job.state == .retrying(attempt: 1) }
        await bench.advance(5)
        _ = try await bench.opened(2)
        #expect(seen == [.waiting, .running, .retrying(attempt: 1), .running])
        let photo = FakePhoto()
        photo.add(bench, bench.b)
        #expect(CoverMeasureRules.downloading(bench.b, jobs: bench.queue.turns.map { ($0.device, $0.state) }))
    }
}

@MainActor
struct DeviceSessionsTests {
    private let camera = Camera(name: "Teste", host: "192.0.2.1")

    /// Quem esperava o mesmo login não faz outro com a senha recusada.
    @Test func oneRefusalForEveryoneWaiting() async {
        var logins = 0
        let sessions = DeviceSessions(password: { _ in "teste" }, login: { _, _ in
            logins += 1
            try? await Task.sleep(for: .milliseconds(20))
            throw DVRIPError.authFailed
        })
        let tasks = (0 ..< 4).map { _ in Task { try await sessions.client(for: camera) } }
        for task in tasks { await #expect(throws: DVRIPError.self) { try await task.value } }
        #expect(logins == 1)
        #expect(sessions.isRejected(camera))
        var other = camera
        other.username = "visita"
        #expect(!sessions.isRejected(other))
    }

    /// A senha mudou com o login antigo a caminho: a recusa dele não vale para a nova.
    @Test func lateRefusalDoesNotBlockTheNewPassword() async throws {
        var password = "velha"
        var accepted: [String] = []
        let sessions = DeviceSessions(password: { _ in password }, login: { camera, used in
            guard used == "velha" else { return DVRIPClient(host: camera.host, port: camera.dvripPort) }
            try? await Task.sleep(for: .milliseconds(30))
            throw DVRIPError.authFailed
        })
        sessions.onAccept = { accepted.append($0) }
        let old = Task { try await sessions.client(for: camera) }
        try await Task.sleep(for: .milliseconds(5))
        password = "nova"
        sessions.invalidate(account: camera.keychainAccount)
        let client = try await sessions.client(for: camera)
        await #expect(throws: DVRIPError.self) { try await old.value }
        #expect(!sessions.isRejected(camera))
        #expect(accepted == [camera.keychainAccount])
        #expect(try await sessions.client(for: camera) === client)
    }
}
