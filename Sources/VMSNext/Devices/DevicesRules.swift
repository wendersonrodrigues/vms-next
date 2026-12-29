import Foundation

/// Uma linha da tabela de Dispositivos: uma por câmera avulsa e uma por NVR.
struct DeviceRow: Identifiable {
    let id: String
    let name: String
    /// A câmera avulsa, ou o primeiro canal do NVR.
    let camera: Camera
    let isRecorder: Bool
    let channels: Int

    var kind: String {
        if isRecorder {
            return channels == 1 ? String(localized: "Gravador, 1 canal") : String(localized: "Gravador, \(channels) canais")
        }
        guard let onvif = camera.onvif else { return String(localized: "Câmera Xiongmai") }
        let kind = String(localized: "Câmera ONVIF")
        return onvif.manufacturer.map { "\(kind) · \($0)" } ?? kind
    }
}

/// Contas da tela de Dispositivos, sem interface.
enum DevicesRules {
    enum Status: Equatable { case checking, online, offline(String?), unknown }

    enum Layout { case full, compact }

    /// Na ordem da tela: as avulsas e depois um item por NVR.
    static func rows(from cameras: [Camera]) -> [DeviceRow] {
        var rows = cameras.filter { $0.group == nil }.map {
            DeviceRow(id: $0.id.uuidString, name: $0.name, camera: $0, isRecorder: false, channels: 1)
        }
        var seen = Set<String>()
        for group in cameras.compactMap(\.group) where seen.insert(group).inserted {
            let channels = cameras.filter { $0.group == group }
            rows.append(DeviceRow(id: "group-\(group)", name: group, camera: channels[0], isRecorder: true,
                                  channels: channels.count))
        }
        return rows
    }

    static func status(_ device: DeviceMonitor.Device?, checking: Bool) -> Status {
        switch device?.online {
        case .some(true): return .online
        case .some(false): return .offline(device?.error)
        case .none: return checking ? .checking : .unknown
        }
    }

    /// Onde as gravações ficam, pelo que o app sabe; "—" quando o equipamento não respondeu ou não informou.
    static func recordsIn(isRecorder: Bool, device: DeviceMonitor.Device?, linkedToRecorder: Bool) -> String {
        // nil: não se sabe se há disco ou cartão.
        let hasStorage = device.flatMap { $0.online == true && $0.storageRead ? $0.totalMB > 0 : nil }
        if isRecorder {
            guard let hasStorage else { return "—" }
            return hasStorage ? String(localized: "HD do NVR") : String(localized: "Sem disco")
        }
        if hasStorage == true {
            return linkedToRecorder ? String(localized: "Cartão e NVR") : String(localized: "Cartão")
        }
        if linkedToRecorder { return "NVR" }
        return hasStorage == false ? String(localized: "Sem cartão") : "—"
    }

    static func layout(width: CGFloat) -> Layout { width < 900 ? .compact : .full }
}
