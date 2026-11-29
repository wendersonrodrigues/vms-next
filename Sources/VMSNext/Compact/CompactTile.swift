import SwiftUI

/// Quadro enxuto da coluna: só vídeo (stream extra, leve) e overlays mínimos. Sem barra de controles.
struct CompactTile: View {
    let tile: GridTile
    let selected: Bool
    let onTap: () -> Void
    let onOpenFull: () -> Void

    @EnvironmentObject private var store: CameraStore
    @StateObject private var lease: StreamLease
    @StateObject private var hover = HoverFlag()
    @StateObject private var zoom = DigitalZoom()
    @StateObject private var fallback = SoundFallback()
    @ObservedObject private var focus = AudioFocus.shared
    @ObservedObject private var recorder = LocalRecorder.shared
    @ObservedObject private var settings = CompactSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var camera: Camera { tile.camera }
    private var part: SplitPart { tile.part }
    private var stream: LiveStream { lease.stream }

    init(tile: GridTile, selected: Bool, onTap: @escaping () -> Void, onOpenFull: @escaping () -> Void) {
        self.tile = tile
        self.selected = selected
        self.onTap = onTap
        self.onOpenFull = onOpenFull
        _lease = StateObject(wrappedValue: StreamLease(key: LiveStreamHub.key(tile.camera, .sub)))
    }

    var body: some View {
        ZStack {
            Color.black
            // Clique expande (também com zoom, se não houve arrasto); roda amplia; com zoom, arrastar move a imagem.
            // Sem camada por cima do vídeo: assim a roda chega direto ao LayerHostView.
            VideoLayerView(layer: part == .bottom ? stream.mirrorLayer() : stream.displayLayer, crop: part,
                           videoSize: stream.videoSize, zoom: zoom.scale, pan: zoom.pan,
                           onScrollZoom: { zoom.zoom(by: $0, at: $1, in: $2) })
                .gesture(zoom.scale > 1 ? zoom.gesture : nil)
                .simultaneousGesture(zoom.magnifyGesture)
                .onTapGesture(perform: onTap)
            statusOverlay
            if zoom.scale > 1 { ZoomControls(zoom: zoom, compact: true) }
            if recorder.isRecording(camera) {
                Circle().fill(Color.red).frame(width: 9, height: 9)
                    .padding(Space.s)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .help("Gravando no Mac")
                    .allowsHitTesting(false)
            }
            if settings.showNames || hover.on {
                Text(camera.title(for: part))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, Space.s)
                    .padding(.vertical, Space.xxs)
                    .background(Capsule().fill(Color.black.opacity(0.6)))
                    .padding(Space.xs)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            audioBadge
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hover.on)
        .clipShape(RoundedRectangle(cornerRadius: Radius.control))
        .overlay {
            if selected { RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Theme.accent, lineWidth: 2) }
        }
        .onHover { hover.on = $0 }
        .contextMenu {
            Button("Expandir", action: onTap)
            Button("Reconectar") { start(force: true) }
            Button(recorder.isRecording(camera) ? String(localized: "Parar gravação no Mac") : String(localized: "Gravar no Mac")) {
                recorder.toggle(camera)
            }
            Divider()
            Button("Abrir no app completo", action: onOpenFull)
        }
        .onAppear {
            let first = LiveStreamHub.shared.acquire(lease.key, name: camera.title(for: part))
            start(force: first)
        }
        .onDisappear {
            fallback.turnOff()
            LiveStreamHub.shared.release(lease.key)
        }
        .onChange(of: stream.hasAudio) { if stream.hasAudio { fallback.sdGotAudio() } }
        .onChange(of: store.passwordRevision) { start(force: true) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(camera.title(for: part))
        .accessibilityValue(accessibilityStatus)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Reconectar") { start(force: true) }
        .accessibilityAction(named: recorder.isRecording(camera) ? String(localized: "Parar gravação no Mac") : String(localized: "Gravar no Mac")) {
            recorder.toggle(camera)
        }
        .accessibilityAction { onTap() }
    }

    /// Selo de qualidade (a miniatura é sempre o stream leve) e botão de som no canto de baixo à direita.
    /// Fica na hierarquia sempre (opacity 0 sem hover) para o som não soltar; aparece também com o som ligado.
    private var audioBadge: some View {
        let on = focus.owner == stream.audioID
        let visible = hover.on || on
        return HStack(spacing: Space.xs) {
            if hover.on {
                Text(qualityText)
                    .font(.system(size: 10, weight: .bold)).monospacedDigit()
            }
            SpeakerButton(id: stream.audioID, setAudio: setAudio, silent: fallback.isSilent(sd: stream))
                .buttonStyle(.hover)
                .font(.caption)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, Space.s)
        .padding(.vertical, Space.xxs)
        .background(Capsule().fill(Color.black.opacity(0.6)))
        .padding(Space.xs)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .environment(\.colorScheme, .dark)
    }

    /// A miniatura é sempre o stream leve: o selo diz só a qualidade, sem a resolução.
    private var qualityText: String { "SD" }

    /// Liga ou desliga o som do quadro; sem áudio no SD, puxa o do vídeo principal em segundo plano.
    private func setAudio(_ on: Bool) {
        stream.setAudio(on)
        if on {
            fallback.turnOn(sd: stream, camera: camera, name: camera.title(for: part), store: store)
        } else {
            fallback.turnOff()
        }
    }

    @ViewBuilder
    private var statusOverlay: some View {
        switch stream.status {
        case .idle, .playing:
            EmptyView()
        case .connecting:
            ProgressView().controlSize(.small).allowsHitTesting(false)
        case .needsPassword:
            Image(systemName: "key.fill").foregroundStyle(Theme.warning)
                .help("Senha não definida")
        case let .failed(message, _):
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.yellow)
                .help(message)
        }
    }

    private var accessibilityStatus: String {
        let recording = recorder.isRecording(camera) ? String(localized: ", gravando no Mac") : ""
        switch stream.status {
        case .idle, .playing: return String(localized: "Ao vivo") + recording
        case .connecting: return String(localized: "Conectando") + recording
        case .needsPassword: return String(localized: "Senha não definida")
        case let .failed(message, _): return String(localized: "Sem conexão: \(message)") + recording
        }
    }

    private func start(force: Bool = false) {
        guard force || stream.needsStart else { return }
        stream.start(camera: camera, quality: .sub, password: store.password(for: camera),
                     source: store.resolvedLiveSource(for: camera))
    }
}
