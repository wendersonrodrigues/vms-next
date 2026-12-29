import Foundation

/// Para quais vídeos do dia o app gera miniatura.
enum DayCoversScope: Equatable {
    case all, alarmsAndMotion, off

    /// Decisão 50: o dia inteiro nos dois.
    private static let nvr = DayCoversScope.all
    private static let card = DayCoversScope.all

    /// Câmera com `group` é canal do NVR; a ONVIF não tem miniaturas.
    static func of(_ camera: Camera) -> DayCoversScope {
        if camera.isOnvif { return .off }
        return camera.group == nil ? card : nvr
    }

    /// Sem fotos: alarmes, movimentos e depois o resto, cada grupo na ordem do dia.
    func pick(_ recordings: [Recording]) -> [Recording] {
        func rank(_ kind: Recording.Kind) -> Int { kind == .alarm ? 0 : kind == .motion ? 1 : 2 }
        guard self != .off else { return [] }
        return recordings.filter { !$0.isPhoto && (self == .all || rank($0.kind) < 2) }
            .sorted { (rank($0.kind), $0.begin) < (rank($1.kind), $1.begin) }
    }
}

/// Gera as miniaturas do dia, um vídeo por vez. O vídeo que o usuário abre passa na frente.
@MainActor
final class DayCovers: ObservableObject {
    enum Phase: Equatable { case idle, running(done: Int, total: Int), waiting(done: Int, total: Int) }

    struct Work {
        var missing: @MainActor ([Recording], Camera) async -> [Recording]
        var local: @MainActor (Recording, Camera) async -> Bool
        var grab: @MainActor (Recording, Camera) async -> CoverGrab.Outcome
        var abandon: @MainActor () -> Void
        var save: @MainActor (Data, Recording, Camera) -> Void
        /// Vídeo aberto ou download usando o equipamento.
        var busy: @MainActor (Camera) -> Bool
        /// 1 s; nos testes, na hora.
        var pause: @MainActor () async -> Void
    }

    @Published private(set) var phase = Phase.idle
    /// Quantas faltam; nil = ainda não contou.
    @Published private(set) var left: Int?
    @Published private(set) var note: String?

    private let work: Work
    private var recordings: [Recording] = []
    private var camera: Camera?
    private var context: String?
    /// Muda quando a geração para ou começa: a antiga se abandona.
    private var generation = 0
    /// Só a contagem mais nova escreve `left`.
    private var counting = 0
    /// Um vídeo foi aberto: esperar ao menos um `pause()`.
    private var holding = false
    /// A última geração; a seguinte espera ela acabar.
    private var last: Task<Void, Never>?

    init(work: Work) {
        self.work = work
    }

    /// `context`: câmera, dia, origem e stream.
    func show(_ recordings: [Recording], camera: Camera?, context: String) {
        // A contagem de uma lista vazia não vale para a que chegou.
        if self.recordings.isEmpty, !recordings.isEmpty, phase == .idle { left = nil }
        self.recordings = recordings
        self.camera = camera
        if context != self.context || camera == nil {
            self.context = context
            halt()
            note = nil
            left = nil
            recount()
        } else if phase == .idle {
            recount()
        }
    }

    func start() {
        guard phase == .idle, let camera, DayCoversScope.of(camera) != .off else { return }
        generation += 1
        holding = false
        note = nil
        let token = generation, list = recordings, previous = last
        phase = .running(done: 0, total: left ?? DayCoversScope.of(camera).pick(list).count)
        last = Task {
            await previous?.value
            await generate(list, camera: camera, token: token)
        }
    }

    func stop() {
        guard phase != .idle else { return }
        halt()
        recount()
    }

    /// Solta o equipamento já; o vídeo em curso volta para a fila.
    func videoWillOpen() {
        dismissNote()
        switch phase {
        case .idle: return
        case let .running(done, total), let .waiting(done, total):
            holding = true
            phase = .waiting(done: done, total: total)
            work.abandon()
        }
    }

    /// Um download do mesmo equipamento também passa na frente.
    func downloadsChanged(_ jobs: [(device: String, state: RecordingDownload.State)]) {
        guard let camera, CoverMeasureRules.downloading(camera, jobs: jobs) else { return }
        videoWillOpen()
    }

    func dismissNote() {
        if note != nil { note = nil }
    }

    private func halt() {
        guard phase != .idle else { return }
        generation += 1
        phase = .idle
        work.abandon()
    }

    private func recount() {
        counting += 1
        guard let camera else {
            left = nil
            return
        }
        let token = counting, list = recordings
        Task {
            let missing = await work.missing(list, camera)
            guard token == counting else { return }
            left = DayCoversScope.of(camera).pick(missing).count
        }
    }

    private func generate(_ list: [Recording], camera: Camera, token: Int) async {
        guard token == generation else { return }
        let missing = await work.missing(list, camera)
        guard token == generation else { return }
        var queue = DayCoversScope.of(camera).pick(missing)
        let total = queue.count
        var ready = 0, failed = 0, inARow = 0

        while let recording = queue.first {
            guard await free(camera, done: ready + failed, total: total, token: token) else { return }
            let onMac = await work.local(recording, camera)
            guard token == generation else { return }
            if !onMac {
                // Um vídeo pode ter sido aberto enquanto se olhava o Mac.
                if holding || work.busy(camera) { continue }
                let outcome = await work.grab(recording, camera)
                if case let .image(jpeg) = outcome { work.save(jpeg, recording, camera) }
                guard token == generation else {
                    // Parada no meio: o quadro ficou na câmera de onde veio.
                    if case .image = outcome { recount() }
                    return
                }
                switch outcome {
                case .image:
                    break
                case .cancelled:
                    // Sem laço apertado, mesmo sem vídeo aberto.
                    holding = true
                    continue
                case .failed, .timeout:
                    if holding { continue }
                    queue.removeFirst()
                    failed += 1
                    inARow += 1
                    if inARow == 3 { return finish(Self.stoppedNote(ready: ready)) }
                    continue
                }
            }
            queue.removeFirst()
            ready += 1
            inARow = 0
        }
        finish(Self.endNote(failed: failed))
    }

    /// Espera o equipamento ficar livre; false = a geração parou.
    private func free(_ camera: Camera, done: Int, total: Int, token: Int) async -> Bool {
        while token == generation, holding || work.busy(camera) {
            phase = .waiting(done: done, total: total)
            holding = false
            await work.pause()
        }
        guard token == generation else { return false }
        phase = .running(done: done, total: total)
        return true
    }

    private func finish(_ text: String) {
        phase = .idle
        note = text
        recount()
    }

    private static func stoppedNote(ready: Int) -> String {
        let stopped = String(localized: "O equipamento parou de responder.")
        switch ready {
        case 0: return stopped
        case 1: return "\(stopped) \(String(localized: "1 miniatura ficou pronta."))"
        default: return "\(stopped) \(String(localized: "\(ready) miniaturas ficaram prontas."))"
        }
    }

    private static func endNote(failed: Int) -> String {
        switch failed {
        case 0: String(localized: "Miniaturas do dia prontas.")
        case 1: String(localized: "1 vídeo não abriu.")
        default: String(localized: "\(failed) vídeos não abriram.")
        }
    }
}
