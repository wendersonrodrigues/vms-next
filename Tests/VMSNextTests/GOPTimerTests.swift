import Foundation
import Testing
@testable import VMSNext

private func frame(key: Bool, at seconds: TimeInterval? = nil) -> XMMediaParser.Frame {
    .init(nalus: [], isKeyframe: key, timestamp: seconds.map { Date(timeIntervalSince1970: $0) })
}

private func durations(_ events: [GOPTimer.Event]) -> [TimeInterval] {
    events.compactMap { if case let .video(_, duration) = $0 { duration } else { nil } }
}

@Suite struct GOPTimerTests {
    /// 8 quadros com 1 s de áudio: cada um fica 1/8 s, mesmo com o cabeçalho dizendo 25 fps.
    @Test func audioDefinesDuration() {
        let timer = GOPTimer()
        _ = timer.frame(frame(key: true, at: 0), headerFps: 25)
        for _ in 0 ..< 7 { _ = timer.frame(frame(key: false), headerFps: 25) }
        timer.audio(Data(count: 8000), codec: .alaw)
        let out = durations(timer.frame(frame(key: true, at: 1), headerFps: 25))
        #expect(out.count == 8)
        #expect(out.allSatisfy { abs($0 - 0.125) < 0.0001 })
    }

    /// Conexão da câmera falhando: um quadro só para 6 s de som. O quadro fica os 6 s, senão a imagem corre à frente do som.
    @Test func singleFrameLastsAsLongAsItsAudio() {
        let timer = GOPTimer()
        _ = timer.frame(frame(key: true, at: 0), headerFps: 8)
        timer.audio(Data(count: 48000), codec: .alaw)
        #expect(durations(timer.frame(frame(key: true, at: 4), headerFps: 8)) == [6])
    }

    /// Sem som, um buraco na gravação não vira uma imagem parada por muito tempo.
    @Test func silentGapIsShort() {
        let timer = GOPTimer()
        _ = timer.frame(frame(key: true, at: 0), headerFps: 8)
        #expect(durations(timer.frame(frame(key: true, at: 30), headerFps: 8)) == [1])
    }

    /// Sem áudio, vale o fps do cabeçalho.
    @Test func headerFpsWithoutAudio() {
        let timer = GOPTimer()
        _ = timer.frame(frame(key: true, at: 0), headerFps: 10)
        for _ in 0 ..< 9 { _ = timer.frame(frame(key: false), headerFps: 10) }
        #expect(durations(timer.frame(frame(key: true, at: 1), headerFps: 10)).allSatisfy { abs($0 - 0.1) < 0.0001 })
    }

    /// Sem áudio e com o cabeçalho errado, a hora dos quadros-chave corrige.
    @Test func keyframeClockCorrectsHeader() {
        let timer = GOPTimer()
        _ = timer.frame(frame(key: true, at: 0), headerFps: 25)
        for _ in 0 ..< 31 { _ = timer.frame(frame(key: false), headerFps: 25) }
        #expect(durations(timer.frame(frame(key: true, at: 4), headerFps: 25)).allSatisfy { abs($0 - 0.125) < 0.0001 })
    }

    @Test func finishReleasesLastGOP() {
        let timer = GOPTimer()
        _ = timer.frame(frame(key: true, at: 0), headerFps: 25)
        _ = timer.frame(frame(key: false), headerFps: 25)
        #expect(durations(timer.finish(headerFps: 25)).count == 2)
        #expect(timer.finish(headerFps: 25).isEmpty)
    }
}
