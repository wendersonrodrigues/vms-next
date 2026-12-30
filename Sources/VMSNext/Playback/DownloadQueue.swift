import Foundation

/// A fila vista de fora: um lugar para cada vídeo ou foto, na ordem.
enum DownloadOrder {
    struct Slot: Equatable {
        let id: UUID
        let device: String
        let state: RecordingDownload.State
    }

    /// 1 = o próximo daquele equipamento; nil se não espera.
    static func position(of id: UUID, in slots: [Slot]) -> Int? {
        guard let device = slots.first(where: { $0.id == id && $0.state == .waiting })?.device else { return nil }
        let waiting = slots.filter { $0.state == .waiting && $0.device == device }
        return waiting.firstIndex { $0.id == id }.map { $0 + 1 }
    }
}

/// Fila de downloads do app (não da tela): sair de Gravações não cancela nada. Um envio por vez em cada equipamento,
/// somando vídeos, fotos e o que está aberto na tela.
@MainActor
final class DownloadQueue: ObservableObject {
    static let shared: DownloadQueue = {
        let queue = DownloadQueue()
        DeviceSessions.shared.onAccept = { [weak queue] _ in queue?.passwordChanged() }
        return queue
    }()

    /// O que a fila usa do resto do app (nos testes, tudo falso).
    struct Services {
        var make: @MainActor (Recording, Camera) -> RecordingDownload = { RecordingDownload(recording: $0, camera: $1) }
        var saved: @MainActor () -> DownloadedRecordings = { .shared }
        /// A conta desta câmera foi recusada, aqui ou em outra tela, e a senha não mudou.
        var isRejected: @MainActor (Camera) -> Bool = { DeviceSessions.shared.isRejected($0) }
        var now: @MainActor () -> Date = { SteadyClock.now }
        var sleep: @MainActor (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    }

    /// Folga entre fechar uma conexão e abrir a próxima no mesmo equipamento.
    private static let rest: TimeInterval = 2

    /// Na ordem em que entraram.
    @Published private(set) var jobs: [RecordingDownload] = []
    /// Vídeos e fotos com o estado de cada um; muda também quando um item cai, espera ou volta. É o que as miniaturas
    /// e a medição ouvem para ceder a vez.
    @Published private(set) var turns: [DownloadOrder.Slot] = []

    private let services: Services
    private var photos: [PhotoTurn] = []
    /// A ordem da fila: a do pedido, menos para quem o vídeo da tela interrompeu, que volta à frente.
    private var line: [(id: UUID, device: String)] = []
    /// Tirados da lista com a conexão ainda fechando.
    private var leaving: [RecordingDownload] = []
    /// Os que entraram desde a última vez em que a fila ficou vazia.
    private var batch: Set<UUID> = []

    private var tries: [UUID: DownloadRetry] = [:]
    /// Hora da próxima tentativa de quem caiu.
    private var due: [UUID: Date] = [:]
    /// Quando cada equipamento fica descansado depois da última conexão.
    private var rested: [String: Date] = [:]

    /// De onde o vídeo da tela recebe.
    private var playing: String?
    /// Fotos da tela ainda chegando, por equipamento.
    private var opening: [String: Int] = [:]
    /// Soltando a conexão para o vídeo da tela.
    private var holding: Set<UUID> = []

    /// O único despertador, para a próxima hora marcada.
    private var alarm: (date: Date, task: Task<Void, Never>)?
    /// O app está fechando: nada mais começa.
    private var closed = false

    init(services: Services = Services()) {
        self.services = services
    }

    // MARK: - Vídeos

    /// Põe os vídeos na fila. Quem já espera ou baixa não entra de novo, e quem falhou é tentado outra vez no mesmo
    /// item; já baixado por inteiro, só com `again`, que faz outra cópia.
    func add(_ recordings: [Recording], camera: Camera, again: Bool = false) {
        guard !closed else { return }
        let saved = services.saved()
        if !jobs.contains(where: { $0.state.isPending }) { batch = [] }
        for recording in recordings where !recording.isPhoto && job(for: recording, camera: camera) == nil {
            let whole = !saved.isPartial(recording, camera: camera) && saved.file(of: recording, camera: camera) != nil
            if whole, !again { continue }
            if !whole, let failed = failedJob(for: recording, camera: camera) {
                requeue(failed)
                continue
            }
            let job = services.make(recording, camera)
            job.onAdvance = { [weak self, id = job.id] in self?.tries[id]?.advanced() }
            job.onRelease = { [weak self, device = job.device] in self?.released(device) }
            job.onEnd = { [weak self, weak job] in if let job { self?.ended(job) } }
            batch.insert(job.id)
            line.append((job.id, job.device))
            jobs.append(job)
        }
        step()
    }

    func cancel(_ job: RecordingDownload) {
        due[job.id] = nil
        // O fim só é avisado depois que a conexão fecha; a lista muda já.
        job.cancel()
        step()
    }

    /// "Tentar de novo" e "Tentar agora": o mesmo item, com o que já chegou e a conta zerada. Com a senha ainda
    /// recusada, continua parado e não faz login.
    func retry(_ job: RecordingDownload) {
        requeue(job)
        step()
    }

    /// Todos os que podem, na ordem da lista.
    func retryAll() {
        retryable.forEach(requeue)
        step()
    }

    /// Falhou, e tentar de novo faz sentido. Senha recusada só depois de mudar.
    func canRetry(_ job: RecordingDownload) -> Bool {
        guard case .failed = job.state else { return false }
        return !refused(job)
    }

    var retryable: [RecordingDownload] { jobs.filter(canRetry) }

    /// Segundos até a próxima tentativa; nil se o item não espera por uma.
    func secondsToRetry(_ job: RecordingDownload) -> Int? {
        due[job.id].map { max(Int($0.timeIntervalSince(services.now()).rounded(.up)), 0) }
    }

    /// Na fila, parado pelo vídeo ou pela foto que a tela recebe do mesmo equipamento.
    func waitsForVideo(_ job: RecordingDownload) -> Bool {
        job.state == .waiting && isPlaying(job.device)
    }

    /// Ao fechar o app: nada fica pela metade, e nada mais começa.
    func cancelAll() {
        closed = true
        alarm?.task.cancel()
        alarm = nil
        due = [:]
        photos.forEach { $0.task?.cancel() }
        photos = []
        jobs.forEach { $0.cancel() }
    }

    func clearFinished() {
        // Um que falhou ainda guarda o que chegou.
        let gone = jobs.filter { !$0.state.isPending }
        let ids = Set(gone.map(\.id))
        gone.forEach { $0.discard() }
        leaving += gone.filter(\.usesDevice)
        ids.forEach { tries[$0] = nil }
        line.removeAll { ids.contains($0.id) }
        jobs.removeAll { ids.contains($0.id) }
        step()
    }

    /// O download desta gravação que espera ou está baixando.
    func job(for recording: Recording, camera: Camera) -> RecordingDownload? {
        jobs.first { $0.state.isPending && $0.recording.id == recording.id && $0.camera.id == camera.id }
    }

    /// O que falhou nesta mesma gravação (o "Falhou" da tabela). Se ela cresceu ou a conta mudou, o item antigo não serve mais.
    func failedJob(for recording: Recording, camera: Camera) -> RecordingDownload? {
        jobs.last {
            guard case .failed = $0.state else { return false }
            return $0.recording == recording && $0.camera.id == camera.id && $0.device == DeviceTurns.key(camera)
                && $0.camera.keychainAccount == camera.keychainAccount
        }
    }

    /// A leva atual, para o resumo "Baixando 1 de 5".
    var currentBatch: [RecordingDownload] { jobs.filter { batch.contains($0.id) } }

    func position(of job: RecordingDownload) -> Int? {
        DownloadOrder.position(of: job.id, in: turns)
    }

    // MARK: - Fotos

    /// Uma foto baixada espera a vez como um vídeo.
    private final class PhotoTurn {
        let id = UUID()
        let camera: Camera
        let fetch: @MainActor () async throws -> Data
        let done: @MainActor (Result<Data, Error>) -> Void
        var task: Task<Void, Never>?
        /// Interrompida pelo vídeo da tela: volta para a fila.
        var held = false

        init(camera: Camera, fetch: @escaping @MainActor () async throws -> Data,
             done: @escaping @MainActor (Result<Data, Error>) -> Void)
        {
            self.camera = camera
            self.fetch = fetch
            self.done = done
        }
    }

    /// `fetch` só roda na vez dela, e outra vez se o vídeo da tela a interromper; `done`, uma vez só. Não tenta de
    /// novo sozinha. true = ficou esperando a vez.
    @discardableResult
    func addPhoto(camera: Camera, fetch: @escaping @MainActor () async throws -> Data,
                  done: @escaping @MainActor (Result<Data, Error>) -> Void) -> Bool
    {
        guard !closed else { return false }
        let photo = PhotoTurn(camera: camera, fetch: fetch, done: done)
        photos.append(photo)
        line.append((photo.id, DeviceTurns.key(camera)))
        step()
        // Recusada na hora, ela já saiu da lista (e `done` já foi chamado).
        return photos.contains { $0 === photo && $0.task == nil }
    }

    private func start(_ photo: PhotoTurn) {
        photo.task = Task {
            let result: Result<Data, Error>
            do { result = .success(try await photo.fetch()) } catch { result = .failure(error) }
            photo.task = nil
            released(DeviceTurns.key(photo.camera))
            if case .failure = result, photo.held {
                photo.held = false
            } else {
                finish(photo, result)
            }
            step()
        }
    }

    private func finish(_ photo: PhotoTurn, _ result: Result<Data, Error>) {
        guard !closed else { return }
        photos.removeAll { $0 === photo }
        line.removeAll { $0.id == photo.id }
        photo.done(result)
    }

    // MARK: - O que a tela recebe

    /// O vídeo na tela está recebendo deste equipamento; nil = de nenhum. Os downloads dele param na hora e continuam
    /// sozinhos depois.
    func setPlaying(device: String?) {
        guard device != playing else { return }
        if let playing { released(playing) }
        playing = device
        step()
    }

    /// A foto aberta na tela não espera: passa na frente como o vídeo, até a resposta chegar.
    func openPhoto(camera: Camera, fetch: @MainActor () async throws -> Data) async throws -> Data {
        let device = DeviceTurns.key(camera)
        opening[device, default: 0] += 1
        step()
        defer {
            opening[device, default: 1] -= 1
            released(device)
            step()
        }
        return try await fetch()
    }

    private func isPlaying(_ device: String) -> Bool { playing == device || opening[device, default: 0] > 0 }

    /// Para o que baixa ou espera tentar nos equipamentos que a tela usa.
    private func yieldToScreen() {
        for job in jobs where isPlaying(job.device) {
            if case .retrying = job.state {
                due[job.id] = nil
                job.letGo()
                moveToFront(job.id, job.device)
            } else if job.state == .running, job.usesDevice, holding.insert(job.id).inserted {
                moveToFront(job.id, job.device)
                job.letGo()
                Task {
                    await job.hold()
                    holding.remove(job.id)
                    step()
                }
            }
        }
        for photo in photos where photo.task != nil && !photo.held && isPlaying(DeviceTurns.key(photo.camera)) {
            photo.held = true
            moveToFront(photo.id, DeviceTurns.key(photo.camera))
            photo.task?.cancel()
        }
    }

    // MARK: - Senha

    /// A senha de uma conta mudou: os botões voltam, mas quem tenta é a pessoa.
    func passwordChanged() {
        objectWillChange.send()
    }

    /// O que já está inteiro no Mac não precisa da senha.
    private func refused(_ job: RecordingDownload) -> Bool {
        services.isRejected(job.camera) && job.needsDevice
    }

    /// Ninguém de uma conta recusada chega a pedir a sessão. Os de outra conta do mesmo equipamento seguem.
    private func failRefused() {
        for job in jobs where job.state.isWaiting && refused(job) {
            due[job.id] = nil
            job.giveUp(.password)
        }
        for photo in photos where photo.task == nil && services.isRejected(photo.camera) {
            finish(photo, .failure(DVRIPError.authFailed))
        }
    }

    // MARK: - A vez

    private func ended(_ job: RecordingDownload) {
        leaving.removeAll { $0 === job }
        if case let .failed(failure) = job.state, failure.retries, !closed {
            var retry = tries[job.id] ?? DownloadRetry()
            if let wait = retry.next() {
                job.willRetry(attempt: retry.attempt)
                due[job.id] = services.now().addingTimeInterval(wait)
            } else {
                giveUp(job, failure)
            }
            tries[job.id] = retry
        } else {
            tries[job.id] = nil
        }
        step()
    }

    /// Sem resposta depois de todas as tentativas: ele e os que esperavam o mesmo equipamento param.
    private func giveUp(_ job: RecordingDownload, _ failure: DownloadFailure) {
        job.giveUp(.connection(failure.text))
        for other in jobs where other.device == job.device && other.state.isWaiting {
            other.giveUp(.connection(failure.text))
        }
        for photo in photos where photo.task == nil && DeviceTurns.key(photo.camera) == job.device {
            finish(photo, .failure(DVRIPError.connection(failure.text)))
        }
    }

    private func requeue(_ job: RecordingDownload) {
        // Quem espera para tentar já segurava a vez: continua à frente.
        if case .retrying = job.state { moveToFront(job.id, job.device) }
        guard !closed, job.requeue() else { return }
        due[job.id] = nil
        tries[job.id] = nil
        batch.insert(job.id)
    }

    private func moveToFront(_ id: UUID, _ device: String) {
        line.removeAll { $0.id == id }
        line.insert((id, device), at: line.firstIndex { $0.device == device } ?? line.endIndex)
    }

    /// Uma conexão com o equipamento acabou de fechar.
    private func released(_ device: String) {
        rested[device] = services.now().addingTimeInterval(Self.rest)
        setAlarm()
    }

    /// Todo caminho que muda a fila termina aqui: para o que a tela tomou, falha o que foi recusado, começa quem
    /// pode e marca a próxima hora.
    private func step() {
        // O estado de um item mudou: a lista é a mesma, mas a ordem na tela e os lugares na fila não.
        objectWillChange.send()
        if !closed {
            yieldToScreen()
            failRefused()
            // Antes de começar: miniatura e medição soltam o equipamento primeiro.
            publish()
            // Mais de uma volta: o que já está inteiro no Mac começa sem ocupar o equipamento.
            while case let ready = Set(DeviceTurns.ready(slots(), devices: devices(), now: services.now())), !ready.isEmpty {
                for job in jobs where ready.contains(job.id) {
                    due[job.id] = nil
                    job.start()
                }
                for photo in photos where ready.contains(photo.id) { start(photo) }
            }
            setAlarm()
        }
        publish()
    }

    private func publish() {
        let slots = slots()
        if slots != turns { turns = slots }
    }

    private func slots() -> [DownloadOrder.Slot] {
        var states = Dictionary(uniqueKeysWithValues: jobs.map { ($0.id, $0.state) })
        for photo in photos { states[photo.id] = photo.task == nil ? .waiting : .running }
        return line.compactMap { item in
            states[item.id].map { DownloadOrder.Slot(id: item.id, device: item.device, state: $0) }
        }
    }

    private func devices() -> [String: DeviceTurns.Device] {
        var devices = rested.mapValues { DeviceTurns.Device(notBefore: $0) }
        for job in jobs + leaving {
            if job.usesDevice { devices[job.device, default: .init()].busy = true }
            if let date = due[job.id] {
                let rested = devices[job.device]?.notBefore ?? date
                devices[job.device, default: .init()].notBefore = max(rested, date)
            }
            // `failRefused` já os tirou da espera; esta é a trava final, para nenhum login repetido.
            if job.state.isWaiting, refused(job) { devices[job.device, default: .init()].blocked = true }
        }
        for photo in photos where photo.task != nil { devices[DeviceTurns.key(photo.camera), default: .init()].busy = true }
        for device in Set(line.map(\.device)) where isPlaying(device) { devices[device, default: .init()].playing = true }
        return devices
    }

    /// Um despertador só, para a hora mais próxima em que alguém pode começar.
    private func setAlarm() {
        let now = services.now()
        rested = rested.filter { $0.value > now }
        let waiting = Set(slots().filter(\.state.isWaiting).map(\.device))
        let next = devices().filter { waiting.contains($0.key) && !$0.value.busy && !$0.value.playing }
            .compactMap(\.value.notBefore).filter { $0 > now }.min()
        guard !closed, next != alarm?.date else { return }
        alarm?.task.cancel()
        alarm = next.map { date in
            (date, Task { [weak self, services] in
                await services.sleep(date.timeIntervalSince(services.now()))
                guard !Task.isCancelled, let self else { return }
                alarm = nil
                step()
            })
        }
    }
}

private extension RecordingDownload.State {
    /// Ainda vai pedir ao equipamento.
    var isWaiting: Bool {
        switch self {
        case .waiting, .retrying: true
        case .running, .finished, .failed, .cancelled: false
        }
    }
}
