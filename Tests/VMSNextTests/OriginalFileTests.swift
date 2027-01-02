import AppKit
import AVFoundation
import Foundation
import Testing
@testable import VMSNext

/// Equipamento de mentira: só conta os pedidos.
@MainActor
private final class CountedFetch: RecordingFetching {
    var onProgress: (() -> Void)?
    var onEnd: ((Error?) -> Void)?
    var onResumeFailed: (() -> Void)?
    let bytesReceived = 0
    func start(from: Date, resuming: Bool) async {}
    func pause() {}
    func resume() {}
    func stop() {}
    func stopAndWait() async {}
}

/// Um original "baixado" numa pasta temporária, com o player, o cache e os baixados só do teste.
@MainActor
private final class Bench {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("vmsnext-original-\(UUID().uuidString)", isDirectory: true)
    let camera = Camera(name: "Teste", host: "192.0.2.10")
    let recording: Recording
    let url: URL
    var limitMB = 1000
    var fetches = 0
    var notices: [String] = []
    let originals = OriginalFiles()
    lazy var cache = PlaybackCache(folder: root.appendingPathComponent("sessao", isDirectory: true),
                                   limitMB: { [unowned self] in limitMB }, freeMB: { 100_000 }, reserveMB: { 5000 })
    lazy var saved = DownloadedRecordings(fileURL: root.appendingPathComponent("baixados.json"))
    lazy var store = CoverStore(folder: root.appendingPathComponent("capas", isDirectory: true))
    let surface = VideoSurface()
    lazy var session = PlaybackSession(surface: surface, cache: cache) { [unowned self] _, _, _ in
        fetches += 1
        return CountedFetch()
    }
    lazy var player: RecordingPlayer = {
        let player = RecordingPlayer(surface: surface, session: session, downloaded: saved, cache: cache, originals: originals)
        player.onNotice = { [unowned self] in notices.append($0) }
        return player
    }()
    lazy var previews = RecordingPreviews(store: store, cache: cache, originals: originals) { [unowned self] _ in url.path }

    init(_ data: Data, seconds: Int) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        url = root.appendingPathComponent("video.h264")
        recording = Recording(fileName: "/a[R].h264", begin: FakeStream.time(0), end: FakeStream.time(seconds), sizeKB: 1, channel: 0)
        try data.write(to: url)
        saved.mark(recording, camera: camera, url: url, format: .original)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }
}

@MainActor
private func wait(_ condition: () -> Bool) async throws {
    for _ in 0 ..< 500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
}

private func isFrame(_ picture: RecordingPreviews.Picture?) -> Bool {
    if case .frame = picture { true } else { false }
}

@MainActor
struct OriginalFileTests {
    @Test func originalPlaysWithoutDevice() async throws {
        let bench = try Bench(FakeStream.gops(0, 60), seconds: 60)
        var told: [String?] = []
        var asked = 0
        bench.player.onDevice = { told.append($0) }
        bench.player.onWillUseDevice = { _ in asked += 1 }
        await bench.player.play(bench.recording, camera: bench.camera)
        #expect(bench.player.status == .playing)
        try await wait { bench.player.wholeReceived }
        #expect(bench.player.playsCopy)
        #expect(bench.player.fileMB != nil)
        // Um salto continua no arquivo.
        bench.player.seek(to: 30)
        try await wait { bench.player.status == .playing && bench.player.wholeReceived }
        #expect(bench.player.playsCopy)
        #expect(bench.fetches == 0)
        #expect(asked == 0)
        #expect(told.allSatisfy { $0 == nil })
        #expect(bench.notices.isEmpty)
        bench.player.stop()
        #expect(!bench.player.playsCopy)
        #expect(bench.exists)
    }

    /// Começa bem depois do horário do nome, e ainda assim nada vem do equipamento: os downloads não esperam por ele.
    @Test func lateStartStillNeedsNoDevice() async throws {
        let bench = try Bench(FakeStream.gops(20, 300), seconds: 300)
        var asked = 0
        bench.player.onWillUseDevice = { _ in asked += 1 }
        await bench.player.play(bench.recording, camera: bench.camera)
        #expect(bench.player.playsCopy)
        #expect(!bench.player.usesDevice)
        bench.player.seek(to: 100)
        #expect(asked == 0)
        bench.player.stop()
    }

    /// Tocar na lista Downloads abre o arquivo daquela linha, mesmo com outra cópia marcada.
    @Test func chosenFilePlaysInsteadOfTheMarkedOne() async throws {
        let bench = try Bench(FakeStream.gops(0, 60), seconds: 60)
        let other = bench.root.appendingPathComponent("outra.h264")
        try FakeStream.gops(0, 60, size: 4000).write(to: other)
        let file = PlayableFile(bench.recording, camera: bench.camera, url: other, times: nil)
        await bench.player.play(file.recording, camera: file.camera, file: file)
        let size = try #require(FileManager.default.attributesOfItem(atPath: other.path)[.size] as? Int)
        #expect(bench.player.fileMB == Double(size) / 1_000_000)
        #expect(!bench.player.playsMerged)
        #expect(bench.fetches == 0)
        bench.player.stop()
    }

    @Test func mergedFilePlaysWithoutDevice() async throws {
        let bench = try Bench(FakeStream.gops(0, 40) + FakeStream.gops(60, 100), seconds: 40)
        let second = Recording(fileName: "/b[R].h264", begin: FakeStream.time(60), end: FakeStream.time(101), sizeKB: 1, channel: 0)
        let file = try #require(PlayableFile(merged: [bench.recording, second], id: UUID(), camera: bench.camera, url: bench.url, times: nil))
        var asked = 0
        bench.player.onWillUseDevice = { _ in asked += 1 }
        await bench.player.play(file.recording, camera: file.camera, file: file)
        #expect(bench.player.playsMerged)
        #expect(bench.player.playsCopy)
        #expect(bench.player.duration > 90)
        bench.player.seek(to: 70)
        try await wait { bench.player.status == .playing && bench.player.position >= 70 }
        #expect(bench.player.position >= 70)
        #expect(bench.fetches == 0 && asked == 0)
        // Outro vídeo já não é o arquivo junto.
        await bench.player.play(bench.recording, camera: bench.camera)
        #expect(!bench.player.playsMerged)
        bench.player.stop()
    }

    /// O equipamento não tem o arquivo junto: sem abrir, avisa e para, sem pedir nada.
    @Test(arguments: ["h264", "mp4"])
    func brokenMergedFileNeverAsksTheDevice(ext: String) async throws {
        let bench = try Bench(FakeStream.gops(0, 10), seconds: 10)
        let url = bench.root.appendingPathComponent("junto.\(ext)")
        try Data(repeating: 7, count: 5000).write(to: url)
        let second = Recording(fileName: "/b[R].h264", begin: FakeStream.time(60), end: FakeStream.time(70), sizeKB: 1, channel: 0)
        let file = try #require(PlayableFile(merged: [bench.recording, second], id: UUID(), camera: bench.camera, url: url, times: nil))
        var asked = 0
        bench.player.onWillUseDevice = { _ in asked += 1 }
        await bench.player.play(file.recording, camera: file.camera, file: file)
        bench.player.togglePlay()
        try await Task.sleep(for: .milliseconds(100))
        #expect(bench.fetches == 0 && asked == 0)
        #expect(!bench.notices.isEmpty)
        #expect(bench.player.status == .idle)
    }

    /// O disco de fora saiu com o arquivo junto tocando.
    @Test func mergedFileThatStopsReadingStops() async throws {
        let bench = try Bench(FakeStream.gops(0, 60, size: 100_000), seconds: 60)
        let second = Recording(fileName: "/b[R].h264", begin: FakeStream.time(40), end: FakeStream.time(61), sizeKB: 1, channel: 0)
        let file = try #require(PlayableFile(merged: [bench.recording, second], id: UUID(), camera: bench.camera, url: bench.url, times: nil))
        await bench.player.play(file.recording, camera: file.camera, paused: true, file: file)
        try FileHandle(forWritingTo: bench.url).truncate(atOffset: 0)
        bench.player.seek(to: 50)
        try await wait { !bench.notices.isEmpty }
        #expect(bench.notices.count == 1)
        #expect(bench.fetches == 0)
        #expect(bench.player.status == .idle)
    }

    @Test func discardNeverDeletesTheUsersFile() throws {
        let data = FakeStream.gops(0, 9)
        let bench = try Bench(data, seconds: 10)
        let segment = try #require(CachedSegment(original: bench.url, recordingEnd: FakeStream.time(10)))
        #expect(segment.state == .ended)
        #expect(segment.lastTime == FakeStream.time(9))
        #expect(!segment.claim())
        segment.append(FakeStream.gops(10, 12))
        // Uma continuação cortaria o arquivo no último quadro-chave.
        #expect(!segment.resume(with: FakeStream.gops(8, 12)))
        segment.stopForSpace()
        segment.discard()
        #expect(try Data(contentsOf: bench.url) == data)
        #expect(segment.read(at: 0, count: data.count) == data)
    }

    @Test func cacheLimitIgnoresOriginals() async throws {
        let bench = try Bench(FakeStream.gops(0, 30, size: 100_000), seconds: 30)
        bench.limitMB = 1
        await bench.player.play(bench.recording, camera: bench.camera)
        #expect(bench.player.playsCopy)
        bench.cache.trim()
        bench.cache.clearNow()
        bench.cache.clearOnLaunch()
        #expect(bench.cache.usedMB == 0)
        #expect(bench.exists)
        #expect(bench.player.status == .playing)
        bench.player.stop()
    }

    @Test func coverFromOriginal() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vmsnext-fonte-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bench = try Bench(try await FakeStream.video(in: folder, seconds: 4), seconds: 4)
        #expect(await bench.previews.localCover(of: bench.recording, camera: bench.camera))
        #expect(bench.store.data(PlaybackCache.key(bench.recording, bench.camera)) != nil)
        #expect(isFrame(await bench.previews.preview(of: bench.recording, camera: bench.camera, at: FakeStream.time(3))))
        #expect(bench.exists)
    }

    @Test func brokenOriginalFallsBack() async throws {
        let bench = try Bench(Data(repeating: 7, count: 5000), seconds: 60)
        await bench.player.play(bench.recording, camera: bench.camera)
        #expect(bench.notices.count == 1)
        #expect(bench.fetches == 1)
        #expect(!bench.player.playsCopy)
        bench.player.stop()
        #expect(bench.exists)
    }

    /// Cortado no meio (uma cópia incompleta): vem do equipamento, como no MP4.
    @Test func shortOriginalFallsBack() async throws {
        let bench = try Bench(FakeStream.gops(0, 20), seconds: 60)
        await bench.player.play(bench.recording, camera: bench.camera)
        #expect(bench.fetches == 1)
        #expect(!bench.player.playsCopy)
        bench.player.stop()
    }

    /// O disco de fora saiu com o vídeo tocando: segue no equipamento, em vez de esperar para sempre.
    @Test func originalThatStopsReadingFallsBack() async throws {
        let bench = try Bench(FakeStream.gops(0, 60, size: 100_000), seconds: 60)
        await bench.player.play(bench.recording, camera: bench.camera, paused: true)
        #expect(bench.player.playsCopy)
        try FileHandle(forWritingTo: bench.url).truncate(atOffset: 0)
        bench.player.seek(to: 50)
        try await wait { bench.fetches > 0 }
        #expect(bench.fetches == 1)
        #expect(bench.notices.count == 1)
        bench.player.stop()
    }
}
