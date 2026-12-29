import AppKit
import SwiftUI

/// O texto da linha única de downloads embaixo da linha do tempo.
enum DownloadLine {
    /// `states`: os da leva atual (desde a última vez em que a fila ficou vazia); nil sem nenhum.
    static func text(_ states: [RecordingDownload.State]) -> String? {
        guard !states.isEmpty else { return nil }
        let running = states.filter { $0 == .running }.count
        if states.contains(where: \.isPending) {
            let total = states.filter { $0.isPending || $0 == .finished }.count
            return String(localized: "Baixando \(running) de \(total)")
        }
        let failed = states.filter { if case .failed = $0 { true } else { false } }.count
        if failed > 0 {
            return failed == 1 ? String(localized: "1 download falhou") : String(localized: "\(failed) downloads falharam")
        }
        return states.contains(.finished) ? String(localized: "Downloads concluídos") : String(localized: "Downloads cancelados")
    }
}

/// A fila no pé do painel Arquivos, em até 180 pt.
struct DownloadsList: View {
    @ObservedObject private var queue = DownloadQueue.shared

    /// Os que baixam ou esperam primeiro, depois os terminados mais novos.
    private var jobs: [RecordingDownload] {
        queue.jobs.filter { $0.state == .running } + queue.jobs.filter { $0.state == .waiting }
            + queue.jobs.reversed().filter { !$0.state.isPending }
    }

    var body: some View {
        if !queue.jobs.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                Divider()
                HStack {
                    Text("Downloads").font(.caption.weight(.semibold))
                    Spacer()
                    Button("Limpar") { queue.clearFinished() }
                        .controlSize(.small)
                        .disabled(!queue.jobs.contains { !$0.state.isPending })
                }
                .padding(.horizontal, Space.m)
                // Com muitos itens, só os à vista são montados.
                if jobs.count <= 4 {
                    items
                } else {
                    ScrollView { items }.frame(height: 180)
                }
            }
            .padding(.bottom, Space.s)
            .background(Theme.surface)
        }
    }

    private var items: some View {
        LazyVStack(alignment: .leading, spacing: Space.s) {
            ForEach(jobs) { DownloadRow(job: $0) }
        }
        .padding(.horizontal, Space.m)
    }
}

private struct DownloadRow: View {
    @ObservedObject var job: RecordingDownload
    /// O lugar na fila muda quando outro item termina.
    @ObservedObject private var queue = DownloadQueue.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(job.title).font(.caption).lineLimit(1).truncationMode(.middle)
                Spacer()
                switch job.state {
                case .waiting, .running:
                    Button { queue.cancel(job) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .help("Cancelar")
                        .accessibilityLabel("Cancelar o download")
                case .finished:
                    Button {
                        if let url = job.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    } label: { Image(systemName: "magnifyingglass.circle.fill") }
                        .buttonStyle(.borderless)
                        .help("Mostrar no Finder")
                        .accessibilityLabel("Mostrar no Finder")
                default:
                    EmptyView()
                }
            }
            switch job.state {
            case .waiting:
                Text("Na fila, \(queue.position(of: job) ?? 1)º").font(.caption2).foregroundStyle(.secondary)
            case .running:
                ProgressView(value: job.progress).controlSize(.small)
            case .finished:
                Text("Concluído").font(.caption2).foregroundStyle(Theme.success)
            case .cancelled:
                Text("Cancelado").font(.caption2).foregroundStyle(.secondary)
            case let .failed(message):
                Text(message).font(.caption2).foregroundStyle(Theme.warning).lineLimit(2)
            }
        }
    }
}

/// Embaixo da linha do tempo: uma linha só, com o andamento e "Ver fila".
struct DownloadStrip: View {
    @ObservedObject private var queue = DownloadQueue.shared
    let onShowQueue: () -> Void

    var body: some View {
        if let text = DownloadLine.text(queue.currentBatch.map(\.state)) {
            HStack(spacing: Space.s) {
                Text(text).font(.caption).monospacedDigit()
                if let job = queue.jobs.first(where: { $0.state == .running }) {
                    DownloadBar(job: job)
                }
                Spacer(minLength: 0)
                Button("Ver fila", action: onShowQueue).controlSize(.small)
            }
        }
    }
}

private struct DownloadBar: View {
    @ObservedObject var job: RecordingDownload

    var body: some View {
        ProgressView(value: job.progress)
            .controlSize(.small)
            .frame(maxWidth: 220)
            .accessibilityLabel(job.title)
    }
}
