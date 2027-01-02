import SwiftUI

/// O botão Baixar da barra: se há o que baixar e se já está no Mac.
struct PlayerBarDownload {
    let isAvailable: Bool
    let isDownloaded: Bool
    /// Baixado enquanto ainda gravava: o Baixar volta a baixar.
    let isPartial: Bool
    let isPhoto: Bool
    /// Baixar; já baixado, mostra no Finder.
    let action: () -> Void
    /// Baixar outra cópia.
    let again: (DownloadFormat?) -> Void
}

/// Os botões anterior e próximo.
struct PlayerBarStep {
    let isPhoto: Bool
    /// Tipo que os botões seguem (nil = todos).
    let kind: Recording.Kind?
    let canGoBack: Bool
    let canGoForward: Bool
    let action: (_ forward: Bool) -> Void

    var previousHelp: String {
        if isPhoto { return String(localized: "Foto anterior (⇧←)") }
        if let kind { return String(localized: "\(kind.label): trecho anterior (⇧←)") }
        return String(localized: "Trecho anterior (⇧←)")
    }

    var nextHelp: String {
        if isPhoto { return String(localized: "Próxima foto (⇧→)") }
        if let kind { return String(localized: "\(kind.label): próximo trecho (⇧→)") }
        return String(localized: "Próximo trecho (⇧→)")
    }
}

/// O botão Tags e a janelinha dele.
struct PlayerBarTags {
    /// nil = nenhuma câmera escolhida.
    let camera: Camera?
    /// Quantas tags tem o vídeo que está tocando (ou o escolhido na lista).
    let count: Int
    let isPresented: Binding<Bool>
    /// O que a janelinha aberta guarda (nil = nunca aberta).
    let state: TagPopoverState?
    /// Abre a janelinha, guardando o vídeo e o instante do clique.
    let open: () -> Void
    let onOpen: (_ camera: Camera, _ date: Date, _ second: TimeInterval?) -> Void
}

/// O botão de tela cheia.
struct PlayerBarFullscreen {
    let isOn: Bool
    /// Há vídeo ou foto para mostrar; sair sempre pode.
    let canEnter: Bool
    let toggle: () -> Void
}

/// Controles embaixo do vídeo, numa linha: som e velocidade, transporte no centro, ferramentas à direita.
struct PlayerBar: View {
    @ObservedObject var player: RecordingPlayer
    @ObservedObject var adjustment: ImageAdjustmentStore
    /// A janelinha do ajuste de imagem.
    let adjustmentPresented: Binding<Bool>
    let height: CGFloat
    /// Com foto aberta, o que é do vídeo fica desligado.
    let photoOpen: Bool
    let step: PlayerBarStep
    let tags: PlayerBarTags
    let download: PlayerBarDownload
    let fullscreen: PlayerBarFullscreen
    let onPhoto: () -> Void

    /// Há um vídeo na tela para pular ou fotografar.
    private var hasVideo: Bool { player.recording != nil && !photoOpen }

    var body: some View {
        // Estreita: Foto, −10 s, +10 s e tela cheia vão para o menu "⋯" (as teclas continuam).
        ViewThatFits(in: .horizontal) {
            controlRow(compact: false)
            controlRow(compact: true, roomy: true)
            controlRow(compact: true)
        }
        .padding(.horizontal, Space.m)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(Theme.surface)
        // ⌘D num botão só, fora das duas formas: vale também quando o botão visível é um menu.
        .background {
            Button("Baixar") { download.action() }
                .keyboardShortcut("d")
                .disabled(!download.isAvailable)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private func controlRow(compact: Bool, roomy: Bool = false) -> some View {
        CenteredRow(spacing: Space.m) {
            HStack(spacing: Space.s) {
                if player.hasAudio {
                    SpeakerButton(id: player.audioID, setAudio: player.setAudio)
                        .buttonStyle(.hover)
                        .font(.system(size: 18))
                        .disabled(player.speed != 1)
                }
                speedMenu
            }
            transport(compact: compact, roomy: roomy)
            HStack(spacing: Space.s) {
                if compact { moreMenu } else { photoButton }
                adjustmentButton
                tagsButton
                downloadButton
                if !compact { fullscreenButton }
            }
        }
    }

    private func transport(compact: Bool, roomy: Bool) -> some View {
        HStack(spacing: Space.s) {
            BarButton(icon: "backward.end.fill", help: step.previousHelp) { step.action(false) }
                .disabled(!step.canGoBack)
            if !compact {
                BarButton(icon: "gobackward.10", help: String(localized: "Voltar 10 s (←)")) { player.skip(by: -10) }
                    .disabled(!hasVideo)
            }
            if !compact || roomy { frameButton(forward: false) }
            playButton
            if !compact || roomy { frameButton(forward: true) }
            if !compact {
                BarButton(icon: "goforward.10", help: String(localized: "Avançar 10 s (→)")) { player.skip(by: 10) }
                    .disabled(!hasVideo)
            }
            BarButton(icon: "forward.end.fill", help: step.nextHelp) { step.action(true) }
                .disabled(!step.canGoForward)
        }
    }

    private func frameButton(forward: Bool) -> some View {
        BarButton(icon: forward ? "forward.frame.fill" : "backward.frame.fill",
                  help: forward ? String(localized: "Próximo quadro (.)") : String(localized: "Quadro anterior (,)")) {
            player.step(forward: forward)
        }
        .disabled(!hasVideo || (player.status != .playing && player.status != .paused))
    }

    private var playButton: some View {
        let playing = player.status == .playing
        return Button {
            player.togglePlay()
        } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Theme.surface)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.primary))
        }
        .buttonStyle(.hover)
        .disabled(!hasVideo || player.status == .connecting)
        .help(playing ? String(localized: "Pausar (espaço)") : String(localized: "Reproduzir (espaço)"))
        .accessibilityLabel(playing ? "Pausar" : "Reproduzir")
    }

    private static let speeds: [Double] = [0.5, 1, 2, 4, 8]
    private static func speedText(_ speed: Double) -> String { "\(speed == 0.5 ? "½" : String(Int(speed)))×" }

    private var speedMenu: some View {
        Menu {
            Picker("Velocidade", selection: Binding(get: { player.speed }, set: { player.setSpeed($0) })) {
                ForEach(Self.speeds, id: \.self) { Text(Self.speedText($0)).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            BarButtonLabel(title: Self.speedText(player.speed))
        }
        .barMenu()
        .help("Velocidade")
        .accessibilityLabel("Velocidade")
        .accessibilityValue(Self.speedText(player.speed))
    }

    private var photoButton: some View {
        BarButton(icon: "camera", help: String(localized: "Salvar uma foto do que está na tela (com zoom, só a parte ampliada)")) { onPhoto() }
            .disabled(!hasVideo)
    }

    /// O que não coube na barra.
    private var moreMenu: some View {
        Menu {
            Button("Foto", systemImage: "camera") { onPhoto() }
                .disabled(!hasVideo)
            Button("Voltar 10 s (←)", systemImage: "gobackward.10") { player.skip(by: -10) }
                .disabled(!hasVideo)
            Button("Avançar 10 s (→)", systemImage: "goforward.10") { player.skip(by: 10) }
                .disabled(!hasVideo)
            Button("Quadro anterior (,)", systemImage: "backward.frame.fill") { player.step(forward: false) }
                .disabled(!hasVideo)
            Button("Próximo quadro (.)", systemImage: "forward.frame.fill") { player.step(forward: true) }
                .disabled(!hasVideo)
            Button(fullscreenHelp, systemImage: fullscreenIcon) { fullscreen.toggle() }
                .disabled(!canToggleFullscreen)
        } label: {
            BarButtonLabel(icon: "ellipsis")
        }
        .barMenu()
        .disabled(!hasVideo && !canToggleFullscreen)
        .help("Mais opções")
        .accessibilityLabel("Mais opções")
    }

    /// Destacado com algum ajuste ligado, para ninguém esquecer que a imagem está alterada.
    private var adjustmentButton: some View {
        BarButton(icon: "circle.lefthalf.filled", active: !adjustment.value.isNeutral,
                  help: String(localized: "Ajuste de imagem")) {
            adjustmentPresented.wrappedValue = true
        }
        // A foto JPEG do equipamento abre sem o ajuste.
        .disabled(photoOpen)
        .popover(isPresented: adjustmentPresented, arrowEdge: .top) {
            ImageAdjustmentPanel(store: adjustment).appControls()
        }
    }

    private var tagsButton: some View {
        BarButton(icon: tags.count > 0 ? "tag.fill" : "tag",
                  help: tags.count > 0 ? String(localized: "Tags (\(tags.count))")
                      : String(localized: "Colocar tags no vídeo e ver os vídeos de uma tag")) {
            tags.open()
        }
        .disabled(tags.camera == nil)
        .popover(isPresented: tags.isPresented, arrowEdge: .top) {
            if let camera = tags.camera, let state = tags.state {
                RecordingTagsPopover(camera: camera, onOpen: { item, second in
                    tags.isPresented.wrappedValue = false
                    tags.onOpen(camera, item.begin, second)
                }, state: state)
                .appControls()
            }
        }
    }

    private var fullscreenIcon: String {
        fullscreen.isOn ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
    }

    private var fullscreenHelp: String {
        fullscreen.isOn ? String(localized: "Sair da tela cheia (Esc)") : String(localized: "Tela cheia (F)")
    }

    private var canToggleFullscreen: Bool { fullscreen.isOn || fullscreen.canEnter }

    private var fullscreenButton: some View {
        BarButton(icon: fullscreenIcon, help: fullscreenHelp) { fullscreen.toggle() }
            .disabled(!canToggleFullscreen)
    }

    /// Já baixado, vira um menu: mostrar no Finder ou baixar outra cópia.
    @ViewBuilder
    private var downloadButton: some View {
        if download.isDownloaded {
            let help = String(localized: "Já baixado: mostrar no Finder ou baixar de novo")
            Menu {
                Button("Mostrar no Finder") { download.action() }
                DownloadAgainButtons(isPhoto: download.isPhoto, action: download.again)
            } label: {
                BarButtonLabel(icon: "checkmark.circle")
            }
            .barMenu()
            .help(help)
            .accessibilityLabel(help)
        } else {
            BarButton(icon: "arrow.down.circle",
                      help: download.isPartial ? String(localized: "Foi baixada enquanto ainda gravava; baixar de novo com o trecho todo (⌘D)")
                          : String(localized: "Baixar esta gravação na pasta das Preferências (⌘D)")) {
                download.action()
            }
            .disabled(!download.isAvailable)
        }
    }
}
