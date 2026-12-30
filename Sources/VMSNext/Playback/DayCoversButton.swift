import SwiftUI

/// O que o botão das miniaturas mostra em cada situação.
struct DayCoversButton: Equatable {
    let text: String
    let help: String
    /// "12 de 84": continua à vista no botão só com ícone.
    let count: String?
    let icon: String
    let enabled: Bool
    /// O clique para a geração; senão, começa.
    let stops: Bool

    /// Não aparece em câmera ONVIF, na lista de fotos nem em dia vazio; gerando, o Parar fica.
    static func isShown(camera: Camera?, photos: Bool, hasVideos: Bool, phase: DayCovers.Phase) -> Bool {
        guard let camera, !photos, DayCoversScope.of(camera) != .off else { return false }
        return hasVideos || phase != .idle
    }

    /// `left` nil = ainda contando.
    static func of(_ phase: DayCovers.Phase, left: Int?, scope: DayCoversScope, measuring: Bool,
                   searching: Bool) -> DayCoversButton
    {
        switch phase {
        case let .running(done, total):
            let text = String(localized: "Parar (\(done) de \(total))")
            return DayCoversButton(text: text, help: text, count: String(localized: "\(done) de \(total)"),
                                   icon: "stop.circle", enabled: true, stops: true)
        case let .waiting(done, total):
            return DayCoversButton(text: String(localized: "Esperando (\(done) de \(total))"),
                                   help: String(localized: "Continua quando o vídeo ou o download terminar"),
                                   count: String(localized: "\(done) de \(total)"),
                                   icon: "hourglass", enabled: true, stops: true)
        case .idle:
            // Durante a busca, a lista pode ter só os baixados.
            if left == 0, !searching {
                let text = String(localized: "Miniaturas prontas")
                return DayCoversButton(text: text, help: text, count: nil, icon: "checkmark.circle",
                                       enabled: false, stops: false)
            }
            let help = scope == .alarmsAndMotion
                ? String(localized: "Guardar o primeiro quadro dos alarmes e movimentos do dia")
                : String(localized: "Guardar o primeiro quadro de cada vídeo do dia para achar mais rápido")
            return DayCoversButton(text: String(localized: "Gerar miniaturas"), help: help, count: nil,
                                   icon: "photo.on.rectangle", enabled: left != nil && !measuring && !searching,
                                   stops: false)
        }
    }
}

/// Com texto; `compact`, só o ícone (e a contagem).
struct DayCoversButtonView: View {
    let state: DayCoversButton
    let compact: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.xs) {
                Image(systemName: state.icon)
                if let title = compact ? state.count : state.text { Text(title) }
            }
        }
        .monospacedDigit()
        .fixedSize()
        .disabled(!state.enabled)
        .help(compact && state.help != state.text ? "\(state.text)\n\(state.help)" : state.help)
        .accessibilityLabel(state.text)
    }
}

/// O dia que a geração vê; mudando, ela é avisada.
struct DayCoversInput: Equatable {
    /// Câmera de onde vêm as gravações, dia, stream e vídeo/foto.
    let context: String
    let camera: Camera?
    let recordings: [Recording]
}

/// Dono da geração na tela de Gravações, ligada ao equipamento de verdade.
@MainActor
final class DayCoversHolder: ObservableObject {
    /// O player da tela, ligado quando ela aparece.
    weak var player: RecordingPlayer?
    private let grabber = CoverGrabber(line: .app)

    private(set) lazy var covers = DayCovers(work: .init(
        missing: { await RecordingPreviews.shared.missing($0, camera: $1) },
        local: { await RecordingPreviews.shared.localCover(of: $0, camera: $1) },
        grab: { [grabber] in await grabber.grab($0, camera: $1).outcome },
        abandon: { [grabber] in grabber.abandon() },
        save: { RecordingPreviews.shared.save($0, recording: $1, camera: $2) },
        busy: { [weak self] camera in
            Self.busy(camera, playing: self?.player?.camera, usesDevice: self?.player?.usesDevice == true,
                      jobs: DownloadQueue.shared.turns.map { ($0.device, $0.state) })
        },
        pause: { try? await Task.sleep(for: .seconds(1)) }))

    /// Vídeo aberto ou download no mesmo equipamento (o de outro não faz esperar).
    nonisolated static func busy(_ camera: Camera, playing: Camera?, usesDevice: Bool,
                     jobs: [(device: String, state: RecordingDownload.State)]) -> Bool
    {
        let same = playing.map { $0.host == camera.host && $0.dvripPort == camera.dvripPort } == true
        return usesDevice && same || CoverMeasureRules.downloading(camera, jobs: jobs)
    }
}
