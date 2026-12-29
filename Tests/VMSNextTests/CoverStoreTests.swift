import AppKit
import AVFoundation
import Foundation
import Testing
@testable import VMSNext

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("vmsnext-covers-\(UUID().uuidString)", isDirectory: true)
}

/// Capas em disco: tudo numa pasta temporária própria.
struct CoverStoreTests {
    private func pause() { Thread.sleep(forTimeInterval: 0.02) }

    @Test func trimsLeastUsed() {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CoverStore(folder: folder, limitBytes: 250)
        let jpeg = Data(repeating: 1, count: 100)
        store.save(jpeg, key: "a")
        pause()
        store.save(jpeg, key: "b")
        pause()
        #expect(store.data("a") != nil)
        pause()
        store.save(jpeg, key: "c")
        #expect(store.data("a") != nil)
        #expect(store.data("b") == nil)
        #expect(store.data("c") != nil)
    }

    @Test func hasDoesNotCountAsUse() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CoverStore(folder: folder)
        #expect(!store.has("a"))
        store.save(Data([1]), key: "a")
        let file = try #require(try FileManager.default.contentsOfDirectory(atPath: folder.path).first)
        let path = folder.appendingPathComponent(file).path
        let before = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: before], ofItemAtPath: path)
        #expect(store.has("a"))
        #expect(try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date == before)
    }

    @Test func survivesReopen() {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(CoverStore(folder: folder).data("a|1") == nil)
        // Só a primeira gravação cria a pasta.
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        CoverStore(folder: folder).save(Data([1, 2, 3]), key: "a|1")
        #expect(CoverStore(folder: folder).data("a|1") == Data([1, 2, 3]))
    }

    @Test func keyIsSafeFileName() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CoverStore(folder: folder)
        // O disco do Mac não diferencia maiúsculas: nem assim duas chaves podem cair no mesmo arquivo.
        let keys = ["AB|1", "ab|1", "AB_1", "AB%7C1", "AB|1|s1", "AB|1|jpg", "../x"]
        for (index, key) in keys.enumerated() { store.save(Data([UInt8(index)]), key: key) }
        for (index, key) in keys.enumerated() { #expect(store.data(key) == Data([UInt8(index)])) }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(Set(names.map { $0.lowercased() }).count == keys.count)
        #expect(names.allSatisfy { name in name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-%.".contains($0)) } })
    }
}

/// Capas e prévias: cache, MP4 e disco em pasta temporária, sem equipamento.
@MainActor
private final class Bench {
    let root = temporaryFolder()
    var saved: [String: String] = [:]
    lazy var store = CoverStore(folder: root.appendingPathComponent("capas", isDirectory: true))
    lazy var cache = PlaybackCache(folder: root.appendingPathComponent("sessao", isDirectory: true),
                                   limitMB: { 1000 }, freeMB: { 100_000 }, reserveMB: { 5000 })
    lazy var previews = RecordingPreviews(store: store, cache: cache) { [unowned self] in saved[$0] }
    let camera = Camera(name: "Teste", host: "192.0.2.10")
    let recording = Recording(fileName: "/a[R].h264", begin: FakeStream.time(0), end: FakeStream.time(4),
                              sizeKB: 1, channel: 0)

    var key: String { PlaybackCache.key(recording, camera) }

    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func fillCache() async throws -> CachedSegment {
        let data = try await FakeStream.video(in: root, seconds: 4)
        let segment = try #require(cache.begin(key))
        segment.append(data)
        segment.finish(.ended, recordingEnd: recording.end)
        return segment
    }

    func waitCover() async throws -> NSImage? {
        for _ in 0 ..< 500 {
            if let image = previews.cover(of: recording, camera: camera) { return image }
            try await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }
}

private func isFrame(_ picture: RecordingPreviews.Picture?) -> Bool {
    if case .frame = picture { true } else { false }
}

private func isCover(_ picture: RecordingPreviews.Picture?) -> Bool {
    if case .cover = picture { true } else { false }
}

@MainActor
struct RecordingPreviewsTests {
    @Test func decodesOneKeyframe() async throws {
        let bench = try Bench()
        let segment = try await bench.fillCache()
        let data = try #require(segment.keyframe(at: FakeStream.time(2)))
        let sample = try #require(KeyframeImage.sample(from: data))
        let jpeg = try #require(await KeyframeImage.jpeg(from: sample, maxPixels: 160))
        let image = try #require(NSBitmapImageRep(data: jpeg))
        #expect(image.pixelsWide == 160)
        #expect(image.pixelsHigh == 120)
    }

    @Test func previewFromCacheThenCoverOutside() async throws {
        let bench = try Bench()
        try await bench.fillCache()
        #expect(isFrame(await bench.previews.preview(of: bench.recording, camera: bench.camera, at: FakeStream.time(2))))
        #expect(isFrame(bench.previews.remembered(bench.recording, camera: bench.camera, at: FakeStream.time(2))))

        // Outra gravação, sem cache nem MP4: nada até haver capa.
        let other = Recording(fileName: "/b[R].h264", begin: FakeStream.time(100), end: FakeStream.time(160),
                              sizeKB: 1, channel: 0)
        #expect(await bench.previews.preview(of: other, camera: bench.camera, at: FakeStream.time(120)) == nil)
        bench.store.save(try #require(bench.store.data(bench.key) ?? jpeg()), key: PlaybackCache.key(other, bench.camera))
        let second = RecordingPreviews(store: bench.store, cache: bench.cache) { _ in nil }
        #expect(isCover(await second.preview(of: other, camera: bench.camera, at: FakeStream.time(120))))
    }

    /// Miniatura dos Arquivos: a capa cresce no balão na hora, mesmo sem o vídeo no Mac.
    @Test func bubbleShowsTheCoverAtOnce() async throws {
        let bench = try Bench()
        let bubble = PreviewBubble(previews: bench.previews)
        let cover = NSImage(size: NSSize(width: 16, height: 9))
        bubble.show(at: .zero, time: bench.recording.begin, recording: bench.recording, camera: bench.camera, cover: cover)
        #expect(bubble.shown?.picture == .cover(cover))
        #expect(bubble.shown?.time == bench.recording.begin)

        // Outra miniatura avisou primeiro: a antiga, ao sair, não apaga o balão dela.
        bubble.hide("outro vídeo")
        #expect(bubble.shown != nil)
        bubble.hide(bench.recording.id)
        #expect(bubble.shown == nil)
    }

    @Test func coverFromShownFrameIsSavedOnce() async throws {
        let bench = try Bench()
        let segment = try await bench.fillCache()
        #expect(bench.previews.cover(of: bench.recording, camera: bench.camera) == nil)
        let data = try #require(segment.keyframe(at: FakeStream.time(0)))
        bench.previews.videoShowed(try #require(KeyframeImage.sample(from: data)), recording: bench.recording,
                                   camera: bench.camera)
        #expect(try await bench.waitCover() != nil)
        #expect(bench.store.data(bench.key) != nil)
    }

    @Test func previewAndCoverFromDownloadedFile() async throws {
        let bench = try Bench()
        // Sem o MP4 ainda: a capa não existe, e passa a existir quando o download termina.
        #expect(bench.previews.cover(of: bench.recording, camera: bench.camera) == nil)
        try await Task.sleep(for: .milliseconds(100))
        _ = try await FakeStream.video(in: bench.root, seconds: 4)
        let names = try FileManager.default.contentsOfDirectory(atPath: bench.root.path)
        let video = try #require(names.first { $0.hasSuffix(".mp4") })
        bench.saved[bench.key] = bench.root.appendingPathComponent(video).path
        #expect(try await bench.waitCover() != nil)
        #expect(bench.store.data(bench.key) != nil)
        #expect(isFrame(await bench.previews.preview(of: bench.recording, camera: bench.camera, at: FakeStream.time(3))))
    }

    @Test func peekDoesNotCountAsUse() throws {
        let bench = try Bench()
        var limit = 100
        let cache = PlaybackCache(folder: bench.root.appendingPathComponent("outra", isDirectory: true),
                                  limitMB: { limit }, freeMB: { 100_000 }, reserveMB: { 5000 })
        for key in ["velho", "novo"] {
            let segment = try #require(cache.begin(key))
            segment.append(FakeStream.gops(0, 3, size: 600_000))
            segment.finish(.ended, recordingEnd: FakeStream.time(3))
        }
        #expect(cache.peek("velho", covering: FakeStream.time(1)) != nil)
        limit = 3
        cache.trim()
        #expect(cache.peek("velho", covering: FakeStream.time(1)) == nil)
        #expect(cache.peek("novo", covering: FakeStream.time(1)) != nil)
    }

    @Test func missingLooksAtMemoryAndDisk() async throws {
        let bench = try Bench()
        let onDisk = Recording(fileName: "/b[R].h264", begin: FakeStream.time(100), end: FakeStream.time(160),
                               sizeKB: 1, channel: 0)
        let photo = Recording(fileName: "/c[R].jpg", begin: FakeStream.time(200), end: FakeStream.time(200),
                              sizeKB: 1, channel: 0)
        bench.store.save(Data([1]), key: PlaybackCache.key(onDisk, bench.camera))
        let list = [bench.recording, onDisk, photo]
        #expect(await bench.previews.missing(list, camera: bench.camera) == [bench.recording])
        // Baixado e ainda sem capa: continua faltando.
        bench.saved[bench.key] = bench.root.appendingPathComponent("nada.mp4").path
        #expect(await bench.previews.missing(list, camera: bench.camera) == [bench.recording])
    }

    @Test func savedCoverCountsAtOnce() async throws {
        let bench = try Bench()
        bench.previews.save(try #require(jpeg()), recording: bench.recording, camera: bench.camera)
        #expect(bench.previews.cover(of: bench.recording, camera: bench.camera) != nil)
        #expect(await bench.previews.missing([bench.recording], camera: bench.camera).isEmpty)
        for _ in 0 ..< 500 where !bench.store.has(bench.key) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(bench.store.has(bench.key))
    }

    @Test func badJPEGIsNotSaved() async throws {
        let bench = try Bench()
        bench.previews.save(Data([1, 2, 3]), recording: bench.recording, camera: bench.camera)
        #expect(await bench.previews.missing([bench.recording], camera: bench.camera) == [bench.recording])
        try await Task.sleep(for: .milliseconds(50))
        #expect(!bench.store.has(bench.key))
    }

    @Test func localCoverFromDiskOrLaterDownload() async throws {
        let bench = try Bench()
        #expect(await bench.previews.localCover(of: bench.recording, camera: bench.camera) == false)
        // Uma leitura sem o MP4, ainda no meio, não pode esconder o que acabou de baixar.
        let other = try Bench()
        #expect(other.previews.cover(of: other.recording, camera: other.camera) == nil)
        for side in [bench, other] {
            _ = try await FakeStream.video(in: side.root, seconds: 4)
            let names = try FileManager.default.contentsOfDirectory(atPath: side.root.path)
            let video = try #require(names.first { $0.hasSuffix(".mp4") })
            side.saved[side.key] = side.root.appendingPathComponent(video).path
            #expect(await side.previews.localCover(of: side.recording, camera: side.camera))
            #expect(side.store.has(side.key))
        }
    }

    private func jpeg() -> Data? {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 9, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        return rep?.representation(using: .jpeg, properties: [:])
    }
}

/// Qual gravação o balão mostra na linha do tempo.
@MainActor
struct HoveredRecordingTests {
    private let list = [Recording(fileName: "/a[R].h264", begin: FakeStream.time(100), end: FakeStream.time(200),
                                  sizeKB: 1, channel: 0)]

    private func name(at seconds: Int) -> String? {
        RecordingTimeline.hovered(at: FakeStream.time(seconds), in: list, kind: nil, tolerance: 5)?.fileName
    }

    @Test func onlyWhatIsUnderTheMouse() {
        #expect(name(at: 150) == "/a[R].h264")
        #expect(name(at: 203) == "/a[R].h264")
        // Um clique aqui pularia para o próximo; o balão mostra só o horário.
        #expect(name(at: 20) == nil)
        #expect(name(at: 300) == nil)
    }
}
