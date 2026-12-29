import Foundation
import Testing
@testable import VMSNext

/// Espera uma condição, com teto para o teste não travar.
@MainActor
private func until(_ condition: () -> Bool) async throws {
    for _ in 0 ..< 2000 where !condition() { try await Task.sleep(for: .milliseconds(2)) }
    try #require(condition())
}

private func recording(_ index: Int, kind: String = "R", ext: String = "h264") -> Recording {
    Recording(fileName: "/pasta/\(index)[\(kind)].\(ext)", begin: FakeStream.time(index * 60),
              end: FakeStream.time(index * 60 + 30), sizeKB: 2048, channel: 2)
}

private let day = (0 ..< 8).map { recording($0) }
private let nvr = Camera(name: "Canal", host: "192.0.2.10", channel: 3, group: "NVR")
private let card = Camera(name: "Avulsa", host: "192.0.2.11")

private let picture = CoverGrab.Outcome.image(Data([1]))
private let broken = CoverGrab.Outcome.failed("x")

/// O que a geração pede, anotado. O quadro só chega quando o teste manda.
@MainActor
private final class Fake {
    var onMac: Set<String> = []
    var saved: Set<String> = []
    var savedOn: [UUID] = []
    var localAnswers: Set<String> = []
    var isBusy = false
    /// "pause" e "busy", na ordem.
    var log: [String] = []
    var grabs: [(recording: Recording, camera: Camera)] = []
    var abandons = 0
    var active = 0
    var most = 0
    var counts = 0
    var holdPause = false
    var holdCount = false
    private var waiter: CheckedContinuation<CoverGrab.Outcome, Never>?
    private var paused: CheckedContinuation<Void, Never>?
    private var counting: CheckedContinuation<Void, Never>?

    var names: [String] { grabs.map(\.recording.fileName) }
    var pauses: Int { log.filter { $0 == "pause" }.count }

    lazy var covers = DayCovers(work: .init(
        missing: { [self] list, _ in
            counts += 1
            let result = list.filter { !onMac.contains($0.fileName) && !saved.contains($0.fileName) }
            if holdCount {
                holdCount = false
                await withCheckedContinuation { counting = $0 }
            }
            return result
        },
        local: { [self] recording, _ in
            guard localAnswers.contains(recording.fileName) else { return false }
            saved.insert(recording.fileName)
            return true
        },
        grab: { [self] recording, camera in
            grabs.append((recording, camera))
            active += 1
            most = max(most, active)
            let outcome = await withCheckedContinuation { waiter = $0 }
            active -= 1
            return outcome
        },
        abandon: { [self] in abandons += 1 },
        save: { [self] _, recording, camera in
            saved.insert(recording.fileName)
            savedOn.append(camera.id)
        },
        busy: { [self] _ in
            log.append("busy")
            return isBusy
        },
        pause: { [self] in
            log.append("pause")
            if holdPause {
                await withCheckedContinuation { paused = $0 }
            } else {
                try? await Task.sleep(for: .milliseconds(1))
            }
        }))

    func answer(_ outcome: CoverGrab.Outcome) {
        let waiting = waiter
        waiter = nil
        waiting?.resume(returning: outcome)
    }

    func resume() {
        let waiting = paused
        paused = nil
        waiting?.resume()
    }

    func finishCount() {
        let waiting = counting
        counting = nil
        waiting?.resume()
    }

    /// Mostra o dia, começa e espera o primeiro pedido.
    func begin(_ list: [Recording], camera: Camera = nvr) async throws {
        covers.show(list, camera: camera, context: "a")
        covers.start()
        try await until { grabs.count == 1 }
    }

    /// Responde o pedido em curso e espera o próximo ou o fim.
    func step(_ outcome: CoverGrab.Outcome) async throws {
        let count = grabs.count
        answer(outcome)
        try await until { grabs.count > count || covers.phase == .idle }
    }
}

@MainActor
struct DayCoversTests {
    @Test func alarmsThenMotionThenRest() {
        let list = [recording(5, kind: "M"), recording(0), recording(4, kind: "A"), recording(1, kind: "H"),
                    recording(2, kind: "M"), recording(3, kind: "A"), recording(6, kind: "A", ext: "jpg")]
        #expect(DayCoversScope.all.pick(list) == [list[5], list[2], list[4], list[0], list[1], list[3]])
        #expect(DayCoversScope.alarmsAndMotion.pick(list) == [list[5], list[2], list[4], list[0]])
        #expect(DayCoversScope.off.pick(list).isEmpty)
    }

    @Test func wholeDayOnNVRAndCardNotOnvif() {
        var other = card
        other.onvif = OnvifInfo()
        #expect(DayCoversScope.of(nvr) == .all)
        #expect(DayCoversScope.of(card) == .all)
        #expect(DayCoversScope.of(other) == .off)
    }

    @Test func skipsWhatIsOnTheMac() async throws {
        let fake = Fake()
        fake.localAnswers = [day[0].fileName]
        try await fake.begin(Array(day.prefix(2)))
        #expect(fake.names == [day[1].fileName])
        #expect(fake.covers.phase == .running(done: 1, total: 2))
        try await fake.step(picture)
        #expect(fake.covers.note == "Miniaturas do dia prontas.")
        try await until { fake.covers.left == 0 }
    }

    @Test func videoGoesFirst() async throws {
        let fake = Fake()
        try await fake.begin(Array(day.prefix(2)))
        fake.isBusy = true
        fake.log = []
        fake.covers.videoWillOpen()
        #expect(fake.abandons == 1)
        #expect(fake.covers.phase == .waiting(done: 0, total: 2))
        fake.answer(.cancelled)
        try await until { fake.pauses >= 3 }
        #expect(fake.log.first == "pause")
        #expect(fake.grabs.count == 1)
        #expect(fake.covers.phase == .waiting(done: 0, total: 2))
        fake.isBusy = false
        try await until { fake.grabs.count == 2 }
        #expect(fake.names == [day[0].fileName, day[0].fileName])
        #expect(fake.covers.phase == .running(done: 0, total: 2))
    }

    @Test func frameAlreadyThereWhenVideoOpensIsKept() async throws {
        let fake = Fake()
        try await fake.begin(Array(day.prefix(2)))
        fake.covers.videoWillOpen()
        fake.log = []
        try await fake.step(picture)
        #expect(fake.log.first == "pause")
        #expect(fake.savedOn == [nvr.id])
        #expect(fake.names == [day[0].fileName, day[1].fileName])
        #expect(fake.covers.phase == .running(done: 1, total: 2))
    }

    @Test func failureWhileVideoOpensDoesNotCount() async throws {
        let fake = Fake()
        try await fake.begin([day[0]])
        fake.covers.videoWillOpen()
        try await fake.step(broken)
        #expect(fake.names == [day[0].fileName, day[0].fileName])
        try await fake.step(picture)
        #expect(fake.covers.note == "Miniaturas do dia prontas.")
    }

    @Test func videoWillOpenWhileWaitingCountsAgain() async throws {
        let fake = Fake()
        fake.isBusy = true
        fake.holdPause = true
        fake.covers.videoWillOpen()
        #expect(fake.abandons == 0)
        #expect(fake.covers.phase == .idle)
        fake.covers.show([day[0]], camera: nvr, context: "a")
        fake.covers.start()
        try await until { fake.pauses == 1 }
        #expect(fake.covers.phase == .waiting(done: 0, total: 1))
        #expect(fake.grabs.isEmpty)
        fake.covers.videoWillOpen()
        fake.isBusy = false
        fake.resume()
        try await until { fake.pauses == 2 }
        #expect(fake.grabs.isEmpty)
        fake.resume()
        try await until { fake.grabs.count == 1 }
    }

    @Test func unexpectedCancelPausesAndRetries() async throws {
        let fake = Fake()
        try await fake.begin([day[0]])
        fake.log = []
        try await fake.step(.cancelled)
        #expect(fake.log.first == "pause")
        #expect(fake.names == [day[0].fileName, day[0].fileName])
    }

    @Test func threeFailuresInARowStop() async throws {
        let fake = Fake()
        try await fake.begin(day)
        for outcome in [picture, picture, picture, picture, broken, .timeout] { try await fake.step(outcome) }
        #expect(fake.covers.phase == .running(done: 6, total: 8))
        try await fake.step(broken)
        #expect(fake.covers.phase == .idle)
        #expect(fake.grabs.count == 7)
        #expect(fake.covers.note == "O equipamento parou de responder. 4 miniaturas ficaram prontas.")
        try await until { fake.covers.left == 4 }
    }

    @Test func stoppedNoteWithOneOrNone() async throws {
        let one = Fake()
        try await one.begin(Array(day.prefix(4)))
        for outcome in [picture, broken, broken, broken] { try await one.step(outcome) }
        #expect(one.covers.note == "O equipamento parou de responder. 1 miniatura ficou pronta.")

        let none = Fake()
        try await none.begin(day)
        for outcome in [broken, broken, broken] { try await none.step(outcome) }
        #expect(none.covers.note == "O equipamento parou de responder.")
    }

    @Test func successResetsTheFailureCount() async throws {
        let fake = Fake()
        fake.localAnswers = [day[5].fileName]
        try await fake.begin(day)
        for outcome in [broken, broken, picture, broken, broken] { try await fake.step(outcome) }
        // O sexto veio do Mac: a conta zera e as duas falhas seguintes não param.
        #expect(fake.names.last == day[6].fileName)
        try await fake.step(broken)
        try await fake.step(broken)
        #expect(fake.covers.phase == .idle)
        #expect(fake.covers.note == "6 vídeos não abriram.")
    }

    @Test func oneFailureAtTheEnd() async throws {
        let fake = Fake()
        try await fake.begin(Array(day.prefix(3)))
        for outcome in [picture, broken, picture] { try await fake.step(outcome) }
        #expect(fake.covers.note == "1 vídeo não abriu.")
        #expect(fake.savedOn.count == 2)
        try await until { fake.covers.left == 1 }
    }

    @Test func nothingMissingOpensNothing() async throws {
        let fake = Fake()
        fake.onMac = [day[0].fileName]
        fake.covers.show([day[0]], camera: nvr, context: "a")
        try await until { fake.covers.left == 0 }
        fake.covers.start()
        try await until { fake.covers.phase == .idle }
        #expect(fake.grabs.isEmpty)
    }

    @Test func neverTwoAtOnce() async throws {
        let fake = Fake()
        try await fake.begin(Array(day.prefix(2)))
        fake.covers.start()
        fake.covers.stop()
        #expect(fake.covers.phase == .idle)
        #expect(fake.abandons == 1)
        fake.covers.start()
        #expect(fake.covers.phase != .idle)
        try await Task.sleep(for: .milliseconds(30))
        #expect(fake.grabs.count == 1)
        fake.answer(.cancelled)
        try await until { fake.grabs.count == 2 }
        #expect(fake.most == 1)
        #expect(fake.covers.note == nil)
    }

    @Test func stopRecountsWithoutNote() async throws {
        let fake = Fake()
        try await fake.begin(Array(day.prefix(3)))
        try await fake.step(picture)
        fake.covers.stop()
        #expect(fake.covers.note == nil)
        try await until { fake.covers.left == 2 }
        // O quadro que chega depois vai para a câmera de onde veio, e a conta acompanha.
        fake.answer(picture)
        try await until { fake.covers.left == 1 }
        #expect(fake.savedOn == [nvr.id, nvr.id])
        #expect(fake.grabs.count == 2)
    }

    @Test func otherCameraStopsAndKeepsOwner() async throws {
        let fake = Fake()
        try await fake.begin(Array(day.prefix(2)))
        fake.covers.show([day[5], day[6], day[7]], camera: card, context: "b")
        #expect(fake.covers.phase == .idle)
        #expect(fake.abandons == 1)
        #expect(fake.covers.left == nil)
        fake.answer(picture)
        try await until { fake.covers.left == 3 }
        try await Task.sleep(for: .milliseconds(30))
        #expect(!fake.savedOn.contains(card.id))
        #expect(fake.grabs.count == 1)
    }

    @Test func noteGoesWithTheContextAndTheNextRun() async throws {
        let fake = Fake()
        try await fake.begin([day[0]])
        try await fake.step(picture)
        #expect(fake.covers.note != nil)
        fake.covers.show([day[0]], camera: nvr, context: "a")
        #expect(fake.covers.note != nil)
        fake.covers.start()
        #expect(fake.covers.note == nil)
        try await until { fake.covers.phase == .idle }
        fake.covers.show([], camera: nil, context: "a")
        #expect(fake.covers.note == nil)
        #expect(fake.covers.left == nil)
    }

    @Test func oldCountDoesNotWriteOnTheNewContext() async throws {
        let fake = Fake()
        fake.holdCount = true
        fake.covers.show(day, camera: nvr, context: "a")
        try await until { fake.counts == 1 }
        fake.covers.show([day[0]], camera: card, context: "b")
        try await until { fake.covers.left == 1 }
        fake.finishCount()
        try await Task.sleep(for: .milliseconds(30))
        #expect(fake.covers.left == 1)
    }

    @Test func sameDaySearchedAgainGoesOn() async throws {
        let fake = Fake()
        try await fake.begin(Array(day.prefix(2)))
        fake.covers.show(Array(day.prefix(3)), camera: nvr, context: "a")
        #expect(fake.covers.phase == .running(done: 0, total: 2))
        #expect(fake.abandons == 0)
        try await fake.step(picture)
        try await fake.step(picture)
        #expect(fake.covers.phase == .idle)
        try await until { fake.covers.left == 1 }
    }

    @Test func downloadOnSameDeviceReleasesAtOnce() async throws {
        let fake = Fake()
        try await fake.begin([day[0]])
        fake.holdPause = true
        fake.covers.downloadsChanged([("192.0.2.11:\(nvr.dvripPort)", .waiting)])
        #expect(fake.abandons == 0)
        fake.covers.downloadsChanged([("192.0.2.10:\(nvr.dvripPort)", .waiting)])
        #expect(fake.abandons == 1)
        #expect(fake.covers.phase == .waiting(done: 0, total: 1))
        fake.covers.stop()
    }

    @Test func noteGoesAwayOnTheNextAction() async throws {
        let fake = Fake()
        try await fake.begin([day[0]])
        try await fake.step(picture)
        #expect(fake.covers.note != nil)
        fake.covers.videoWillOpen()
        #expect(fake.covers.note == nil)
        fake.covers.show([day[1]], camera: nvr, context: "a")
        fake.covers.start()
        try await until { fake.grabs.count == 2 }
        try await fake.step(picture)
        #expect(fake.covers.note != nil)
        fake.covers.dismissNote()
        #expect(fake.covers.note == nil)
    }
}
