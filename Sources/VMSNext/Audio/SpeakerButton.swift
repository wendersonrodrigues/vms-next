import SwiftUI

/// Botão de som (alto-falante). Só uma fonte toca por vez: ligar aqui desliga a câmera ou gravação anterior.
struct SpeakerButton: View {
    let id: UUID
    let setAudio: (Bool) -> Void
    /// A câmera não mandou som (ligado, mas nenhum vídeo trouxe áudio): ícone apagado.
    var silent = false

    @ObservedObject private var focus = AudioFocus.shared

    var body: some View {
        let on = focus.owner == id
        Button {
            focus.toggle(id)
        } label: {
            Image(systemName: on ? "speaker.wave.2.fill" : "speaker.slash.fill")
        }
        .opacity(on && silent ? 0.5 : 1)
        .help(on && silent ? String(localized: "Esta câmera não mandou som") : on ? String(localized: "Desligar o som") : String(localized: "Ligar o som (desliga o som de outra câmera)"))
        .accessibilityLabel(on ? String(localized: "Desligar o som") : String(localized: "Ligar o som"))
        .onChange(of: focus.owner) { setAudio(focus.owner == id) }
        .onAppear { focus.buttonAppeared(id) }
        .onDisappear { focus.buttonDisappeared(id) }
    }
}
