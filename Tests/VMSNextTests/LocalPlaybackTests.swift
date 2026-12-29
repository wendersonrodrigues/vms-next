import AVFoundation
import Foundation
import Testing
@testable import VMSNext

/// Reprodução do MP4 baixado: vídeo sintético numa pasta temporária, sem janela e sem equipamento.
@MainActor
struct LocalPlaybackTests {
    private let begin = Date(timeIntervalSince1970: 1_736_928_000)

    private var recording: Recording {
        Recording(fileName: "0800[R].h264", begin: begin, end: begin.addingTimeInterval(6), sizeKB: 1, channel: 0)
    }

    private let camera = Camera(name: "Teste", host: "192.0.2.10")

    /// H.264, 320×240, 15 fps, um quadro-chave por segundo.
    private func writeVideo(to url: URL, seconds: Int) async throws {
        let width = 320, height = 240, fps = 15
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: fps, AVVideoAllowFrameReorderingKey: false],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for index in 0 ..< fps * seconds {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &made)
            let buffer = try #require(made)
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer)!, Int32(index), CVPixelBufferGetBytesPerRow(buffer) * height)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            #expect(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps))))
        }
        input.markAsFinished()
        await writer.finishWriting()
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vmsnext-local-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Quem observa o player é a tela de Gravações inteira: tocar ou arrastar não pode redesenhá-la a cada quadro.
    @Test func clockDoesNotRedrawTheScreen() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("video.mp4")
        try await writeVideo(to: url, seconds: 6)

        let player = LocalPlayback(surface: VideoSurface())
        defer { player.stop() }
        try await player.play(recording, camera: camera, url: url, from: nil)
        for _ in 0 ..< 500 where player.status != .playing { try await Task.sleep(for: .milliseconds(10)) }
        var changes = 0
        let watch = player.objectWillChange.sink { changes += 1 }
        defer { watch.cancel() }

        let before = player.position
        try await Task.sleep(for: .seconds(1))
        #expect(player.position > before)
        #expect(changes <= 1)

        changes = 0
        for step in 0 ..< 20 { player.scrub(to: Double(step) * 0.2) }
        #expect(player.status == .paused)
        // Só a passagem de tocando para pausado.
        #expect(changes == 1)
    }

    @Test func playsLocalFile() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("video.mp4")
        try await writeVideo(to: url, seconds: 6)

        let player = LocalPlayback(surface: VideoSurface())
        defer { player.stop() }
        try await player.play(recording, camera: camera, url: url, from: begin.addingTimeInterval(3))
        for _ in 0 ..< 500 where player.status != .playing { try await Task.sleep(for: .milliseconds(10)) }

        #expect(player.status == .playing)
        #expect(player.position >= 3 && player.position <= 4)
        #expect(abs(player.duration - 6) < 0.1)
        #expect(player.videoSize == CGSize(width: 320, height: 240))
        #expect(player.info.hasPrefix("H.264 · 320×240"))

        player.scrub(to: 1)
        #expect(abs(player.position - 1) <= 0.1)
        #expect(player.status == .paused)

        player.stop()
        #expect(player.status == .idle)
        #expect(player.clock == nil)
    }

    /// Pausado, a barra e as setas mudam a imagem sem voltar a tocar; tocando, continua tocando.
    @Test func pausedStaysPaused() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("video.mp4")
        try await writeVideo(to: url, seconds: 6)
        let player = LocalPlayback(surface: VideoSurface())
        defer { player.stop() }
        try await player.play(recording, camera: camera, url: url, from: nil)
        for _ in 0 ..< 500 where player.status != .playing { try await Task.sleep(for: .milliseconds(10)) }

        player.scrub(to: 1)
        player.seek(to: 2)
        #expect(player.status == .playing)

        player.togglePause()
        player.scrub(to: 3)
        player.seek(to: 4)
        try await Task.sleep(for: .milliseconds(500))
        #expect(player.status == .paused)
        #expect(player.position == 4)

        player.step(forward: true)
        for _ in 0 ..< 100 where player.position == 4 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(abs(player.position - 4 - 1.0 / 15) < 0.01)
        let after = player.position
        player.step(forward: false)
        for _ in 0 ..< 100 where player.position == after { try await Task.sleep(for: .milliseconds(10)) }
        #expect(abs(player.position - 4) < 0.01)
        #expect(player.status == .paused)
    }

    /// Um buraco de 30 s depois do segundo 2: relógio, salto e duração seguem a hora da gravação.
    @Test func clockFollowsRecordedTime() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("video.mp4")
        try await writeVideo(to: url, seconds: 6)
        var times = RecordingTimeMap()
        for (real, duration) in [(0.0, 2.0), (32, 4)] {
            times.add(keyTime: begin.addingTimeInterval(real), duration: duration, begin: begin)
        }

        let player = LocalPlayback(surface: VideoSurface())
        defer { player.stop() }
        try await player.play(recording, camera: camera, url: url, times: times, from: begin.addingTimeInterval(33))
        for _ in 0 ..< 500 where player.status != .playing { try await Task.sleep(for: .milliseconds(10)) }
        #expect(abs(player.duration - 36) < 0.1)
        try await Task.sleep(for: .milliseconds(300))
        #expect(player.position > 33 && player.position < 35)
    }

    @Test func reachesTheEnd() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("video.mp4")
        try await writeVideo(to: url, seconds: 2)

        let player = LocalPlayback(surface: VideoSurface())
        defer { player.stop() }
        try await player.play(recording, camera: camera, url: url, from: nil)
        for _ in 0 ..< 500 where player.status != .finished { try await Task.sleep(for: .milliseconds(10)) }

        #expect(player.status == .finished)
        #expect(player.position == player.duration)
    }

    @Test func missingFileThrows() async {
        let player = LocalPlayback(surface: VideoSurface())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vmsnext-\(UUID().uuidString).mp4")
        await #expect(throws: (any Error).self) {
            try await player.play(recording, camera: camera, url: url, from: nil)
        }
    }
}
