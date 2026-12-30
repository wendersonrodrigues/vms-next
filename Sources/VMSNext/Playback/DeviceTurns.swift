import Foundation

/// De quem é a vez em cada equipamento: ele grava ao mesmo tempo e só aguenta um envio.
enum DeviceTurns {
    struct Device: Equatable {
        /// Uma conexão aberta ou ainda fechando.
        var busy = false
        /// O vídeo (ou a foto) da tela está recebendo dele.
        var playing = false
        /// Senha recusada.
        var blocked = false
        /// A folga depois de fechar, ou a hora da próxima tentativa.
        var notBefore: Date?
    }

    /// "endereço:porta": os canais de um NVR dividem a mesma vez.
    static func key(_ camera: Camera) -> String { "\(camera.host):\(camera.dvripPort)" }

    /// No máximo um de cada equipamento livre. Quem caiu passa na frente e segura os outros até tentar de novo.
    /// `running` sozinho não ocupa: o item pode estar só montando o MP4.
    static func ready(_ slots: [DownloadOrder.Slot], devices: [String: Device], now: Date) -> [UUID] {
        var taken = Set(devices.filter { _, device in
            device.busy || device.playing || device.blocked || device.notBefore.map { $0 > now } == true
        }.keys)
        let retrying = slots.filter { if case .retrying = $0.state { true } else { false } }
        let line = retrying + slots.filter { $0.state == .waiting }
        return line.filter { taken.insert($0.device).inserted }.map(\.id)
    }
}

/// Hora que só anda para a frente: acertar o relógio do Mac não muda uma espera, e o repouso conta (ao acordar, o que
/// venceu começa logo).
enum SteadyClock {
    private static let start = (date: Date(), instant: ContinuousClock.now)

    static var now: Date { start.date.addingTimeInterval((ContinuousClock.now - start.instant) / .seconds(1)) }
}
