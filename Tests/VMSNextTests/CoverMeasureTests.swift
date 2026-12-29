import Foundation
import Testing
@testable import VMSNext

/// Espera uma condição, com teto para o teste não travar.
@MainActor
private func until(_ condition: () -> Bool) async throws {
    for _ in 0 ..< 1000 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
    try #require(condition())
}

private func recording(_ index: Int, kind: String = "R", ext: String = "h264") -> Recording {
    Recording(fileName: "/pasta/\(index)[\(kind)].\(ext)", begin: FakeStream.time(index * 60),
              end: FakeStream.time(index * 60 + 30), sizeKB: 2048, channel: 2)
}

private func good(_ total: TimeInterval) -> CoverGrab {
    CoverGrab(outcome: .image(Data()), firstData: total / 2, total: total)
}

/// Um quadro por vez, entregue só quando o teste manda.
@MainActor
private final class FakeGrabber: CoverGrabbing {
    private(set) var grabs: [Recording] = []
    private(set) var abandons = 0
    private(set) var active = 0
    private(set) var most = 0
    private var waiter: CheckedContinuation<CoverGrab, Never>?

    func grab(_ recording: Recording, camera: Camera) async -> CoverGrab {
        grabs.append(recording)
        active += 1
        most = max(most, active)
        let result = await withCheckedContinuation { waiter = $0 }
        active -= 1
        return result
    }

    /// Como o de verdade: o `grab` só volta depois, quando o equipamento responde ao Stop (`answer`).
    func abandon() { abandons += 1 }

    func answer(_ grab: CoverGrab) {
        let waiting = waiter
        waiter = nil
        waiting?.resume(returning: grab)
    }
}

@MainActor
struct CoverMeasureTests {
    private let camera = Camera(name: "Nome Secreto", host: "192.0.2.10", channel: 3, username: "fulano", group: "NVR Secreto")

    @Test func sampleSpreadsOverTheDay() {
        let day = (0 ..< 100).map { recording($0) }
        let picked = CoverMeasureRules.sample(day.shuffled(), saved: [])
        #expect(picked.count == 10)
        #expect(Set(picked.map(\.id)).count == 10)
        #expect(picked.map(\.begin) == picked.map(\.begin).sorted())
        #expect(picked.first == day.first)
        #expect(picked.last == day.last)

        let few = (0 ..< 4).map { recording($0) }
        #expect(CoverMeasureRules.sample(few, saved: []) == few)

        let mixed = few + [recording(4, ext: "jpg")]
        #expect(CoverMeasureRules.sample(mixed, saved: [few[1].fileName]) == [few[0], few[2], few[3]])
    }

    @Test func verdictFollowsTheTable() {
        func verdict(_ time: TimeInterval) -> CoverVerdict { CoverMeasureRules.verdict(times: [time, time], failures: 0) }
        #expect(verdict(1.5) == .wholeDay)
        #expect(verdict(1.51) == .alarmsOnly)
        #expect(verdict(5.0) == .alarmsOnly)
        #expect(verdict(5.01) == .noButton)
    }

    @Test func tooManyFailuresMeasuresAgain() {
        #expect(CoverMeasureRules.verdict(times: [1, 1], failures: 3) == .measureAgain)
        #expect(CoverMeasureRules.verdict(times: [1, 1], failures: 2) == .wholeDay)
        #expect(CoverMeasureRules.verdict(times: [], failures: 0) == .measureAgain)
    }

    @Test func playerUsesDevice() {
        func uses(_ status: PlaybackSession.Status, local: Bool = false, whole: Bool = false) -> Bool {
            RecordingPlayer.usesDevice(status, isLocal: local, wholeReceived: whole)
        }
        for status in [PlaybackSession.Status.connecting, .playing, .paused] {
            #expect(uses(status))
            #expect(!uses(status, local: true))
            #expect(!uses(status, whole: true))
        }
        for status in [PlaybackSession.Status.idle, .finished, .failed("x")] { #expect(!uses(status)) }
    }

    @Test func reportOrderMathAndNoHouseData() throws {
        let day = [recording(0, kind: "A"), recording(1, kind: "M"), recording(2), recording(3), recording(4),
                   recording(5, ext: "jpg")]
        let rows: [(Recording, CoverGrab)] = [
            (day[0], good(1)),
            (day[1], good(3)),
            (day[2], CoverGrab(outcome: .timeout, firstData: nil, total: 12)),
            (day[3], CoverGrab(outcome: .failed("Sem rota para 192.0.2.10:34567 ou 192.0.2.77"), firstData: nil, total: 9)),
        ]
        let text = CoverMeasureRules.report(rows, day: day, camera: camera,
                                            began: FakeStream.time(1000), ended: FakeStream.time(1030))
        let number = CoverMeasureRules.number
        let clock = { (date: Date) in String(DeviceTime.string(date).suffix(8)) }
        let parts = [
            "NVR", "canal 3", String(DeviceTime.string(day[0].begin).prefix(10)), "Principal", "5 vídeos",
            clock(FakeStream.time(1000)), clock(FakeStream.time(1030)),
            clock(day[0].begin), "Alarme", "\(number(2)) MB", "\(number(0.5)) s", "\(number(1)) s",
            clock(day[1].begin), "Movimento",
            clock(day[2].begin), "sem quadro no tempo limite",
            clock(day[3].begin), "Sem rota para (endereço):34567 ou (endereço)",
            "Média: \(number(2)) s",
            "Mais rápido: \(number(1)) s",
            "Mais lento: \(number(3)) s",
            "Falhas: 2 de 4",
            "dia inteiro (5 vídeos): 10 s",
            "alarmes e movimentos (2 vídeos): 4 s",
            "botão só para alarmes e movimentos",
        ]
        var rest = text[...]
        for part in parts {
            let found = try #require(rest.range(of: part), "faltou ou fora de ordem: \(part)\n\(text)")
            rest = rest[found.upperBound...]
        }
        for secret in ["192.0.2", "fulano", "Secreto", "/pasta", ".h264"] {
            #expect(!text.contains(secret), "\(secret)")
        }
    }

    @Test func predictionsUseMinutesAndSeconds() {
        #expect(CoverMeasureRules.duration(14.4) == "14 s")
        #expect(CoverMeasureRules.duration(68) == "1 min 8 s")
        #expect(CoverMeasureRules.duration(120) == "2 min 0 s")
    }

    @Test func runMeasuresOneAtATimeAndReports() async throws {
        let fake = FakeGrabber()
        let measure = CoverMeasure(grabber: fake)
        let day = [recording(0), recording(1), recording(2)]
        let camera = camera
        let task = Task { await measure.run(day, saved: [day[1].fileName], camera: camera) }
        try await until { fake.grabs.count == 1 }
        #expect(measure.progress?.done == 0)
        #expect(measure.progress?.total == 2)
        fake.answer(good(1))
        try await until { fake.grabs.count == 2 }
        #expect(measure.progress?.done == 1)
        fake.answer(good(1))
        let text = await task.value
        #expect(text?.contains("3 vídeos") == true)
        #expect(measure.progress == nil)
        #expect(fake.grabs == [day[0], day[2]])
        #expect(fake.most == 1)
    }

    @Test func stopDuringAFrameReturnsNil() async throws {
        let fake = FakeGrabber()
        let measure = CoverMeasure(grabber: fake)
        let day = [recording(0), recording(1)]
        let camera = camera
        let task = Task { await measure.run(day, saved: [], camera: camera) }
        try await until { fake.grabs.count == 1 }
        measure.stop()
        #expect(fake.abandons > 0)
        #expect(measure.progress == nil)
        fake.answer(good(1))
        #expect(await task.value == nil)
        #expect(fake.grabs.count == 1)
    }

    @Test func runningAgainWaitsForThePreviousOne() async throws {
        let fake = FakeGrabber()
        let measure = CoverMeasure(grabber: fake)
        let day = [recording(0)]
        let camera = camera
        let first = Task { await measure.run(day, saved: [], camera: camera) }
        try await until { fake.grabs.count == 1 }
        measure.stop()
        let second = Task { await measure.run(day, saved: [], camera: camera) }
        try await until { measure.progress != nil }
        // Parada e pedida de novo enquanto ainda espera: a do meio nem chega a abrir.
        let third = Task { await measure.run(day, saved: [], camera: camera) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(fake.grabs.count == 1)
        fake.answer(CoverGrab(outcome: .cancelled, firstData: nil, total: 0))
        try await until { fake.grabs.count == 2 }
        fake.answer(good(1))
        #expect(await first.value == nil)
        #expect(await second.value == nil)
        #expect(await third.value != nil)
        #expect(fake.grabs.count == 2)
        #expect(fake.most == 1)
    }

    @Test func downloadOnTheSameDeviceStops() async throws {
        let fake = FakeGrabber()
        let measure = CoverMeasure(grabber: fake)
        let day = [recording(0)]
        let camera = camera
        let task = Task { await measure.run(day, saved: [], camera: camera) }
        try await until { fake.grabs.count == 1 }
        measure.downloadsChanged([("192.0.2.20:34567", .running), ("192.0.2.10:34567", .finished)])
        #expect(measure.progress != nil)
        measure.downloadsChanged([("192.0.2.10:34567", .waiting)])
        #expect(measure.progress == nil)
        fake.answer(good(1))
        #expect(await task.value == nil)
    }
}
