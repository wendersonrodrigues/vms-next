import SwiftUI

/// Imagem da gravação: o vídeo, os avisos por cima e a foto aberta.
struct PlayerStage: View {
    @ObservedObject var browser: RecordingBrowser
    @ObservedObject var player: RecordingPlayer
    /// Zoom da imagem inteira e da lente de cima.
    @ObservedObject var zoom: DigitalZoom
    /// Zoom da lente de baixo.
    @ObservedObject var bottomZoom: DigitalZoom
    @ObservedObject var lens: LensState
    /// Ajuste de imagem, em todas as lentes.
    let adjustment: ImageAdjustment
    /// Vídeo em foco (o @FocusState fica em PlaybackView).
    let focused: FocusState<Bool>.Binding
    /// ⇧← e ⇧→: trecho anterior (`false`) ou próximo (`true`).
    let onStep: (_ forward: Bool) -> Void
    /// Tecla T.
    let onTags: () -> Void
    /// Tecla F: entra e sai da tela cheia.
    let onFullscreen: () -> Void
    /// De onde o trecho oferecido no fim começa.
    let offerStart: Date?
    /// Botão do aviso do fim do trecho.
    let onContinue: (ContinueOffer) -> Void

    /// Mouse em cima da imagem.
    @StateObject private var hover = HoverFlag()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var photoOpen: Bool { browser.photoRecording != nil }
    /// A barra de tempo aparece com um vídeo aberto.
    private var showsTimeBar: Bool { player.recording != nil && player.status != .idle && !photoOpen }
    /// Etiqueta e seletor somem com o vídeo tocando e o mouse fora da imagem.
    private var faded: Bool { player.status == .playing && !hover.on }

    var body: some View {
        // Avisos e zoom ficam acima da barra de tempo, nunca atrás dela.
        let bottomInset = showsTimeBar ? TimeBar.contentHeight : 0
        ZStack {
            LensStage(layer: player.layer, mirror: player.mirrorLayer, videoSize: player.videoSize,
                      lens: lens, zoom: zoom, bottomZoom: bottomZoom, adjustment: adjustment,
                      bottomInset: bottomInset, enabled: player.recording != nil,
                      onTap: { player.togglePlay() }) {
                overlay
                    .padding(.bottom, bottomInset)
                photoLayer
            }
            chip
            if player.recording != nil, lens.isWholeSplit, player.status != .idle, !photoOpen {
                LensLayoutPicker(lens: lens, faded: faded)
                    .padding(Space.m)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            notice
            if showsTimeBar {
                TimeBar(player: player, progress: player.progress)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .onHover { hover.on = $0 }
        .background(Theme.stage)
        .focusable()
        .focusEffectDisabled()
        .focused(focused)
        .simultaneousGesture(TapGesture().onEnded { focused.wrappedValue = true })
        .onKeyPress(.space) {
            guard player.recording != nil, !photoOpen else { return .ignored }
            player.togglePlay()
            return .handled
        }
        // Num lugar só: com ⇧ anda pelos trechos (mesmo sem vídeo aberto); sem ⇧, 10 s no vídeo.
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            let forward = press.key == .rightArrow
            if press.modifiers.contains(.shift) {
                // Tecla segurada não abre um vídeo atrás do outro no equipamento.
                if press.phase == .down { onStep(forward) }
                return .handled
            }
            guard player.recording != nil, !photoOpen else { return .ignored }
            player.skip(by: forward ? 10 : -10)
            return .handled
        }
        // As teclas do YouTube.
        .onKeyPress(characters: CharacterSet(charactersIn: ",."), phases: [.down, .repeat]) { press in
            guard player.recording != nil, !photoOpen, press.modifiers.isEmpty else { return .ignored }
            player.step(forward: press.characters == ".")
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "tT"), phases: .down) { press in
            guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
            onTags()
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "fF"), phases: .down) { press in
            guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
            onFullscreen()
            return .handled
        }
    }

    // MARK: - Avisos

    /// Câmera e tipo do vídeo, no alto à esquerda; some com o vídeo tocando e o mouse fora da imagem.
    @ViewBuilder
    private var chip: some View {
        if let recording = player.recording, let camera = player.camera, player.status != .idle, !photoOpen {
            HStack(spacing: Space.s) {
                Text(camera.displayName).fontWeight(.semibold).lineLimit(1)
                Label(recording.kind.label, systemImage: recording.kind.icon)
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(.white)
            .padding(.horizontal, Space.s)
            .frame(height: 28)
            .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: Radius.small))
            .opacity(faded ? 0 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: faded)
            .padding(Space.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }

    /// "Foto salva: …" e erros, por alguns segundos, no alto da imagem (abaixo da etiqueta).
    @ViewBuilder
    private var notice: some View {
        if let message = browser.photoMessage {
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .truncationMode(.middle)
                .padding(.horizontal, Space.m).padding(.vertical, Space.s)
                .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: Radius.small))
                .padding(.horizontal, Space.m)
                .padding(.top, Space.xxxl + Space.l)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
        }
    }

    /// Foto aberta da lista ou da linha do tempo, por cima do vídeo parado.
    @ViewBuilder
    private var photoLayer: some View {
        if let recording = browser.photoRecording {
            ZStack {
                Theme.stage
                if let image = browser.photo {
                    Image(nsImage: image).resizable().scaledToFit()
                } else if browser.photoLoading {
                    ProgressView("Abrindo foto…").tint(.white).foregroundStyle(.white)
                } else if let message = browser.photoError {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                }
                VStack {
                    HStack {
                        Text("\(recording.kind.label) · \(recording.begin.formatted(date: .omitted, time: .standard))")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, Space.s).padding(.vertical, Space.xxs)
                            .background(.black.opacity(0.6), in: Capsule())
                            .foregroundStyle(.white)
                        Spacer()
                        Button { browser.closePhoto() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                            .buttonStyle(.plain)
                            .foregroundStyle(.white.opacity(0.85))
                            .help("Fechar a foto")
                            .accessibilityLabel("Fechar a foto")
                    }
                    Spacer()
                }
                .padding(Space.m)
            }
        }
    }

    @ViewBuilder
    private var overlay: some View {
        switch player.status {
        case .idle:
            Text("Escolha uma câmera e um dia, busque e clique em uma gravação.")
                .foregroundStyle(.white.opacity(0.7))
        case .connecting:
            ProgressView("Abrindo gravação…").tint(.white).foregroundStyle(.white)
        case .finished:
            if let offer = browser.offer {
                continueCard(offer, failure: nil)
            } else {
                Label("Fim da gravação", systemImage: "checkmark.circle")
                    .padding(Space.s)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.small))
                    .foregroundStyle(.white)
            }
        case let .failed(message):
            if let offer = browser.offer {
                continueCard(offer, failure: message)
            } else {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .padding(Space.s)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.small))
                    .foregroundStyle(.yellow)
            }
        case .playing, .paused:
            EmptyView()
        }
    }

    private func continueCard(_ offer: ContinueOffer, failure: String?) -> some View {
        ContinueCard(offer: offer, start: offerStart, failure: failure,
                     onlyDownloaded: browser.filter.onlyDownloaded) { onContinue(offer) }
    }
}
