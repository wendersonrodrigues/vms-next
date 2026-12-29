import Foundation
import Testing
@testable import VMSNext

/// Limites e disco de mentira, mais uma pasta temporária própria.
@MainActor
private final class Bench {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("vmsnext-cache-\(UUID().uuidString)", isDirectory: true)
    var folder: URL { root.appendingPathComponent("sessao", isDirectory: true) }
    var limitMB = 1000
    var freeMB = 100_000
    var reserveMB = 5000
    lazy var cache = PlaybackCache(folder: folder, limitMB: { self.limitMB }, freeMB: { self.freeMB }, reserveMB: { self.reserveMB })

    deinit { try? FileManager.default.removeItem(at: root) }

    var files: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }

    func segment(_ key: String, _ data: Data, end: Int? = nil, state: CachedSegment.State = .stopped) -> CachedSegment {
        let segment = cache.begin(key)!
        segment.append(data)
        segment.finish(state, recordingEnd: FakeStream.time(end ?? 0))
        return segment
    }
}

/// Espera os avisos que os trechos mandaram para a principal.
@MainActor
private func settle() async {
    await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
}

private func bytes(_ segment: CachedSegment) -> Data { segment.read(at: 0, count: 50_000_000) }

/// Um GOP de cerca de `megabytes` MB.
private func big(_ megabytes: Int, at second: Int = 0) -> Data {
    FakeStream.key(FakeStream.time(second), size: megabytes * 1_048_576)
}

private func recording(_ from: Int, _ to: Int) -> Recording {
    Recording(fileName: "/a[R].h264", begin: FakeStream.time(from), end: FakeStream.time(to), sizeKB: 1, channel: 0)
}

@MainActor
struct PlaybackCacheTests {
    @Test func keepsWhatArrives() async {
        let bench = Bench()
        let data = FakeStream.gops(0, 4)
        let segment = bench.cache.begin("a")!
        #expect(segment.firstTime == nil)
        for piece in FakeStream.split(data, every: 11) { segment.append(piece) }
        #expect(segment.state == .receiving)
        #expect(bytes(segment) == data)
        #expect(segment.read(at: data.count - 3, count: 100) == data.suffix(3))
        #expect(segment.read(at: data.count + 10, count: 100).isEmpty)
        #expect(segment.firstTime == FakeStream.time(0))
        #expect(segment.lastTime == FakeStream.time(4))
        #expect(segment.offset(at: FakeStream.time(0)) == 0)
        segment.finish(.stopped, recordingEnd: FakeStream.time(60))
        segment.append(data)
        segment.finish(.ended, recordingEnd: FakeStream.time(60))
        #expect(segment.state == .stopped)
        #expect(bytes(segment) == data)
        await settle()
        #expect(bench.cache.usedMB == 1)
    }

    /// O app tem poucas centenas de descritores: só quem está recebendo fica com o arquivo aberto.
    @Test func finishedSegmentsHoldNoDescriptor() {
        let bench = Bench()
        func open() -> Int {
            let name = bench.root.lastPathComponent
            var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            return (0 ..< 4096).filter { fcntl(Int32($0), F_GETPATH, &path) == 0 && String(cString: path).contains(name) }.count
        }
        let receiving = bench.cache.begin("live")!
        #expect(open() == 1)
        let segments = (0 ..< 20).map { bench.segment("v\($0)", FakeStream.gops(0, 1)) }
        #expect(segments.allSatisfy { bytes($0) == FakeStream.gops(0, 1) })
        #expect(open() == 1)
        #expect(receiving.state == .receiving)
    }

    @Test func coversBetweenKeys() async {
        let bench = Bench()
        let short = bench.segment("a", FakeStream.gops(10, 20))
        #expect(bench.cache.segment("a", covering: FakeStream.time(8)) === short)
        #expect(bench.cache.segment("a", covering: FakeStream.time(7)) == nil)
        #expect(bench.cache.segment("a", covering: FakeStream.time(20)) === short)
        #expect(bench.cache.segment("a", covering: FakeStream.time(21)) == nil)
        #expect(bench.cache.segment("b", covering: FakeStream.time(15)) == nil)
        // Terminado, vale até o fim da gravação; entre dois que servem, o que vai mais longe.
        let ended = bench.segment("a", FakeStream.gops(15, 18), end: 40, state: .ended)
        #expect(bench.cache.segment("a", covering: FakeStream.time(17)) === ended)
        #expect(bench.cache.segment("a", covering: FakeStream.time(40)) === ended)
        #expect(bench.cache.segment("a", covering: FakeStream.time(12)) === short)
    }

    @Test func evictsOldestNotPinned() async {
        let bench = Bench()
        bench.limitMB = 30
        _ = bench.segment("a", big(9))
        await settle()
        bench.cache.pin("a")
        _ = bench.segment("b", big(9))
        _ = bench.segment("c", big(9, at: 0))
        await settle()
        _ = bench.cache.segment("b", covering: FakeStream.time(0))
        // "c" passa a ser o usado há mais tempo entre os não fixados.
        let d = bench.cache.begin("d")!
        d.append(big(9))
        await settle()
        #expect(bench.cache.segment("a", covering: FakeStream.time(0)) != nil)
        #expect(bench.cache.segment("c", covering: FakeStream.time(0)) == nil)
        #expect(bench.cache.segment("d", covering: FakeStream.time(0)) === d)
        #expect(d.state == .receiving)
        #expect(bench.cache.usedMB <= 28)
    }

    @Test func reserveStopsWriting() async {
        let bench = Bench()
        let segment = bench.cache.begin("a")!
        bench.cache.pin("a")
        segment.append(big(1))
        let before = bytes(segment)
        bench.freeMB = 100
        segment.append(big(9, at: 1))
        await settle()
        #expect(segment.state == .noSpace)
        let kept = bytes(segment)
        #expect(kept.prefix(before.count) == before)
        segment.append(big(1, at: 2))
        #expect(bytes(segment) == kept)
        segment.finish(.ended, recordingEnd: FakeStream.time(10))
        #expect(segment.state == .noSpace)
        #expect(bench.cache.begin("b") == nil)
    }

    @Test func unknownFreeSpaceDoesNotBlock() {
        let bench = Bench()
        bench.freeMB = 0
        #expect(bench.cache.begin("a") != nil)
    }

    @Test func currentAloneOverLimitStops() async {
        let bench = Bench()
        bench.limitMB = 5
        let segment = bench.cache.begin("a")!
        segment.append(big(9))
        await settle()
        #expect(segment.state == .noSpace)
        #expect(bytes(segment).count > 9_000_000)
    }

    @Test func biggerSegmentReplacesSmaller() async {
        let bench = Bench()
        let small = bench.segment("a", FakeStream.gops(2, 4))
        await settle()
        let bigger = bench.segment("a", FakeStream.gops(0, 8))
        await settle()
        #expect(bench.files.count == 1)
        #expect(bench.cache.segment("a", covering: FakeStream.time(3)) === bigger)
        // Quem já estava com o menor aberto continua lendo.
        #expect(bytes(small) == FakeStream.gops(2, 4))
    }

    @Test func separateSegmentsStay() async {
        let bench = Bench()
        _ = bench.segment("a", FakeStream.gops(0, 3))
        _ = bench.segment("a", FakeStream.gops(20, 23))
        await settle()
        #expect(bench.files.count == 2)
    }

    @Test func completeNeedsWholeRecording() async {
        let bench = Bench()
        _ = bench.segment("late", FakeStream.gops(20, 25), end: 30, state: .ended)
        #expect(bench.cache.complete("late", recording: recording(0, 30)) == nil)
        _ = bench.segment("cut", FakeStream.gops(0, 5), end: 30)
        #expect(bench.cache.complete("cut", recording: recording(0, 30)) == nil)
        let whole = bench.segment("whole", FakeStream.gops(1, 5), end: 30, state: .ended)
        #expect(bench.cache.complete("whole", recording: recording(0, 30)) === whole)
    }

    @Test func grownRecordingIsNotComplete() {
        let bench = Bench()
        let segment = bench.segment("a", FakeStream.gops(0, 5), end: 30, state: .ended)
        #expect(bench.cache.complete("a", recording: recording(0, 32)) === segment)
        #expect(bench.cache.complete("a", recording: recording(0, 33)) == nil)
    }

    @Test func resumeSplicesAtLastKey() {
        let bench = Bench()
        let whole = FakeStream.gops(0, 9)
        var reference = CacheIndex()
        reference.scan(whole)
        // Cortado no meio do GOP 5; a volta começa antes e chega em pedaços de qualquer tamanho.
        let cut = reference.keys[5].offset + 80
        let again = whole.subdata(in: reference.keys[2].offset ..< whole.count)
        for (name, n) in [("a", 1), ("b", 7), ("c", again.count)] {
            let segment = bench.segment(name, whole.prefix(cut))
            for piece in FakeStream.split(again, every: n) {
                #expect(segment.resume(with: piece))
                #expect(segment.read(at: cut + 100_000, count: 10).isEmpty)
            }
            #expect(segment.state == .receiving)
            #expect(bytes(segment) == whole)
            #expect(segment.lastTime == FakeStream.time(9))
            #expect(segment.offset(at: FakeStream.time(7)) == reference.keys[7].offset)
        }
    }

    /// Como o equipamento manda: 7 s antes e começando no meio de um quadro.
    @Test func resumeSplicesFromMidFrameBefore() {
        let bench = Bench()
        let whole = FakeStream.gops(0, 20)
        var reference = CacheIndex()
        reference.scan(whole)
        let segment = bench.segment("a", whole.prefix(reference.keys[15].offset + 80))
        let again = whole.subdata(in: reference.keys[8].offset + 30 ..< whole.count)
        for piece in FakeStream.split(again, every: 11) { #expect(segment.resume(with: piece)) }
        #expect(bytes(segment) == whole)
    }

    @Test func resumeContinuesEndedSegment() {
        let bench = Bench()
        let segment = bench.segment("a", FakeStream.gops(0, 3), end: 3, state: .ended)
        #expect(segment.resume(with: FakeStream.gops(3, 6)))
        #expect(segment.state == .receiving)
        #expect(bytes(segment) == FakeStream.gops(0, 6))
    }

    @Test func resumeMatchesSizeWithinSameSecond() {
        let bench = Bench()
        let time = FakeStream.time(0)
        let first = FakeStream.key(time, size: 30) + FakeStream.delta()
        let second = FakeStream.key(time, size: 50)
        let segment = bench.segment("a", first + second)
        #expect(segment.resume(with: first + second + FakeStream.delta()))
        #expect(bytes(segment) == first + second + FakeStream.delta())
    }

    @Test func resumeAfterGapFails() {
        let bench = Bench()
        let data = FakeStream.gops(0, 3)
        let segment = bench.segment("a", data)
        #expect(!segment.resume(with: FakeStream.gops(8, 9)))
        #expect(segment.state == .stopped)
        #expect(bytes(segment) == data)
    }

    @Test func resumeStartsOverAfterDrop() {
        let bench = Bench()
        let segment = bench.segment("a", FakeStream.gops(0, 3))
        #expect(segment.resume(with: FakeStream.gops(1, 2).dropLast(5)))
        segment.finish(.stopped, recordingEnd: FakeStream.time(3))
        #expect(segment.resume(with: FakeStream.gops(2, 5)))
        #expect(bytes(segment) == FakeStream.gops(0, 5))
    }

    @Test func clearOnLaunchEmptiesFolder() async throws {
        let bench = Bench()
        let old = bench.root.appendingPathComponent("sessao-antiga", isDirectory: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bench.folder, withIntermediateDirectories: true)
        try Data([1]).write(to: bench.folder.appendingPathComponent("velho.xm"))
        bench.cache.clearOnLaunch()
        #expect(bench.files.isEmpty)
        #expect(bench.cache.usedMB == 0)
        for _ in 0 ..< 200 where try !FileManager.default.contentsOfDirectory(atPath: bench.root.path).filter({ $0.hasPrefix("sessao") }).isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: bench.root.path).filter { $0.hasPrefix("sessao") }.isEmpty)
        #expect(bench.cache.begin("a") != nil)
    }

    @Test func clearNowKeepsPinned() async {
        let bench = Bench()
        _ = bench.segment("a", big(2))
        _ = bench.segment("b", big(3))
        await settle()
        #expect(bench.cache.usedMB == 6)
        bench.cache.pin("a")
        bench.cache.clearNow()
        #expect(bench.files.count == 1)
        #expect(bench.cache.usedMB == 3)
        #expect(bench.cache.segment("a", covering: FakeStream.time(0)) != nil)
        #expect(bench.cache.segment("b", covering: FakeStream.time(0)) == nil)
    }

    @Test func loweringLimitTrims() async {
        let bench = Bench()
        _ = bench.segment("a", big(4))
        _ = bench.segment("b", big(4))
        await settle()
        bench.limitMB = 6
        bench.cache.trim()
        #expect(bench.files.count == 1)
        #expect(bench.cache.segment("b", covering: FakeStream.time(0)) != nil)
    }

    @Test func keyMatchesDownloads() {
        let camera = Camera(name: "A", host: "192.0.2.1")
        var extra = recording(0, 10)
        extra.stream = 1
        #expect(PlaybackCache.key(extra, camera) == DownloadedRecordings.key(camera.id, extra.begin, stream: 1, photo: false))
    }
}
