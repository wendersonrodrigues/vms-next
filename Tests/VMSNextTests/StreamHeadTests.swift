import Foundation
import Testing
@testable import VMSNext

private let recording = Recording(fileName: "/a[R].h264", begin: FakeStream.time(0), end: FakeStream.time(60),
                                  sizeKB: 1, channel: 0)

/// O começo de um quadro-chave de outro vídeo: o cabeçalho promete 440 KB e só vêm 32 KB.
private let leftover: Data = {
    var data = FakeStream.key(FakeStream.time(-3600), size: 32_768)
    data.replaceSubrange(12 ..< 16, with: [0xC0, 0xB6, 0x06, 0x00])
    return data
}()

private func filtered(_ data: Data, every n: Int) -> Data {
    var head = StreamHead(recording)
    return FakeStream.split(data, every: n).reduce(into: Data()) { $0 += head.filter($1) }
}

struct StreamHeadTests {
    @Test(arguments: [1, 7, 16, 1000, 1_000_000])
    func dropsLeftoverOfOtherVideo(chunk: Int) {
        let good = FakeStream.gops(0, 5)
        #expect(filtered(leftover + good, every: chunk) == good)
    }

    @Test func startsAtFirstKeyWhenStreamBeginsMidFrame() {
        let whole = FakeStream.gops(0, 5)
        var index = CacheIndex()
        index.scan(whole)
        #expect(filtered(Data(whole.dropFirst(index.keys[1].offset + 30)), every: 11)
            == Data(whole.dropFirst(index.keys[2].offset)))
    }

    @Test func rightStreamPassesUntouched() {
        // A janela só vale para o primeiro quadro-chave: depois dele passa tudo.
        let stream = FakeStream.gops(0, 3) + leftover + FakeStream.noise
        #expect(filtered(stream, every: 13) == stream)
    }

    @Test func acceptsKeyJustOutsideTheRecording() {
        for second in [-15, 75] {
            #expect(filtered(FakeStream.key(FakeStream.time(second)), every: 5) == FakeStream.key(FakeStream.time(second)))
        }
        for second in [-16, 76] {
            #expect(filtered(FakeStream.key(FakeStream.time(second)), every: 5).isEmpty)
        }
    }

    /// Datas estranhas não podem impedir de assistir.
    @Test func givesUpAfterFourMegabytes() {
        var head = StreamHead(recording)
        let strange = FakeStream.key(FakeStream.time(-3600), size: 65_536)
        for _ in 0 ..< 63 { #expect(head.filter(strange).isEmpty) }
        _ = head.filter(strange)
        #expect(head.filter(strange) == strange)
        #expect(head.filter(Data([1, 2, 3])) == Data([1, 2, 3]))
    }

    @MainActor
    private func fetch(_ segment: CachedSegment?, deliver: (@MainActor (Data) -> Void)? = nil) -> RecordingFetch {
        RecordingFetch(recording: recording, camera: Camera(name: "Teste", host: "192.0.2.10"),
                       segment: segment, deliver: deliver)
    }

    @MainActor
    private func segment(in folder: URL) -> CachedSegment {
        PlaybackCache(folder: folder, limitMB: { 1000 }, freeMB: { 100_000 }, reserveMB: { 5000 }).begin("a")!
    }

    @MainActor
    @Test func leftoverDoesNotEnterTheCache() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vmsnext-head-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let cached = segment(in: folder)
        let fetch = fetch(cached)
        fetch.receive(leftover)
        fetch.receive(FakeStream.gops(0, 3))
        #expect(cached.read(at: 0, count: 100_000) == FakeStream.gops(0, 3))
    }

    @MainActor
    @Test func resumeSplicesAfterLeftover() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vmsnext-head-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let cached = segment(in: folder)
        cached.append(FakeStream.gops(0, 3))
        cached.finish(.stopped, recordingEnd: FakeStream.time(3))
        #expect(cached.claim())
        let fetch = fetch(cached)
        fetch.gate.setResuming(true)
        fetch.receive(leftover)
        fetch.receive(FakeStream.gops(2, 6))
        #expect(cached.read(at: 0, count: 100_000) == FakeStream.gops(0, 6))
    }

    /// No caminho direto também; o pedaço jogado fora ainda conta como recebido (proteção contra o silêncio).
    @MainActor
    @Test func directPathIsFilteredAndStillReportsProgress() async throws {
        var delivered = Data()
        var progress = 0
        let fetch = fetch(nil) { delivered += $0 }
        fetch.onProgress = { progress += 1 }
        fetch.receive(leftover)
        fetch.receive(FakeStream.gops(0, 1))
        for _ in 0 ..< 200 where progress < 2 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(progress == 2)
        #expect(delivered == FakeStream.gops(0, 1))
    }
}
