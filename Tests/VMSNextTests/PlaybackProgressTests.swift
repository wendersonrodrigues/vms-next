import Foundation
import Testing
@testable import VMSNext

@MainActor
struct PlaybackProgressTests {
    private let begin = Date(timeIntervalSince1970: 1_736_928_000)

    private func update(_ progress: PlaybackProgress, _ seconds: TimeInterval?, playing: Bool = true, now: Double) {
        progress.update(clock: seconds.map(begin.addingTimeInterval), bufferedStart: 0, bufferedEnd: 0, playing: playing, now: now)
    }

    @Test func playingIsSpacedOut() {
        let progress = PlaybackProgress()
        var fine = 0, whole = 0
        let one = progress.objectWillChange.sink { fine += 1 }
        let two = progress.second.objectWillChange.sink { whole += 1 }
        defer { one.cancel(); two.cancel() }
        for frame in 0 ..< 120 { update(progress, Double(frame) / 60, now: 10 + Double(frame) / 60) }
        #expect(fine >= 20 && fine <= 31)
        #expect(whole == 2)
    }

    /// Pausa, salto e parada não esperam a vez.
    @Test func pauseJumpAndStopShowAtOnce() {
        let progress = PlaybackProgress()
        update(progress, 1, now: 10)
        update(progress, 1.02, playing: false, now: 10.001)
        #expect(progress.clock == begin.addingTimeInterval(1.02))
        update(progress, 40, now: 10.002)
        #expect(progress.clock == begin.addingTimeInterval(40))
        #expect(progress.second.clock == begin.addingTimeInterval(40))
        update(progress, 5, now: 10.003)
        #expect(progress.clock == begin.addingTimeInterval(5))
        update(progress, nil, now: 10.004)
        #expect(progress.clock == nil && progress.second.clock == nil)
    }
}
