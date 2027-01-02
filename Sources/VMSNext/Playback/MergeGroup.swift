import Foundation

/// Vários vídeos que viram um arquivo só, na ordem do horário. Cada parte é um download comum, que guarda o que chegou em
/// vez de montar o arquivo; com todas no Mac, o grupo monta o dele. Se alguma não vier, nada é entregue pela metade.
@MainActor
final class MergeGroup: ObservableObject, Identifiable {
    /// O que o grupo usa do resto do app (nos testes, tudo falso).
    struct Services {
        /// Pasta de downloads.
        var destination: @MainActor () -> URL = { AppPreferences.shared.downloadFolder }
        /// Cabem os bytes que faltam chegar e os do arquivo?
        var hasRoom: @MainActor (_ parts: Int, _ file: Int) -> Bool = { parts, file in
            let temporary = RecordingDownload.temporaryFolder, destination = AppPreferences.shared.downloadFolder
            return MergeGroup.fits(parts: parts, file: file, temporaryMB: DiskSpace.freeMB(at: temporary),
                                   destinationMB: DiskSpace.freeMB(at: destination),
                                   sameDisk: DiskSpace.sameDisk(temporary, destination))
        }
        var log: @MainActor (String, Camera) -> Void = { AppLog.shared.add(.file, $0, device: $1.displayName) }
    }

    /// Parte do progresso que é receber; o resto é montar o arquivo.
    private static let receiving = 0.95

    let id = UUID()
    /// Na ordem do horário.
    let parts: [RecordingDownload]
    let camera: Camera
    let format: DownloadFormat
    /// Nome do arquivo, sem extensão.
    let title: String
    /// Terminou, falhou ou foi cancelado.
    var onEnd: (() -> Void)?

    @Published private(set) var state = RecordingDownload.State.waiting
    /// Só existe no fim, com o arquivo pronto.
    @Published private(set) var url: URL?
    /// O arquivo pronto, para tocar no app.
    var playable: PlayableFile? {
        url.flatMap { PlayableFile(merged: parts.map(\.recording), id: id, camera: camera, url: $0, times: times) }
    }
    /// Quanto do arquivo já foi montado.
    @Published private var merged = 0.0

    private let services: Services
    private var export: (any SegmentExport)?
    /// Hora da gravação em cada ponto do arquivo pronto.
    private var times: RecordingTimeMap?
    /// Já na pasta de downloads, ainda com nome oculto.
    private var staging: URL?
    /// As partes chegaram, e o arquivo não pôde ser montado.
    private var mergeFailure: DownloadFailure?

    init(parts: [RecordingDownload], camera: Camera, format: DownloadFormat, services: Services) {
        self.parts = parts
        self.camera = camera
        self.format = format
        self.services = services
        title = Self.title(parts.map(\.recording), camera: camera)
        parts.forEach { $0.join(self) }
    }

    /// Os vídeos que podem virar um arquivo, na ordem; vazio com menos de dois.
    nonisolated static func mergeable(_ recordings: [Recording]) -> [Recording] {
        let videos = recordings.filter { !$0.isPhoto }.sorted { ($0.begin, $0.fileName) < ($1.begin, $1.fileName) }
        return videos.count > 1 ? videos : []
    }

    /// Câmera, dia, início do primeiro, fim do último e "junto".
    static func title(_ recordings: [Recording], camera: Camera) -> String {
        guard let first = recordings.first, let last = recordings.last else { return camera.displayName }
        let extra = first.stream == 1 ? " Extra" : ""
        var end = AppPreferences.stamp(last.end)
        if Calendar.current.isDate(first.begin, inSameDayAs: last.end), let time = end.split(separator: " ").last { end = String(time) }
        return String(localized: "\(camera.displayName) \(AppPreferences.stamp(first.begin)) a \(end) junto") + extra
    }

    /// Disco que não deu para ler (0) não impede: se encher mesmo, a escrita falha.
    nonisolated static func fits(parts: Int, file: Int, temporaryMB: Int, destinationMB: Int, sameDisk: Bool) -> Bool {
        func has(_ free: Int, _ bytes: Int) -> Bool { free == 0 || free >= (bytes + 1_048_575) / 1_048_576 }
        return sameDisk ? has(temporaryMB, parts + file) : has(temporaryMB, parts) && has(destinationMB, file)
    }

    // MARK: - Andamento

    /// Partes inteiras no Mac.
    var received: Int { parts.filter { $0.state == .finished }.count }
    var bytes: Int { parts.reduce(0) { $0 + $1.recording.sizeKB * 1024 } }
    var speed: Double? {
        let speeds = parts.compactMap(\.speed)
        return speeds.isEmpty ? nil : speeds.reduce(0, +)
    }

    /// Pelo tamanho: um vídeo pequeno pronto não vale por um grande.
    var progress: Double {
        let total = parts.reduce(0) { $0 + Double(max($1.recording.sizeKB, 1)) }
        let arrived = parts.reduce(0) { $0 + $1.progress * Double(max($1.recording.sizeKB, 1)) } / max(total, 1)
        return state == .finished ? 1 : Self.receiving * arrived + (1 - Self.receiving) * merged
    }

    /// A parte que diz o lugar na fila e a próxima tentativa do grupo.
    var next: RecordingDownload? {
        parts.first { if case .retrying = $0.state { true } else { false } } ?? parts.first { $0.state == .waiting }
    }

    // MARK: - Só a fila chama

    /// Há espaço para o que falta e para o arquivo; sem ele, nada começa.
    func checkRoom() -> Bool {
        if services.hasRoom(parts.filter { $0.state != .finished }.reduce(0) { $0 + $1.remainingBytes }, bytes) { return true }
        let failure = DownloadFailure.disk(String(localized: "Sem espaço no Mac para juntar os vídeos: é preciso o dobro do tamanho deles. Libere espaço e tente de novo."))
        parts.forEach { $0.giveUp(failure) }
        if received == parts.count { mergeFailure = failure }
        update()
        return false
    }

    /// Uma parte mudou: o estado do grupo sai delas. Com todas no Mac, monta o arquivo.
    func update() {
        guard state.isPending || isFailed, export == nil else { return }
        let new = combined
        if new == nil { return merge() }
        if let new, new != state { state = new }
    }

    /// O pedido da pessoa para tentar outra vez; as partes que faltam, quem pede é a fila.
    func retryMerge() { mergeFailure = nil }

    /// Repetir não muda um vídeo que não se junta aos outros.
    var canRetryMerge: Bool { if case .refused = mergeFailure { false } else { true } }

    func cancel() {
        guard state.isPending else { return }
        state = .cancelled
        export?.cancel()
        export = nil
        removeStaging()
        parts.forEach { $0.cancel() }
    }

    private var isFailed: Bool { if case .failed = state { true } else { false } }

    /// nil = chegou tudo.
    private var combined: RecordingDownload.State? {
        if let mergeFailure { return .failed(mergeFailure) }
        let states = parts.map(\.state)
        if states.allSatisfy({ $0 == .finished }) { return nil }
        if states.contains(.running) { return .running }
        if let next { return next.state }
        return states.first { if case .failed = $0 { true } else { false } } ?? state
    }

    // MARK: - Montar o arquivo

    private func merge() {
        let segments = parts.compactMap(\.collected)
        guard segments.count == parts.count, let ext = format.fileExtension(codec: format == .mp4 ? nil : segments.first?.codec) else {
            return failed(.refused(String(localized: "O app não reconheceu o formato deste vídeo.")))
        }
        state = .running
        merged = 0
        let hidden = services.destination().appendingPathComponent(".\(id.uuidString).\(ext)")
        do {
            try FileManager.default.createDirectory(at: hidden.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            return failed(.disk(error.localizedDescription))
        }
        staging = hidden
        let export: any SegmentExport = switch format {
        case .mp4: CacheExport(segments: segments, url: hidden, begin: parts.first?.recording.begin)
        case .original: OriginalExport(segments: segments, url: hidden)
        }
        self.export = export
        services.log(String(localized: "Junção de \(parts.count) gravações: \(title) (\(format.label))"), camera)
        export.start(progress: { [weak self] value in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.advanced(value) } }
        }, completion: { [weak self] error in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.ended(error, hidden) } }
        })
    }

    private func advanced(_ value: Double) {
        // Um aviso a cada 1%: a linha não se redesenha a cada pedaço.
        if state == .running, value - merged >= 0.01 { merged = value }
    }

    private func ended(_ failure: DownloadFailure?, _ hidden: URL) {
        guard state == .running, export != nil else {
            // Cancelado enquanto terminava.
            try? FileManager.default.removeItem(at: hidden)
            return
        }
        times = export?.times
        export = nil
        if let failure { return failed(failure) }
        do {
            let final = AppPreferences.freeURL(named: title, in: hidden.deletingLastPathComponent(), extension: hidden.pathExtension)
            try FileManager.default.moveItem(at: hidden, to: final)
            staging = nil
            url = final
            state = .finished
            onEnd?()
        } catch {
            failed(.disk(error.localizedDescription))
        }
    }

    /// As partes ficam guardadas: tentar de novo só monta o arquivo outra vez.
    private func failed(_ failure: DownloadFailure) {
        removeStaging()
        mergeFailure = failure
        state = .failed(failure)
        onEnd?()
    }

    private func removeStaging() {
        if let staging { try? FileManager.default.removeItem(at: staging) }
        staging = nil
    }
}

/// Uma linha da lista Downloads: um vídeo sozinho ou um grupo.
@MainActor
enum DownloadEntry: Identifiable {
    case job(RecordingDownload), group(MergeGroup)

    nonisolated var id: UUID {
        switch self {
        case let .job(job): job.id
        case let .group(group): group.id
        }
    }

    var state: RecordingDownload.State {
        switch self {
        case let .job(job): job.state
        case let .group(group): group.state
        }
    }

    var transfer: DownloadLine.Transfer {
        switch self {
        case let .job(job): .init(progress: job.progress, speed: job.speed, bytes: job.recording.sizeKB * 1024)
        case let .group(group): .init(progress: group.progress, speed: group.speed, bytes: group.bytes)
        }
    }

    /// Os downloads por trás da linha: quem muda a porcentagem e a velocidade.
    var jobs: [RecordingDownload] {
        switch self {
        case let .job(job): [job]
        case let .group(group): group.parts
        }
    }
}
