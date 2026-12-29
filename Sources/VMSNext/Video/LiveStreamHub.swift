import Combine
import Foundation

/// Vídeos ao vivo compartilhados entre quadros: as duas metades de uma câmera dividida usam a mesma
/// conexão. Cada quadro pega o vídeo ao aparecer e devolve ao sumir; sem nenhum quadro, ele para.
@MainActor
final class LiveStreamHub {
    static let shared = LiveStreamHub()

    private var streams: [String: LiveStream] = [:]
    /// Avisos de situação de cada vídeo para o DeviceMonitor.
    private var watchers: Set<AnyCancellable> = []
    private var users: [String: Int] = [:]
    /// Quantos dos usos não estão na tela (as miniaturas do Início).
    private var offScreen: [String: Int] = [:]
    /// Nome mostrado de cada vídeo (para a captura automática de fotos).
    private(set) var names: [String: String] = [:]

    static func key(_ camera: Camera, _ quality: StreamQuality) -> String {
        "\(camera.id)-\(quality.rawValue)"
    }

    func stream(for key: String) -> LiveStream {
        if let stream = streams[key] { return stream }
        let stream = LiveStream()
        streams[key] = stream
        watch(stream, camera: String(key.prefix(36)))
        return stream
    }

    /// Conta ao DeviceMonitor quando o ao vivo da câmera toca, falha ou para.
    private func watch(_ stream: LiveStream, camera: String) {
        guard let id = UUID(uuidString: camera) else { return }
        stream.$status.dropFirst().removeDuplicates()
            // No turno seguinte: o "parado" que start() publica antes de reconectar não apaga uma falha.
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak stream] _ in
                guard let self, let stream else { return }
                // HD ou SD tocando: a câmera está no ar, mesmo que o outro vídeo pare ou falhe.
                let playing = streams.contains { $0.key.hasPrefix(camera) && $0.value.status == .playing }
                DeviceMonitor.shared.noteLive(id, playing ? .playing : stream.status)
            }
            .store(in: &watchers)
    }

    /// Vídeo já aberto por algum quadro (não cria um novo).
    func existing(_ key: String) -> LiveStream? {
        (users[key] ?? 0) > 0 ? streams[key] : nil
    }

    /// Quantos estão usando o vídeo agora.
    func users(_ key: String) -> Int { users[key] ?? 0 }

    /// Retorna true se este é o primeiro quadro usando o vídeo.
    /// `onScreen: false` deixa o vídeo fora de `active` (a captura automática não fotografa por causa do Início).
    func acquire(_ key: String, name: String, onScreen: Bool = true) -> Bool {
        if onScreen { names[key] = names[key] ?? name } else { offScreen[key, default: 0] += 1 }
        users[key, default: 0] += 1
        let first = users[key] == 1
        // Avisa quem divide a câmera (a detecção de movimento solta o próprio vídeo antes deste conectar).
        if first { acquireObservers.values.forEach { $0(key) } }
        return first
    }

    /// Chamados quando um vídeo novo é aberto (com a chave dele).
    var acquireObservers: [UUID: (String) -> Void] = [:]

    /// Vídeos em uso agora (algum quadro na tela), com o nome.
    var active: [(name: String, stream: LiveStream)] {
        users.filter { $0.value > offScreen[$0.key, default: 0] }.compactMap { key, _ in
            streams[key].map { (names[key] ?? key, $0) }
        }
    }

    func release(_ key: String, onScreen: Bool = true) {
        let count = max((users[key] ?? 1) - 1, 0)
        users[key] = count
        if !onScreen { offScreen[key] = max(offScreen[key, default: 0] - 1, 0) }
        guard let stream = streams[key] else { return }
        if count == 0 {
            AudioFocus.shared.release(stream.audioID)
            stream.stop()
        } else if onScreen, count == offScreen[key, default: 0] {
            // Saiu da tela e só uma miniatura ainda segura o vídeo: o som não continua.
            stream.setAudio(false)
            AudioFocus.shared.release(stream.audioID)
        }
    }
}

/// Liga um quadro a um vídeo do LiveStreamHub e repassa as mudanças do vídeo para o SwiftUI.
@MainActor
final class StreamLease: ObservableObject {
    let key: String
    let stream: LiveStream
    private var forward: AnyCancellable?

    init(key: String) {
        self.key = key
        stream = LiveStreamHub.shared.stream(for: key)
        forward = stream.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }
}
