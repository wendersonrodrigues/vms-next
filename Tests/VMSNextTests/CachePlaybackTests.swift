import AVFoundation
import Foundation
import Testing
@testable import VMSNext

/// Busca de mentira: anota o que a sessão pediu e entrega o que o teste mandar.
@MainActor
private final class FakeFetch: RecordingFetching {
    let target: PlaybackSession.FetchTarget
    let number: Int
    var onProgress: (() -> Void)?
    var onEnd: ((Error?) -> Void)?
    var onResumeFailed: (() -> Void)?
    let bytesReceived = 0
    private(set) var starts: [(from: Date, resuming: Bool)] = []
    private(set) var stops = 0
    private let log: (String) -> Void

    init(target: PlaybackSession.FetchTarget, number: Int, log: @escaping (String) -> Void) {
        self.target = target
        self.number = number
        self.log = log
    }

    var segment: CachedSegment? { if case let .segment(segment) = target { segment } else { nil } }

    func start(from: Date, resuming: Bool) async {
        starts.append((from, resuming))
        log("start\(number)")
    }

    func pause() {}
    func resume() {}
    func stopAndWait() async { stop() }

    func stop() {
        stops += 1
        log("stop\(number)")
        segment?.finish(.stopped, recordingEnd: FakeStream.time(60))
    }

    /// Entrega mesmo depois de `stop()`, para conferir que a sessão ignora.
    func deliver(_ data: Data) {
        switch target {
        case let .segment(segment):
            if starts.last?.resuming == true {
                if !segment.resume(with: data) { onResumeFailed?() }
            } else {
                segment.append(data)
            }
        case let .direct(deliver):
            deliver(data)
        }
        onProgress?()
    }

    func end(_ text: String?) { end(with: text.map { FetchFailure($0) }) }

    func end(with error: Error?) {
        segment?.finish(error == nil ? .ended : .stopped, recordingEnd: FakeStream.time(60))
        onEnd?(error)
    }
}

/// Cache numa pasta temporária própria e uma sessão com busca falsa.
@MainActor
private final class Bench {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("vmsnext-play-\(UUID().uuidString)", isDirectory: true)
    var freeMB = 100_000
    var stallAfter: TimeInterval = 6
    var connectAfter: TimeInterval = 15
    lazy var cache = PlaybackCache(folder: root.appendingPathComponent("sessao", isDirectory: true),
                                   limitMB: { 1000 }, freeMB: { self.freeMB }, reserveMB: { 5000 })
    let camera = Camera(name: "Teste", host: "192.0.2.10")
    var fetches: [FakeFetch] = []
    var log: [String] = []
    let surface = VideoSurface()
    lazy var session = PlaybackSession(surface: surface, cache: cache, stallAfter: stallAfter,
                                       connectAfter: connectAfter) { [unowned self] _, _, target in
        let fetch = FakeFetch(target: target, number: fetches.count + 1) { [unowned self] in log.append($0) }
        fetches.append(fetch)
        return fetch
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var key: String { PlaybackCache.key(recording(0, 60), camera) }

    /// Os bytes de cada quadro que foi para a tela.
    func watch() -> Shown {
        let shown = Shown()
        surface.fanout.setObserver(UUID()) { shown.add($0) }
        return shown
    }

    /// Os quadros de `stream` tocado inteiro, de um trecho completo.
    static func frames(of stream: Data, seconds: Int) async throws -> [Data] {
        let bench = Bench()
        let segment = bench.cache.begin(PlaybackCache.key(recording(0, seconds), bench.camera))!
        segment.append(stream)
        segment.finish(.ended, recordingEnd: FakeStream.time(seconds))
        let shown = bench.watch()
        bench.session.setSpeed(16)
        await bench.session.play(recording(0, seconds), camera: bench.camera)
        try await wait { bench.session.status == .finished }
        return shown.frames
    }

    /// Fluxo H.264 de verdade, de um quadro-chave por segundo, e onde começa cada um.
    func video(seconds: Int) async throws -> (stream: Data, keys: [Int]) {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let stream = try await FakeStream.video(in: root, seconds: seconds)
        var index = CacheIndex()
        index.scan(stream)
        return (stream, index.keys.map(\.offset))
    }

    func cached(_ data: Data, state: CachedSegment.State) -> CachedSegment {
        let segment = cache.begin(key)!
        segment.append(data)
        segment.finish(state, recordingEnd: FakeStream.time(60))
        return segment
    }
}

/// O que o `VideoSurface` recebeu.
private final class Shown: @unchecked Sendable {
    private(set) var frames: [Data] = []
    /// Só os que aparecem (os outros são decodificados escondidos).
    private(set) var visible: [Data] = []

    func add(_ sample: CMSampleBuffer) {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return }
        var data = Data(count: CMBlockBufferGetDataLength(block))
        let count = data.count
        _ = data.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count, destination: $0.baseAddress!)
        }
        frames.append(data)
        let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [NSDictionary]
        if list?.first?[kCMSampleAttachmentKey_DoNotDisplay] as? Bool != true { visible.append(data) }
    }
}

private func recording(_ from: Int, _ to: Int) -> Recording {
    Recording(fileName: "/a[R].h264", begin: FakeStream.time(from), end: FakeStream.time(to), sizeKB: 1, channel: 0)
}

@MainActor
private func wait(_ condition: () -> Bool) async throws {
    for _ in 0 ..< 500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
}

@MainActor
private final class Outcome {
    var ends: [String?] = []
    var failedResumes = 0
}

@MainActor
struct CachePlaybackTests {
    /// A fila de downloads segue `onDevice`: nenhum fim do vídeo pode deixar o equipamento marcado como em uso.
    @Test func playerTellsWhichDeviceItUses() async throws {
        let bench = Bench()
        let player = RecordingPlayer(surface: bench.surface, session: bench.session)
        var told: [String?] = []
        player.onDevice = { if told.last != .some($0) { told.append($0) } }
        let key = DeviceTurns.key(bench.camera)
        for ending in 0 ..< 3 {
            await bench.session.play(recording(0, 60), camera: bench.camera)
            try await wait { told.last == .some(key) }
            let last = bench.fetches[bench.fetches.count - 1]
            switch ending {
            case 0: last.end("falhou")
            case 1: player.stop()
            // Chegou inteiro: o vídeo continua tocando, e o equipamento está livre.
            default:
                last.deliver(FakeStream.gops(0, 60))
                last.end(nil)
            }
            try await wait { told.last == .some(nil) }
        }
        player.stop()
    }

    @Test func readsWhileReceiving() {
        let bench = Bench()
        let segment = bench.cache.begin(bench.key)!
        var reader = SegmentReader(segment: segment, at: FakeStream.time(0))
        #expect(reader.next() == nil)
        segment.append(FakeStream.gops(0, 1))
        #expect(reader.next() == FakeStream.gops(0, 1))
        #expect(reader.next() == nil)
        segment.append(FakeStream.gops(2, 3))
        #expect(reader.next() == FakeStream.gops(2, 3))
    }

    @Test func readsFromTime() {
        let bench = Bench()
        let segment = bench.cached(FakeStream.gops(0, 9), state: .stopped)
        var reader = SegmentReader(segment: segment, at: FakeStream.time(5).addingTimeInterval(0.5))
        #expect(reader.next() == FakeStream.gops(0, 9).suffix(FakeStream.gops(5, 9).count))
        var early = SegmentReader(segment: segment, at: FakeStream.time(-1))
        #expect(early.next() == FakeStream.gops(0, 9))
    }

    @Test func atEndOnlyWhenFinished() {
        let bench = Bench()
        let segment = bench.cache.begin(bench.key)!
        segment.append(FakeStream.gops(0, 3))
        var reader = SegmentReader(segment: segment, at: FakeStream.time(0))
        _ = reader.next()
        #expect(!reader.atEnd)
        segment.finish(.ended, recordingEnd: FakeStream.time(3))
        #expect(reader.atEnd)
    }

    @Test func stoppedFetchWritesNothing() {
        let bench = Bench()
        let segment = bench.cache.begin(bench.key)!
        let fetch = RecordingFetch(recording: recording(0, 60), camera: bench.camera, segment: segment)
        fetch.receive(FakeStream.gops(0, 1))
        fetch.stop()
        fetch.receive(FakeStream.gops(2, 3))
        #expect(segment.size == FakeStream.gops(0, 1).count)
        #expect(segment.state == .stopped)
    }

    @Test func completeSegmentNeedsNoFetch() async throws {
        let bench = Bench()
        _ = bench.cached(FakeStream.gops(0, 60), state: .ended)
        await bench.session.play(recording(0, 60), camera: bench.camera)
        #expect(bench.session.status == .playing)
        try await wait { bench.session.wholeReceived }
        #expect(bench.session.bufferedStart == 0)
        #expect(bench.session.bufferedEnd == 60)
        #expect(bench.fetches.isEmpty)
        bench.session.seek(to: 30)
        try await Task.sleep(for: .milliseconds(50))
        #expect(bench.fetches.isEmpty)
        bench.session.stop()
    }

    @Test func partialSegmentResumes() async {
        let bench = Bench()
        _ = bench.cached(FakeStream.gops(0, 30), state: .stopped)
        await bench.session.play(recording(0, 60), camera: bench.camera)
        #expect(bench.session.status == .playing)
        #expect(bench.fetches.count == 1)
        #expect(bench.fetches.first?.starts.count == 1)
        #expect(bench.fetches.first?.starts.first?.resuming == true)
        #expect(bench.fetches.first?.starts.first?.from == FakeStream.time(23))
        bench.session.stop()
        #expect(bench.fetches.first?.stops == 1)
    }

    @Test func seekInsideKeepsFetch() async throws {
        let bench = Bench()
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.fetches[0].deliver(FakeStream.gops(0, 20))
        bench.session.seek(to: 10)
        try await Task.sleep(for: .milliseconds(50))
        #expect(bench.log == ["start1"])
        #expect(bench.session.bufferedEnd == 20)
        bench.session.stop()
    }

    @Test func seekOutsideReplacesFetch() async throws {
        let bench = Bench()
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.fetches[0].deliver(FakeStream.gops(0, 20))
        bench.session.seek(to: 40)
        try await wait { bench.fetches.count == 2 }
        try await Task.sleep(for: .milliseconds(20))
        #expect(bench.log == ["start1", "stop1", "start2"])
        #expect(bench.fetches[1].starts.first?.from == FakeStream.time(40))
        #expect(bench.fetches[1].starts.first?.resuming == false)
        bench.session.stop()
    }

    @Test func staleFetchIsIgnored() async throws {
        let bench = Bench()
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.fetches[0].deliver(FakeStream.gops(0, 2))
        var other = recording(100, 160)
        other.stream = 1
        await bench.session.play(other, camera: bench.camera)
        #expect(bench.fetches.count == 2)
        bench.fetches[0].deliver(FakeStream.gops(3, 9))
        bench.fetches[0].end("velho")
        try await Task.sleep(for: .milliseconds(50))
        #expect(bench.session.status == .playing)
        #expect(bench.session.bufferedEnd == 0)
        #expect(bench.fetches[1].segment?.size == 0)
        bench.session.stop()
    }

    @Test func errorAfterCachedPart() async throws {
        let bench = Bench()
        _ = bench.cached(FakeStream.gops(0, 30), state: .stopped)
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.fetches[0].end("sem resposta")
        #expect(bench.session.status == .playing)
        try await wait { bench.session.status != .playing }
        #expect(bench.session.status == .failed("sem resposta"))
    }

    /// Os textos da tela não mudaram com o erro no lugar do texto.
    @Test func endTextsAreTheSame() async {
        let bench = Bench()
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.fetches[0].end(with: DVRIPError.closed)
        #expect(bench.session.status == .failed("A conexão caiu antes do fim do vídeo."))
        // A sessão que fecha antes do vídeo tem outro texto, e o download pode tentar de novo.
        let session = RecordingFetch.requestFailure(DVRIPError.closed)
        #expect(RecordingFetch.text(session) == "A câmera encerrou a sessão")
        #expect(DownloadFailure(session) == .connection("A câmera encerrou a sessão"))
        #expect(DownloadFailure(RecordingFetch.requestFailure(DVRIPError.authFailed)) == .password)
    }

    @Test func cutStreamEndsAsClosed() {
        let bench = Bench()
        let segment = bench.cache.begin(bench.key)!
        let fetch = RecordingFetch(recording: recording(0, 60), camera: bench.camera, segment: segment)
        var ends: [Error?] = []
        fetch.onEnd = { ends.append($0) }
        fetch.receive(FakeStream.noise + FakeStream.gops(0, 1))
        fetch.streamDidEnd(clean: false, failure: nil)
        #expect(ends.count == 1)
        #expect(ends.first.flatMap { $0 }.map { DownloadFailure($0) } == .cut)
        // Conta também o que foi jogado fora antes do primeiro quadro-chave.
        #expect(fetch.bytesReceived == (FakeStream.noise + FakeStream.gops(0, 1)).count)
    }

    @Test func errorWithNothingFailsAtOnce() async {
        let bench = Bench()
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.fetches[0].end("sem resposta")
        #expect(bench.session.status == .failed("sem resposta"))
    }

    @Test func noSpaceUsesDirectPath() async throws {
        let bench = Bench()
        bench.freeMB = 100
        await bench.session.play(recording(0, 60), camera: bench.camera)
        #expect(bench.fetches.count == 1)
        #expect(bench.fetches[0].segment == nil)
        bench.fetches[0].deliver(FakeStream.gops(0, 40))
        #expect(bench.session.bufferedEnd > 0)
        bench.session.stop()
    }

    @Test func fullSegmentContinuesFromDevice() async throws {
        let bench = Bench()
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.fetches[0].deliver(FakeStream.gops(0, 5))
        bench.fetches[0].segment?.stopForSpace()
        bench.freeMB = 100
        try await wait { bench.fetches.count == 2 }
        #expect(bench.fetches.count == 2)
        #expect(bench.fetches[0].stops == 1)
        #expect(bench.fetches.last?.segment == nil)
        #expect(bench.session.status == .playing)
        bench.session.stop()
    }

    /// Sem espaço, a busca para na hora; o que já chegou toca, e só depois vem a direta.
    @Test func fullSegmentStopsFetchAtOnce() async throws {
        let bench = Bench()
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.fetches[0].deliver(FakeStream.gops(0, 40))
        bench.fetches[0].segment?.stopForSpace()
        bench.freeMB = 100
        bench.fetches[0].deliver(FakeStream.gops(41, 42))
        #expect(bench.fetches[0].stops == 1)
        #expect(bench.fetches.count == 1)
        // O que a busca parada ainda disser não encerra o vídeo nem vira erro.
        bench.fetches[0].end("parada")
        #expect(bench.session.status == .playing)
        // Salto para dentro do que ficou guardado: toca dali, sem busca, e segue direto no fim.
        bench.session.seek(to: 10)
        try await Task.sleep(for: .milliseconds(30))
        #expect(bench.fetches.count == 1)
        #expect(bench.session.status == .playing)
        try await wait { bench.fetches.count == 2 }
        #expect(bench.fetches.count == 2)
        #expect(bench.fetches.last?.segment == nil)
        #expect(bench.session.status == .playing)
        bench.session.stop()
    }

    @Test func fullSegmentWhilePausedStaysQuiet() async throws {
        let bench = Bench()
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.fetches[0].deliver(FakeStream.gops(0, 5))
        bench.session.togglePause()
        bench.fetches[0].segment?.stopForSpace()
        bench.fetches[0].deliver(FakeStream.gops(6, 7))
        try await Task.sleep(for: .milliseconds(100))
        #expect(bench.fetches[0].stops == 1)
        #expect(bench.fetches.count == 1)
        #expect(bench.session.status == .paused)
        bench.session.stop()
    }

    @Test func failedResumeStartsNewSegment() async throws {
        let bench = Bench()
        let old = bench.cached(FakeStream.gops(0, 3), state: .stopped)
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.fetches[0].deliver(FakeStream.gops(8, 9))
        try await wait { bench.fetches.count == 2 }
        #expect(bench.fetches[0].stops == 1)
        #expect(bench.fetches[1].segment !== old)
        #expect(bench.fetches[1].starts.first?.resuming != true)
        bench.fetches[1].deliver(FakeStream.gops(3, 20))
        try await wait { bench.session.bufferedEnd == 20 }
        #expect(bench.session.bufferedEnd == 20)
        #expect(bench.session.status == .playing)
        bench.session.stop()
    }

    @Test func stopAbandonsPendingSeek() async throws {
        let bench = Bench()
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.session.seek(to: 40)
        bench.session.stop()
        try await Task.sleep(for: .milliseconds(50))
        #expect(bench.fetches.count == 1)
        #expect(bench.session.status == .idle)
    }

    @Test func resumeNeverAsksBeforeBeginning() async {
        let bench = Bench()
        _ = bench.cached(FakeStream.gops(0, 3), state: .stopped)
        await bench.session.play(recording(0, 60), camera: bench.camera)
        #expect(bench.fetches[0].starts.first?.from == FakeStream.time(0))
        bench.session.stop()
    }

    @Test func replacementAsksBeforeLastKey() async throws {
        let bench = Bench()
        _ = bench.cached(FakeStream.gops(0, 30), state: .stopped)
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.fetches[0].onResumeFailed?()
        try await wait { bench.fetches.last?.starts.isEmpty == false }
        #expect(bench.fetches.count == 2)
        #expect(bench.fetches.last?.starts.first?.from == FakeStream.time(23))
        #expect(bench.fetches.last?.starts.first?.resuming == false)
        bench.session.stop()
    }

    /// Fetch de verdade, sem rede: os bytes e o fim entram por onde a conexão os entregaria.
    private func resumingFetch(_ bench: Bench, end: Int) -> (RecordingFetch, CachedSegment, Outcome) {
        let segment = bench.cached(FakeStream.gops(0, 3), state: .stopped)
        #expect(segment.claim())
        let fetch = RecordingFetch(recording: recording(0, end), camera: bench.camera, segment: segment)
        let outcome = Outcome()
        fetch.onEnd = { outcome.ends.append($0?.localizedDescription) }
        fetch.onResumeFailed = { outcome.failedResumes += 1 }
        fetch.gate.setResuming(true)
        return (fetch, segment, outcome)
    }

    @Test func cleanEndWithoutSpliceFailsResume() {
        let bench = Bench()
        let (fetch, segment, outcome) = resumingFetch(bench, end: 60)
        fetch.receive(FakeStream.delta())
        fetch.streamDidEnd(clean: true, failure: nil)
        #expect(outcome.failedResumes == 1)
        #expect(outcome.ends.isEmpty)
        #expect(segment.claim())
        #expect(segment.read(at: 0, count: 100_000) == FakeStream.gops(0, 3))
    }

    @Test func dropNearEndWithoutSpliceFailsResume() {
        let bench = Bench()
        let (fetch, segment, outcome) = resumingFetch(bench, end: 10)
        fetch.receive(FakeStream.gops(1, 2))
        fetch.streamDidEnd(clean: false, failure: FetchFailure("caiu"))
        #expect(outcome.failedResumes == 1)
        #expect(outcome.ends.isEmpty)
        #expect(segment.claim())
    }

    /// O último quadro-chave guardado não conta como recebido agora.
    @Test func errorWithoutSpliceIsStillAnError() {
        let bench = Bench()
        let (fetch, _, outcome) = resumingFetch(bench, end: 10)
        fetch.receive(FakeStream.delta())
        fetch.streamDidEnd(clean: false, failure: FetchFailure("caiu"))
        #expect(outcome.failedResumes == 0)
        #expect(outcome.ends == ["caiu"])
    }

    @Test func cleanEndAfterSpliceEnds() {
        let bench = Bench()
        let (fetch, segment, outcome) = resumingFetch(bench, end: 60)
        fetch.receive(FakeStream.gops(3, 6))
        fetch.streamDidEnd(clean: true, failure: nil)
        #expect(outcome.failedResumes == 0)
        #expect(outcome.ends == [nil])
        #expect(segment.state == .ended)
    }

    /// O trecho novo começa antes do fim do antigo (no meio de um quadro): nada se repete nem falta.
    @Test func replacementSplicesFramesExactly() async throws {
        let bench = Bench()
        let (stream, keys) = try await bench.video(seconds: 8)
        let reference = try await Bench.frames(of: stream, seconds: 8)
        #expect(reference.count > 100)
        let key = PlaybackCache.key(recording(0, 8), bench.camera)
        let old = bench.cache.begin(key)!
        old.append(stream.prefix((keys[5] + keys[6]) / 2))
        old.finish(.stopped, recordingEnd: FakeStream.time(5))
        let shown = bench.watch()
        bench.session.setSpeed(16)
        await bench.session.play(recording(0, 8), camera: bench.camera)
        bench.fetches[0].onResumeFailed?()
        try await wait { bench.fetches.count == 2 }
        bench.fetches[1].deliver(stream.subdata(in: keys[1] + 30 ..< keys[4] + 40))
        try await Task.sleep(for: .milliseconds(200))
        bench.fetches[1].deliver(stream.subdata(in: keys[4] + 40 ..< stream.count))
        bench.fetches[1].end(nil)
        try await wait { bench.session.status == .finished }
        #expect(bench.session.status == .finished)
        #expect(shown.frames == reference)
        bench.session.stop()
    }

    @Test func replacementThatNeverPassesEndsWithoutRepeating() async throws {
        let bench = Bench()
        let (stream, keys) = try await bench.video(seconds: 8)
        let reference = try await Bench.frames(of: stream, seconds: 8)
        let key = PlaybackCache.key(recording(0, 8), bench.camera)
        let old = bench.cache.begin(key)!
        old.append(stream.prefix(keys[6]))
        old.finish(.stopped, recordingEnd: FakeStream.time(5))
        let shown = bench.watch()
        bench.session.setSpeed(16)
        await bench.session.play(recording(0, 8), camera: bench.camera)
        bench.fetches[0].onResumeFailed?()
        try await wait { bench.fetches.count == 2 }
        bench.fetches[1].deliver(stream.subdata(in: keys[1] + 30 ..< keys[4] + 40))
        try await Task.sleep(for: .milliseconds(200))
        #expect(bench.session.status == .playing)
        bench.fetches[1].end(nil)
        try await wait { bench.session.status == .finished }
        #expect(bench.session.status == .finished)
        #expect(shown.frames.count > 60)
        #expect(shown.frames == Array(reference.prefix(shown.frames.count)))
        bench.session.stop()
    }

    /// O trecho novo encheu antes de passar do antigo: o resto vem direto, não é o fim.
    @Test func fullReplacementBeforePassingGoesDirect() async throws {
        let bench = Bench()
        _ = bench.cached(FakeStream.gops(0, 30), state: .stopped)
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.fetches[0].onResumeFailed?()
        try await wait { bench.fetches.count == 2 }
        bench.fetches[1].deliver(FakeStream.gops(23, 26))
        bench.fetches[1].segment?.stopForSpace()
        bench.freeMB = 100
        bench.fetches[1].deliver(FakeStream.gops(27, 27))
        try await wait { bench.fetches.count == 3 }
        #expect(bench.fetches.count == 3)
        #expect(bench.fetches.last?.segment == nil)
        #expect(bench.session.status == .playing)
        bench.session.stop()
    }

    // MARK: - Salto para o último GOP

    /// `direct`: sem espaço no cache.
    @Test(arguments: [false, true])
    func seekWithoutKeyRetriesOnceEarlier(direct: Bool) async throws {
        let bench = Bench()
        if direct { bench.freeMB = 100 }
        await bench.session.play(recording(0, 60), camera: bench.camera, from: FakeStream.time(40))
        bench.fetches[0].deliver(FakeStream.delta())
        bench.fetches[0].end(nil)
        try await wait { bench.fetches.count == 2 && bench.fetches.last?.starts.isEmpty == false }
        #expect(bench.fetches.count == 2)
        #expect(bench.fetches.last?.starts.first?.from == FakeStream.time(33))
        #expect(bench.fetches.last?.starts.first?.resuming == false)
        #expect((bench.fetches.last?.segment == nil) == direct)
        #expect(bench.session.status == .playing)
        #expect(bench.session.waiting)
        #expect(bench.session.clock == FakeStream.time(40))
        bench.fetches.last?.deliver(FakeStream.delta())
        bench.fetches.last?.end(nil)
        try await wait { bench.session.status != .playing }
        #expect(bench.fetches.count == 2)
        #expect(bench.session.status == .failed("O equipamento não enviou vídeo para este arquivo."))
        bench.session.stop()
    }

    @Test func stopBeforeRetryFetchesNothing() async throws {
        let bench = Bench()
        await bench.session.play(recording(0, 60), camera: bench.camera, from: FakeStream.time(40))
        bench.fetches[0].end(nil)
        bench.session.stop()
        try await Task.sleep(for: .milliseconds(50))
        #expect(bench.fetches.dropFirst().allSatisfy { $0.starts.isEmpty })
        #expect(bench.session.status == .idle)
    }

    @Test func pausedRetryStaysPaused() async throws {
        let bench = Bench()
        await bench.session.play(recording(0, 60), camera: bench.camera, from: FakeStream.time(40))
        bench.session.togglePause()
        bench.fetches[0].end(nil)
        try await wait { bench.fetches.count == 2 }
        #expect(bench.fetches.count == 2)
        #expect(bench.session.status == .paused)
        bench.session.stop()
    }

    @Test func noRetryWithErrorOrFromBeginning() async throws {
        let bench = Bench()
        await bench.session.play(recording(0, 60), camera: bench.camera, from: FakeStream.time(40))
        bench.fetches[0].end("sem resposta")
        #expect(bench.fetches.count == 1)
        #expect(bench.session.status == .failed("sem resposta"))
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.fetches[1].end(nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(bench.fetches.count == 2)
        bench.session.stop()
    }

    @Test func retriedSeekPlaysFromKeyBeforeTarget() async throws {
        let bench = Bench()
        let (stream, keys) = try await bench.video(seconds: 12)
        let reference = try await Bench.frames(of: stream, seconds: 12)
        let shown = bench.watch()
        bench.session.setSpeed(16)
        await bench.session.play(recording(0, 12), camera: bench.camera,
                                 from: FakeStream.time(10).addingTimeInterval(0.5))
        bench.fetches[0].end(nil)
        try await wait { bench.fetches.count == 2 && bench.fetches.last?.starts.isEmpty == false }
        #expect(bench.fetches.last?.starts.first?.from == FakeStream.time(3).addingTimeInterval(0.5))
        bench.fetches.last?.deliver(stream.subdata(in: keys[3] ..< stream.count))
        bench.fetches.last?.end(nil)
        try await wait { bench.session.status == .finished }
        #expect(bench.session.status == .finished)
        // 15 quadros por segundo: os dois últimos segundos.
        #expect(shown.frames == Array(reference.suffix(30)))
        bench.session.stop()
    }

    // MARK: - Equipamento que para de mandar

    private let stalled = PlaybackSession.Status.failed("O equipamento parou de enviar. Toque o vídeo de novo.")

    private func stallBench() -> Bench {
        let bench = Bench()
        bench.stallAfter = 0.2
        bench.connectAfter = 0.2
        return bench
    }

    @Test func silenceRestartsAtCurrentPoint() async throws {
        let bench = stallBench()
        await bench.session.play(recording(0, 60), camera: bench.camera, from: FakeStream.time(20))
        try await wait { bench.fetches.count == 2 && bench.fetches.last?.starts.isEmpty == false }
        #expect(bench.fetches.count == 2)
        #expect(bench.fetches.first?.stops == 1)
        #expect(bench.fetches.last?.starts.first?.from == FakeStream.time(20))
        #expect(bench.session.clock == FakeStream.time(20))
        #expect(bench.session.status == .playing)
        bench.session.stop()
    }

    /// Conectando (login, resposta do equipamento) o limite é o maior.
    @Test func fetchWithNoByteWaitsForTheLongerLimit() async throws {
        let bench = stallBench()
        bench.connectAfter = 1.5
        await bench.session.play(recording(0, 60), camera: bench.camera)
        try await Task.sleep(for: .milliseconds(700))
        #expect(bench.fetches.count == 1)
        try await wait { bench.fetches.count == 2 }
        #expect(bench.fetches.count == 2)
        bench.session.stop()
    }

    /// Depois do primeiro byte vale o menor, e cada busca nova recomeça sem ter recebido nada.
    @Test func fetchThatReceivedAndStoppedUsesTheShorterLimit() async throws {
        let bench = stallBench()
        bench.connectAfter = 60
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.fetches[0].deliver(FakeStream.delta())
        try await wait { bench.fetches.count == 2 }
        #expect(bench.fetches.count == 2)
        try await Task.sleep(for: .milliseconds(700))
        #expect(bench.fetches.count == 2)
        bench.session.stop()
    }

    @Test func silenceFromBeginningStartsOver() async throws {
        let bench = stallBench()
        await bench.session.play(recording(0, 60), camera: bench.camera)
        try await wait { bench.fetches.count == 2 && bench.fetches.last?.starts.isEmpty == false }
        #expect(bench.fetches.count == 2)
        #expect(bench.fetches.last?.starts.first?.from == FakeStream.time(0))
        bench.session.stop()
    }

    @Test func arrivingDataDoesNotRestart() async throws {
        // Limite folgado: na suíte completa os testes de desenho seguram a thread principal por mais de 0,2 s.
        // O total (3 s) passa do limite, então só não recomeça se cada quadro zerar a contagem.
        let bench = Bench()
        bench.stallAfter = 2
        await bench.session.play(recording(0, 60), camera: bench.camera)
        for _ in 0 ..< 12 {
            bench.fetches[0].deliver(FakeStream.delta())
            try await Task.sleep(for: .milliseconds(250))
        }
        #expect(bench.fetches.count == 1)
        bench.session.stop()
    }

    @Test func thirdSilenceFailsAndUserPlayStartsOver() async throws {
        let bench = stallBench()
        await bench.session.play(recording(0, 60), camera: bench.camera)
        try await wait { bench.session.status == stalled }
        #expect(bench.session.status == stalled)
        #expect(bench.fetches.count == 3)
        #expect(bench.fetches.allSatisfy { $0.stops == 1 })
        await bench.session.play(recording(0, 60), camera: bench.camera)
        try await wait { bench.session.status == stalled }
        #expect(bench.fetches.count == 6)
    }

    @Test func pausedDoesNotRestart() async throws {
        let bench = stallBench()
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.session.togglePause()
        try await Task.sleep(for: .milliseconds(500))
        #expect(bench.fetches.count == 1)
        bench.session.togglePause()
        try await wait { bench.fetches.count == 2 }
        #expect(bench.fetches.count == 2)
        bench.session.stop()
    }

    @Test func stopBeforeRestartFetchesNothing() async throws {
        let bench = stallBench()
        await bench.session.play(recording(0, 60), camera: bench.camera)
        bench.session.stop()
        try await Task.sleep(for: .milliseconds(500))
        #expect(bench.fetches.count == 1)
        #expect(bench.session.status == .idle)
    }

    @Test func newFrameClearsTheCount() async throws {
        let bench = stallBench()
        let (stream, keys) = try await bench.video(seconds: 8)
        bench.session.setSpeed(16)
        await bench.session.play(recording(0, 8), camera: bench.camera)
        try await wait { bench.fetches.count == 2 }
        try #require(bench.fetches.count == 2)
        bench.fetches[1].deliver(stream.prefix(keys[4]))
        try await wait { bench.session.status == stalled }
        #expect(bench.session.status == stalled)
        #expect(bench.fetches.count == 4)
    }

    /// Rever o que já estava guardado não é quadro novo: senão nunca falharia.
    @Test func replayingCachedFramesDoesNotClearTheCount() async throws {
        let bench = stallBench()
        let (stream, keys) = try await bench.video(seconds: 8)
        let old = bench.cache.begin(PlaybackCache.key(recording(0, 8), bench.camera))!
        old.append(stream.prefix(keys[4]))
        old.finish(.stopped, recordingEnd: FakeStream.time(3))
        let shown = bench.watch()
        bench.session.setSpeed(16)
        await bench.session.play(recording(0, 8), camera: bench.camera)
        try await wait { bench.session.status == stalled }
        #expect(!shown.frames.isEmpty)
        #expect(bench.session.status == stalled)
        #expect(bench.fetches.count == 3)
    }

    /// O trecho de hoje que continua gravando: toca a parte nova a partir do fim antigo, sem voltar ao início.
    @Test func grownRecordingContinues() async throws {
        let bench = Bench()
        _ = bench.cached(FakeStream.gops(0, 60), state: .ended)
        await bench.session.play(recording(0, 90), camera: bench.camera, from: FakeStream.time(60))
        #expect(bench.fetches.count == 1)
        #expect(bench.fetches.first?.starts.first?.resuming == true)
        #expect(bench.fetches.first?.starts.first?.from == FakeStream.time(53))
        #expect(bench.session.clock == FakeStream.time(60))
        #expect(!bench.session.wholeReceived)
        // Sem resposta nova, não dá o fim por terminado.
        try await Task.sleep(for: .milliseconds(100))
        #expect(bench.session.status == .playing)
        bench.fetches.first?.deliver(FakeStream.gops(60, 90))
        try await wait { bench.session.bufferedEnd == 90 }
        #expect(bench.session.bufferedEnd == 90)
        #expect((bench.session.clock ?? .distantPast) >= FakeStream.time(60))
        bench.session.stop()
    }

    /// Pausado: o salto mostra a imagem do ponto e continua pausado, e os quadros andam um a um nos dois sentidos,
    /// também de um quadro-chave para o trecho anterior.
    @Test func pausedSeekAndFrameSteps() async throws {
        let bench = Bench()
        let (stream, _) = try await bench.video(seconds: 6)
        let segment = bench.cache.begin(PlaybackCache.key(recording(0, 6), bench.camera))!
        segment.append(stream)
        segment.finish(.ended, recordingEnd: FakeStream.time(6))
        let shown = bench.watch()
        await bench.session.play(recording(0, 6), camera: bench.camera)
        try await wait { !shown.frames.isEmpty }
        bench.session.togglePause()

        bench.session.seek(to: 4.5)
        try await wait { bench.session.position > 4 && bench.session.position < 4.5 && !bench.session.waiting }
        #expect(bench.session.status == .paused)
        #expect(abs(bench.session.position - 4.47) < 0.07)

        // Para a frente e de volta: a mesma imagem.
        let start = bench.session.position
        let image = shown.visible.last
        bench.session.step(forward: true)
        try await wait { bench.session.position > start }
        #expect(abs(bench.session.position - start - 1.0 / 15) < 0.01)
        #expect(shown.visible.last != image)
        bench.session.step(forward: false)
        #expect(abs(bench.session.position - start) < 0.01)
        #expect(shown.visible.last == image)

        // Um passo para trás por vez, por mais de um segundo de vídeo.
        for _ in 0 ..< 20 {
            let before = bench.session.position
            bench.session.step(forward: false)
            try await wait { bench.session.position < before - 0.03 && !bench.session.waiting }
            #expect(abs(before - bench.session.position - 1.0 / 15) < 0.02)
        }
        #expect(bench.session.status == .paused)

        // E volta a tocar dali.
        let resumed = bench.session.position
        bench.session.togglePause()
        try await wait { bench.session.position > resumed + 0.2 }
        #expect(bench.session.status == .playing)
        #expect(bench.fetches.isEmpty)
        bench.session.stop()
    }

    /// Quadros H.264 de verdade: toca do cache até o fim e monta o MP4 sem busca nenhuma.
    @Test func playsAndExportsRealStream() async throws {
        let bench = Bench()
        try FileManager.default.createDirectory(at: bench.root, withIntermediateDirectories: true)
        let stream = try await FakeStream.video(in: bench.root, seconds: 3)
        let segment = bench.cache.begin(bench.key)!
        segment.append(stream)
        segment.finish(.ended, recordingEnd: FakeStream.time(3))
        bench.session.setSpeed(16)
        await bench.session.play(recording(0, 3), camera: bench.camera)
        try await wait { bench.session.status == .finished }
        #expect(bench.session.status == .finished)
        #expect(bench.session.videoSize == CGSize(width: 320, height: 240))
        #expect(bench.fetches.isEmpty)

        let url = bench.root.appendingPathComponent("saida.mp4")
        let export = CacheExport(segments: [segment], url: url, begin: FakeStream.time(0))
        let error: DownloadFailure? = await withCheckedContinuation { done in
            export.start(progress: { _ in }, completion: { done.resume(returning: $0) })
        }
        #expect(error == nil)
        let length = try await AVURLAsset(url: url).load(.duration)
        #expect(length.seconds > 0.5)
        #expect(export.times.points.first == .init(file: 0, real: 0))
    }
}
