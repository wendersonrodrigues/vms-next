import CoreMedia
import Foundation
import os

/// Uma busca que sabe dizer quando o equipamento respondeu ao Stop (nos testes, uma falsa).
@MainActor
protocol CoverFetching: RecordingFetching {
    /// Como `stop()`, e volta quando o equipamento responde ao Stop, ou em 2 s.
    func stopAndWait() async
}

extension RecordingFetch: CoverFetching {}

struct CoverGrab {
    /// `image`: JPEG de até 320 px.
    enum Outcome: Equatable { case image(Data), failed(String), timeout, cancelled }

    let outcome: Outcome
    /// Até o primeiro dado, mesmo descartado.
    let firstData: TimeInterval?
    /// Do pedido até `stopAndWait()` voltar.
    let total: TimeInterval
}

/// A vez de usar o equipamento: a próxima conexão só abre depois que a anterior o soltou.
@MainActor
final class CoverLine {
    /// Medição e geração do app.
    static let app = CoverLine()

    private var taken = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        guard taken else {
            taken = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func leave() {
        if waiting.isEmpty { taken = false } else { waiting.removeFirst().resume() }
    }
}

/// Abre um vídeo, espera o primeiro quadro-chave e fecha. Um `grab` por vez.
@MainActor
final class CoverGrabber {
    typealias MakeFetch = @MainActor (Recording, Camera, @escaping @MainActor (Data) -> Void) -> any CoverFetching

    private let timeout: TimeInterval
    private let makeFetch: MakeFetch
    private weak var current: Request?
    private let line: CoverLine
    /// Muda a cada `abandon()`: quem ainda esperava a vez desiste.
    private var abandoned = 0
    /// Como o quadro vira JPEG (os testes trocam).
    var decode: @Sendable (CMSampleBuffer) async -> Data? = { await KeyframeImage.jpeg(from: $0) }

    init(timeout: TimeInterval = 10, line: CoverLine? = nil, makeFetch: MakeFetch? = nil) {
        self.timeout = timeout
        self.line = line ?? CoverLine()
        self.makeFetch = makeFetch ?? { recording, camera, deliver in
            RecordingFetch(recording: recording, camera: camera, segment: nil, deliver: deliver)
        }
    }

    func grab(_ recording: Recording, camera: Camera) async -> CoverGrab {
        let asked = abandoned
        await line.enter()
        defer { line.leave() }
        guard !Task.isCancelled, asked == abandoned else {
            return CoverGrab(outcome: .cancelled, firstData: nil, total: 0)
        }
        let clock = ContinuousClock()
        let began = clock.now
        let request = Request(recording: recording, decode: decode)
        let fetch = makeFetch(recording, camera) { [weak request] data in request?.receive(data) }
        request.attach(fetch)
        current = request

        let timeout = timeout
        let timer = Task { [weak request] in
            try? await Task.sleep(for: .seconds(timeout))
            if !Task.isCancelled { request?.finish(.timeout) }
        }
        let outcome = await withTaskCancellationHandler {
            Task { await fetch.start(from: recording.begin, resuming: false) }
            return await request.result()
        } onCancel: {
            // Marcado na hora: um quadro que termine antes da volta à principal não passa na frente.
            request.cancelled.withLock { $0 = true }
            Task { @MainActor in request.finish(.cancelled) }
        }
        timer.cancel()
        await fetch.stopAndWait()
        return CoverGrab(outcome: outcome,
                         firstData: request.firstData.map { Self.seconds(began.duration(to: $0)) },
                         total: Self.seconds(began.duration(to: clock.now)))
    }

    /// Solta o equipamento agora, sem esperar; o `grab` em curso volta `.cancelled`.
    func abandon() {
        abandoned += 1
        current?.finish(.cancelled)
    }

    private static func seconds(_ duration: Duration) -> TimeInterval { duration / .seconds(1) }

    /// Um pedido: lê o que chega, decodifica e decide o resultado uma vez só.
    @MainActor
    private final class Request {
        nonisolated let cancelled = OSAllocatedUnfairLock(initialState: false)
        private(set) var firstData: ContinuousClock.Instant?

        private let parser = XMMediaParser()
        private let decode: @Sendable (CMSampleBuffer) async -> Data?
        private var fetch: (any CoverFetching)?
        private var outcome: CoverGrab.Outcome?
        private var waiter: CheckedContinuation<CoverGrab.Outcome, Never>?
        private var decoding = false
        /// Quadro que chegou enquanto outro decodificava.
        private var spare: CMSampleBuffer?
        /// A transmissão acabou: a falha a dar se nenhum quadro servir.
        private var endFailure: String?

        init(recording: Recording, decode: @escaping @Sendable (CMSampleBuffer) async -> Data?) {
            self.decode = decode
            // Antes disso é o resto do vídeo anterior.
            let earliest = recording.begin.addingTimeInterval(-2)
            parser.onFrame = { [weak self] frame in
                guard frame.isKeyframe, let time = frame.timestamp, time >= earliest else { return }
                self?.offer(frame)
            }
        }

        func attach(_ fetch: any CoverFetching) {
            self.fetch = fetch
            fetch.onEnd = { [weak self] error in self?.streamEnded(error) }
        }

        func receive(_ data: Data) {
            guard outcome == nil else { return }
            if firstData == nil { firstData = ContinuousClock().now }
            parser.push(data)
        }

        func result() async -> CoverGrab.Outcome {
            if let outcome { return outcome }
            return await withCheckedContinuation { waiter = $0 }
        }

        /// Só o primeiro fim vale.
        func finish(_ result: CoverGrab.Outcome) {
            guard outcome == nil else { return }
            let result = cancelled.withLock { $0 } ? .cancelled : result
            outcome = result
            spare = nil
            fetch?.stop()
            waiter?.resume(returning: result)
            waiter = nil
        }

        private func offer(_ frame: XMMediaParser.Frame) {
            guard outcome == nil, !decoding || spare == nil, let codec = parser.codec else { return }
            let builder = SampleBufferBuilder(track: SDPVideoTrack(codec: codec, payloadType: 0, control: "", parameterSets: []))
            guard let sample = builder.makeSampleBuffer(nalus: frame.nalus, corrupted: false) else { return }
            if decoding { spare = sample } else { start(decoding: sample) }
        }

        private func start(decoding sample: CMSampleBuffer) {
            decoding = true
            let decode = decode
            Task.detached(priority: .utility) { [weak self] in
                let jpeg = await decode(sample)
                await self?.decoded(jpeg)
            }
        }

        private func decoded(_ jpeg: Data?) {
            decoding = false
            guard outcome == nil else { return }
            if let jpeg {
                finish(.image(jpeg))
            } else if let next = spare {
                spare = nil
                start(decoding: next)
            } else if let endFailure {
                finish(.failed(endFailure))
            }
        }

        /// O vídeo curto chega inteiro antes de decodificar: espera o que está na fila.
        private func streamEnded(_ error: String?) {
            let failure = error ?? String(localized: "O vídeo terminou sem nenhum quadro.")
            endFailure = failure
            if !decoding { finish(.failed(failure)) }
        }
    }
}
