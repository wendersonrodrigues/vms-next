import Foundation

/// De quem é a vez de ganhar uma miniatura no Início.
enum ThumbnailQueue {
    static let interval: TimeInterval = 60
    /// Pedidos ao mesmo tempo.
    static let parallel = 2
    static let timeout: TimeInterval = 10

    /// Câmeras avulsas ou, sem nenhuma, os canais dos NVRs.
    static func cameras(from cameras: [Camera]) -> [Camera] {
        let standalone = cameras.filter { $0.group == nil }
        return standalone.isEmpty ? cameras : standalone
    }

    /// Os próximos pedidos: um por equipamento, as que falharam por último e, entre iguais, a espera mais longa.
    /// Com senha recusada ou sem senha, a câmera não volta sozinha.
    static func next(_ cameras: [Camera], state: [Camera.ID: Thumbnail], running: Set<Camera.ID>, now: Date) -> [Camera] {
        func device(_ camera: Camera) -> String { "\(camera.host):\(camera.dvripPort)" }
        var busy = Set(cameras.filter { running.contains($0.id) }.map(device))
        let due = cameras.enumerated().filter { _, camera in
            guard !running.contains(camera.id) else { return false }
            let item = state[camera.id]
            if item?.problem == .refused || item?.problem == .noPassword { return false }
            return item?.lastTry.map { now.timeIntervalSince($0) >= interval } ?? true
        }.sorted { a, b in
            let first = state[a.element.id], second = state[b.element.id]
            let failed = (first?.problem != nil, second?.problem != nil)
            if failed.0 != failed.1 { return failed.1 }
            let tried = (first?.lastTry ?? .distantPast, second?.lastTry ?? .distantPast)
            return tried.0 == tried.1 ? a.offset < b.offset : tried.0 < tried.1
        }
        var chosen: [Camera] = []
        for (_, camera) in due where running.count + chosen.count < parallel {
            if busy.insert(device(camera)).inserted { chosen.append(camera) }
        }
        return chosen
    }
}
