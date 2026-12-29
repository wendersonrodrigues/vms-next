import Foundation
import Testing
@testable import VMSNext

private let nvr = Camera(name: "Canal", host: "192.0.2.10", channel: 3, group: "NVR")

private func button(_ phase: DayCovers.Phase = .idle, left: Int? = 3, scope: DayCoversScope = .all,
                    measuring: Bool = false, searching: Bool = false) -> DayCoversButton
{
    DayCoversButton.of(phase, left: left, scope: scope, measuring: measuring, searching: searching)
}

struct DayCoversButtonTests {
    @Test func missingCoversStart() {
        let state = button()
        #expect(state.text == "Gerar miniaturas")
        #expect(state.help == "Guardar o primeiro quadro de cada vídeo do dia para achar mais rápido")
        #expect(state.count == nil)
        #expect(state.enabled && !state.stops)
    }

    @Test func alarmsAndMotionHasItsOwnHint() {
        #expect(button(scope: .alarmsAndMotion).help == "Guardar o primeiro quadro dos alarmes e movimentos do dia")
    }

    @Test func runningStops() {
        let state = button(.running(done: 12, total: 84))
        #expect(state.text == "Parar (12 de 84)")
        #expect(state.count == "12 de 84")
        #expect(state.enabled && state.stops)
    }

    @Test func waitingSaysWhy() {
        let state = button(.waiting(done: 12, total: 84))
        #expect(state.text == "Esperando (12 de 84)")
        #expect(state.help == "Continua quando o vídeo ou o download terminar")
        #expect(state.count == "12 de 84")
        #expect(state.enabled && state.stops)
    }

    @Test func nothingMissing() {
        let state = button(left: 0)
        #expect(state.text == "Miniaturas prontas")
        #expect(!state.enabled && !state.stops)
    }

    /// Buscando, só os baixados estão à vista: ainda não dá para dizer que nada falta.
    @Test func searchingIsNotReadyYet() {
        let state = button(left: 0, searching: true)
        #expect(state.text == "Gerar miniaturas")
        #expect(!state.enabled)
    }

    @Test func stillCounting() {
        let state = button(left: nil)
        #expect(state.text == "Gerar miniaturas")
        #expect(!state.enabled)
    }

    @Test func measureOrSearchBlockStartButNotStop() {
        #expect(!button(measuring: true).enabled)
        #expect(!button(searching: true).enabled)
        #expect(button(.running(done: 0, total: 2), measuring: true, searching: true).enabled)
        #expect(button(.waiting(done: 0, total: 2), searching: true).enabled)
    }

    @Test func whereItShows() {
        var onvif = nvr
        onvif.onvif = OnvifInfo()
        func shown(_ camera: Camera?, photos: Bool = false, videos: Bool = true, phase: DayCovers.Phase = .idle) -> Bool {
            DayCoversButton.isShown(camera: camera, photos: photos, hasVideos: videos, phase: phase)
        }
        #expect(shown(nvr))
        #expect(!shown(nil))
        #expect(!shown(onvif))
        #expect(!shown(nvr, photos: true))
        #expect(!shown(nvr, videos: false))
        // Buscando o dia de novo com a geração em andamento: o Parar continua.
        #expect(shown(nvr, videos: false, phase: .running(done: 0, total: 2)))
    }

    @Test func onlyTheSameDeviceMakesItWait() {
        var sameDevice = nvr
        sameDevice.channel = 5
        let other = Camera(name: "Outra", host: "192.0.2.11")
        func busy(_ playing: Camera?, uses: Bool, jobs: [(device: String, state: RecordingDownload.State)] = []) -> Bool {
            DayCoversHolder.busy(nvr, playing: playing, usesDevice: uses, jobs: jobs)
        }
        #expect(busy(sameDevice, uses: true))
        #expect(!busy(sameDevice, uses: false))
        #expect(!busy(other, uses: true))
        #expect(!busy(nil, uses: true))
        #expect(busy(nil, uses: false, jobs: [("192.0.2.10:\(nvr.dvripPort)", .waiting)]))
        #expect(!busy(nil, uses: false, jobs: [("192.0.2.11:\(nvr.dvripPort)", .waiting)]))
    }
}

struct RecordingListOwnerTests {
    private let day = Calendar.current.startOfDay(for: FakeStream.time(0))

    private func holds(_ target: String, camera: Camera = nvr, at date: Date? = nil, stream: Int = 0,
                       photos: Bool = false, channel: Camera.ID? = nil) -> Bool
    {
        RecordingBrowser.holds(RecordingBrowser.Query(target: target, day: day, stream: 0, photos: false),
                               camera: camera.id, day: date ?? day.addingTimeInterval(3600), stream: stream,
                               photos: photos, groupChannel: channel)
    }

    @Test func onlyTheAskedCameraDayStreamAndKind() {
        let own = nvr.id.uuidString
        #expect(holds(own))
        #expect(!holds(UUID().uuidString))
        #expect(!holds(own, at: day.addingTimeInterval(-3600)))
        #expect(!holds(own, stream: 1))
        #expect(!holds(own, photos: true))
        #expect(!RecordingBrowser.holds(nil, camera: nvr.id, day: day, stream: 0, photos: false, groupChannel: nil))
    }

    @Test func wholeNVRGoesByTheChosenChannel() {
        let target = "nvr:\(nvr.id.uuidString),\(UUID().uuidString)"
        #expect(holds(target, channel: nvr.id))
        #expect(!holds(target, channel: UUID()))
        #expect(!holds(target))
    }

    @Test func replayAsksTheDeviceOnlyWithoutTheWholeVideo() {
        #expect(RecordingPlayer.asksDevice(isLocal: false, wholeReceived: false))
        #expect(!RecordingPlayer.asksDevice(isLocal: false, wholeReceived: true))
        #expect(!RecordingPlayer.asksDevice(isLocal: true, wholeReceived: false))
    }
}
