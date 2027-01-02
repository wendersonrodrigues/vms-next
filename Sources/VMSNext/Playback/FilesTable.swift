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
    /// O dos próximos downloads.
    let format: DownloadFormat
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
                DownloadAgainButtons(isPhoto: recording.isPhoto) {
                    browser.download(recording, camera: camera, again: true, format: $0)
                }
            } else {
                Button(recording.isPhoto ? String(localized: "Baixar a foto") : format.downloadTitle) { browser.download(recording, camera: camera) }
            }
        } else if recordings.count > 1 {
            let missing = missing(in: Set(recordings.map(\.id)))
            Button("Baixar \(missing.count)") { download(missing) }
                .disabled(missing.isEmpty)
            mergeButton(recordings)
        }
    }

    /// Só com dois vídeos ou mais (fotos não contam). Os que já estão no Mac entram também.
    @ViewBuilder
    private func mergeButton(_ recordings: [Recording]) -> some View {
        let videos = MergeGroup.mergeable(recordings)
        if let camera, !videos.isEmpty {
            Button("Juntar em 1 arquivo") { queue.addMerged(videos, camera: camera, format: format) }
                .help("Baixa \(videos.count) vídeos e faz um arquivo só, na ordem do horário, em \(format.label)")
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
        queue.add(recordings.filter { !$0.isPhoto }, camera: camera, format: format)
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
            mergeButton(chosen)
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
        let request = FileRequest(recording, camera: camera, queue: queue)
        let saved = downloaded.downloadedFiles(in: day, camera: camera).contains(recording.fileName)
        let partial = saved && downloaded.grew(recording, camera: camera)
        let format = downloaded.formatName(of: recording, camera: camera).map { " · \($0)" } ?? ""
        if let job = request.job {
            // Só esta célula acompanha o andamento, que muda a toda hora.
            Watching(object: job) { FileSituationText(situation: request.situation(saved: saved, partial: partial)) }
        } else if partial {
            Text(String(localized: "Incompleto") + format).foregroundStyle(Theme.warning)
        } else if saved {
            Text(String(localized: "No Mac") + format).foregroundStyle(Theme.success)
        } else if request.failed != nil {
            FileSituationText(situation: request.situation(saved: saved, partial: partial), reason: request.reason)
        } else {
            Text(FilesPanel.origin(camera)).foregroundStyle(.secondary)
        }
    }
}
