import AVFoundation
import Foundation
import Testing
@testable import VMSNext

/// O vídeo `number`: 40 s no minuto de mesmo número.
private func clip(_ number: Int, sizeKB: Int = 4) -> Recording {
    Recording(fileName: "/\(number)[R].h264", begin: FakeStream.time(number * 60), end: FakeStream.time(number * 60 + 40),
              sizeKB: sizeKB, channel: 0)
}

/// O que o equipamento manda dele.
private func stream(_ number: Int) -> Data { FakeStream.gops(number * 60, number * 60 + 40) }

@MainActor
private extension QueueBench {
    func merge(_ numbers: [Int], format: DownloadFormat = .original) -> MergeGroup {
        queue.addMerged(numbers.map { clip($0) }, camera: a, format: format)
        return queue.groups.last!
    }

    /// Entrega um vídeo inteiro no pedido de número `count`.
    func answer(_ count: Int, _ number: Int) async throws {
        let fetch = try await opened(count)
        #expect(fetch.recording.id == clip(number).id)
        fetch.deliver(stream(number))
        fetch.finish()
    }

    var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: output.path)) ?? []).sorted() }
}

@MainActor
struct MergeGroupTests {
    @Test func partsArriveInAnyOrder() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        // O do meio já foi assistido; o primeiro falha e só chega depois dos outros.
        bench.watched = [clip(2).id]
        let group = bench.merge([3, 1, 2])
        #expect(group.parts.map(\.recording.id) == [1, 2, 3].map { clip($0).id })
        try await bench.opened(1).fail(DVRIPError.device(500))
        await bench.advance(2)
        try await bench.wait { group.parts[1].state == .finished }
        #expect(group.received == 1)
        await bench.advance(2)
        try await bench.answer(2, 3)
        try await bench.wait { !group.state.isPending }
        #expect(group.received == 2)
        bench.queue.retry(group)
        await bench.advance(2)
        try await bench.answer(3, 1)
        try await bench.wait { group.state == .finished }
        let url = try #require(group.url)
        #expect(try Data(contentsOf: url) == stream(1) + FakeStream.gops(0, 4) + stream(3))
        #expect(url.pathExtension == "h264")
        #expect(bench.files == [url.lastPathComponent])
        // As partes não ficam para trás, e a fila fica só com o grupo.
        #expect(bench.partFiles.isEmpty)
        #expect(bench.queue.jobs.isEmpty)
        #expect(bench.queue.entries.map(\.id) == [group.id])
    }

    @Test func nameHasCameraDayAndBothEnds() {
        let bench = QueueBench()
        defer { bench.close() }
        let group = bench.merge([2, 1])
        #expect(group.title == "A 2026-12-28 10h01m00s a 10h02m40s junto")
        // Passou da meia-noite: o segundo dia também aparece.
        let late = Recording(fileName: "/x[R].h264", begin: FakeStream.time(0), end: FakeStream.time(86_400), sizeKB: 1, channel: 0)
        #expect(MergeGroup.title([late], camera: bench.a) == "A 2026-12-28 10h00m00s a 2026-12-29 10h00m00s junto")
    }

    @Test func cancelOnePartCancelsGroup() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let group = bench.merge([1, 2, 3])
        try await bench.answer(1, 1)
        await bench.advance(2)
        let second = try await bench.opened(2)
        second.deliver(stream(2).prefix(300))
        bench.queue.cancel(group.parts[2])
        #expect(group.state == .cancelled)
        try await bench.wait { bench.partFiles.isEmpty }
        #expect(bench.queue.jobs.isEmpty)
        await bench.advance(100)
        #expect(bench.fetches.count == 2)
        #expect(second.stopped)
        #expect(bench.files.isEmpty)
        #expect(bench.queue.entries.count == 1)
    }

    @Test func retryAsksOnlyWhatIsMissing() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let group = bench.merge([1, 2])
        try await bench.answer(1, 1)
        await bench.advance(2)
        try await bench.opened(2).fail(DVRIPError.device(500))
        try await bench.wait { !group.state.isPending }
        guard case .failed = group.state else { Issue.record("esperava falha"); return }
        #expect(bench.files.isEmpty)
        #expect(group.parts[0].state == .finished)
        #expect(bench.queue.retryable.map(\.id) == [group.id])

        bench.queue.retryAll()
        #expect(group.state.isPending)
        await bench.advance(2)
        try await bench.answer(3, 2)
        try await bench.wait { group.state == .finished }
        #expect(bench.fetches.count == 3)
        #expect(try Data(contentsOf: #require(group.url)) == stream(1) + stream(2))
    }

    /// "Limpar" com partes prontas de um grupo que ainda espera não apaga nada dele.
    @Test func clearKeepsPartsInUse() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let group = bench.merge([1, 2])
        try await bench.answer(1, 1)
        await bench.advance(2)
        _ = try await bench.opened(2)
        bench.queue.clearFinished()
        #expect(bench.queue.entries.count == 1)
        try await bench.answer(2, 2)
        try await bench.wait { group.state == .finished }
        #expect(try Data(contentsOf: #require(group.url)) == stream(1) + stream(2))
        bench.queue.clearFinished()
        #expect(bench.queue.entries.isEmpty)
        #expect(bench.files.count == 1)
    }

    @Test func clearDropsAFailedGroup() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let group = bench.merge([1, 2])
        try await bench.answer(1, 1)
        await bench.advance(2)
        try await bench.opened(2).fail(DVRIPError.device(500))
        try await bench.wait { !group.state.isPending }
        bench.queue.clearFinished()
        #expect(bench.queue.entries.isEmpty && bench.queue.jobs.isEmpty)
        try await bench.wait { bench.partFiles.isEmpty }
    }

    @Test func groupDoesNotMarkAsSaved() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.watched = [clip(1).id, clip(2).id]
        let group = bench.merge([1, 2])
        try await bench.wait { group.state == .finished }
        #expect(bench.marked.isEmpty)
        #expect(bench.fetches.isEmpty)
    }

    @Test func noSpaceStopsBeforeStarting() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.hasRoom = false
        let group = bench.merge([1, 2])
        await bench.settle()
        guard case .failed(.disk) = group.state else { Issue.record("esperava falta de espaço"); return }
        #expect(bench.fetches.isEmpty)
        // As partes e o arquivo final: duas vezes a soma.
        #expect(bench.roomAsked.map(\.parts) == [8 * 1024])
        #expect(bench.roomAsked.map(\.file) == [8 * 1024])
        // Ainda sem espaço, tentar de novo não começa nada.
        bench.queue.retry(group)
        await bench.settle()
        #expect(bench.fetches.isEmpty)
        #expect(!group.state.isPending)
        bench.hasRoom = true
        bench.queue.retry(group)
        try await bench.answer(1, 1)
        #expect(group.state.isPending)
    }

    @Test func roomCountsBothDisks() {
        let gb = 1024 * 1024 * 1024
        // No mesmo disco, as partes e o arquivo somam.
        #expect(!MergeGroup.fits(parts: gb, file: gb, temporaryMB: 1500, destinationMB: 1500, sameDisk: true))
        #expect(MergeGroup.fits(parts: gb, file: gb, temporaryMB: 2100, destinationMB: 2100, sameDisk: true))
        #expect(MergeGroup.fits(parts: gb, file: gb, temporaryMB: 1500, destinationMB: 1500, sameDisk: false))
        #expect(!MergeGroup.fits(parts: gb, file: gb, temporaryMB: 1500, destinationMB: 500, sameDisk: false))
        // Disco que não deu para ler: quem falha é a escrita.
        #expect(MergeGroup.fits(parts: gb, file: gb, temporaryMB: 0, destinationMB: 0, sameDisk: true))
    }

    @Test func fewerThanTwoHasNoButton() {
        let photo = Recording(fileName: "/a.jpg", begin: FakeStream.time(0), end: FakeStream.time(0), sizeKB: 1, channel: 0)
        #expect(MergeGroup.mergeable([]).isEmpty)
        #expect(MergeGroup.mergeable([clip(1)]).isEmpty)
        #expect(MergeGroup.mergeable([clip(1), photo]).isEmpty)
        #expect(MergeGroup.mergeable([clip(2), photo, clip(1)]).map(\.id) == [clip(1).id, clip(2).id])
    }

    /// O mesmo vídeo sozinho na fila e num grupo: cada um é um pedido.
    @Test func aloneAndInAGroup() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.queue.add([clip(1)], camera: bench.a, format: .mp4)
        let alone = bench.queue.jobs[0]
        let group = bench.merge([1, 2])
        #expect(bench.queue.jobs.count == 3)
        #expect(bench.queue.job(for: clip(1), camera: bench.a) === alone)
        // Um clique repetido não faz outro arquivo igual.
        bench.queue.addMerged([clip(2), clip(1)], camera: bench.a, format: .original)
        #expect(bench.queue.groups.count == 1)
        // O segundo só está no grupo: dá para pedir sozinho também.
        #expect(bench.queue.job(for: clip(2), camera: bench.a) == nil)
        bench.queue.cancel(group)
        #expect(alone.state.isPending)
        #expect(bench.queue.entries.count == 2)
    }

    @Test func filesShowThePart() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let group = bench.merge([1, 2])
        func situation(_ number: Int) -> FileSituation {
            FileRequest(clip(number), camera: bench.a, queue: bench.queue).situation(saved: false, partial: false)
        }
        #expect(situation(2).text == "Na fila, 1º · junto · Original")
        #expect(situation(2).icon == .clock)
        try await bench.answer(1, 1)
        try await bench.wait { group.parts[0].state == .finished }
        #expect(situation(1).text == "Recebido · junto · Original")
        #expect(FileRequest(clip(1), camera: bench.a, queue: bench.queue).joined)
        bench.queue.cancel(group)
        #expect(situation(1).text == nil)
    }

    /// Uma parte que não veio aparece como falha na lista, e o clique pede só ela outra vez.
    @Test func filesShowTheFailedPart() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let group = bench.merge([1, 2])
        func request(_ number: Int) -> FileRequest { FileRequest(clip(number), camera: bench.a, queue: bench.queue) }
        try await bench.opened(1).fail(DVRIPError.device(500))
        try await bench.wait { !group.parts[0].state.isPending }
        // O outro ainda vem.
        #expect(group.state.isPending)
        #expect(request(1).situation(saved: false, partial: false).text == "Falhou · junto")
        #expect(request(1).situation(saved: false, partial: false).icon == .retry)
        #expect(request(1).reason != nil)
        await bench.advance(2)
        try await bench.answer(2, 2)
        try await bench.wait { !group.state.isPending }
        #expect(request(1).situation(saved: false, partial: false).text == "Falhou · junto")
        bench.queue.retry(try #require(request(1).failed))
        #expect(group.state.isPending)
        await bench.advance(2)
        try await bench.answer(3, 1)
        try await bench.wait { group.state == .finished }
    }

    @Test func oneRowForTheGroup() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        func row(_ state: RecordingDownload.State, received: Int = 0, progress: Double = 0, seconds: Int? = nil,
                 position: Int? = nil, video: Bool = false, canRetry: Bool = false) -> DownloadRowContent
        {
            .of(group: state, count: 5, received: received, progress: progress, seconds: seconds, position: position,
                waitsForVideo: video, canRetry: canRetry, format: .mp4)
        }
        let running = row(.running, received: 2, progress: 0.43)
        #expect(running.text == "Juntando 5 vídeos · 2 de 5 · 43% · MP4")
        #expect(running.spoken == "Juntando 5 vídeos · 2 de 5 · 40% · MP4")
        #expect(running.hasBar && running.actions == [.cancel])
        #expect(row(.waiting, position: 2).text == "Juntando 5 vídeos · na fila, 2º · MP4")
        #expect(row(.waiting, received: 1, video: true).text == "Juntando 5 vídeos · 1 de 5 · espera o vídeo · MP4")
        let dropped = row(.retrying(attempt: 1), received: 1, progress: 0.3, seconds: 8)
        #expect(dropped.text == "Juntando 5 vídeos · 1 de 5 · 30% · tenta de novo em 8 s · MP4")
        #expect(dropped.actions == [.retryNow, .cancel] && dropped.tone == .warning)
        #expect(row(.finished).actions == [.play, .showInFinder])
        #expect(row(.finished).text == "5 vídeos juntos · MP4")
        #expect(row(.failed(.disk("Sem espaço")), canRetry: true).text == "Sem espaço")
        #expect(row(.failed(.disk("Sem espaço")), canRetry: true).actions == [.retry])
        #expect(row(.failed(.refused("x"))).actions.isEmpty)
    }
}

/// O arquivo que sai da junção.
@MainActor
struct MergeExportTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("vmsnext-junto-\(UUID().uuidString)", isDirectory: true)
    private var output: URL { root.appendingPathComponent("junto.mp4") }

    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }

    private func part(_ data: Data) throws -> CachedSegment {
        let segment = try #require(CachedSegment(url: root.appendingPathComponent("\(UUID().uuidString).xm"),
                                                 onGrow: { _ in }, onFinish: { _ in }))
        segment.append(data)
        segment.finish(.ended, recordingEnd: FakeStream.time(60))
        return segment
    }

    private func run(_ export: any SegmentExport) async -> DownloadFailure? {
        await withCheckedContinuation { done in
            export.start(progress: { _ in }, completion: { done.resume(returning: $0) })
        }
    }

    /// Décimos de segundo com som, no MP4 montado.
    private func loud() async throws -> Set<Int> {
        let asset = AVURLAsset(url: output)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let reader = try AVAssetReader(asset: asset)
        let pcm = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: 16000,
        ])
        reader.add(pcm)
        reader.startReading()
        var peaks: [Int: Int] = [:]
        while let sample = pcm.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var values = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(block) / 2)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: values.count * 2, destination: &values)
            let start = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            for (i, value) in values.enumerated() {
                let tenth = Int((start + Double(i) / 16000) * 10)
                peaks[tenth] = max(peaks[tenth] ?? 0, Int(value.magnitude))
            }
        }
        return Set(peaks.filter { $0.value > 3000 }.keys)
    }

    private func seconds() async throws -> Double { try await AVURLAsset(url: output).load(.duration).seconds }

    @Test func mergedDurationIsTheSum() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let parts = [try part(try await FakeStream.video(in: root, seconds: 2)), try part(try await FakeStream.video(in: root, seconds: 3)),
                     try part(try await FakeStream.video(in: root, seconds: 2))]
        #expect(await run(CacheExport(segments: parts, url: output)) == nil)
        #expect(abs(try await seconds() - 7) < 0.1)
        // Todos os quadros, na ordem, sem um tempo repetido.
        let asset = AVURLAsset(url: output)
        let reader = try AVAssetReader(asset: asset)
        let frames = AVAssetReaderTrackOutput(track: try #require(try await asset.loadTracks(withMediaType: .video).first), outputSettings: nil)
        reader.add(frames)
        reader.startReading()
        var times: [Double] = []
        while let sample = frames.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 { times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
        }
        #expect(times.count == 7 * 15)
        #expect(zip(times, times.dropFirst()).allSatisfy { $0 < $1 && $1 - $0 < 0.1 })
    }

    @Test func originalIsTheConcatenation() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let data = [FakeStream.gops(0, 5), FakeStream.gops(60, 62), FakeStream.gops(120, 130)]
        #expect(await run(OriginalExport(segments: try data.map(part), url: output)) == nil)
        #expect(try Data(contentsOf: output) == data[0] + data[1] + data[2])
    }

    /// Som, sem som, som: o do terceiro começa no segundo 4, com a imagem dele.
    @Test func audioStaysInSync() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let silent = try await FakeStream.video(in: root, seconds: 2)
        let loudPart = FakeStream.withSound(silent)
        #expect(await run(CacheExport(segments: [try part(loudPart), try part(silent), try part(loudPart)], url: output)) == nil)
        #expect(abs(try await seconds() - 6) < 0.2)
        let heard = try await loud()
        #expect(heard.isSuperset(of: Set(2 ... 18).union(42 ... 57)))
        #expect(heard.isDisjoint(with: 22 ... 38))
    }

    @Test func firstPartSilentKeepsLaterAudio() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        // Mais de 50 quadros sem som: sem saber antes, o arquivo começaria sem faixa de áudio.
        let silent = try await FakeStream.video(in: root, seconds: 5)
        let loudPart = FakeStream.withSound(try await FakeStream.video(in: root, seconds: 2))
        #expect(await run(CacheExport(segments: [try part(silent), try part(loudPart)], url: output)) == nil)
        let heard = try await loud()
        #expect(heard.isSuperset(of: 52 ... 67))
        #expect(heard.isDisjoint(with: 0 ... 48))
    }

    /// Cada vídeo traz um resto de som a mais: ele não se acumula de um para o outro.
    @Test func extraAudioDoesNotAddUp() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let silent = try await FakeStream.video(in: root, seconds: 2)
        let sound = FakeStream.withSound(silent)
        var index = CacheIndex()
        index.scan(sound)
        // Meio segundo de som antes do primeiro quadro-chave.
        let first = index.keys[0]
        let blocks = sound[(first.offset + 16 + first.length)...].prefix(1608 * 3)
        let early = Data(blocks) + sound
        let parts = try [early, early, early, silent].map(part)
        #expect(await run(CacheExport(segments: parts, url: output)) == nil)
        let heard = try await loud()
        #expect(heard.isDisjoint(with: 69 ... 78))
    }

    @Test func sizeChangeIsRefused() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let small = try part(try await FakeStream.video(in: root, seconds: 1))
        let large = try part(try await FakeStream.video(in: root, seconds: 1, width: 640, height: 480))
        guard case .refused = await run(CacheExport(segments: [small, large], url: output)) else { Issue.record("esperava recusa"); return }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    /// A câmera mudou de configuração entre os vídeos, sem mudar o tamanho: o arquivo junto abre até o fim.
    @Test func otherSettingsStillDecode() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let high = try await FakeStream.video(in: root, seconds: 2)
        let baseline = try await FakeStream.video(in: root, seconds: 2, profile: AVVideoProfileLevelH264BaselineAutoLevel)
        #expect(high.prefix(60) != baseline.prefix(60))
        #expect(await run(CacheExport(segments: [try part(high), try part(baseline), try part(high)], url: output)) == nil)
        let asset = AVURLAsset(url: output)
        let reader = try AVAssetReader(asset: asset)
        let frames = AVAssetReaderTrackOutput(track: try #require(try await asset.loadTracks(withMediaType: .video).first),
                                              outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(frames)
        reader.startReading()
        var count = 0
        while let sample = frames.copyNextSampleBuffer() { if CMSampleBufferGetImageBuffer(sample) != nil { count += 1 } }
        #expect(reader.status == .completed)
        #expect(count == 6 * 15)
    }

    @Test(arguments: [DownloadFormat.mp4, .original])
    func codecChangeIsRefused(format: DownloadFormat) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let bench = QueueBench()
        defer { bench.close() }
        let group = bench.merge([1, 2], format: format)
        try await bench.answer(1, 1)
        await bench.advance(2)
        let fetch = try await bench.opened(2)
        fetch.deliver(FakeStream.h265(stream(2)))
        fetch.finish()
        try await bench.wait { !group.state.isPending }
        guard case let .failed(.refused(text)) = group.state else { Issue.record("esperava recusa"); return }
        #expect(text.contains("separados"))
        #expect(bench.files.isEmpty)
        // Repetir daria o mesmo.
        #expect(!bench.queue.canRetry(group))
    }

    @Test(arguments: [DownloadFormat.mp4, .original])
    func cancelWhileExporting(format: DownloadFormat) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let data = try await FakeStream.video(in: root, seconds: 5)
        let parts = try (0 ..< 40).map { _ in try part(data) }
        let export: any SegmentExport = format == .mp4 ? CacheExport(segments: parts, url: output) : OriginalExport(segments: parts, url: output)
        let failure: DownloadFailure? = await withCheckedContinuation { done in
            // No primeiro pedaço, com o arquivo já começado.
            export.start(progress: { _ in export.cancel() }, completion: { done.resume(returning: $0) })
        }
        #expect(failure == nil)
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    /// Tocar na lista Downloads abre o arquivo junto, com a hora certa depois de cada emenda.
    @Test func mergedFileCanBePlayed() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let bench = QueueBench()
        defer { bench.close() }
        let group = bench.merge([1, 2], format: .mp4)
        #expect(group.playable == nil)
        for number in [1, 2] {
            let fetch = try await bench.opened(number)
            fetch.deliver(try await FakeStream.video(in: root, from: number * 60, seconds: 4))
            fetch.finish()
            try await bench.wait { group.received == number }
            await bench.advance(2)
        }
        try await bench.wait { !group.state.isPending }
        let file = try #require(group.playable)
        #expect(file.url == group.url)
        #expect(file.isMerged)
        #expect(file.recording.begin == clip(1).begin && file.recording.end == clip(2).end)
        #expect(file.recording.kind == .regular && !file.recording.isPhoto)
        #expect(file.listed.id == clip(1).id)
        // O segundo vídeo começa aos 4 s do arquivo, um minuto depois do primeiro.
        let times = try #require(file.times)
        #expect(abs(times.real(at: 5) - 61) < 0.5)
    }

    @Test func mixedKindsHaveNoKind() throws {
        let alarm = Recording(fileName: "/9[A].h264", begin: FakeStream.time(540), end: FakeStream.time(560), sizeKB: 4, channel: 0, stream: 1)
        let url = output
        let file = try #require(PlayableFile(merged: [clip(1), alarm], id: UUID(), camera: Camera(name: "T", host: "192.0.2.1"), url: url, times: nil))
        #expect(file.recording.kind == .other)
        #expect(PlayableFile(merged: [], id: UUID(), camera: file.camera, url: url, times: nil) == nil)
    }

    @Test func cancelledGroupLeavesNoFile() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.watched = [clip(1).id, clip(2).id]
        let group = bench.merge([1, 2])
        try await bench.wait { group.received == 2 }
        bench.queue.cancel(group)
        await bench.settle()
        #expect(group.state == .cancelled || group.state == .finished)
        #expect(bench.files.count == (group.state == .finished ? 1 : 0))
        #expect(bench.partFiles.isEmpty)
    }
}
