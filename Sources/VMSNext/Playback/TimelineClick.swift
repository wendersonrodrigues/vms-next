import Foundation

/// Clique num trecho da linha do tempo: o que já está no Mac toca do ponto; o que não está começa do início, e o
/// segundo clique vai ao ponto.
enum TimelineClick {
    /// `onMac`: baixado por inteiro ou com o ponto já guardado. `chosen`: já era o trecho escolhido antes deste clique.
    static func start(of recording: Recording, at date: Date, onMac: Bool, chosen: Bool) -> Date {
        onMac || chosen ? RecordingSequence.start(of: recording, at: date) : recording.begin
    }
}

extension RecordingBrowser {
    /// Já é o trecho escolhido desta câmera: outra pode ter um arquivo com o mesmo nome.
    func isChosen(_ id: Recording.ID, camera: Camera.ID) -> Bool { selected == id && selectedOn == camera }

    /// Marca o trecho clicado e diz de onde o vídeo começa. `direct` (horário digitado, vídeo pausado) vai sempre ao
    /// ponto; `onMac` recebe o ponto já ajustado ao trecho.
    func click(_ recording: Recording, camera: Camera.ID, at date: Date, direct: Bool = false,
               onMac: (Date) -> Bool) -> Date {
        // Lido antes de marcar: este clique não conta.
        let chosen = direct || isChosen(recording.id, camera: camera)
        selectWithoutPlaying(recording.id)
        selectedOn = camera
        let point = RecordingSequence.start(of: recording, at: date)
        return TimelineClick.start(of: recording, at: date, onMac: onMac(point), chosen: chosen)
    }

    /// Só o último vídeo pedido abre: o de um clique mais antigo é abandonado antes de começar.
    @discardableResult
    func openLatest(_ open: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        videoRequests += 1
        let request = videoRequests
        return Task {
            guard request == videoRequests else { return }
            await open()
        }
    }
}
