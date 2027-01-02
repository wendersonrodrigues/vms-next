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
    enum Action { case retryNow, retry, cancel, play, showInFinder }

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
                   position: Int?, waitsForVideo: Bool, canRetry: Bool, format: DownloadFormat? = nil,
                   locale: Locale = .current) -> Self
    {
        var content = of(state, progress: progress, speed: speed, remainingBytes: remainingBytes, seconds: seconds,
                         position: position, waitsForVideo: waitsForVideo, canRetry: canRetry, locale: locale)
        // Parado de vez, o formato não diz mais nada.
        if let format, state.isPending || state == .finished {
            content.text += " · \(format.label)"
            content.spoken += " · \(format.label)"
        }
        return content
    }

    /// Um grupo inteiro numa linha: "Juntando 5 vídeos · 2 de 5 · 43% · MP4".
    static func of(group state: RecordingDownload.State, count: Int, received: Int, progress: Double, seconds: Int?,
                   position: Int?, waitsForVideo: Bool, canRetry: Bool, format: DownloadFormat) -> Self
    {
        let joining = String(localized: "Juntando \(count) vídeos")
        let arrived = String(localized: "\(received) de \(count)")
        func text(_ parts: String?...) -> String { (parts.compactMap { $0 } + [format.label]).joined(separator: " · ") }
        switch state {
        case .waiting:
            let wait = waitsForVideo ? String(localized: "espera o vídeo") : String(localized: "na fila, \(position ?? 1)º")
            // Entre uma parte e outra a barra fica, para a linha não pular.
            return Self(text(joining, received > 0 ? arrived : nil, wait), hasBar: received > 0, actions: [.cancel])
        case .running:
            return Self(text(joining, arrived, "\(DownloadText.percent(progress))%"),
                        spoken: text(joining, arrived, "\(DownloadText.step(progress))%"), hasBar: true, actions: [.cancel])
        case .retrying:
            return Self(text(joining, arrived, "\(DownloadText.percent(progress))%",
                             String(localized: "tenta de novo em \(max(seconds ?? 1, 1)) s")),
                        spoken: text(joining, arrived, String(localized: "Vai tentar de novo")),
                        tone: .warning, hasBar: true, actions: [.retryNow, .cancel])
        case .finished:
            return Self(text(String(localized: "\(count) vídeos juntos")), tone: .success, actions: [.play, .showInFinder])
        case .cancelled, .failed:
            return of(state, progress: progress, speed: nil, remainingBytes: 0, seconds: nil, position: nil,
                      waitsForVideo: false, canRetry: canRetry, locale: .current)
        }
    }

    private static func of(_ state: RecordingDownload.State, progress: Double, speed: Double?, remainingBytes: Int,
                           seconds: Int?, position: Int?, waitsForVideo: Bool, canRetry: Bool, locale: Locale) -> Self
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
            return Self(String(localized: "Concluído"), tone: .success, actions: [.play, .showInFinder])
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
    /// Toca no app o arquivo de uma linha pronta.
    let onPlay: (PlayableFile) -> Void

    private static let maxHeight: CGFloat = 180

    /// Os que baixam ou esperam primeiro, depois os terminados mais novos.
    private var entries: [DownloadEntry] {
        queue.entries.filter { $0.state.isPending && $0.state != .waiting } + queue.entries.filter { $0.state == .waiting }
            + queue.entries.reversed().filter { !$0.state.isPending }
    }

    var body: some View {
        if !queue.entries.isEmpty {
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
                        .disabled(!queue.entries.contains { !$0.state.isPending })
                }
                .padding(.horizontal, Space.m)
                // Poucos: a altura deles. Muitos (passam de 180 pt com certeza): só os à vista são montados.
                if entries.count <= 5 {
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
        ForEach(entries) { entry in
            switch entry {
            case let .job(job): DownloadRow(job: job, queue: queue, onPlay: onPlay)
            case let .group(group): MergeRow(group: group, queue: queue, onPlay: onPlay)
            }
        }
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
    let onPlay: (PlayableFile) -> Void

    var body: some View {
        // A contagem até a próxima tentativa: só esta linha redesenha a cada segundo.
        if case .retrying = job.state {
            TimelineView(.periodic(from: .now, by: 1)) { _ in row }
        } else {
            row
        }
    }

    private var row: some View {
        DownloadRowLayout(title: job.title, progress: job.progress, url: job.url,
                          content: .of(job.state, progress: job.progress, speed: job.speed,
                                       remainingBytes: job.remainingBytes, seconds: queue.secondsToRetry(job),
                                       position: queue.position(of: job), waitsForVideo: queue.waitsForVideo(job),
                                       canRetry: queue.canRetry(job), format: job.format),
                          onPlay: { if let file = job.playable { onPlay(file) } },
                          onRetry: { queue.retry(job) }, onCancel: { queue.cancel(job) })
    }
}

/// A linha de vários vídeos num arquivo só. O andamento vem das partes, e cada uma avisa por si.
private struct MergeRow: View {
    @ObservedObject var group: MergeGroup
    @ObservedObject var queue: DownloadQueue
    let onPlay: (PlayableFile) -> Void
    @StateObject private var ticks = Ticks()

    var body: some View {
        Group {
            if case .retrying = group.state {
                TimelineView(.periodic(from: .now, by: 1)) { _ in row }
            } else {
                row
            }
        }
        .onReceive(Publishers.MergeMany(group.parts.map(\.objectWillChange))) { _ in ticks.count += 1 }
    }

    private var row: some View {
        let next = group.next
        return DownloadRowLayout(title: group.title, progress: group.progress, url: group.url,
                                 content: .of(group: group.state, count: group.parts.count, received: group.received,
                                              progress: group.progress, seconds: next.flatMap(queue.secondsToRetry),
                                              position: next.flatMap(queue.position),
                                              waitsForVideo: next.map(queue.waitsForVideo) ?? false,
                                              canRetry: queue.canRetry(group), format: group.format),
                                 cancelHelp: "Cancelar o grupo inteiro",
                                 onPlay: { if let file = group.playable { onPlay(file) } },
                                 onRetry: { queue.retry(group) }, onCancel: { queue.cancel(group) })
    }
}

/// Porcentagem e velocidade mudam sem a fila avisar.
private final class Ticks: ObservableObject {
    @Published var count = 0
}

private struct DownloadRowLayout: View {
    let title: String
    let progress: Double
    let url: URL?
    let content: DownloadRowContent
    var cancelHelp: LocalizedStringKey = "Cancelar"
    let onPlay: () -> Void
    let onRetry: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack {
                Text(title).font(.caption).lineLimit(1).truncationMode(.middle).help(title)
                Spacer()
                ForEach(content.actions, id: \.self, content: button)
            }
            if content.hasBar {
                // O VoiceOver ouve a porcentagem no texto, de 10 em 10.
                ProgressView(value: progress).controlSize(.small).accessibilityHidden(true)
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
            icon("arrow.clockwise.circle.fill", help: "Tentar agora", label: "Tentar agora", action: onRetry)
        case .retry:
            icon("arrow.clockwise.circle.fill", help: "Tentar de novo", label: "Tentar de novo", action: onRetry)
        case .cancel:
            icon("xmark.circle.fill", help: cancelHelp, label: cancelHelp == "Cancelar" ? "Cancelar o download" : cancelHelp, action: onCancel)
        case .play:
            icon("play.circle.fill", help: "Reproduzir", label: "Reproduzir", action: onPlay)
        case .showInFinder:
            icon("magnifyingglass.circle.fill", help: "Mostrar no Finder", label: "Mostrar no Finder") {
                if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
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

    var body: some View {
        let batch = queue.currentBatch
        let running = queue.entries.filter { $0.state == .running }
        let transfers = running.map(\.transfer)
        if let text = DownloadLine.text(batch.map(\.state), running: transfers) {
            let retry = DownloadLine.offersRetry(batch.map(\.state), retryable: queue.retryable.count)
            // Em janela estreita, a barra sai antes de o texto encolher.
            ViewThatFits(in: .horizontal) {
                line(text, progress: DownloadLine.progress(transfers), retry: retry)
                line(text, progress: nil, retry: retry)
            }
            .onReceive(Publishers.MergeMany(running.flatMap(\.jobs).map(\.objectWillChange))) { _ in ticks.count += 1 }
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
