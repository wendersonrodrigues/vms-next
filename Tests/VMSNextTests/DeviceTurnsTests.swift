import Foundation
import Testing
@testable import VMSNext

private let nvr = "192.0.2.1:34567"
private let cam = "192.0.2.2:34567"
private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func slot(_ device: String, _ state: RecordingDownload.State = .waiting) -> DownloadOrder.Slot {
    DownloadOrder.Slot(id: UUID(), device: device, state: state)
}

struct DeviceTurnsTests {
    private func ready(_ slots: [DownloadOrder.Slot], _ devices: [String: DeviceTurns.Device] = [:], at time: Date = now) -> [Int] {
        let ids = DeviceTurns.ready(slots, devices: devices, now: time)
        return slots.indices.filter { ids.contains(slots[$0].id) }
    }

    @Test func nvrChannelsShareTheTurn() {
        var channels = [Camera(name: "1", host: "192.0.2.1"), Camera(name: "2", host: "192.0.2.1")]
        channels[1].channel = 2
        let slots = channels.map { slot(DeviceTurns.key($0)) }
        #expect(slots[0].device == nvr)
        #expect(ready(slots) == [0])
        #expect(ready(slots, [nvr: .init(busy: true)]) == [])
    }

    @Test func twoCamerasTogether() {
        #expect(ready([slot(nvr), slot(nvr), slot(cam)]) == [0, 2])
        #expect(ready([slot(nvr), slot(cam)], [nvr: .init(busy: true)]) == [1])
    }

    @Test func waitsForClosedConnection() {
        let slots = [slot(nvr)]
        let devices = [nvr: DeviceTurns.Device(notBefore: now + 2)]
        #expect(ready(slots, devices) == [])
        #expect(ready(slots, devices, at: now + 1.9) == [])
        #expect(ready(slots, devices, at: now + 2) == [0])
    }

    /// Quem caiu passa na frente, mesmo vindo depois na lista, e os outros esperam por ele.
    @Test func retryHoldsTheDevice() {
        let slots = [slot(nvr), slot(nvr, .retrying(attempt: 1)), slot(cam)]
        let devices = [nvr: DeviceTurns.Device(notBefore: now + 5)]
        #expect(ready(slots, devices) == [2])
        #expect(ready(slots, devices, at: now + 5) == [1, 2])
    }

    @Test func playingAndBlockedStopOnlyTheDevice() {
        let slots = [slot(nvr), slot(cam)]
        #expect(ready(slots, [nvr: .init(playing: true)]) == [1])
        #expect(ready(slots, [nvr: .init(blocked: true)]) == [1])
    }

    /// Montando o MP4, o item continua `running`, mas já soltou o equipamento.
    @Test func mp4DoesNotHoldTheDevice() {
        #expect(ready([slot(nvr, .running), slot(nvr)]) == [1])
    }

    @Test func endedItemsDoNotCount() {
        #expect(ready([slot(nvr, .failed(.cut)), slot(nvr, .cancelled), slot(nvr, .finished), slot(nvr)]) == [3])
    }
}
