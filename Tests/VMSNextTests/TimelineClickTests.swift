import Foundation
import Testing
@testable import VMSNext

/// Um trecho de 10 min e um clique no 4º minuto.
private let clip = Recording(fileName: "clip.h264", begin: FakeStream.time(0), end: FakeStream.time(600),
                             sizeKB: 1, channel: 0)
private let point = FakeStream.time(240)

/// Só anota de onde cada busca foi pedida.
private final class ClickFetch: RecordingFetching {
    var onProgress: (() -> Void)?
    var onEnd: ((Error?) -> Void)?
    var onResumeFailed: (() -> Void)?
    let bytesReceived = 0
    private(set) var starts: [Date] = []
    func start(from: Date, resuming: Bool) async { starts.append(from) }
    func pause() {}
    func resume() {}
    func stop() {}
    func stopAndWait() async {}
}

@MainActor
struct TimelineClickTests {
    @Test func firstClickStartsAtBeginning() {
        #expect(TimelineClick.start(of: clip, at: point, onMac: false, chosen: false) == clip.begin)
    }

    @Test func secondClickGoesToPoint() {
        #expect(TimelineClick.start(of: clip, at: point, onMac: false, chosen: true) == point)
    }

    @Test func onMacGoesToPoint() {
        #expect(TimelineClick.start(of: clip, at: point, onMac: true, chosen: false) == point)
    }

    @Test func cachedPointGoesToPoint() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vmsnext-click-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = PlaybackCache(folder: folder, limitMB: { 100 }, freeMB: { 100_000 }, reserveMB: { 0 })
        let segment = cache.begin("a")!
        segment.append(FakeStream.gops(0, 9))
        let browser = RecordingBrowser()
        let camera = UUID()
        let cached = { (date: Date) in cache.peek("a", covering: date) != nil }
        let start = browser.click(clip, camera: camera, at: FakeStream.time(5), onMac: cached)
        #expect(start == FakeStream.time(5))
        // Outro canal: o mesmo nome não conta como escolhido, e o ponto não guardado começa do início.
        #expect(browser.click(clip, camera: UUID(), at: point, onMac: cached) == clip.begin)
    }

    /// Folga da faixa: o clique um pouco antes do trecho começa nele, sem precisar de outro.
    @Test func clickJustBeforeStart() {
        let before = clip.begin.addingTimeInterval(-20)
        #expect(TimelineClick.start(of: clip, at: before, onMac: false, chosen: false) == clip.begin)
        #expect(TimelineClick.start(of: clip, at: before, onMac: false, chosen: true) == clip.begin)
    }

    /// Alerta, horário digitado e vídeo pausado vão ao ponto já no primeiro pedido.
    @Test func directGoesToPoint() {
        let browser = RecordingBrowser()
        #expect(browser.click(clip, camera: UUID(), at: point, direct: true, onMac: { _ in false }) == point)
    }

    /// Dois cliques antes de o primeiro vídeo abrir: abre só o segundo, no ponto.
    @Test func twoFastClicksKeepThePoint() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vmsnext-click-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = PlaybackCache(folder: folder, limitMB: { 100 }, freeMB: { 100_000 }, reserveMB: { 0 })
        var fetches: [ClickFetch] = []
        let session = PlaybackSession(surface: VideoSurface(), cache: cache) { _, _, _ in
            let fetch = ClickFetch()
            fetches.append(fetch)
            return fetch
        }
        defer { session.stop() }
        let camera = Camera(name: "Teste", host: "192.0.2.10")
        let browser = RecordingBrowser()

        let tasks = (0 ..< 2).map { _ in
            let start = browser.click(clip, camera: camera.id, at: point, onMac: { _ in false })
            return browser.openLatest { await session.play(clip, camera: camera, from: start) }
        }
        for task in tasks { await task.value }

        #expect(fetches.map(\.starts) == [[point]])
        #expect(session.clock == point)
    }
}
