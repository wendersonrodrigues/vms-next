import Foundation

/// Quem pode começar a baixar: um vídeo por vez em cada equipamento.
enum DownloadOrder {
    struct Slot: Equatable {
        let id: UUID
        let device: String
        let state: RecordingDownload.State
    }

    /// O primeiro que espera em cada equipamento sem nenhum baixando.
    static func ready(_ slots: [Slot]) -> [UUID] {
        var busy = Set(slots.filter { $0.state == .running }.map(\.device))
        return slots.filter { $0.state == .waiting && busy.insert($0.device).inserted }.map(\.id)
    }

    /// 1 = o próximo daquele equipamento; nil se não espera.
    static func position(of id: UUID, in slots: [Slot]) -> Int? {
        guard let device = slots.first(where: { $0.id == id && $0.state == .waiting })?.device else { return nil }
        let waiting = slots.filter { $0.state == .waiting && $0.device == device }
        return waiting.firstIndex { $0.id == id }.map { $0 + 1 }
    }
}

/// Fila de downloads do app (não da tela): sair de Gravações não cancela nada.
@MainActor
final class DownloadQueue: ObservableObject {
    static let shared = DownloadQueue()

    /// Na ordem em que entraram.
    @Published private(set) var jobs: [RecordingDownload] = []
    /// Os que entraram desde a última vez em que a fila ficou vazia.
    private var batch: Set<UUID> = []
    /// Cancelando tudo: ninguém mais começa.
    private var stopping = false

    private var slots: [DownloadOrder.Slot] {
        jobs.map { DownloadOrder.Slot(id: $0.id, device: $0.device, state: $0.state) }
    }

    /// Põe os vídeos na fila. Quem já espera ou baixa não entra de novo; já baixado por inteiro, só com `again`.
    func add(_ recordings: [Recording], camera: Camera, again: Bool = false) {
        let saved = DownloadedRecordings.shared
        if !jobs.contains(where: { $0.state.isPending }) { batch = [] }
        for recording in recordings where !recording.isPhoto && job(for: recording, camera: camera) == nil {
            if !again, !saved.isPartial(recording, camera: camera), saved.file(of: recording, camera: camera) != nil { continue }
            let job = RecordingDownload(recording: recording, camera: camera)
            job.onEnd = { [weak self] in self?.startNext() }
            batch.insert(job.id)
            jobs.append(job)
        }
        startNext()
    }

    func cancel(_ job: RecordingDownload) {
        job.cancel()
    }

    /// Ao fechar o app: nada fica pela metade.
    func cancelAll() {
        stopping = true
        jobs.forEach { $0.cancel() }
        stopping = false
    }

    func clearFinished() {
        jobs.removeAll { !$0.state.isPending }
    }

    /// O download desta gravação que espera ou está baixando.
    func job(for recording: Recording, camera: Camera) -> RecordingDownload? {
        jobs.first { $0.state.isPending && $0.recording.id == recording.id && $0.camera.id == camera.id }
    }

    /// A leva atual, para o resumo "Baixando 1 de 5".
    var currentBatch: [RecordingDownload] { jobs.filter { batch.contains($0.id) } }

    func position(of job: RecordingDownload) -> Int? {
        DownloadOrder.position(of: job.id, in: slots)
    }

    private func startNext() {
        // O estado de um item mudou: a lista é a mesma, mas a ordem na tela e os lugares na fila não.
        objectWillChange.send()
        guard !stopping else { return }
        for id in DownloadOrder.ready(slots) {
            jobs.first { $0.id == id }?.start()
        }
    }
}
