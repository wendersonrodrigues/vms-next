import SwiftUI

/// Botão de som (alto-falante). Só uma fonte toca por vez: ligar aqui desliga a câmera ou gravação anterior.
struct SpeakerButton: View {
    let id: UUID
    let setAudio: (Bool) -> Void
    /// Câmera deste vídeo ao vivo: trocar HD ↔ SD leva o som junto para o vídeo novo. nil na reprodução.
    var follow: UUID? = nil

    @ObservedObject private var focus = AudioFocus.shared

    var body: some View {
        let on = focus.owner == id
        Button {
            focus.toggle(id)
        } label: {
            Image(systemName: on ? "speaker.wave.2.fill" : "speaker.slash.fill")
        }
        .help(on ? String(localized: "Desligar o som") : String(localized: "Ligar o som (desliga o som de outra câmera)"))
        .accessibilityLabel(on ? String(localized: "Desligar o som") : String(localized: "Ligar o som"))
        .onChange(of: focus.owner) { setAudio(focus.owner == id) }
        .onAppear {
            focus.buttonAppeared(id, camera: follow)
            if focus.owner == id { setAudio(true) }
        }
        .onDisappear { focus.buttonDisappeared(id) }
    }
}
