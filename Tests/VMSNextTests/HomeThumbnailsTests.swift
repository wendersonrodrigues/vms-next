import AVFoundation
import Foundation
import Testing
@testable import VMSNext

private func camera(_ host: String, _ channel: Int = 1, group: String? = nil) -> Camera {
    Camera(name: "Câmera \(host) \(channel)", host: "192.0.2.\(host)", channel: channel, group: group)
}

private func picture() -> CGImage {
    CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
}

private let moment = Date(timeIntervalSinceReferenceDate: 800_000_000)

/// Pedidos de quadro que o teste responde quando quiser.
@MainActor
private final class FakeGrab {
    private(set) var asked: [Camera] = []
    /// Pedidos que já tinham sido cancelados quando a resposta chegou.
    private(set) var cancelled: [Camera.ID] = []
    private var waiting: [(id: Camera.ID, answer: CheckedContinuation<ThumbnailResult, Never>)] = []
    var now = moment

    func model() -> HomeThumbnails {
        HomeThumbnails(grab: { await self.grab($0) }, now: { self.now })
    }

    private func grab(_ camera: Camera) async -> ThumbnailResult {
        asked.append(camera)
        let result = await withCheckedContinuation { waiting.append((camera.id, $0)) }
        if Task.isCancelled { cancelled.append(camera.id) }
        return result
    }

    /// Responde o pedido mais antigo da câmera.
    func answer(_ camera: Camera, _ result: ThumbnailResult) async {
        guard let index = waiting.firstIndex(where: { $0.id == camera.id }) else {
            Issue.record("sem pedido para \(camera.name)")
            return
        }
        waiting.remove(at: index).answer.resume(returning: result)
        await settle()
    }
}

/// Deixa as tarefas criadas na principal andarem: várias voltas na fila, para não depender de quão ocupado o Mac está.
@MainActor
private func settle() async {
    for _ in 0 ..< 10 { try? await Task.sleep(for: .milliseconds(5)) }
}

struct ThumbnailQueueTests {
    private func next(_ cameras: [Camera], _ state: [Camera.ID: Thumbnail] = [:], running: Set<Camera.ID> = []) -> [Camera.ID] {
        ThumbnailQueue.next(cameras, state: state, running: running, now: moment).map(\.id)
    }

    @Test func firstRoundTakesTwo() {
        let list = [camera("1"), camera("2"), camera("3")]
        #expect(next(list) == [list[0].id, list[1].id])
        #expect(next(list, running: [list[0].id]) == [list[1].id])
        #expect(next(list, running: [list[0].id, list[1].id]) == [])
    }

    @Test func onePerDevice() {
        let list = [camera("1", 1), camera("1", 2), camera("2")]
        #expect(next(list) == [list[0].id, list[2].id])
        #expect(next(list, running: [list[0].id]) == [list[2].id])
    }

    @Test func waitsAMinute() {
        let one = camera("1")
        #expect(next([one], [one.id: Thumbnail(lastTry: moment.addingTimeInterval(-59))]) == [])
        #expect(next([one], [one.id: Thumbnail(lastTry: moment.addingTimeInterval(-60))]) == [one.id])
    }

    @Test func failedGoesLast() {
        let list = [camera("1"), camera("2"), camera("3")]
        let state = [list[0].id: Thumbnail(lastTry: moment.addingTimeInterval(-200), problem: .noAnswer),
                     list[1].id: Thumbnail(lastTry: moment.addingTimeInterval(-70))]
        #expect(next(list, state) == [list[2].id, list[1].id])
    }

    @Test func refusedPasswordStops() {
        let list = [camera("1"), camera("2")]
        let state = [list[0].id: Thumbnail(lastTry: .distantPast, problem: .refused),
                     list[1].id: Thumbnail(lastTry: .distantPast, problem: .noPassword)]
        #expect(next(list, state) == [])
    }

    @Test func recorderChannelsOnlyWithoutCameras() {
        let channels = [camera("9", 1, group: "Gravador"), camera("9", 2, group: "Gravador")]
        let alone = camera("1")
        #expect(ThumbnailQueue.cameras(from: channels + [alone]) == [alone])
        #expect(ThumbnailQueue.cameras(from: channels) == channels)
    }
}

@MainActor
struct HomeThumbnailsTests {
    @Test func failureKeepsLastImage() async {
        let fake = FakeGrab()
        let model = fake.model()
        let one = camera("1")
        model.update(cameras: [one])
        model.start()
        await settle()
        await fake.answer(one, .image(picture()))
        let image = model.items[one.id]?.image
        #expect(image != nil)
        #expect(model.items[one.id]?.date == moment)

        model.stop()
        fake.now = moment.addingTimeInterval(60)
        model.start()
        await settle()
        await fake.answer(one, .noAnswer)
        #expect(model.items[one.id]?.image === image)
        #expect(model.items[one.id]?.date == moment)
        #expect(model.items[one.id]?.problem == .noAnswer)
        model.stop()
    }

    @Test func editedCameraDropsImage() async {
        await checkEdit { $0.host = "192.0.2.99" }
        await checkEdit { $0.username += "9" }
        await checkEdit { $0.pathTemplate += "9" }
        await checkEdit { $0.channel += 1 }
        await checkEdit { $0.rtspPort += 1 }
        await checkEdit { $0.dvripPort += 1 }
        await checkEdit { $0.liveSource = .dvrip }
    }

    /// Com imagem guardada e outro pedido em curso, muda a conexão.
    private func checkEdit(_ edit: (inout Camera) -> Void) async {
        let fake = FakeGrab()
        let model = fake.model()
        var one = camera("1")
        model.update(cameras: [one])
        model.start()
        await settle()
        await fake.answer(one, .image(picture()))
        model.stop()
        fake.now = moment.addingTimeInterval(60)
        model.start()
        await settle()

        one.name = "Outro nome"
        model.update(cameras: [one])
        await settle()
        #expect(model.items[one.id]?.image != nil)
        #expect(fake.asked.count == 2)

        edit(&one)
        model.update(cameras: [one])
        await settle()
        #expect(model.items[one.id] == nil)
        #expect(fake.asked.count == 3)
        // A resposta do pedido antigo chega com o novo em curso.
        await fake.answer(one, .image(picture()))
        #expect(model.items[one.id] == nil)
        #expect(fake.cancelled == [one.id])
        await fake.answer(one, .noAnswer)
        #expect(model.items[one.id]?.image == nil)
        #expect(model.items[one.id]?.problem == .noAnswer)
        model.stop()
    }

    @Test func removedCameraLeaves() async {
        let fake = FakeGrab()
        let model = fake.model()
        let one = camera("1"), two = camera("2")
        model.update(cameras: [one, two])
        model.start()
        await settle()
        await fake.answer(one, .image(picture()))
        model.update(cameras: [])
        #expect(model.items.isEmpty)
        await fake.answer(two, .image(picture()))
        #expect(model.items.isEmpty)
        #expect(fake.cancelled == [two.id])
        model.stop()
    }

    @Test func finishingStartsTheNext() async {
        let fake = FakeGrab()
        let model = fake.model()
        let list = [camera("1"), camera("2"), camera("3")]
        model.update(cameras: list)
        model.start()
        await settle()
        #expect(fake.asked.count == 2)
        await fake.answer(list[0], .noAnswer)
        #expect(fake.asked.map(\.id) == list.map(\.id))
        model.stop()
    }

    @Test func leavingReleasesOnce() async {
        let fake = FakeGrab()
        let model = fake.model()
        let list = [camera("1"), camera("2"), camera("3")]
        model.update(cameras: list)
        model.start()
        model.start()
        await settle()
        model.stop()
        await fake.answer(list[0], .image(picture()))
        await fake.answer(list[1], .refused)
        #expect(fake.cancelled == [list[0].id, list[1].id])
        #expect(fake.asked.count == 2)
        #expect(model.items.isEmpty)
        // Cancelado não conta como tentativa.
        model.start()
        await settle()
        #expect(fake.asked.map(\.id) == [list[0].id, list[1].id, list[0].id, list[1].id])
        model.stop()
    }

    @Test func returningWithinAMinuteAsksNothing() async {
        let fake = FakeGrab()
        let model = fake.model()
        let one = camera("1")
        model.update(cameras: [one])
        model.start()
        await settle()
        await fake.answer(one, .image(picture()))
        model.stop()
        fake.now = moment.addingTimeInterval(30)
        model.start()
        await settle()
        #expect(fake.asked.count == 1)
        model.stop()
    }

    @Test func retryRefusedAsksAgain() async {
        let fake = FakeGrab()
        let model = fake.model()
        let one = camera("1"), two = camera("2")
        model.update(cameras: [one, two])
        model.start()
        await settle()
        await fake.answer(one, .refused)
        await fake.answer(two, .noAnswer)
        model.stop()
        fake.now = moment.addingTimeInterval(30)
        model.start()
        await settle()
        #expect(fake.asked.count == 2)
        model.retryRefused()
        await settle()
        #expect(fake.asked.map(\.id) == [one.id, two.id, one.id])
        #expect(model.items[one.id]?.problem == nil)
        #expect(model.items[two.id]?.problem == .noAnswer)
        model.stop()
    }

    /// O pedido que já estava em curso usava a senha antiga: a recusa dele não conta.
    @Test func retryDuringARequestIgnoresItsRefusal() async {
        for old in [ThumbnailResult.refused, .noPassword] {
            let fake = FakeGrab()
            let model = fake.model()
            let one = camera("1")
            model.update(cameras: [one])
            model.start()
            await settle()
            model.retryRefused()
            await fake.answer(one, old)
            #expect(model.items[one.id] == nil)
            #expect(fake.asked.count == 2)
            // O pedido feito depois para na recusa, sem repetir.
            await fake.answer(one, old)
            #expect(model.items[one.id]?.problem != nil)
            #expect(fake.asked.count == 2)
            model.stop()
        }
    }

    @Test func retryDuringARequestKeepsItsImage() async {
        let fake = FakeGrab()
        let model = fake.model()
        let one = camera("1")
        model.update(cameras: [one])
        model.start()
        await settle()
        model.retryRefused()
        await fake.answer(one, .image(picture()))
        #expect(model.items[one.id]?.image != nil)
        #expect(fake.asked.count == 1)
        model.stop()
    }

    /// A senha pode mudar com o Início fora da tela: vale a revisão vista da última vez.
    @Test func newPasswordRevisionRetries() async {
        let fake = FakeGrab()
        let model = fake.model()
        let one = camera("1")
        model.update(cameras: [one])
        model.passwords(revision: 3)
        model.start()
        await settle()
        await fake.answer(one, .refused)
        model.passwords(revision: 3)
        await settle()
        #expect(fake.asked.count == 1)
        model.passwords(revision: 4)
        await settle()
        #expect(fake.asked.count == 2)
        model.stop()
    }
}

@MainActor
struct ThumbnailGrabberTests {
    @Test func choosesTheVideo() {
        func choose(_ main: LiveStream.Status?, _ sub: LiveStream.Status?) -> StreamQuality {
            ThumbnailGrabber.choose(main: main, sub: sub)
        }
        #expect(choose(nil, nil) == .sub)
        #expect(choose(.playing, .playing) == .sub)
        #expect(choose(.playing, .connecting) == .main)
        #expect(choose(.connecting, .playing) == .sub)
        #expect(choose(.connecting, nil) == .main)
        #expect(choose(.connecting, .connecting) == .sub)
        #expect(choose(nil, .idle) == .sub)
    }

    @Test func statusBecomesResult() {
        func result(_ status: LiveStream.Status, started: Bool = true) -> String? {
            ThumbnailGrabber.failure(status, started: started).map { "\($0)" }
        }
        #expect(result(.idle, started: false) == nil)
        #expect(result(.idle) == "noAnswer")
        #expect(result(.connecting) == nil)
        #expect(result(.playing) == nil)
        #expect(result(.needsPassword) == "noPassword")
        #expect(result(.failed("x", retrying: false)) == "refused")
        #expect(result(.failed("x", retrying: true)) == "noAnswer")
    }

    @Test func onlyOneKeyframeAtATime() {
        let gate = KeyframeGate()
        #expect(gate.claim())
        #expect(!gate.claim())
        gate.reopen()
        #expect(gate.claim())
    }

    @Test func recognizesKeyframes() throws {
        let builder = SampleBufferBuilder(track: SDPVideoTrack(codec: .h264, payloadType: 0, control: "", parameterSets: []))
        let sets = [Data([0x67, 0x42, 0x00, 0x1E, 0xAB, 0x40, 0x50, 0x1E, 0xC8]), Data([0x68, 0xCE, 0x3C, 0x80])]
        let key = try #require(builder.makeSampleBuffer(nalus: sets + [Data([0x65, 0x88, 0x84, 0x00])], corrupted: false))
        let delta = try #require(builder.makeSampleBuffer(nalus: [Data([0x41, 0x9A, 0x00, 0x00])], corrupted: false))
        #expect(ThumbnailGrabber.isKeyframe(key))
        #expect(!ThumbnailGrabber.isKeyframe(delta))
    }

    @Test func withoutStoreThereIsNoAnswer() async {
        let result = await ThumbnailGrabber(hub: LiveStreamHub()).grab(camera("1"))
        #expect("\(result)" == "noAnswer")
    }

    /// Um vídeo já aberto por outro (nada é conectado): o pedido entra nele e sai uma vez só.
    private func held(timeout: TimeInterval = 10) -> (LiveStreamHub, ThumbnailGrabber, Camera, String) {
        let hub = LiveStreamHub()
        let one = camera("1")
        let key = LiveStreamHub.key(one, .sub)
        _ = hub.acquire(key, name: "Quadro")
        return (hub, ThumbnailGrabber(hub: hub, timeout: timeout), one, key)
    }

    @Test func timeoutReleasesOnce() async {
        let (hub, grabber, one, key) = held(timeout: 0.05)
        let result = await grabber.grab(one, password: "x", source: .rtsp)
        #expect("\(result)" == "noAnswer")
        #expect(hub.users(key) == 1)
        #expect(hub.users(LiveStreamHub.key(one, .main)) == 0)
    }

    @Test func cancellingReleasesAtOnce() async {
        let (hub, grabber, one, key) = held()
        let task = Task { await grabber.grab(one, password: "x", source: .rtsp) }
        await settle()
        #expect(hub.users(key) == 2)
        task.cancel()
        _ = await task.value
        #expect(hub.users(key) == 1)
    }

    @Test func cancellingDVRIPHoldsForASecond() async {
        let (hub, grabber, one, key) = held()
        let task = Task { await grabber.grab(one, password: "x", source: .dvrip) }
        await settle()
        task.cancel()
        _ = await task.value
        // O pedido já terminou e o vídeo ainda está seguro.
        #expect(hub.users(key) == 2)
        for _ in 0 ..< 100 where hub.users(key) == 2 { try? await Task.sleep(for: .milliseconds(50)) }
        #expect(hub.users(key) == 1)
    }

    @Test func offScreenUseStaysOutOfActive() {
        let hub = LiveStreamHub()
        let key = "quadro-de-teste"
        _ = hub.stream(for: key)
        #expect(hub.acquire(key, name: "Início", onScreen: false))
        #expect(hub.active.isEmpty)
        #expect(hub.names[key] == nil)
        #expect(hub.existing(key) != nil)
        #expect(!hub.acquire(key, name: "Frente"))
        #expect(hub.users(key) == 2)
        #expect(hub.active.map(\.name) == ["Frente"])
        hub.release(key, onScreen: false)
        #expect(hub.users(key) == 1)
        #expect(hub.active.count == 1)
    }
}
