import Foundation
import Testing
@testable import VMSNext

/// Verificação falsa: conta as chamadas e pode ficar presa até o teste liberar.
@MainActor private final class FakeCheck {
    var calls: [String] = []
    var online = true
    var hold = false

    func run(_ device: DeviceMonitor.Device) async -> DeviceMonitor.Device {
        calls.append(device.id)
        repeat { try? await Task.sleep(for: .milliseconds(10)) } while hold
        var device = device
        device.online = online
        if !online { device.error = "fora do ar" }
        return device
    }

    func monitor() -> DeviceMonitor { DeviceMonitor(check: { await self.run($0) }) }
}

private let single = Camera(name: "Frente", host: "192.0.2.11")
private let channels = (1 ... 3).map { Camera(name: "Canal \($0)", host: "192.0.2.20", channel: $0, group: "NVR") }

@MainActor @Suite struct DeviceMonitorTests {
    @Test func oneDevicePerEndpoint() {
        let cameras = [Camera(name: "A", host: "192.0.2.10", channel: 1), Camera(name: "B", host: "192.0.2.10", channel: 2), single]
        let list = DeviceMonitor.devices(from: cameras + channels)
        #expect(list.map(\.id) == ["192.0.2.10:34567", "192.0.2.11:34567", "192.0.2.20:34567"])
        #expect(list.count == 3 && list[2].isRecorder && list[2].channels == 3 && list[2].name == "NVR")
    }

    @Test func stateFollowsDevice() async {
        let fake = FakeCheck()
        let monitor = fake.monitor()
        #expect(monitor.state(of: single) == .unknown)
        await monitor.refresh(cameras: [single])
        #expect(monitor.state(of: single) == .connected)
        fake.online = false
        await monitor.refresh(cameras: [single])
        #expect(monitor.state(of: single) == .offline)
    }

    @Test func liveOverridesDevice() async {
        let fake = FakeCheck()
        fake.online = false
        let monitor = fake.monitor()
        await monitor.refresh(cameras: [single])
        monitor.noteLive(single.id, .playing)
        #expect(monitor.state(of: single) == .connected)
        #expect(monitor.onlineCount == 1)
    }

    /// Aviso do ao vivo antes da lista: vale quando ela chega, e uma verificação com falha não derruba.
    @Test func earlyLiveSurvivesFailedCheck() async {
        let fake = FakeCheck()
        fake.online = false
        let monitor = fake.monitor()
        monitor.noteLive(channels[0].id, .playing)
        await monitor.refresh(cameras: channels)
        #expect(monitor.onlineCount == 1)
        #expect(monitor.summary == "1 de 1 conectados")
        #expect(monitor.devices.first?.error == nil)
        #expect(monitor.state(of: channels[1]) == .connected)
    }

    @Test func failedChannelKeepsRecorder() async {
        let monitor = FakeCheck().monitor()
        await monitor.refresh(cameras: channels)
        monitor.noteLive(channels[0].id, .failed("sem sinal", retrying: true))
        #expect(monitor.state(of: channels[0]) == .offline)
        #expect(monitor.state(of: channels[1]) == .connected)
        #expect(monitor.onlineCount == 1)
    }

    @Test func idleForgetsLive() async {
        let monitor = FakeCheck().monitor()
        await monitor.refresh(cameras: [single])
        monitor.noteLive(single.id, .failed("sem sinal", retrying: false))
        monitor.noteLive(single.id, .connecting)
        #expect(monitor.state(of: single) == .offline)
        monitor.noteLive(single.id, .idle)
        #expect(monitor.state(of: single) == .connected)
    }

    @Test func sameEndpointsCheckOnce() async {
        let fake = FakeCheck()
        let monitor = fake.monitor()
        var cameras = [single] + channels
        await monitor.refreshIfNeeded(cameras: cameras)
        await monitor.refreshIfNeeded(cameras: cameras)
        cameras[0].name = "Portão"
        cameras.removeLast()
        await monitor.refreshIfNeeded(cameras: cameras)
        #expect(fake.calls.sorted() == ["192.0.2.11:34567", "192.0.2.20:34567"])
        #expect(monitor.devices.map(\.name) == ["Portão", "NVR"])
        #expect(monitor.devices.map(\.channels) == [1, 2])
        #expect(monitor.devices.map(\.online) == [true, true])
    }

    @Test func newEndpointChecksAgain() async {
        let fake = FakeCheck()
        let monitor = fake.monitor()
        await monitor.refreshIfNeeded(cameras: [single])
        await monitor.refreshIfNeeded(cameras: [single, Camera(name: "Nova", host: "192.0.2.30")])
        #expect(fake.calls.contains("192.0.2.30:34567"))
        #expect(monitor.devices.map(\.online) == [true, true])
    }

    @Test func simultaneousRefreshesShareWork() async {
        let fake = FakeCheck()
        let monitor = fake.monitor()
        async let first: Void = monitor.refresh(cameras: [single] + channels)
        async let second: Void = monitor.refresh(cameras: [single] + channels)
        _ = await (first, second)
        #expect(fake.calls.count == 2)
        #expect(!monitor.checking)
    }

    /// Lista muda durante a verificação: o que saiu é descartado e o novo é verificado em seguida.
    @Test func listChangeDuringCheck() async {
        let fake = FakeCheck()
        fake.hold = true
        let monitor = fake.monitor()
        let first = Task { await monitor.refresh(cameras: [single] + channels) }
        while fake.calls.count < 2 { await Task.yield() }
        let second = Task { await monitor.refresh(cameras: [single, Camera(name: "Nova", host: "192.0.2.30")]) }
        while monitor.devices.last?.name != "Nova" { await Task.yield() }
        fake.hold = false
        await first.value
        await second.value
        #expect(monitor.devices.map(\.id) == ["192.0.2.11:34567", "192.0.2.30:34567"])
        #expect(monitor.devices.map(\.online) == [true, true])
        #expect(fake.calls.count == 4)
    }

    @Test func summaryTexts() async {
        let fake = FakeCheck()
        let monitor = fake.monitor()
        #expect(monitor.summary == "Nenhum equipamento")
        fake.hold = true
        let task = Task { await monitor.refresh(cameras: [single] + channels) }
        while fake.calls.count < 2 { await Task.yield() }
        #expect(monitor.summary == "Verificando…")
        fake.hold = false
        await task.value
        monitor.noteLive(single.id, .failed("sem sinal", retrying: false))
        #expect(monitor.summary == "2 de 2 conectados")
        fake.online = false
        await monitor.refresh(cameras: [single] + channels)
        monitor.noteLive(channels[0].id, .playing)
        #expect(monitor.summary == "1 de 2 conectados")
    }
}
