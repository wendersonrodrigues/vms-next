import AVFoundation
import Foundation
import Testing
@testable import VMSNext

/// Espera uma condição, com teto para o teste não travar.
@MainActor
private func until(_ condition: () -> Bool) async throws {
    for _ in 0 ..< 1000 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
    try #require(condition())
}

/// Segura quem chamar `wait` até `open`.
private actor Gate {
    private var opened = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private(set) var arrivals = 0

    func wait() async {
        arrivals += 1
        if !opened { await withCheckedContinuation { waiting.append($0) } }
    }

    func open() {
        opened = true
        for one in waiting { one.resume() }
        waiting = []
    }
}

@MainActor
private final class FakeFetch: RecordingFetching {
    var onProgress: (() -> Void)?
    var onEnd: ((Error?) -> Void)?
    var onResumeFailed: (() -> Void)?
    let bytesReceived = 0
    let deliver: @MainActor (Data) -> Void
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var waits = 0
    /// Segura a resposta do Stop.
    var stopAnswer: Gate?

    init(deliver: @escaping @MainActor (Data) -> Void) { self.deliver = deliver }

    func start(from: Date, resuming: Bool) async { starts += 1 }
    func pause() {}
    func resume() {}
    func stop() { stops += 1 }

    func stopAndWait() async {
        stop()
        waits += 1
        await stopAnswer?.wait()
    }
}

@MainActor
private final class Bench {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("vmsnext-grab-\(UUID().uuidString)", isDirectory: true)
    let camera = Camera(name: "Teste", host: "192.0.2.10")
    var fetches: [FakeFetch] = []
    var stopAnswer: Gate?
    let timeout: TimeInterval
    var line = CoverLine()
    lazy var grabber = CoverGrabber(timeout: timeout, line: line) { [unowned self] _, _, deliver in
        let fetch = FakeFetch(deliver: deliver)
        fetch.stopAnswer = stopAnswer
        fetches.append(fetch)
        return fetch
    }

    init(timeout: TimeInterval = 30) throws {
        self.timeout = timeout
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    func recording(at second: Int = 0) -> Recording {
        Recording(fileName: "/a[R].h264", begin: FakeStream.time(second), end: FakeStream.time(second + 10),
                  sizeKB: 1, channel: 0)
    }

    func video(_ seconds: Int) async throws -> Data { try await FakeStream.video(in: root, seconds: seconds) }

    /// Começa o pedido e espera a busca falsa ser aberta.
    func begin(at second: Int = 0) async throws -> (task: Task<CoverGrab, Never>, fetch: FakeFetch) {
        let count = fetches.count
        let grabber = grabber, camera = camera, recording = recording(at: second)
        let task = Task { await grabber.grab(recording, camera: camera) }
        try await until { self.fetches.count > count && self.fetches[count].starts == 1 }
        return (task, fetches[count])
    }
}

private func isImage(_ outcome: CoverGrab.Outcome) -> Bool {
    if case .image = outcome { true } else { false }
}

/// Onde começa cada quadro-chave (bloco FC).
private func keyOffsets(_ data: Data) -> [Int] {
    let bytes = [UInt8](data)
    return bytes.indices.dropLast(3).filter { bytes[$0] == 0 && bytes[$0 + 1] == 0 && bytes[$0 + 2] == 1 && bytes[$0 + 3] == 0xFC }
}

@MainActor
struct CoverGrabberTests {
    @Test func firstKeyframeBecomesJPEG() async throws {
        let bench = try Bench()
        let video = try await bench.video(2)
        let (task, fetch) = try await bench.begin()
        for piece in FakeStream.split(video, every: 700) { fetch.deliver(piece) }
        let grab = await task.value
        guard case let .image(jpeg) = grab.outcome else { Issue.record("sem imagem: \(grab.outcome)"); return }
        let image = try #require(KeyframeImage.image(fromJPEG: jpeg))
        #expect(max(image.width, image.height) <= 320)
        #expect(fetch.waits == 1)
        let first = try #require(grab.firstData)
        #expect(first >= 0 && grab.total >= first)
    }

    @Test func ignoresFrameFromBefore() async throws {
        let bench = try Bench()
        // Quadros-chave em 0, 1, 2 e 3 s; o vídeo começa em 5 s: só o último está a até 2 s dele.
        let video = try await bench.video(4)
        let last = try #require(keyOffsets(video).last)
        let decoded = Gate()
        bench.grabber.decode = { sample in
            await decoded.open()
            await decoded.wait()
            return await KeyframeImage.jpeg(from: sample)
        }
        let (task, fetch) = try await bench.begin(at: 5)
        fetch.deliver(video.prefix(last))
        try await Task.sleep(for: .milliseconds(100))
        #expect(await decoded.arrivals == 0)
        fetch.deliver(Data(video.suffix(from: last)))
        #expect(isImage(await task.value.outcome))
        #expect(await decoded.arrivals == 1)
    }

    @Test func badFrameTriesNext() async throws {
        let bench = try Bench()
        let video = try await bench.video(1)
        let (task, fetch) = try await bench.begin()
        fetch.deliver(FakeStream.key(FakeStream.time(0)))
        fetch.deliver(video)
        #expect(isImage(await task.value.outcome))
    }

    @Test func failedDecodingTriesTheWaitingFrame() async throws {
        let bench = try Bench()
        let video = try await bench.video(3)
        let gate = Gate()
        bench.grabber.decode = { _ in
            await gate.wait()
            // Só o segundo quadro decodifica.
            return await gate.arrivals == 2 ? Data([2]) : nil
        }
        let (task, fetch) = try await bench.begin()
        fetch.deliver(video)
        fetch.onEnd?(nil)
        await gate.open()
        #expect(await task.value.outcome == .image(Data([2])))
        #expect(await gate.arrivals == 2)
    }

    @Test func endWaitsForDecoding() async throws {
        let bench = try Bench()
        let video = try await bench.video(1)
        let (task, fetch) = try await bench.begin()
        fetch.deliver(video)
        fetch.onEnd?(FetchFailure("erro"))
        #expect(isImage(await task.value.outcome))
    }

    @Test func endFailsAfterBadDecoding() async throws {
        let bench = try Bench()
        let video = try await bench.video(2)
        let gate = Gate()
        bench.grabber.decode = { _ in await gate.wait(); return nil }
        let (task, fetch) = try await bench.begin()
        fetch.deliver(video)
        fetch.onEnd?(FetchFailure("erro"))
        await gate.open()
        #expect(await task.value.outcome == .failed("erro"))
        #expect(await gate.arrivals == 2)
    }

    @Test func endWithoutFrameFails() async throws {
        let bench = try Bench()
        let (task, fetch) = try await bench.begin()
        fetch.onEnd?(FetchFailure("erro"))
        #expect(await task.value.outcome == .failed("erro"))
        #expect(fetch.waits == 1)

        let (other, second) = try await bench.begin()
        second.deliver(FakeStream.gops(0, 2))
        second.onEnd?(nil)
        guard case let .failed(message) = await other.value.outcome else { Issue.record("devia falhar"); return }
        #expect(!message.isEmpty)
    }

    @Test func emptyPieceCountsAsFirstData() async throws {
        let bench = try Bench()
        let (task, fetch) = try await bench.begin()
        fetch.deliver(Data())
        fetch.onEnd?(FetchFailure("erro"))
        #expect(await task.value.firstData != nil)

        let (other, second) = try await bench.begin()
        second.onEnd?(FetchFailure("erro"))
        #expect(await other.value.firstData == nil)
    }

    @Test func timesOut() async throws {
        let bench = try Bench(timeout: 0.05)
        let grab = await bench.grabber.grab(bench.recording(), camera: bench.camera)
        #expect(grab.outcome == .timeout)
        #expect(grab.total >= 0.05)
        #expect(bench.fetches[0].stops >= 1)
        #expect(bench.fetches[0].waits == 1)
    }

    @Test func cancelStopsTheDevice() async throws {
        let bench = try Bench()
        let (task, fetch) = try await bench.begin()
        task.cancel()
        #expect(await task.value.outcome == .cancelled)
        #expect(fetch.stops >= 1)
        #expect(fetch.waits == 1)

        let (other, second) = try await bench.begin()
        bench.grabber.abandon()
        // Na mesma volta, sem esperar.
        #expect(second.stops == 1)
        #expect(await other.value.outcome == .cancelled)
        #expect(second.waits == 1)
    }

    @Test func cancelDuringDecodingIsCancelled() async throws {
        let bench = try Bench()
        let video = try await bench.video(1)
        let gate = Gate()
        bench.grabber.decode = { _ in await gate.wait(); return Data([1]) }

        let (task, fetch) = try await bench.begin()
        fetch.deliver(video)
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()
        await gate.open()
        #expect(await task.value.outcome == .cancelled)

        let held = Gate()
        bench.grabber.decode = { _ in await held.wait(); return Data([1]) }
        let (other, second) = try await bench.begin()
        second.deliver(video)
        bench.grabber.abandon()
        await held.open()
        #expect(await other.value.outcome == .cancelled)
    }

    @Test func cancelledTaskOpensNothing() async throws {
        let bench = try Bench()
        let grabber = bench.grabber, recording = bench.recording(), camera = bench.camera
        let task = Task { await grabber.grab(recording, camera: camera) }
        task.cancel()
        #expect(await task.value.outcome == .cancelled)
        #expect(bench.fetches.isEmpty)
    }

    @Test func returnsOnlyAfterTheDeviceAnswers() async throws {
        let bench = try Bench()
        let answer = Gate()
        bench.stopAnswer = answer
        let (task, fetch) = try await bench.begin()
        var returned = false
        let watcher = Task { _ = await task.value; returned = true }
        task.cancel()
        try await until { fetch.waits == 1 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(!returned)
        await answer.open()
        await watcher.value
        #expect(returned)
    }

    @Test func releasesTheFetch() async throws {
        let bench = try Bench()
        weak var released: FakeFetch?
        do {
            let (task, fetch) = try await bench.begin()
            released = fetch
            fetch.onEnd?(FetchFailure("erro"))
            _ = await task.value
        }
        bench.fetches = []
        try await until { released == nil }
    }

    /// O teto do `stopAndWait`: vale mesmo sem resposta e com a task de quem chama cancelada.
    @Test func ceilingHoldsInCancelledTask() async throws {
        let never = Gate()
        let task = Task { @MainActor () -> Duration in
            while !Task.isCancelled { await Task.yield() }
            return await ContinuousClock().measure {
                await RecordingFetch.wait(upTo: .milliseconds(200)) { await never.wait() }
            }
        }
        task.cancel()
        let spent = await task.value
        #expect(spent >= .milliseconds(200) && spent < .seconds(2))
        await never.open()

        let quick = await ContinuousClock().measure { await RecordingFetch.wait(upTo: .seconds(30)) {} }
        #expect(quick < .seconds(5))
    }

    /// Medição e geração são dois `CoverGrabber`: na mesma fila, um só abre depois que o outro soltou.
    @Test func sharedLineWaitsForTheOtherGrabber() async throws {
        let first = try Bench(), second = try Bench()
        second.line = first.line
        let gate = Gate()
        first.stopAnswer = gate
        let one = try await first.begin()
        first.grabber.abandon()
        let grabber = second.grabber, camera = second.camera, recording = second.recording()
        let two = Task { await grabber.grab(recording, camera: camera) }
        try await Task.sleep(for: .milliseconds(30))
        #expect(second.fetches.isEmpty)
        await gate.open()
        _ = await one.task.value
        try await until { second.fetches.count == 1 }
        second.grabber.abandon()
        #expect(await two.value.outcome == .cancelled)
    }

    @Test func abandonWhileInLineNeverOpens() async throws {
        let first = try Bench(), second = try Bench()
        second.line = first.line
        let one = try await first.begin()
        let grabber = second.grabber, camera = second.camera, recording = second.recording()
        let two = Task { await grabber.grab(recording, camera: camera) }
        try await Task.sleep(for: .milliseconds(30))
        second.grabber.abandon()
        first.grabber.abandon()
        _ = await one.task.value
        #expect(await two.value.outcome == .cancelled)
        #expect(second.fetches.isEmpty)
    }
}
