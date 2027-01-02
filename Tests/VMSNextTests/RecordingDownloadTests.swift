import AVFoundation
import Foundation
import Testing
@testable import VMSNext

/// Equipamento de mentira: os bytes passam pela entrada de verdade (`FetchGate`), e o teste decide o que chega.
@MainActor
private final class FakeFetch: RecordingFetching {
    let segment: CachedSegment
    let gate: FetchGate
    let recording: Recording
    var onProgress: (() -> Void)?
    var onEnd: ((Error?) -> Void)?
    var onResumeFailed: (() -> Void)?
    var bytesReceived: Int { gate.bytesReceived }
    private(set) var starts: [(from: Date, resuming: Bool)] = []
    private(set) var stopped = false
    /// Segura a resposta do Stop, como um equipamento lento.
    var slowStop = false
    /// O que ainda entra enquanto o Stop não fecha a porta.
    var late = Data()
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(recording: Recording, segment: CachedSegment) {
        self.recording = recording
        self.segment = segment
        gate = FetchGate(segment: segment, head: StreamHead(recording))
    }

    func start(from: Date, resuming: Bool) async {
        gate.setResuming(resuming)
        starts.append((from, resuming))
    }

    func pause() {}
    func resume() {}

    func stop() {
        stopped = true
        if !late.isEmpty { _ = gate.write(late) }
        gate.close(.stopped, recordingEnd: recording.end)
    }

    func stopAndWait() async {
        stop()
        if slowStop { await withCheckedContinuation { waiting.append($0) } }
    }

    func answerStop() {
        slowStop = false
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func deliver(_ data: Data) {
        switch gate.write(data) {
        case .taken: onProgress?()
        case .resumeFailed: onResumeFailed?()
        case .closed: break
        }
    }

    /// `nil` = o vídeo terminou de verdade.
    func end(_ error: Error?) {
        gate.close(error == nil ? .ended : .stopped, recordingEnd: recording.end)
        onEnd?(error)
    }
}

@MainActor
private final class Bench {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("vmsnext-down-\(UUID().uuidString)", isDirectory: true)
    let camera = Camera(name: "Teste", host: "192.0.2.10")
    var fetches: [FakeFetch] = []
    var slowStop = false
    var watched: CachedSegment?
    var now: TimeInterval = 1000
    var checkEvery = Duration.seconds(60)
    var marked: [(url: URL, times: RecordingTimeMap)] = []
    var formats: [DownloadFormat] = []
    var ends = 0
    var advances = 0

    deinit { try? FileManager.default.removeItem(at: root) }

    var parts: URL { root.appendingPathComponent("partes", isDirectory: true) }
    var downloads: URL { root.appendingPathComponent("baixados", isDirectory: true) }
    var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: parts.path)) ?? []).sorted() }
    var last: FakeFetch { fetches[fetches.count - 1] }

    /// O download segura a bancada: um aviso atrasado ainda a encontra.
    func job(_ recording: Recording, format: DownloadFormat = .mp4) -> RecordingDownload {
        var services = RecordingDownload.Services()
        services.watched = { [self] _, _ in watched }
        services.destination = { [self] in downloads }
        services.mark = { [self] _, _, url, times, format in
            marked.append((url, times))
            formats.append(format)
        }
        services.log = { _, _ in }
        services.now = { [self] in now }
        services.checkEvery = checkEvery
        let job = RecordingDownload(recording: recording, camera: camera, format: format, folder: parts, makeFetch: { [self] recording, _, segment in
            let fetch = FakeFetch(recording: recording, segment: segment)
            fetch.slowStop = slowStop
            fetches.append(fetch)
            return fetch
        }, services: services)
        job.onEnd = { [self] in ends += 1 }
        job.onAdvance = { [self] in advances += 1 }
        return job
    }

    /// Começa e espera o pedido chegar ao equipamento.
    func start(_ job: RecordingDownload) async throws -> FakeFetch {
        let before = fetches.count
        job.start()
        try await wait { self.fetches.count > before && !self.last.starts.isEmpty }
        return last
    }

    /// Um trecho inteiro, como o da reprodução.
    func segment(_ data: Data, end: Int) throws -> CachedSegment {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let segment = try #require(CachedSegment(url: root.appendingPathComponent("\(UUID().uuidString).xm"),
                                                 onGrow: { _ in }, onFinish: { _ in }))
        segment.append(data)
        segment.finish(.ended, recordingEnd: FakeStream.time(end))
        return segment
    }

    func video(_ seconds: Int) async throws -> Data {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return try await FakeStream.video(in: root, seconds: seconds)
    }
}

private func recording(_ to: Int, bytes: Int = 1024) -> Recording {
    Recording(fileName: "/a[R].h264", begin: FakeStream.time(0), end: FakeStream.time(to), sizeKB: max(bytes / 1024, 1), channel: 0)
}

@MainActor
private func wait(_ condition: () -> Bool) async throws {
    for _ in 0 ..< 1000 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
    #expect(condition())
}

private func isFailed(_ state: RecordingDownload.State) -> Bool { if case .failed = state { true } else { false } }

@MainActor
struct RecordingDownloadTests {
    // MARK: - Original

    /// O arquivo é igual ao que o equipamento mandou, também com uma queda no meio.
    @Test func originalIsByteForByte() async throws {
        let bench = Bench()
        let whole = FakeStream.gops(0, 40)
        let job = bench.job(recording(40), format: .original)
        let first = try await bench.start(job)
        first.deliver(FakeStream.gops(0, 23))
        first.end(DVRIPError.closed)
        try await wait { job.state == .failed(.cut) }
        let second = try await bench.start(job)
        for piece in FakeStream.split(FakeStream.gops(17, 40), every: 50) { second.deliver(piece) }
        second.end(nil)
        try await wait { job.state == .finished }

        let url = try #require(job.url)
        #expect(url.lastPathComponent == "\(job.title).h264")
        #expect(try Data(contentsOf: url) == whole)
        #expect(bench.formats == [.original])
        #expect(bench.files.isEmpty)
        // Nada escondido sobra na pasta.
        #expect(try FileManager.default.contentsOfDirectory(atPath: bench.downloads.path) == [url.lastPathComponent])
    }

    /// Já assistido: sai do cache, sem o equipamento, e o cache continua inteiro.
    @Test func watchedVideoBecomesOriginal() async throws {
        let bench = Bench()
        let whole = FakeStream.h265(FakeStream.gops(0, 20))
        let watched = try bench.segment(whole, end: 20)
        bench.watched = watched
        let job = bench.job(recording(20), format: .original)
        job.start()
        try await wait { job.state == .finished }
        #expect(bench.fetches.isEmpty)
        let url = try #require(job.url)
        #expect(url.pathExtension == "h265")
        #expect(try Data(contentsOf: url) == whole)
        #expect(watched.read(at: 0, count: 1_000_000) == whole)
        #expect(FileManager.default.fileExists(atPath: watched.url.path))
    }

    /// Sem saber o que é o vídeo, nenhuma extensão é inventada.
    @Test func unknownCodecIsRefused() async throws {
        let bench = Bench()
        bench.watched = try bench.segment(FakeStream.gops(0, 5).replacing(0x67, with: 0x01), end: 5)
        let job = bench.job(recording(5), format: .original)
        job.start()
        try await wait { isFailed(job.state) }
        guard case .failed(.refused) = job.state else { Issue.record("falhou por outro motivo: \(job.state)"); return }
        #expect((try? FileManager.default.contentsOfDirectory(atPath: bench.downloads.path)) ?? [] == [])
    }

    @Test func resumesFromLastKey() async throws {
        let bench = Bench()
        let whole = FakeStream.gops(0, 40)
        let job = bench.job(recording(40))
        let first = try await bench.start(job)
        #expect(first.starts[0].from == FakeStream.time(0))
        #expect(first.starts[0].resuming == false)
        // Cai no meio de um quadro do segundo 24.
        first.deliver(FakeStream.gops(0, 23) + FakeStream.key(FakeStream.time(24), size: 64, fill: 0x28) + FakeStream.noise.prefix(9))
        first.end(DVRIPError.closed)
        try await wait { job.state == .failed(.cut) }

        let second = try await bench.start(job)
        #expect(second.starts[0].from == FakeStream.time(17))
        #expect(second.starts[0].resuming)
        for piece in FakeStream.split(FakeStream.gops(17, 40), every: 50) { second.deliver(piece) }
        second.end(nil)
        #expect(second.segment === first.segment)
        #expect(second.segment.read(at: 0, count: 1_000_000) == whole)
        try await wait { !job.state.isPending }
    }

    /// Perto do começo, os 7 s não passam do início da gravação.
    @Test func resumeStaysInsideRecording() async throws {
        let bench = Bench()
        let job = bench.job(recording(40))
        let first = try await bench.start(job)
        first.deliver(FakeStream.gops(0, 5))
        first.end(DVRIPError.timeout)
        try await wait { isFailed(job.state) }
        let second = try await bench.start(job)
        #expect(second.starts[0].from == FakeStream.time(0))
        #expect(second.starts[0].resuming)
        job.cancel()
    }

    @Test func failedSpliceStartsOver() async throws {
        let bench = Bench()
        let job = bench.job(recording(40, bytes: 4096))
        try await bench.start(job).deliver(FakeStream.gops(0, 20))
        bench.last.end(DVRIPError.closed)
        try await wait { isFailed(job.state) }
        #expect(job.progress > 0)

        // Passa do ponto sem o quadro-chave de antes: outro pedido, do início, num trecho novo.
        bench.slowStop = true
        let second = try await bench.start(job)
        second.deliver(FakeStream.gops(25, 26))
        #expect(job.state == .running)
        #expect(job.progress == 0)
        // A conexão anterior ainda não fechou.
        try await Task.sleep(for: .milliseconds(30))
        #expect(bench.fetches.count == 2)
        bench.slowStop = false
        second.answerStop()
        try await wait { bench.fetches.count == 3 && !bench.last.starts.isEmpty }
        #expect(bench.last.starts[0].from == FakeStream.time(0))
        #expect(bench.last.starts[0].resuming == false)
        #expect(bench.files.count == 1)
        #expect(bench.ends == 1)

        // Na segunda vez é uma falha, e não outro recomeço.
        bench.last.deliver(FakeStream.gops(0, 10))
        bench.last.end(DVRIPError.closed)
        try await wait { isFailed(job.state) }
        job.willRetry(attempt: 1)
        try await bench.start(job).deliver(FakeStream.gops(25, 26))
        try await wait { job.state == .failed(.cut) }
        #expect(bench.fetches.count == 4)

        // Pedido pela pessoa, pode recomeçar de novo.
        try await bench.start(job).deliver(FakeStream.gops(25, 26))
        try await wait { bench.fetches.count == 6 && !bench.last.starts.isEmpty }
        #expect(bench.last.starts[0].resuming == false)
        job.cancel()
    }

    @Test func keepsPartAfterFailure() async throws {
        let bench = Bench()
        let job = bench.job(recording(40))
        try await bench.start(job).deliver(FakeStream.gops(0, 20))
        bench.last.end(DVRIPError.connection("caiu"))
        try await wait { isFailed(job.state) }
        #expect(bench.files.count == 1)
        #expect(bench.last.segment.size == FakeStream.gops(0, 20).count)

        _ = try await bench.start(job)
        job.cancel()
        #expect(job.state == .cancelled)
        #expect(bench.last.stopped)
        #expect(bench.files.isEmpty)
    }

    /// Tirar da lista também apaga.
    @Test func discardErasesFailedPart() async throws {
        let bench = Bench()
        let job = bench.job(recording(40))
        try await bench.start(job).deliver(FakeStream.gops(0, 20))
        bench.last.end(DVRIPError.closed)
        try await wait { isFailed(job.state) }
        job.discard()
        #expect(bench.files.isEmpty)
    }

    @Test func fullDiskDoesNotRetry() async throws {
        let bench = Bench()
        let job = bench.job(recording(40))
        let first = try await bench.start(job)
        first.deliver(FakeStream.gops(0, 20))
        first.segment.stopForSpace()
        first.deliver(FakeStream.gops(21, 22))
        #expect(first.stopped)
        try await wait { isFailed(job.state) }
        guard case let .failed(failure) = job.state, case .disk = failure else { Issue.record("devia ser disco"); return }
        #expect(!failure.retries)
        #expect(bench.fetches.count == 1)

        // Com espaço de novo, continua do que tinha.
        let second = try await bench.start(job)
        #expect(second.starts[0].from == FakeStream.time(13))
        second.deliver(FakeStream.gops(13, 40))
        #expect(second.segment.read(at: 0, count: 1_000_000) == FakeStream.gops(0, 40))
        job.cancel()
    }

    /// O disco enche no último pedaço: o fim da transmissão não vira vídeo pronto.
    @Test func fullDiskAtTheEndIsNotWhole() async throws {
        let bench = Bench()
        let job = bench.job(recording(40))
        let fetch = try await bench.start(job)
        fetch.deliver(FakeStream.gops(0, 20))
        fetch.segment.stopForSpace()
        fetch.end(nil)
        try await wait { job.state == .failed(.disk("Sem espaço no Mac para baixar o vídeo. Libere espaço e tente de novo.")) }
    }

    @Test func cachedVideoNeedsNoDevice() async throws {
        let bench = Bench()
        let watched = try bench.segment(try await bench.video(3), end: 3)
        bench.watched = watched
        let job = bench.job(recording(3))
        job.start()
        #expect(!job.usesDevice)
        try await wait { job.state == .finished }
        #expect(bench.fetches.isEmpty)
        #expect(bench.marked.count == 1)
        #expect(bench.ends == 1)
        // O trecho é da reprodução: não é apagado.
        #expect(FileManager.default.fileExists(atPath: watched.url.path))
    }

    /// Com uma queda no meio, o MP4 sai igual ao de um vídeo que veio de uma vez.
    @Test func exportsPlayableFile() async throws {
        let bench = Bench()
        let stream = try await bench.video(20)
        var index = CacheIndex()
        index.scan(stream)
        let job = bench.job(recording(20, bytes: stream.count))
        try await bench.start(job).deliver(stream.prefix(index.keys[4].offset + 300))
        bench.last.end(DVRIPError.closed)
        try await wait { isFailed(job.state) }
        let second = try await bench.start(job)
        second.deliver(stream.suffix(from: index.keys[1].offset + 40))
        #expect(second.segment.read(at: 0, count: stream.count + 1) == stream)
        second.end(nil)
        try await wait { job.state == .finished }

        let url = try #require(job.url)
        #expect(url == bench.downloads.appendingPathComponent("\(job.title).mp4"))
        #expect(try await abs(AVURLAsset(url: url).load(.duration).seconds - 20) < 0.2)
        #expect(job.progress == 1)
        #expect(job.speed == nil)
        #expect(bench.files.isEmpty)
        #expect(bench.marked.first?.url == url)
        #expect(job.playable?.url == url)
        #expect(job.playable?.recording == job.recording)
        #expect(job.playable?.isMerged == false)

        bench.watched = try bench.segment(stream, end: 20)
        let whole = bench.job(recording(20))
        whole.start()
        try await wait { whole.state == .finished }
        #expect(whole.url?.lastPathComponent == "\(job.title) 2.mp4")
        #expect(bench.marked[0].times == bench.marked[1].times)
    }

    /// O MP4 falhou, mas o vídeo já veio: tentar de novo não fala com o equipamento.
    @Test func failedFileIsMadeAgainWithoutDevice() async throws {
        let bench = Bench()
        let stream = try await bench.video(3)
        let job = bench.job(recording(3))
        // No lugar da pasta de downloads há um arquivo.
        try Data().write(to: bench.downloads)
        try await bench.start(job).deliver(stream)
        bench.last.end(nil)
        try await wait { isFailed(job.state) }
        guard case .failed(.disk) = job.state else { Issue.record("devia ser disco"); return }
        try FileManager.default.removeItem(at: bench.downloads)
        job.start()
        try await wait { job.state == .finished }
        #expect(bench.fetches.count == 1)
    }

    @Test func noVideoIsRefusedAndAskedAgain() async throws {
        let bench = Bench()
        let job = bench.job(recording(40))
        try await bench.start(job).end(nil)
        try await wait { job.state == .failed(.refused("O equipamento não enviou vídeo para este arquivo.")) }
        #expect(try await bench.start(job).starts[0].resuming == false)
        job.cancel()
    }

    @Test func holdWaitsForClosedConnection() async throws {
        let bench = Bench()
        bench.slowStop = true
        let job = bench.job(recording(40))
        let first = try await bench.start(job)
        first.deliver(FakeStream.gops(0, 20))
        var held = false
        let task = Task { await job.hold(); held = true }
        try await wait { first.stopped }
        // Ninguém começa enquanto a conexão fecha.
        job.start()
        try await Task.sleep(for: .milliseconds(30))
        #expect(!held)
        #expect(job.state == .running)
        #expect(job.usesDevice)
        #expect(bench.fetches.count == 1)

        first.answerStop()
        await task.value
        #expect(job.state == .waiting)
        #expect(!job.usesDevice)
        #expect(bench.ends == 0)
        #expect(bench.files.count == 1)

        bench.slowStop = false
        #expect(try await bench.start(job).starts[0].from == FakeStream.time(13))
        job.cancel()
    }

    @Test func holdWhileStartingOverStaysWaiting() async throws {
        let bench = Bench()
        let job = bench.job(recording(40))
        try await bench.start(job).deliver(FakeStream.gops(0, 20))
        bench.last.end(DVRIPError.closed)
        try await wait { isFailed(job.state) }
        try await bench.start(job).deliver(FakeStream.gops(25, 26))
        await job.hold()
        #expect(job.state == .waiting)
        #expect(bench.fetches.count == 2)
    }

    /// A senha recusada não vira "espera" só porque alguém segurou o download na mesma hora.
    @Test func holdKeepsFailure() async throws {
        let bench = Bench()
        let job = bench.job(recording(40))
        try await bench.start(job).end(DVRIPError.authFailed)
        await job.hold()
        #expect(job.state == .failed(.password))
        #expect(bench.ends == 1)
    }

    @Test func holdBeforeRetryWaits() async throws {
        let bench = Bench()
        let job = bench.job(recording(40))
        try await bench.start(job).end(DVRIPError.closed)
        try await wait { isFailed(job.state) }
        job.willRetry(attempt: 2)
        #expect(job.state == .retrying(attempt: 2))
        #expect(job.state.isPending)
        await job.hold()
        #expect(job.state == .waiting)
    }

    @Test func holdDoesNotStopTheFile() async throws {
        let bench = Bench()
        bench.watched = try bench.segment(try await bench.video(3), end: 3)
        let job = bench.job(recording(3))
        job.start()
        await job.hold()
        #expect(job.state == .running || job.state == .finished)
        try await wait { job.state == .finished }
    }

    /// Cancelar aparece na hora; o aviso, só com a conexão fechada. E ele não volta.
    @Test func cancelDuringHold() async throws {
        let bench = Bench()
        bench.slowStop = true
        let job = bench.job(recording(40))
        let fetch = try await bench.start(job)
        fetch.deliver(FakeStream.gops(0, 20))
        let task = Task { await job.hold() }
        try await wait { fetch.stopped }
        job.cancel()
        #expect(job.state == .cancelled)
        #expect(bench.files.isEmpty)
        #expect(bench.ends == 0)
        #expect(job.usesDevice)
        fetch.answerStop()
        await task.value
        #expect(job.state == .cancelled)
        #expect(bench.ends == 1)
        job.start()
        #expect(job.state == .cancelled)
        #expect(bench.fetches.count == 1)
    }

    @Test func endIsToldAfterTheConnectionCloses() async throws {
        let bench = Bench()
        bench.slowStop = true
        let job = bench.job(recording(40))
        let fetch = try await bench.start(job)
        fetch.end(DVRIPError.closed)
        try await Task.sleep(for: .milliseconds(30))
        #expect(bench.ends == 0)
        #expect(job.state == .running)
        fetch.answerStop()
        try await wait { bench.ends == 1 }
        #expect(job.state == .failed(.cut))
    }

    @Test func cancelWaitingEndsAtOnce() {
        let bench = Bench()
        let job = bench.job(recording(40))
        job.cancel()
        #expect(job.state == .cancelled)
        #expect(bench.ends == 1)
    }

    @Test func errorsBecomeTheRightFailure() async throws {
        for (error, failure) in [(DVRIPError.authFailed, DownloadFailure.password), (.noPassword, .noPassword), (.closed, .cut)] {
            let bench = Bench()
            let job = bench.job(recording(40))
            try await bench.start(job).end(error)
            try await wait { job.state == .failed(failure) }
            #expect(bench.fetches.count == 1)
        }
    }

    /// Conta o que chega da rede, até na retomada que ainda não emendou.
    @Test func silentDeviceStalls() async throws {
        let bench = Bench()
        bench.checkEvery = .milliseconds(5)
        let job = bench.job(recording(40))
        try await bench.start(job).deliver(FakeStream.gops(0, 20))
        bench.last.end(DVRIPError.closed)
        try await wait { isFailed(job.state) }
        let fetch = try await bench.start(job)
        bench.now += 59
        fetch.deliver(FakeStream.gops(13, 14))
        bench.now += 59
        try await Task.sleep(for: .milliseconds(40))
        #expect(job.state == .running)
        bench.now += 1
        try await wait { job.state == .failed(.stalled) }
        #expect(fetch.stopped)
        #expect(bench.files.count == 1)
    }

    @Test func repeatedBytesAreNotProgress() async throws {
        let bench = Bench()
        let whole = FakeStream.gops(0, 40)
        let job = bench.job(recording(40, bytes: whole.count))
        try await bench.start(job).deliver(FakeStream.gops(0, 20))
        #expect(bench.advances == 1)
        bench.last.end(DVRIPError.closed)
        try await wait { isFailed(job.state) }
        let before = job.progress
        #expect(abs(before - 0.97 * Double(FakeStream.gops(0, 20).count) / Double(whole.count / 1024 * 1024)) < 0.001)

        let second = try await bench.start(job)
        for piece in [FakeStream.gops(13, 19), FakeStream.key(FakeStream.time(20), size: 60, fill: 0x24)] {
            bench.now += 1
            second.deliver(piece)
            #expect(job.progress == before)
        }
        #expect(bench.advances == 1)
        bench.now += 1
        second.deliver(FakeStream.gops(20, 30).dropFirst(76))
        #expect(bench.advances == 2)
        #expect(job.progress > before)
        bench.now += 1
        second.deliver(FakeStream.gops(31, 40))
        second.end(nil)
        #expect(job.progress == 0.97)
        #expect(bench.advances == 2)
        job.cancel()
    }

    /// O que entrou no instante da parada é desta tentativa: uma seguinte sem nada novo não zera a conta.
    @Test func lateBytesAreNotTheNextAdvance() async throws {
        let bench = Bench()
        let job = bench.job(recording(40))
        let first = try await bench.start(job)
        first.deliver(FakeStream.gops(0, 20))
        first.late = FakeStream.gops(21, 21)
        await job.hold()
        #expect(bench.advances == 1)
        try await bench.start(job).end(DVRIPError.timeout)
        try await wait { isFailed(job.state) }
        #expect(bench.advances == 1)
    }

    @Test func speedComesFromTheNetwork() async throws {
        let bench = Bench()
        bench.checkEvery = .milliseconds(5)
        let job = bench.job(recording(3000, bytes: 10_000_000))
        let fetch = try await bench.start(job)
        fetch.deliver(FakeStream.key(FakeStream.time(0)))
        #expect(job.speed == nil)
        for _ in 0 ..< 8 {
            bench.now += 0.25
            fetch.deliver(FakeStream.delta(size: 992))
        }
        #expect(abs(try #require(job.speed) - 4000) < 1)
        // Parou de chegar: cai a zero sem esperar outro dado.
        bench.now += 4
        try await wait { job.speed == 0 }
        await job.hold()
        #expect(job.speed == nil)
    }

    /// Muitos pedaços por segundo não redesenham a tela a cada um.
    @Test func reportsFourTimesPerSecond() async throws {
        let bench = Bench()
        let job = bench.job(recording(3000, bytes: 1_000_000))
        let fetch = try await bench.start(job)
        var changes = 0
        let watching = job.$progress.dropFirst().sink { _ in changes += 1 }
        fetch.deliver(FakeStream.key(FakeStream.time(0)))
        for _ in 0 ..< 100 {
            bench.now += 0.01
            fetch.deliver(FakeStream.delta(size: 992))
        }
        #expect((3 ... 5).contains(changes))
        watching.cancel()
        job.cancel()
    }

    @Test func clearOnLaunchEmptiesFolder() throws {
        let bench = Bench()
        try FileManager.default.createDirectory(at: bench.parts, withIntermediateDirectories: true)
        try Data([1]).write(to: bench.parts.appendingPathComponent("resto.xm"))
        RecordingDownload.clearOnLaunch(bench.parts)
        #expect(bench.files.isEmpty)
        RecordingDownload.clearOnLaunch(bench.parts)
    }
}
