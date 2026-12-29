import Foundation
import Testing
@testable import VMSNext

private let nvr = "192.0.2.1:34567"
private let cam = "192.0.2.2:34567"

private func slot(_ device: String, _ state: RecordingDownload.State = .waiting) -> DownloadOrder.Slot {
    DownloadOrder.Slot(id: UUID(), device: device, state: state)
}

struct DownloadQueueTests {
    @Test func onePerDevice() {
        let slots = [slot(nvr), slot(nvr), slot(cam)]
        #expect(DownloadOrder.ready(slots) == [slots[0].id, slots[2].id])
    }

    @Test func failureDoesNotStopQueue() {
        let slots = [slot(nvr, .failed("x")), slot(nvr)]
        #expect(DownloadOrder.ready(slots) == [slots[1].id])
    }

    @Test func positions() {
        let slots = [slot(nvr, .running), slot(nvr), slot(nvr, .cancelled), slot(cam), slot(nvr), slot(nvr)]
        #expect(DownloadOrder.position(of: slots[1].id, in: slots) == 1)
        #expect(DownloadOrder.position(of: slots[4].id, in: slots) == 2)
        #expect(DownloadOrder.position(of: slots[5].id, in: slots) == 3)
        #expect(DownloadOrder.position(of: slots[3].id, in: slots) == 1)
        #expect(DownloadOrder.position(of: slots[0].id, in: slots) == nil)
        #expect(DownloadOrder.position(of: slots[2].id, in: slots) == nil)
        #expect(DownloadOrder.position(of: UUID(), in: slots) == nil)
    }

    @Test func waitsForRunning() {
        // O que baixa vem depois na lista: ainda assim o equipamento está ocupado.
        let slots = [slot(nvr), slot(nvr, .running), slot(cam)]
        #expect(DownloadOrder.ready(slots) == [slots[2].id])
    }

    @Test func cutStreamIsNotWhole() {
        let end = Date(timeIntervalSince1970: 1000)
        #expect(!StreamEnd.isWhole(clean: false, lastKey: end.addingTimeInterval(-60), recordingEnd: end))
        #expect(StreamEnd.isWhole(clean: false, lastKey: end.addingTimeInterval(-10), recordingEnd: end))
        #expect(StreamEnd.isWhole(clean: true, lastKey: end.addingTimeInterval(-60), recordingEnd: end))
        #expect(StreamEnd.isWhole(clean: true, lastKey: nil, recordingEnd: end))
        #expect(!StreamEnd.isWhole(clean: false, lastKey: nil, recordingEnd: end))
    }

    @Test func silentDeviceIsStalled() {
        #expect(!DownloadStall.isStalled(lastData: 100, now: 159))
        #expect(DownloadStall.isStalled(lastData: 100, now: 160))
        // Sem pedido feito, ou com a transmissão terminada, não há o que esperar.
        #expect(!DownloadStall.isStalled(lastData: nil, now: 10_000))
    }
}
