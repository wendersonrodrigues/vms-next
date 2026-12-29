import Foundation
import Testing
@testable import VMSNext

@Suite struct PlaybackBufferTests {
    /// A soma acompanha os quadros que entram e saem da fila.
    @Test func bufferFollowsQueue() {
        var buffer = PlaybackBuffer()
        for _ in 0 ..< 8 { buffer.add(0.125) }
        for _ in 0 ..< 2 { buffer.remove(0.125) }
        #expect(buffer.seconds == 0.75)
        buffer.reset()
        #expect(buffer.seconds == 0)
        buffer.remove(0.125)
        #expect(buffer.seconds == 0)
    }

    /// O que está na fila nunca passa do fim do arquivo.
    @Test func bufferStopsAtTheEnd() {
        var buffer = PlaybackBuffer()
        buffer.add(12)
        #expect(buffer.end(position: 895, duration: 900, streamEnded: false) == 900)
    }

    /// Com o arquivo todo recebido, a barra enche até o fim.
    @Test func finishedStreamFillsTheBar() {
        var buffer = PlaybackBuffer()
        buffer.add(19.6)
        #expect(buffer.end(position: 880, duration: 900, streamEnded: true) == 900)
        #expect(abs(buffer.end(position: 880, duration: 900, streamEnded: false) - 899.6) < 0.0001)
    }
}
