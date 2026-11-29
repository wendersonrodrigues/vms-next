import Combine
import SwiftUI

/// Som das câmeras cujo vídeo extra (SD) não traz áudio: enquanto o som do quadro está ligado, abre o
/// vídeo principal da mesma câmera em segundo plano (sem mostrar a imagem) só para tocar o áudio dele.
/// Cada abertura é devolvida ao LiveStreamHub exatamente uma vez.
@MainActor
final class SoundFallback: ObservableObject {
    /// Passou o tempo de espera com o som ligado (para apagar o ícone se nenhum vídeo mandou áudio).
    @Published private(set) var waited = false

    private var main: LiveStream?
    private var key: String?
    private var sdID: UUID?
    private var forward: AnyCancellable?
    private var timer: Task<Void, Never>?

    /// O som deste quadro foi ligado (`sd` é o vídeo que o quadro mostra).
    func turnOn(sd: LiveStream, camera: Camera, name: String, store: CameraStore) {
        timer?.cancel()
        waited = false
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled { self?.waited = true }
        }
        sdID = sd.audioID
        guard !sd.hasAudio, key == nil else { return }
        let mainKey = LiveStreamHub.key(camera, .main)
        let first = LiveStreamHub.shared.acquire(mainKey, name: name)
        let stream = LiveStreamHub.shared.stream(for: mainKey)
        key = mainKey
        main = stream
        forward = stream.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        if first || stream.needsStart {
            stream.start(camera: camera, quality: .main, password: store.password(for: camera),
                         source: store.resolvedLiveSource(for: camera))
        }
        stream.setAudio(true)
        // Se a câmera expandida da mesma imagem principal desliga o som dela na mesma troca de foco, religa depois.
        DispatchQueue.main.async { [weak self] in self?.reassert() }
    }

    /// O SD passou a mandar áudio: usa o próprio SD e solta o principal.
    func sdGotAudio() { releaseMain() }

    /// O som foi desligado ou o quadro saiu da tela.
    func turnOff() {
        timer?.cancel()
        timer = nil
        waited = false
        releaseMain()
    }

    /// Nem o SD nem o principal mandaram áudio depois da espera.
    func isSilent(sd: LiveStream) -> Bool {
        waited && !sd.hasAudio && !(main?.hasAudio ?? false)
    }

    private func reassert() {
        guard let main, let sdID, AudioFocus.shared.owner == sdID else { return }
        main.setAudio(true)
    }

    private func releaseMain() {
        guard let key, let main else { return }
        // Se o som da imagem principal é de outro quadro (câmera expandida), não mexe nele.
        if AudioFocus.shared.owner != main.audioID { main.setAudio(false) }
        LiveStreamHub.shared.release(key)
        self.key = nil
        self.main = nil
        forward = nil
    }
}
