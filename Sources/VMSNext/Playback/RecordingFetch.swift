import Foundation

/// O que a reprodução precisa de uma busca no equipamento (nos testes, uma falsa).
@MainActor
protocol RecordingFetching: AnyObject {
    /// Chegou mais vídeo.
    var onProgress: (() -> Void)? { get set }
    /// nil = terminou. `DVRIPError.closed` = caiu no meio, sem erro nenhum.
    var onEnd: ((Error?) -> Void)? { get set }
    /// A retomada passou do ponto sem emendar: o trecho fica como estava.
    var onResumeFailed: (() -> Void)? { get set }
    /// Tudo o que chegou da rede, mesmo o que foi jogado fora.
    var bytesReceived: Int { get }
    func start(from: Date, resuming: Bool) async
    /// Só no caminho direto: segura e solta o envio do equipamento.
    func pause()
    func resume()
    func stop()
    /// Como `stop()`, e volta quando o equipamento responde ao Stop, ou em 2 s. Vale também depois de um `stop()`.
    func stopAndWait() async
}

/// Uma transmissão do equipamento para tocar: Claim na conexão de mídia e Start na sessão principal. Com um trecho,
/// grava no cache; sem ele, entrega os dados à reprodução (caminho direto).
@MainActor
final class RecordingFetch: RecordingFetching {
    private let recording: Recording
    private let camera: Camera
    let gate: FetchGate
    private let deliver: (@MainActor (Data) -> Void)?
    private let trace: PlaybackTrace?

    var onProgress: (() -> Void)?
    var onEnd: ((Error?) -> Void)?
    var onResumeFailed: (() -> Void)?
    var bytesReceived: Int { gate.bytesReceived }

    private var client: DVRIPClient?
    private var media: DVRIPMediaConnection?
    /// Como encerrar o que já foi pedido ao equipamento; nil = nada foi pedido.
    private var stopAction: String?
    private var stopped = false
    private var ended = false
    /// Para o `stopAndWait()`: `start` ainda a caminho e os Stop já mandados.
    private var starting = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var stopTasks: [Task<Void, Never>] = []

    /// Sem `segment`, os dados vão para `deliver`.
    init(recording: Recording, camera: Camera, segment: CachedSegment?,
         deliver: (@MainActor (Data) -> Void)? = nil, trace: PlaybackTrace? = nil)
    {
        self.recording = recording
        self.camera = camera
        self.deliver = deliver
        self.trace = trace
        gate = FetchGate(segment: segment, head: StreamHead(recording))
    }

    /// Bytes da rede, na fila da conexão.
    nonisolated func receive(_ data: Data) {
        switch gate.write(data) {
        case .taken(let kept):
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.delivered(kept) } }
        case .resumeFailed:
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.resumeDidFail() } }
        case .closed:
            break
        }
    }

    func start(from: Date, resuming: Bool) async {
        guard !stopped else { return }
        starting = true
        defer { startDidReturn() }
        gate.setResuming(resuming)
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            // Abandonado durante o login: não abre a conexão de vídeo.
            guard !stopped else { return }
            self.client = client
            let media = DVRIPMediaConnection(host: camera.host, port: camera.dvripPort, kind: .playback)
            self.media = media
            let trace = trace
            media.onData = { @Sendable [weak self] data in trace?.data(data); self?.receive(data) }
            media.onEnd = { @Sendable [weak self, weak media] in
                let clean = media?.endedCleanly ?? false
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.streamDidEnd(clean: clean, failure: nil) } }
            }
            media.onFailure = { @Sendable [weak self] error in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.streamDidEnd(clean: false, failure: error) } }
            }

            var command = parameters(from: from)
            try await media.claim(session: client.sessionValue, sessionString: client.sessionString, parameters: command)
            guard !stopped else { return }
            // DownloadStart envia o arquivo o mais rápido que o TCP permitir; o ritmo (e a velocidade)
            // fica por conta do pacer. Se o equipamento não aceitar, usa Start (tempo real).
            command["Action"] = "DownloadStart"
            stopAction = "DownloadStop"
            do {
                try await client.command(code: 1420, name: "OPPlayBack", payload: command)
                trace?.note("DownloadStart ok")
            } catch DVRIPError.device {
                stopAction = nil
                guard !stopped else { return }
                command["Action"] = "Start"
                stopAction = "Stop"
                try await client.command(code: 1420, name: "OPPlayBack", payload: command)
                trace?.note("Start (tempo real)")
            }
            // Abandonado com o pedido a caminho: o Stop de `stop()` pode ter passado na frente dele.
            if stopped { sendStop() }
        } catch {
            streamDidEnd(clean: false, failure: Self.requestFailure(error))
        }
    }

    /// Erro do pedido. A sessão que fechou antes do vídeo tem texto próprio, e `.closed` no `onEnd` é só a
    /// transmissão cortada: vai como erro de rede, com o texto de sempre.
    static func requestFailure(_ error: Error) -> Error {
        guard case DVRIPError.closed = error else { return error }
        return NSError(domain: NSPOSIXErrorDomain, code: Int(ECONNABORTED),
                       userInfo: [NSLocalizedDescriptionKey: error.localizedDescription])
    }

    /// O que a reprodução e as capas mostram de um erro do `onEnd`.
    static func text(_ error: Error) -> String {
        if case DVRIPError.closed = error { return String(localized: "A conexão caiu antes do fim do vídeo.") }
        return error.localizedDescription
    }

    func pause() { media?.pause() }

    func resume() { media?.resume() }

    /// Fecha a conexão de vídeo e manda o Stop. Depois de voltar, nada mais é gravado no trecho.
    func stop() {
        guard !stopped else { return }
        stopped = true
        gate.close(.stopped, recordingEnd: recording.end)
        media?.abort {}
        media = nil
        sendStop()
    }

    private func sendStop() {
        guard let client, let stopAction else { return }
        var command = parameters(from: recording.begin)
        command["Action"] = stopAction
        stopTasks.append(Task { _ = try? await client.command(code: 1420, name: "OPPlayBack", payload: command) })
    }

    func stopAndWait() async {
        stop()
        await Self.wait(upTo: .seconds(2)) { [self] in
            // Um `start` a caminho manda outro Stop ao voltar.
            if starting { await withCheckedContinuation { startWaiters.append($0) } }
            for task in stopTasks { await task.value }
        }
    }

    private func startDidReturn() {
        starting = false
        for waiter in startWaiters { waiter.resume() }
        startWaiters = []
    }

    /// Espera `work` acabar, no máximo `limit`. O teto não cancela `work` e vale mesmo com a task de quem chama
    /// cancelada.
    static func wait(upTo limit: Duration, for work: @escaping @MainActor () async -> Void) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let once = OnceResume(continuation)
            let timer = Task {
                try? await Task.sleep(for: limit)
                once.resume()
            }
            Task {
                await work()
                timer.cancel()
                once.resume()
            }
        }
    }

    private func delivered(_ data: Data) {
        guard !stopped else { return }
        deliver?(data)
        onProgress?()
    }

    private func resumeDidFail() {
        guard !stopped else { return }
        onResumeFailed?()
    }

    /// Fim da transmissão: pela mensagem de fim, conexão fechada ou erro.
    func streamDidEnd(clean: Bool, failure: Error?) {
        guard !stopped, !ended else { return }
        ended = true
        media?.close()
        let whole = StreamEnd.isWhole(clean: clean, lastKey: gate.receivedKey, recordingEnd: recording.end)
        let unspliced = gate.unspliced
        gate.close(whole && !unspliced ? .ended : .stopped, recordingEnd: recording.end)
        // Retomada que chegou ao fim sem emendar: o vídeo não acabou, falta buscar a continuação.
        if whole, unspliced {
            onResumeFailed?()
            return
        }
        onEnd?(whole ? nil : failure ?? DVRIPError.closed)
    }

    private func parameters(from start: Date) -> [String: Any] {
        [
            "Parameter": [
                "PlayMode": "ByName",
                "FileName": recording.fileName,
                "StreamType": recording.stream,
                "Value": 0,
                "TransMode": "TCP",
                "IntelligentPlayBack": 0,
            ] as [String: Any],
            "StartTime": DeviceTime.string(start),
            "EndTime": DeviceTime.string(recording.end),
        ]
    }
}

/// Retoma a continuação só na primeira vez.
@MainActor
private final class OnceResume {
    private var continuation: CheckedContinuation<Void, Never>?

    init(_ continuation: CheckedContinuation<Void, Never>) { self.continuation = continuation }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}

/// Por onde os bytes da rede entram. A mesma trava grava e fecha: depois de `close` voltar, nenhum byte entra.
final class FetchGate: @unchecked Sendable {
    enum Result { case taken(Data), resumeFailed, closed }

    private let segment: CachedSegment?
    private let lock = NSLock()
    /// Tira o resto do vídeo anterior antes de qualquer coisa.
    private var head: StreamHead
    private var resuming = false
    private var closed = false
    private var bytes = 0
    /// A retomada achou o quadro-chave e o trecho voltou a receber.
    private var spliced = false
    /// Quadros-chave do que esta transmissão trouxe: no caminho direto e na retomada ainda sem emenda.
    private var index = CacheIndex()

    init(segment: CachedSegment?, head: StreamHead) {
        self.segment = segment
        self.head = head
    }

    var bytesReceived: Int { lock.withLock { bytes } }

    func setResuming(_ value: Bool) { lock.withLock { resuming = value } }

    /// Retomada que ainda não emendou.
    var unspliced: Bool { lock.withLock { resuming && !spliced } }

    /// Último quadro-chave, só se esta transmissão trouxe algo: uma que nem começou não "chegou ao fim" pelo
    /// que já estava guardado.
    var receivedKey: Date? {
        lock.withLock {
            guard bytes > 0 else { return nil }
            // Sem emenda, o que o trecho já tinha não conta.
            if resuming, !spliced { return index.keys.last?.time }
            return segment?.lastTime ?? index.keys.last?.time
        }
    }

    func write(_ data: Data) -> Result {
        lock.withLock {
            guard !closed else { return .closed }
            bytes += data.count
            let data = head.filter(data)
            // Jogado fora: não é gravado, mas o equipamento está mandando.
            guard !data.isEmpty else { return .taken(data) }
            guard let segment else {
                index.scan(data)
                return .taken(data)
            }
            guard resuming else {
                segment.append(data)
                return .taken(data)
            }
            if segment.resume(with: data) {
                // Emendado, o trecho sai de parado (ou terminado).
                if segment.state != .stopped, segment.state != .ended { spliced = true }
                if !spliced { index.scan(data) }
                return .taken(data)
            }
            closed = true
            segment.finish(.stopped, recordingEnd: segment.lastTime ?? .distantPast)
            return .resumeFailed
        }
    }

    /// Só a primeira vez mexe no trecho (depois ele pode já ser de outra transmissão).
    func close(_ state: CachedSegment.State, recordingEnd: Date) {
        lock.withLock {
            guard !closed else { return }
            closed = true
            segment?.finish(state, recordingEnd: recordingEnd)
        }
    }
}

/// Lê um trecho em pedaços de 256 KB, a partir do quadro-chave anterior ao momento pedido.
struct SegmentReader {
    private static let chunk = 256 * 1024

    let segment: CachedSegment
    private var offset: Int

    init(segment: CachedSegment, at time: Date) {
        self.segment = segment
        // Antes do primeiro quadro-chave: do começo.
        offset = segment.offset(at: time) ?? 0
    }

    /// nil = ainda não chegou, ou acabou.
    mutating func next() -> Data? {
        let data = segment.read(at: offset, count: Self.chunk)
        guard !data.isEmpty else { return nil }
        offset += data.count
        return data
    }

    /// Leu tudo e o trecho não recebe mais.
    var atEnd: Bool { segment.state != .receiving && offset >= segment.size }
}
