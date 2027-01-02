import SwiftUI

/// A situação de um arquivo na lista e na tabela: texto, ícone e o que o clique faz. A tela só desenha.
struct FileSituation: Equatable {
    enum Icon: Equatable { case download, clock, ring, warning, retry, done }

    /// nil = nada pedido: a lista mostra o formato do que já está no Mac.
    var text: String?
    /// Para o VoiceOver: a porcentagem de 10 em 10.
    var spoken: String?
    var icon: Icon

    /// `job`: o download desta gravação que espera ou baixa; `failed`: por que o último parou; `joined`: vai para um
    /// arquivo só, com outros.
    static func of(job: RecordingDownload.State?, progress: Double, position: Int?, waitsForVideo: Bool,
                   failed: DownloadFailure?, saved: Bool, partial: Bool, format: DownloadFormat, joined: Bool = false) -> Self
    {
        let end = joined ? " · \(String(localized: "junto")) · \(format.label)" : " · \(format.label)"
        func with(_ text: String, spoken: String? = nil, _ icon: Icon) -> Self {
            Self(text: text + end, spoken: (spoken ?? text) + end, icon: icon)
        }
        switch job {
        case .waiting:
            let place = String(localized: "Na fila, \(position ?? 1)º")
            return with(waitsForVideo ? "\(place) · \(String(localized: "espera o vídeo"))" : place, .clock)
        case .running:
            return with(String(localized: "Baixando \(DownloadText.percent(progress))%"),
                        spoken: String(localized: "Baixando \(DownloadText.step(progress))%"), .ring)
        case .retrying:
            return with(String(localized: "Vai tentar de novo"), .warning)
        case .finished where joined:
            // Espera as outras partes, ou o arquivo ser montado.
            return with(String(localized: "Recebido"), .clock)
        case .finished, .failed, .cancelled, nil:
            break
        }
        if saved { return Self(text: nil, spoken: nil, icon: partial ? .download : .done) }
        // Sem isto, o que falhou voltaria a parecer nunca baixado.
        if failed != nil {
            let text = String(localized: "Falhou") + (joined ? " · \(String(localized: "junto"))" : "")
            return Self(text: text, spoken: text, icon: .retry)
        }
        return Self(text: nil, spoken: nil, icon: .download)
    }
}

/// O pedido de uma gravação na fila, com o lugar dele. Criado a cada aviso da fila; a porcentagem é lida na hora.
@MainActor
struct FileRequest {
    /// Espera, baixa ou vai tentar de novo.
    let job: RecordingDownload?
    /// O que falhou nesta gravação.
    let failed: RecordingDownload?
    /// Por que falhou, para a dica.
    let reason: String?
    /// Vai para um arquivo só, com outros vídeos.
    let joined: Bool
    private let position: Int?
    private let waitsForVideo: Bool

    init(_ recording: Recording, camera: Camera, queue: DownloadQueue) {
        job = queue.job(for: recording, camera: camera) ?? queue.part(for: recording, camera: camera)
        failed = job == nil ? queue.failedJob(for: recording, camera: camera) ?? queue.failedPart(for: recording, camera: camera) : nil
        joined = (job ?? failed)?.group != nil
        position = job.flatMap(queue.position)
        waitsForVideo = job.map(queue.waitsForVideo) ?? false
        if let failed, case let .failed(failure) = failed.state {
            reason = DownloadRowContent.of(.failed(failure), progress: failed.progress, speed: nil, remainingBytes: 0,
                                           seconds: nil, position: nil, waitsForVideo: false,
                                           canRetry: queue.canRetry(failed)).text
        } else {
            reason = nil
        }
    }

    func situation(saved: Bool, partial: Bool) -> FileSituation {
        var failure: DownloadFailure?
        if case let .failed(why) = failed?.state { failure = why }
        return .of(job: job?.state, progress: job?.progress ?? 0, position: position, waitsForVideo: waitsForVideo,
                   failed: failure, saved: saved, partial: partial, format: job?.format ?? .mp4,
                   joined: joined)
    }
}

/// Redesenha só o conteúdo quando este objeto avisa; quem o mostra não é redesenhado.
struct Watching<Object: ObservableObject, Content: View>: View {
    @ObservedObject var object: Object
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

/// A situação em texto: a lista e a tabela mostram igual.
struct FileSituationText: View {
    let situation: FileSituation
    /// Por que falhou.
    var reason: String?

    var body: some View {
        if let text = situation.text {
            HStack(spacing: Space.xs) {
                if situation.icon == .retry || situation.icon == .warning {
                    Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true)
                }
                Text(text).monospacedDigit().lineLimit(1)
            }
            .foregroundStyle(situation.icon == .retry || situation.icon == .warning ? AnyShapeStyle(Theme.warning) : AnyShapeStyle(.secondary))
            .help(reason ?? text)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(situation.spoken ?? text)
            .accessibilityHint(reason ?? "")
        }
    }
}

/// Anel de andamento, do tamanho de um ícone.
struct ProgressRing: View {
    let value: Double

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.2), lineWidth: 2)
            Circle().trim(from: 0, to: min(max(value, 0.03), 1))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 12, height: 12)
        .padding(1)
    }
}
