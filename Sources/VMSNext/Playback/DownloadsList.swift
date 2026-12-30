import AppKit
import Combine
import SwiftUI

/// O texto da linha única de downloads embaixo da linha do tempo.
enum DownloadLine {
    /// Um que está baixando agora; `bytes` é o tamanho da gravação.
    struct Transfer {
        let progress: Double
        let speed: Double?
        let bytes: Int
    }

    /// `states`: os da leva atual (desde a última vez em que a fila ficou vazia); nil sem nenhum.
    static func text(_ states: [RecordingDownload.State], running transfers: [Transfer] = [],
                     locale: Locale = .current) -> String?
    {
        guard !states.isEmpty else { return nil }
        let running = states.filter { $0 == .running }.count
        if states.contains(where: \.isPending) {
            let total = states.filter { $0.isPending || $0 == .finished }.count
            var parts = [String(localized: "Baixando \(running) de \(total)")]
            if let progress = progress(transfers) {
                parts.append("\(DownloadText.percent(progress))%")
                // Com câmeras diferentes baixando juntas, o que a rede entrega é a soma.
                let speeds = transfers.compactMap(\.speed)
                if !speeds.isEmpty { parts.append(DownloadText.speed(speeds.reduce(0, +), locale: locale)) }
            }
            return parts.joined(separator: " · ")
        }
        let failed = states.filter { if case .failed = $0 { true } else { false } }.count
        if failed > 0 {
            return failed == 1 ? String(localized: "1 download falhou") : String(localized: "\(failed) downloads falharam")
        }
        return states.contains(.finished) ? String(localized: "Downloads concluídos") : String(localized: "Downloads cancelados")
    }

    /// A parte já vinda dos que baixam agora, pelo tamanho: um vídeo pequeno quase pronto não vale por um grande.
    static func progress(_ transfers: [Transfer]) -> Double? {
        guard !transfers.isEmpty else { return nil }
        let total = transfers.reduce(0) { $0 + Double(max($1.bytes, 1)) }
        return transfers.reduce(0) { $0 + $1.progress * Double(max($1.bytes, 1)) } / total
    }

    /// "Tentar de novo" na linha: só quando não há nada andando e há falha que pode ser tentada.
    static func offersRetry(_ states: [RecordingDownload.State], retryable: Int) -> Bool {
        retryable > 0 && !states.contains(where: \.isPending)
    }
}

/// O que a linha de um download mostra; a tela só desenha.
struct DownloadRowContent: Equatable {
    enum Tone { case plain, success, warning }
    enum Action { case retryNow, retry, cancel, showInFinder }

    var text: String
    /// Para o VoiceOver: sem o que muda a toda hora, e a porcentagem de 10 em 10.
    var spoken: String
    var tone = Tone.plain
    var hasBar = false
    var actions: [Action] = []

    init(_ text: String, spoken: String? = nil, tone: Tone = .plain, hasBar: Bool = false, actions: [Action] = []) {
        self.text = text
        self.spoken = spoken ?? text
        self.tone = tone
        self.hasBar = hasBar
        self.actions = actions
    }

    static func of(_ state: RecordingDownload.State, progress: Double, speed: Double?, remainingBytes: Int, seconds: Int?,
                   position: Int?, waitsForVideo: Bool, canRetry: Bool, locale: Locale = .current) -> Self
    {
        switch state {
        case .waiting:
            let text = waitsForVideo ? String(localized: "Espera o vídeo que está tocando")
                : String(localized: "Na fila, \(position ?? 1)º")
            return Self(text, actions: [.cancel])
        case .running:
            return Self(DownloadText.running(progress: progress, speed: speed, remainingBytes: remainingBytes, locale: locale),
                        spoken: String(localized: "Baixando \(DownloadText.step(progress))%"),
                        hasBar: true, actions: [.cancel])
        case let .retrying(attempt):
            // Vencida a espera, o item ainda pode levar um instante para começar: não mostrar "0 s".
            return Self(DownloadText.retrying(progress: progress, seconds: max(seconds ?? 1, 1), attempt: attempt),
                        spoken: String(localized: "Caiu em \(DownloadText.step(progress))%. Vai tentar de novo (\(attempt) de \(DownloadRetry.waits.count))"),
                        tone: .warning, hasBar: true, actions: [.retryNow, .cancel])
        case .finished:
            return Self(String(localized: "Concluído"), tone: .success, actions: [.showInFinder])
        case .cancelled:
            return Self(String(localized: "Cancelado"))
        case let .failed(failure):
            return Self(reason(failure, progress: progress, canRetry: canRetry), tone: .warning,
                        actions: canRetry ? [.retry] : [])
        }
    }

    private static func reason(_ failure: DownloadFailure, progress: Double, canRetry: Bool) -> String {
        switch failure {
        case .password:
            // Podendo tentar, a senha já não é a recusada.
            return canRetry ? String(localized: "A senha mudou. Tente de novo.")
                : String(localized: "Senha recusada. Os downloads deste equipamento pararam; corrija a senha em Dispositivos.")
        case .connection:
            var text = String(localized: "Sem conexão depois de \(DownloadRetry.waits.count) tentativas.")
            let percent = DownloadText.percent(progress)
            if percent > 0 { text += " " + String(localized: "Parou em \(percent)%.") }
            return text
        case .stalled, .cut, .noPassword, .refused, .disk:
            return failure.text
        }
    }
}

/// A fila no pé do painel Arquivos, em até 180 pt.
struct DownloadsList: View {
    @ObservedObject var queue: DownloadQueue

    private static let maxHeight: CGFloat = 180

    /// Os que baixam ou esperam primeiro, depois os terminados mais novos.
    private var jobs: [RecordingDownload] {
        queue.jobs.filter { $0.state.isPending && $0.state != .waiting } + queue.jobs.filter { $0.state == .waiting }
            + queue.jobs.reversed().filter { !$0.state.isPending }
    }

    var body: some View {
        if !queue.jobs.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                Divider()
                HStack {
                    Text("Downloads").font(.caption.weight(.semibold))
                    Spacer()
                    if queue.retryable.count > 1 {
                        Button { queue.retryAll() } label: { Label("Tentar todos", systemImage: "arrow.clockwise") }
                            .controlSize(.small)
                    }
                    Button("Limpar") { queue.clearFinished() }
                        .controlSize(.small)
                        .disabled(!queue.jobs.contains { !$0.state.isPending })
                }
                .padding(.horizontal, Space.m)
                // Poucos: a altura deles. Muitos (passam de 180 pt com certeza): só os à vista são montados.
                if jobs.count <= 5 {
                    CappedHeight(limit: Self.maxHeight) {
                        ScrollView { VStack(alignment: .leading, spacing: Space.s) { rows }.padding(.horizontal, Space.m) }
                            .scrollBounceBehavior(.basedOnSize)
                    }
                } else {
                    ScrollView { LazyVStack(alignment: .leading, spacing: Space.s) { rows }.padding(.horizontal, Space.m) }
                        .frame(height: Self.maxHeight)
                }
            }
            .padding(.bottom, Space.s)
            .background(Theme.surface)
        }
    }

    private var rows: some View {
        ForEach(jobs) { DownloadRow(job: $0, queue: queue) }
    }
}

/// A altura do conteúdo até o limite: o texto das linhas varia, e a contagem de itens não diz quanto eles ocupam.
private struct CappedHeight: Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: proposal.width ?? size.width, height: min(size.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

private struct DownloadRow: View {
    @ObservedObject var job: RecordingDownload
    /// O lugar na fila muda quando outro item termina.
    @ObservedObject var queue: DownloadQueue

    var body: some View {
        // A contagem até a próxima tentativa: só esta linha redesenha a cada segundo.
        if case .retrying = job.state {
            TimelineView(.periodic(from: .now, by: 1)) { _ in row }
        } else {
            row
        }
    }

    private var row: some View {
        let content = DownloadRowContent.of(job.state, progress: job.progress, speed: job.speed,
                                            remainingBytes: job.remainingBytes, seconds: queue.secondsToRetry(job),
                                            position: queue.position(of: job), waitsForVideo: queue.waitsForVideo(job),
                                            canRetry: queue.canRetry(job))
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack {
                Text(job.title).font(.caption).lineLimit(1).truncationMode(.middle)
                Spacer()
                ForEach(content.actions, id: \.self, content: button)
            }
            if content.hasBar {
                // O VoiceOver ouve a porcentagem no texto, de 10 em 10.
                ProgressView(value: job.progress).controlSize(.small).accessibilityHidden(true)
            }
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                if content.tone == .warning {
                    Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true)
                }
                Text(content.text)
                    .monospacedDigit()
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(content.text)
                    .accessibilityLabel(content.spoken)
            }
            .font(.caption2)
            .foregroundStyle(color(content.tone))
        }
    }

    private func color(_ tone: DownloadRowContent.Tone) -> AnyShapeStyle {
        switch tone {
        case .plain: AnyShapeStyle(.secondary)
        case .success: AnyShapeStyle(Theme.success)
        case .warning: AnyShapeStyle(Theme.warning)
        }
    }

    @ViewBuilder
    private func button(_ action: DownloadRowContent.Action) -> some View {
        switch action {
        case .retryNow:
            icon("arrow.clockwise.circle.fill", help: "Tentar agora", label: "Tentar agora") { queue.retry(job) }
        case .retry:
            icon("arrow.clockwise.circle.fill", help: "Tentar de novo", label: "Tentar de novo") { queue.retry(job) }
        case .cancel:
            icon("xmark.circle.fill", help: "Cancelar", label: "Cancelar o download") { queue.cancel(job) }
        case .showInFinder:
            icon("magnifyingglass.circle.fill", help: "Mostrar no Finder", label: "Mostrar no Finder") {
                if let url = job.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
    }

    private func icon(_ name: String, help: LocalizedStringKey, label: LocalizedStringKey,
                      action: @escaping () -> Void) -> some View
    {
        Button(action: action) { Image(systemName: name) }
            .buttonStyle(.borderless)
            .help(help)
            .accessibilityLabel(label)
    }
}

/// Embaixo da linha do tempo: uma linha só, com o andamento e "Ver fila".
struct DownloadStrip: View {
    @ObservedObject private var queue = DownloadQueue.shared
    @StateObject private var ticks = Ticks()
    let onShowQueue: () -> Void

    /// Porcentagem e velocidade mudam sem a fila avisar.
    private final class Ticks: ObservableObject {
        @Published var count = 0
    }

    var body: some View {
        let batch = queue.currentBatch
        let running = queue.jobs.filter { $0.state == .running }
        let transfers = running.map {
            DownloadLine.Transfer(progress: $0.progress, speed: $0.speed, bytes: $0.recording.sizeKB * 1024)
        }
        if let text = DownloadLine.text(batch.map(\.state), running: transfers) {
            let retry = DownloadLine.offersRetry(batch.map(\.state), retryable: queue.retryable.count)
            // Em janela estreita, a barra sai antes de o texto encolher.
            ViewThatFits(in: .horizontal) {
                line(text, progress: DownloadLine.progress(transfers), retry: retry)
                line(text, progress: nil, retry: retry)
            }
            .onReceive(Publishers.MergeMany(running.map(\.objectWillChange))) { _ in ticks.count += 1 }
        }
    }

    private func line(_ text: String, progress: Double?, retry: Bool) -> some View {
        HStack(spacing: Space.s) {
            Text(text).font(.caption).monospacedDigit().lineLimit(1)
                // A velocidade não é relida a cada atualização.
                .accessibilityLabel(text.components(separatedBy: " · ")[0])
            if let progress {
                ProgressView(value: progress)
                    .controlSize(.small)
                    .frame(minWidth: 80, idealWidth: 140, maxWidth: 220)
                    .accessibilityLabel("Andamento dos downloads")
                    .accessibilityValue("\(DownloadText.step(progress))%")
            }
            Spacer(minLength: 0)
            if retry {
                Button("Tentar de novo") { queue.retryAll() }.controlSize(.small).fixedSize()
            }
            Button("Ver fila", action: onShowQueue).controlSize(.small).fixedSize()
        }
    }
}
