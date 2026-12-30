import SwiftUI

/// Câmera em tela única: a imagem (inteira ou em lentes) com a etiqueta, e a barra das Gravações embaixo.
struct LiveSingleView: View {
    let camera: Camera
    let part: SplitPart
    @Binding var quality: StreamQuality
    let ptzActive, fullscreen: Bool
    let onEdit, onSettings, onToggleSplit, onRecordings, onBack, onPTZ, onFullscreen: () -> Void
    /// Só numa lente.
    let onRename: (() -> Void)?

    @StateObject private var lease: StreamLease
    @StateObject private var lens: LensState
    @StateObject private var zoom = DigitalZoom()
    @StateObject private var bottomZoom = DigitalZoom()
    @StateObject private var ptzSupport = HoverFlag()
    @StateObject private var talkSupport = HoverFlag()
    /// Mouse em cima da imagem.
    @StateObject private var hover = HoverFlag()
    @StateObject private var notice = LiveNotice()
    @ObservedObject private var recorder = LocalRecorder.shared
    @EnvironmentObject private var store: CameraStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    init(camera: Camera, part: SplitPart, quality: Binding<StreamQuality>, ptzActive: Bool, fullscreen: Bool,
         onEdit: @escaping () -> Void, onSettings: @escaping () -> Void, onToggleSplit: @escaping () -> Void,
         onRecordings: @escaping () -> Void, onBack: @escaping () -> Void, onPTZ: @escaping () -> Void,
         onFullscreen: @escaping () -> Void, onRename: (() -> Void)?) {
        self.camera = camera
        self.part = part
        _quality = quality
        self.ptzActive = ptzActive
        self.fullscreen = fullscreen
        self.onEdit = onEdit
        self.onSettings = onSettings
        self.onToggleSplit = onToggleSplit
        self.onRecordings = onRecordings
        self.onBack = onBack
        self.onPTZ = onPTZ
        self.onFullscreen = onFullscreen
        self.onRename = onRename
        _lease = StateObject(wrappedValue: StreamLease(key: LiveStreamHub.key(camera, quality.wrappedValue)))
        _lens = StateObject(wrappedValue: Self.lens(camera, part: part))
    }

    /// Lentes já prontas antes do primeiro desenho: a imagem não aparece inteira para depois cortar.
    private static func lens(_ camera: Camera, part: SplitPart) -> LensState {
        let lens = LensState(key: "live.lensMode")
        lens.listChanged(cameraID: camera.id, part: part)
        lens.videoOpened(camera)
        return lens
    }

    private var stream: LiveStream { lease.stream }
    private var recording: Bool { recorder.isRecording(camera) }
    private var title: String { camera.title(for: part) }
    /// Etiqueta e seletor somem com o vídeo tocando e o mouse fora da imagem.
    private var faded: Bool { stream.status == .playing && !hover.on }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                stage
                LiveBar(camera: camera, height: proxy.size.height < 640 ? 48 : 56, quality: $quality,
                        audio: stream.hasAudio ? LiveBar.Audio(id: stream.audioID, set: stream.setAudio) : nil,
                        recording: recording, hasTalk: talkSupport.on, hasPTZ: ptzSupport.on, ptzActive: ptzActive,
                        onRecord: toggleRecording, onPhoto: takePhoto, onPTZ: onPTZ,
                        onRecordings: onRecordings, onSettings: onSettings,
                        fullscreen: fullscreen, onFullscreen: onFullscreen)
            }
        }
        .background(Theme.canvas)
        .liveConnection(lease, camera: camera, quality: quality, part: part, ptz: ptzSupport, talk: talkSupport)
        // Outra lente da mesma câmera: só muda o que está na tela, sem reconectar.
        .onChange(of: part) { lens.listChanged(cameraID: camera.id, part: part) }
        // Aqui, e não no botão: a barra muda de forma com a largura sem cortar a conversa.
        .onDisappear { if TalkSession.shared.cameraID == camera.id { TalkSession.shared.stop() } }
    }

    private var stage: some View {
        ZStack {
            LensStage(layer: stream.displayLayer, mirror: lens.parts.count == 2 ? stream.mirrorLayer() : nil,
                      videoSize: stream.videoSize, lens: lens, zoom: zoom, bottomZoom: bottomZoom) {
                // O VoiceOver lê a imagem aqui, sem esconder os botões de zoom e os dos avisos.
                Color.clear
                    .allowsHitTesting(false)
                    .liveImageAccessibility(label: title,
                                            value: LiveStatusOverlay.spoken(stream.status, recording: recording),
                                            recording: recording, openTitle: String(localized: "Voltar ao mosaico"),
                                            onOpen: onBack, onRecord: toggleRecording, onReconnect: reconnect,
                                            onEdit: onEdit)
                LiveStatusOverlay(status: stream.status, onEdit: onEdit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            }
            badges
            if lens.isWholeSplit {
                LensLayoutPicker(lens: lens, faded: faded)
                    .padding(Space.m)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            if let text = notice.text {
                LiveNoticeBox(text: text)
                    .padding(.top, Space.xxxl + Space.s)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .contentShape(Rectangle())
        .onHover { hover.on = $0 }
        .onTapGesture(count: 2, perform: onBack)
        .contextMenu {
            LiveCameraMenu(camera: camera, recording: recording, onEdit: onEdit, onSettings: onSettings,
                           onReconnect: reconnect, onRecord: toggleRecording, onPhoto: takePhoto,
                           onPTZ: ptzSupport.on ? onPTZ : nil,
                           extra: AnyView(Button("Voltar ao mosaico", action: onBack)),
                           onRename: onRename, onToggleSplit: onToggleSplit)
        }
    }

    /// No alto à esquerda: a etiqueta da câmera e, sempre visível, o aviso de gravação no Mac.
    private var badges: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.s) {
                HStack(spacing: Space.xs) {
                    if let icon = part.icon { Image(systemName: icon).accessibilityHidden(true) }
                    Text(title).fontWeight(.semibold).lineLimit(1)
                }
                if part != .full {
                    Text(camera.displayName).lineLimit(1).foregroundStyle(.white.opacity(0.75))
                }
                if stream.status == .playing { Text("Ao vivo").lineLimit(1) }
                Text(verbatim: quality == .main ? "HD" : "SD").foregroundStyle(.white.opacity(0.75))
            }
            .modifier(BadgeStyle())
            .opacity(faded && !voiceOver ? 0 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: faded)
            if recording {
                HStack(spacing: Space.xs) {
                    Circle().fill(Color.red).frame(width: 8, height: 8)
                    Text("Gravando no Mac").fontWeight(.semibold).lineLimit(1)
                }
                .modifier(BadgeStyle())
                .accessibilityElement(children: .combine)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func reconnect() {
        lease.start(camera, quality: quality, store: store, force: true)
    }

    private func toggleRecording() {
        notice.toggleRecording(camera)
    }

    /// Foto do que está na tela. Câmera dividida: sai a lente única ou a ampliada; com as duas sem zoom, a
    /// imagem inteira.
    private func takePhoto() {
        let shot = lens.photoPart { ($0 == .bottom ? bottomZoom : zoom).scale > 1 }
        // Com as duas lentes sem zoom, o zoom guardado da lente do canto não vale para a imagem inteira.
        let shotZoom = lens.parts.isEmpty || shot != nil ? (shot == .bottom ? bottomZoom : zoom) : nil
        notice.takePhoto(title: shot.map { camera.title(for: $0) } ?? camera.displayName,
                         renderer: stream.displayLayer.sampleBufferRenderer, zoom: shotZoom, crop: shot ?? .full)
    }
}

/// Fundo das etiquetas sobre o vídeo.
private struct BadgeStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.caption)
            .foregroundStyle(.white)
            .padding(.horizontal, Space.s)
            .frame(height: 28)
            .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: Radius.small))
    }
}
