import AppKit
import SwiftUI

/// Arquivos expandido: tabela com seleção de vários (⌘, ⇧ e ⌘A); Enter ou clique duplo abre.
struct FilesTable: View {
    @ObservedObject var browser: RecordingBrowser
    @ObservedObject var downloaded: DownloadedRecordings
    @ObservedObject var files: FilesState
    /// Já pelos filtros.
    let list: [Recording]
    let camera: Camera?
    let onPlay: (Recording) -> Void

    @ObservedObject var queue: DownloadQueue
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            table
            if !chosen.isEmpty { footer }
        }
    }

    /// Escolhidos que estão à vista.
    private var chosen: [Recording] { list.filter { files.picked.contains($0.id) } }

    private var table: some View {
        Table(list, selection: $files.picked) {
            TableColumn("Início") { Text($0.begin.formatted(date: .omitted, time: .standard)).monospacedDigit() }
            TableColumn("Fim") { recording in
                Text(recording.isPhoto ? "" : recording.end.formatted(date: .omitted, time: .standard)).monospacedDigit()
            }
            TableColumn("Duração") { recording in
                Text(recording.isPhoto ? "" : FilesSummary.duration(recording.end.timeIntervalSince(recording.begin)))
                    .monospacedDigit()
            }
            TableColumn("Tipo") { recording in
                Label(recording.kind.label, systemImage: recording.kind.icon).foregroundStyle(recording.kind.color)
            }
            TableColumn("Tamanho") { Text(FilesSummary.size(sizeKB: $0.sizeKB)).monospacedDigit() }
            TableColumn("Situação") { recording in
                if let camera {
                    FileStatus(recording: recording, camera: camera, day: browser.recordings, downloaded: downloaded, queue: queue)
                }
            }
        }
        .contextMenu(forSelectionType: Recording.ID.self) { ids in
            menu(for: list.filter { ids.contains($0.id) })
        } primaryAction: { ids in
            if let recording = list.first(where: { ids.contains($0.id) }) { open(recording) }
        }
        .focused($focused)
        .onAppear { focused = true }
    }

    @ViewBuilder
    private func menu(for recordings: [Recording]) -> some View {
        if recordings.count == 1, let recording = recordings.first, let camera {
            Button(recording.isPhoto ? "Abrir" : "Reproduzir") { open(recording) }
            if downloaded.downloadedFiles(in: browser.recordings, camera: camera).contains(recording.fileName) {
                Button("Mostrar no Finder") {
                    // Se o arquivo sumiu, não faz nada.
                    if let url = downloaded.file(of: recording, camera: camera) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                Button("Baixar de novo") { browser.download(recording, camera: camera, again: true) }
            } else {
                Button(recording.isPhoto ? "Baixar a foto" : "Baixar em MP4") { browser.download(recording, camera: camera) }
            }
        } else if recordings.count > 1 {
            let missing = missing(in: Set(recordings.map(\.id)))
            Button("Baixar \(missing.count)") { download(missing) }
                .disabled(missing.isEmpty)
        }
    }

    /// Abrir recolhe a tabela e toca.
    private func open(_ recording: Recording) {
        files.expanded = false
        browser.selectWithoutPlaying(recording.id)
        onPlay(recording)
    }

    private func missing(in ids: Set<Recording.ID>) -> [Recording] {
        guard let camera else { return [] }
        let saved = downloaded.downloadedFiles(in: browser.recordings, camera: camera)
        return FilesList.downloadable(list, picked: ids,
                                      isWhole: { saved.contains($0.fileName) && !downloaded.grew($0, camera: camera) },
                                      isQueued: { queue.job(for: $0, camera: camera) != nil })
    }

    /// Vários de uma vez: nunca abre o Finder, porque o que já está no Mac fica de fora.
    private func download(_ recordings: [Recording]) {
        guard let camera else { return }
        queue.add(recordings.filter { !$0.isPhoto }, camera: camera)
        browser.downloadPhotos(recordings.filter(\.isPhoto), camera: camera)
    }

    private var footer: some View {
        let chosen = chosen
        let missing = missing(in: files.picked)
        let size = FilesSummary.size(sizeKB: chosen.reduce(0) { $0 + $1.sizeKB })
        return HStack(spacing: Space.s) {
            Text(chosen.count == 1 ? String(localized: "1 escolhido, \(size)") : String(localized: "\(chosen.count) escolhidos, \(size)"))
                .monospacedDigit()
            Spacer(minLength: 0)
            Button("Limpar") { files.picked = [] }
            Button("Baixar \(missing.count)") { download(missing) }
                .buttonStyle(.appProminent)
                .disabled(missing.isEmpty)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background(Theme.surface)
        .overlay(alignment: .top) { Divider() }
    }
}

/// Coluna Situação de um arquivo.
private struct FileStatus: View {
    let recording: Recording
    let camera: Camera
    /// O dia inteiro, para os nomes dos baixados (guardados: nenhuma célula lê o disco).
    let day: [Recording]
    @ObservedObject var downloaded: DownloadedRecordings
    /// Entrar, começar e terminar um download mudam a situação e o lugar na fila.
    @ObservedObject var queue: DownloadQueue

    var body: some View {
        if let job = queue.job(for: recording, camera: camera) {
            if job.state == .running {
                RunningStatus(job: job)
            } else if case .retrying = job.state {
                Text("Vai tentar de novo").foregroundStyle(Theme.warning)
            } else if queue.waitsForVideo(job) {
                Text("Espera o vídeo").foregroundStyle(.secondary)
            } else {
                Text("Na fila, \(queue.position(of: job) ?? 1)º").foregroundStyle(.secondary)
            }
        } else if downloaded.downloadedFiles(in: day, camera: camera).contains(recording.fileName) {
            if downloaded.grew(recording, camera: camera) {
                Text("Incompleto").foregroundStyle(Theme.warning)
            } else {
                Text("No Mac").foregroundStyle(Theme.success)
            }
        } else if let job = queue.failedJob(for: recording, camera: camera), case let .failed(failure) = job.state {
            // Sem isto, o que falhou voltaria a parecer nunca baixado.
            let reason = DownloadRowContent.of(.failed(failure), progress: job.progress, speed: nil, remainingBytes: 0,
                                               seconds: nil, position: nil, waitsForVideo: false,
                                               canRetry: queue.canRetry(job)).text
            Label("Falhou", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warning)
                .help(reason)
                .accessibilityLabel("Falhou")
                .accessibilityHint(reason)
        } else {
            Text(FilesPanel.origin(camera)).foregroundStyle(.secondary)
        }
    }
}

/// Só esta célula acompanha o andamento, que muda a toda hora.
private struct RunningStatus: View {
    @ObservedObject var job: RecordingDownload

    var body: some View {
        Text("Baixando \(DownloadText.percent(job.progress))%")
            .monospacedDigit()
            .accessibilityLabel("Baixando \(DownloadText.step(job.progress))%")
    }
}
