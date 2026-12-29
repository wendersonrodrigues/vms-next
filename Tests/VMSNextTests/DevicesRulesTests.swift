import Foundation
import Testing
@testable import VMSNext

@MainActor private func device(online: Bool?, totalMB: Int = 0, storageRead: Bool = true, error: String? = nil) -> DeviceMonitor.Device {
    let camera = Camera(name: "Frente", host: "192.0.2.11")
    return DeviceMonitor.Device(id: DeviceMonitor.endpoint(of: camera), name: camera.name, address: camera.host,
                                isRecorder: false, channels: 1, camera: camera, online: online, error: error,
                                totalMB: totalMB, storageRead: storageRead)
}

@MainActor @Suite struct DevicesRulesTests {
    @Test func rowsGroupRecorderChannels() {
        let channels = (1 ... 6).map { Camera(name: "Canal \($0)", host: "192.0.2.20", channel: $0, group: "NVR") }
        let single = [Camera(name: "Frente", host: "192.0.2.11"), Camera(name: "Lente 2", host: "192.0.2.11", channel: 2)]
        let rows = DevicesRules.rows(from: channels + single)
        #expect(rows.map(\.name) == ["Frente", "Lente 2", "NVR"])
        #expect(rows.map(\.isRecorder) == [false, false, true])
        #expect(rows[2].channels == 6)
        #expect(rows[2].camera.id == channels[0].id)
        #expect(rows[2].kind == "Gravador, 6 canais")
        #expect(Set(rows.map(\.id)).count == 3)
    }

    @Test func kind() {
        var onvif = Camera(name: "Sala", host: "192.0.2.12")
        onvif.onvif = OnvifInfo()
        var branded = onvif
        branded.onvif?.manufacturer = "Marca"
        let channel = Camera(name: "Canal 1", host: "192.0.2.20", group: "NVR")
        let rows = DevicesRules.rows(from: [Camera(name: "Frente", host: "192.0.2.11"), onvif, branded, channel])
        #expect(rows.map(\.kind) == ["Câmera Xiongmai", "Câmera ONVIF", "Câmera ONVIF · Marca", "Gravador, 1 canal"])
    }

    @Test func recordsIn() {
        func camera(_ device: DeviceMonitor.Device?, linked: Bool) -> String {
            DevicesRules.recordsIn(isRecorder: false, device: device, linkedToRecorder: linked)
        }
        #expect(camera(device(online: true, totalMB: 60000), linked: false) == "Cartão")
        #expect(camera(device(online: true, totalMB: 60000), linked: true) == "Cartão e NVR")
        #expect(camera(device(online: true), linked: true) == "NVR")
        #expect(camera(device(online: true), linked: false) == "Sem cartão")
        #expect(camera(device(online: false), linked: true) == "NVR")
        #expect(camera(device(online: false), linked: false) == "—")
        #expect(camera(nil, linked: false) == "—")
        // Conectado (ao vivo tocando) mas sem o disco lido: o equipamento não informou.
        #expect(camera(device(online: true, storageRead: false), linked: false) == "—")
        #expect(camera(device(online: true, storageRead: false), linked: true) == "NVR")

        func recorder(_ device: DeviceMonitor.Device?) -> String {
            DevicesRules.recordsIn(isRecorder: true, device: device, linkedToRecorder: false)
        }
        #expect(recorder(device(online: true, totalMB: 60000)) == "HD do NVR")
        #expect(recorder(device(online: true)) == "Sem disco")
        #expect(recorder(device(online: false)) == "—")
        #expect(recorder(device(online: true, storageRead: false)) == "—")
        #expect(recorder(nil) == "—")
    }

    @Test func status() {
        #expect(DevicesRules.status(device(online: nil), checking: true) == .checking)
        #expect(DevicesRules.status(device(online: nil), checking: false) == .unknown)
        #expect(DevicesRules.status(nil, checking: false) == .unknown)
        #expect(DevicesRules.status(device(online: true), checking: true) == .online)
        #expect(DevicesRules.status(device(online: false, error: "Senha não definida"), checking: false)
            == .offline("Senha não definida"))
    }

    @Test func layout() {
        #expect(DevicesRules.layout(width: 899) == .compact)
        #expect(DevicesRules.layout(width: 900) == .full)
    }
}
