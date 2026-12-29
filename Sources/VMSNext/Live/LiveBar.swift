import SwiftUI

/// Controles da tela única: a qualidade à esquerda; som, Falar, Gravar, Foto e PTZ juntos no centro, só com o
/// ícone; gravações, configurações e tela cheia à direita.
struct LiveBar: View {
    struct Audio {
        let id: UUID
        let set: (Bool) -> Void
    }

    let camera: Camera
    let height: CGFloat
    @Binding var quality: StreamQuality
    /// nil = a câmera não manda áudio.
    var audio: Audio?
    let recording: Bool
    let hasTalk: Bool
    let hasPTZ: Bool
    let ptzActive: Bool
    let onRecord, onPhoto, onPTZ, onRecordings, onSettings: () -> Void
    let fullscreen: Bool
    let onFullscreen: () -> Void

    @ObservedObject private var talk = TalkSession.shared

    var body: some View {
        // Estreita: gravações, configurações e tela cheia vão para o menu "⋯".
        ViewThatFits(in: .horizontal) {
            controlRow(compact: false)
            controlRow(compact: true)
        }
        .padding(.horizontal, Space.m)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(Theme.surface)
    }

    private func controlRow(compact: Bool) -> some View {
        CenteredRow(spacing: Space.m) {
            qualityPicker
            HStack(spacing: Space.s) {
                if let audio {
                    // `follow`: trocar HD ↔ SD leva o som para o vídeo novo.
                    SpeakerButton(id: audio.id, setAudio: audio.set, follow: camera.id)
                        .buttonStyle(BarIconStyle())
                }
                if hasTalk { talkButton }
                recordButton
                BarButton(icon: "camera",
                          help: String(localized: "Salvar uma foto do que está na tela (com zoom, só a parte ampliada)"),
                          action: onPhoto)
                if hasPTZ {
                    BarButton(icon: "arrow.up.and.down.and.arrow.left.and.right", active: ptzActive,
                              help: ptzActive ? String(localized: "Fechar os controles de PTZ") : String(localized: "Mostrar os controles de PTZ ao lado, embaixo da lista de câmeras"),
                              action: onPTZ)
                }
            }
            HStack(spacing: Space.s) {
                if compact {
                    moreMenu
                } else {
                    BarButton(icon: "film", help: String(localized: "Gravações desta câmera"), action: onRecordings)
                    BarButton(icon: "slider.horizontal.3", help: String(localized: "Configurações da câmera"), action: onSettings)
                    BarButton(icon: fullscreenIcon, help: fullscreenHelp, action: onFullscreen)
                }
            }
        }
    }

    private var fullscreenIcon: String {
        fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
    }

    private var fullscreenHelp: String {
        fullscreen ? String(localized: "Sair da tela cheia (Esc)") : String(localized: "Tela cheia (F)")
    }

    /// HD = vídeo principal (qualidade máxima); SD = vídeo extra, mais leve para rede lenta.
    private var qualityPicker: some View {
        Segments(String(localized: "Qualidade"), selection: $quality,
                 [Segment(StreamQuality.main, "HD"), Segment(StreamQuality.sub, "SD")])
            .controlSize(.large)
        .help(String(localized: "HD: vídeo principal, na resolução máxima da câmera") + "\n"
              + String(localized: "SD: vídeo extra, mais leve (rede lenta ou Wi-Fi fraco)"))
    }

    /// Cinza com o círculo vermelho; vermelho por inteiro só enquanto grava.
    private var recordButton: some View {
        Button(action: onRecord) {
            ZStack {
                Circle().fill(recording ? AnyShapeStyle(Color.red) : AnyShapeStyle(Theme.control))
                if recording {
                    RoundedRectangle(cornerRadius: 3).fill(Color.white).frame(width: 14, height: 14)
                } else {
                    Circle().fill(Color.red).frame(width: 16, height: 16)
                }
            }
            .frame(width: 40, height: 40)
            .overlay(Circle().stroke(Theme.stroke))
        }
        .buttonStyle(.hover)
        .help("Gravar esta câmera no disco do Mac (vídeo principal), na pasta das Preferências")
        .accessibilityLabel(recording ? String(localized: "Parar gravação no Mac") : String(localized: "Gravar no Mac"))
    }

    /// Falar pela câmera: clique liga e desliga. Vermelho enquanto fala, com o nível do microfone.
    private var talkButton: some View {
        let active = talk.isTalking(camera)
        let failed: String? = { if case let .failed(message) = talk.status, talk.cameraID == camera.id { return message }; return nil }()
        return Button {
            talk.toggle(camera)
        } label: {
            Group {
                if talk.status == .connecting, talk.cameraID == camera.id {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: active ? "mic.fill" : "mic")
                }
            }
        }
        .buttonStyle(BarIconStyle(tint: active ? .white : failed != nil ? Theme.warning : nil,
                                  // Mais forte quando a voz entra.
                                  fill: active ? Color.red.opacity(0.7 + Double(min(talk.level * 3, 1)) * 0.3) : nil))
        .help(failed ?? (active ? String(localized: "Parar de falar") : String(localized: "Falar pela câmera: sua voz sai no alto-falante dela")))
        .accessibilityLabel(active ? String(localized: "Parar de falar") : String(localized: "Falar pela câmera"))
    }

    /// O que não coube na barra.
    private var moreMenu: some View {
        Menu {
            Button("Gravações desta câmera", systemImage: "film", action: onRecordings)
            Button("Configurações da câmera", systemImage: "slider.horizontal.3", action: onSettings)
            Button(fullscreenHelp, systemImage: fullscreenIcon, action: onFullscreen)
        } label: {
            BarButtonLabel(icon: "ellipsis")
        }
        .barMenu()
        .help("Mais opções")
        .accessibilityLabel("Mais opções")
    }
}
