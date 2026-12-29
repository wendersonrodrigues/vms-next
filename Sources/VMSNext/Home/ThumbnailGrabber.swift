import AVFoundation
import Combine

/// Pega um quadro de uma câmera: de um vídeo que já está aberto ou, sem nenhum, do SD, aberto só para isso.
@MainActor
final class ThumbnailGrabber {
    static let shared = ThumbnailGrabber()

    /// A tela define (senha e origem do vídeo).
    weak var store: CameraStore?
    private let hub: LiveStreamHub
    private let timeout: TimeInterval

    init(hub: LiveStreamHub? = nil, timeout: TimeInterval = ThumbnailQueue.timeout) {
        self.hub = hub ?? .shared
        self.timeout = timeout
    }

    func grab(_ camera: Camera) async -> ThumbnailResult {
        guard let store else { return .noAnswer }
        guard let password = store.password(for: camera) else { return .noPassword }
        return await grab(camera, password: password, source: store.resolvedLiveSource(for: camera))
    }

    func grab(_ camera: Camera, password: String, source: LiveSource) async -> ThumbnailResult {
        guard !Task.isCancelled else { return .noAnswer }
        let quality = Self.choose(main: hub.existing(LiveStreamHub.key(camera, .main))?.status,
                                  sub: hub.existing(LiveStreamHub.key(camera, .sub))?.status)
        let key = LiveStreamHub.key(camera, quality)
        let first = hub.acquire(key, name: camera.displayName, onScreen: false)
        let stream = hub.stream(for: key)
        if first {
            // O vídeo é reaproveitado: o som ligado da última vez não pode tocar no Início.
            stream.setAudio(false)
            stream.start(camera: camera, quality: quality, password: password, source: source)
        }
        // Parar o DVRIP agora cortaria o vídeo do mosaico que abrisse neste instante.
        let request = ThumbnailRequest(stream: stream, cancelDelay: source == .dvrip ? 1 : 0) { [hub] in
            hub.release(key, onScreen: false)
        }
        return await withTaskCancellationHandler {
            await request.result(timeout: timeout)
        } onCancel: {
            Task { @MainActor in request.cancel() }
        }
    }

    /// Qual vídeo usar (`nil` = não está aberto): o que está tocando, o SD antes por ser mais leve; senão o que
    /// existir. Abrir o SD com outro vídeo aberto faria a detecção de movimento soltar o dela.
    static func choose(main: LiveStream.Status?, sub: LiveStream.Status?) -> StreamQuality {
        if sub == .playing { return .sub }
        if main == .playing { return .main }
        return sub == nil && main != nil ? .main : .sub
    }

    /// O fim do pedido pela situação do vídeo; `nil` = continua esperando.
    /// `started`: o vídeo já saiu do parado, então parado agora quer dizer que alguém o parou.
    static func failure(_ status: LiveStream.Status, started: Bool) -> ThumbnailResult? {
        switch status {
        case .idle: return started ? .noAnswer : nil
        case .needsPassword: return .noPassword
        case .connecting, .playing: return nil
        case let .failed(_, retrying): return retrying ? .noAnswer : .refused
        }
    }

    nonisolated static func isKeyframe(_ sample: CMSampleBuffer) -> Bool {
        let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        return list?.first?[kCMSampleAttachmentKey_NotSync] as? Bool == false
    }
}

/// Deixa passar um quadro-chave por vez; se ele não decodificar, o próximo tenta.
final class KeyframeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var taken = false

    func claim() -> Bool {
        lock.withLock {
            defer { taken = true }
            return !taken
        }
    }

    func reopen() {
        lock.withLock { taken = false }
    }
}

/// Um pedido em curso: espera o quadro, a falha, o limite ou o cancelamento e solta o vídeo uma vez só.
@MainActor
private final class ThumbnailRequest {
    private let stream: LiveStream
    private let cancelDelay: TimeInterval
    private let release: @MainActor () -> Void
    private let observer = UUID()
    private var continuation: CheckedContinuation<ThumbnailResult, Never>?
    private var watch: AnyCancellable?
    private var limit: Task<Void, Never>?

    init(stream: LiveStream, cancelDelay: TimeInterval, release: @escaping @MainActor () -> Void) {
        self.stream = stream
        self.cancelDelay = cancelDelay
        self.release = release
    }

    func result(timeout: TimeInterval) async -> ThumbnailResult {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            limit = Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                if !Task.isCancelled { self?.finish(.noAnswer) }
            }
            var started = stream.status != .idle
            // Lê a situação no turno seguinte: reconectar passa por "parado" no meio do caminho.
            watch = stream.$status.receive(on: DispatchQueue.main).sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let status = self.stream.status
                    if let failure = ThumbnailGrabber.failure(status, started: started) { self.finish(failure) }
                    if status != .idle { started = true }
                }
            }
            observeFrames()
        }
    }

    /// Os quadros chegam na fila da conexão; a decodificação sai dela.
    private func observeFrames() {
        let gate = KeyframeGate()
        stream.observeFrames(observer) { [weak self] sample in
            guard ThumbnailGrabber.isKeyframe(sample), gate.claim() else { return }
            Task.detached {
                let jpeg = await KeyframeImage.jpeg(from: sample, maxPixels: 640)
                guard let image = jpeg.flatMap(KeyframeImage.image(fromJPEG:)) else { return gate.reopen() }
                await self?.finish(.image(image))
            }
        }
    }

    func cancel() {
        finish(.noAnswer, delay: cancelDelay)
    }

    /// Só a primeira chamada vale.
    private func finish(_ result: ThumbnailResult, delay: TimeInterval = 0) {
        guard let continuation else { return }
        self.continuation = nil
        limit?.cancel()
        watch = nil
        stream.observeFrames(observer, nil)
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [release] in
                MainActor.assumeIsolated { release() }
            }
        } else {
            release()
        }
        continuation.resume(returning: result)
    }
}
