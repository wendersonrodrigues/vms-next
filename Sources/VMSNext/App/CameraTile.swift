import SwiftUI

struct CameraTile: View {
    let camera: Camera
    let quality: StreamQuality
    /// Split virtual: qual metade da imagem este quadro mostra.
    var part: SplitPart = .full
    let onEdit: () -> Void
    var onSettings: (() -> Void)? = nil
    /// Divide a câmera em duas ou desfaz a divisão.
    var onToggleSplit: (() -> Void)? = nil
    /// Renomeia esta metade (só no app).
    var onRename: (() -> Void)? = nil
    /// Itens a mais no menu do botão direito (ex.: escolher a câmera do quadro no modelo de tela).
    var extraMenu: AnyView?
    /// Ação do duplo clique (abrir em tela única), oferecida também ao VoiceOver.
    var onOpen: (() -> Void)?
    /// PTZ deste quadro aberto (azul) e a ação de abrir/fechar. nil = sem botão de PTZ.
    var ptzActive = false
    var onTogglePTZ: (() -> Void)?
    /// A câmera tem PTZ (lido das capacidades ou da escolha em Editar câmera). ObservableObject no lugar de
    /// @State, que precisa do Xcode.
    @StateObject private var ptzSupport = HoverFlag()
    private var hasPTZ: Bool { ptzSupport.on }
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// Mouse no quadro e o aviso de foto ou gravação.
    @StateObject private var hover = HoverFlag()
    @StateObject private var notice = LiveNotice()

    @EnvironmentObject private var store: CameraStore
    @StateObject private var lease: StreamLease
    @StateObject private var zoom = DigitalZoom()
    @ObservedObject private var recorder = LocalRecorder.shared

    init(camera: Camera, quality: StreamQuality, part: SplitPart = .full, onEdit: @escaping () -> Void,
         onSettings: (() -> Void)? = nil, onToggleSplit: (() -> Void)? = nil, onRename: (() -> Void)? = nil,
         extraMenu: AnyView? = nil, onOpen: (() -> Void)? = nil,
         ptzActive: Bool = false, onTogglePTZ: (() -> Void)? = nil) {
        self.ptzActive = ptzActive
        self.onTogglePTZ = onTogglePTZ
        self.onOpen = onOpen
        self.extraMenu = extraMenu
        self.camera = camera
        self.quality = quality
        self.part = part
        self.onEdit = onEdit
        self.onSettings = onSettings
        self.onToggleSplit = onToggleSplit
        self.onRename = onRename
        _lease = StateObject(wrappedValue: StreamLease(key: LiveStreamHub.key(camera, quality)))
    }

    private var stream: LiveStream { lease.stream }
    private var recording: Bool { recorder.isRecording(camera) }

    var body: some View {
        videoArea
            .overlay {
                GeometryReader { proxy in
                    let margins = MosaicRules.margins(size: proxy.size, video: stream.videoSize, part: part)
                    caption
                        .padding(.horizontal, margins.width)
                        .padding(.bottom, margins.height)
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
                }
            }
            .background(Theme.canvas)
            .overlay(alignment: .top) {
                if let text = notice.text { LiveNoticeBox(text: text) }
            }
            .overlay {
                // Quadro com o PTZ aberto.
                if ptzActive {
                    Rectangle().strokeBorder(Theme.accent, lineWidth: 2).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onHover { hover.on = $0 }
            .contextMenu {
                LiveCameraMenu(camera: camera, recording: recording, onEdit: onEdit, onSettings: onSettings,
                               onReconnect: reconnect, onRecord: toggleRecording, onPhoto: savePhoto,
                               onPTZ: hasPTZ ? onTogglePTZ : nil, extra: extraMenu,
                               onRename: onRename, onToggleSplit: onToggleSplit)
            }
            .liveConnection(lease, camera: camera, quality: quality, part: part, ptz: ptzSupport)
    }

    /// Nome e botões sobre a imagem do quadro do mosaico.
    private var caption: some View {
        TileCaption(
            title: camera.title(for: part),
            part: part,
            officialName: part == .full ? nil : camera.displayName,
            recording: recording,
            hasPTZ: hasPTZ && onTogglePTZ != nil,
            ptzActive: ptzActive,
            audio: stream.hasAudio ? TileCaption.Audio(id: stream.audioID, set: stream.setAudio, follow: camera.id) : nil,
            showsButtons: hover.on || voiceOver,
            showsName: MosaicRules.showsName(pointed: hover.on || voiceOver, hasImage: stream.status == .playing),
            onPTZ: { onTogglePTZ?() },
            onPhoto: savePhoto,
            onRecord: toggleRecording,
            onOpen: onOpen)
    }

    /// Foto do quadro, com o aviso sobre a imagem.
    private func savePhoto() {
        notice.takePhoto(title: camera.title(for: part),
                         renderer: (part == .bottom ? stream.mirrorLayer() : stream.displayLayer).sampleBufferRenderer,
                         zoom: zoom, crop: part)
    }

    private func toggleRecording() {
        notice.toggleRecording(camera)
    }

    private func reconnect() {
        lease.start(camera, quality: quality, store: store, force: true)
    }

    private var videoArea: some View {
        ZStack {
            VideoLayerView(layer: part == .bottom ? stream.mirrorLayer() : stream.displayLayer, crop: part,
                           videoSize: stream.videoSize, zoom: zoom.scale, pan: zoom.pan,
                           onScrollZoom: { zoom.zoom(by: $0, at: $1, in: $2) })
                .onGeometryChange(for: CGSize.self) { $0.size } action: { zoom.viewSize = $0 }
                // Pinça amplia; arrastar só move a imagem ampliada (sem zoom, arrastar troca o quadro de lugar no
                // modelo de tela).
                .gesture(zoom.scale > 1 ? zoom.gesture : nil)
                .simultaneousGesture(zoom.magnifyGesture)
                .liveImageAccessibility(label: camera.title(for: part),
                                        value: LiveStatusOverlay.spoken(stream.status, recording: recording),
                                        recording: recording, openTitle: String(localized: "Abrir em tela única"),
                                        onOpen: onOpen, onRecord: toggleRecording, onReconnect: reconnect,
                                        onEdit: onEdit, onPhoto: savePhoto, onPTZ: hasPTZ ? onTogglePTZ : nil)
            // Os avisos de conexão ficam acima da faixa do nome e dos botões.
            LiveStatusOverlay(status: stream.status, padding: Space.s, onEdit: onEdit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .padding(.bottom, TileCaption.buttonSize + Space.xxs)
            // Só com o mouse no quadro ou com a imagem ampliada.
            if hover.on || zoom.scale > 1 || voiceOver {
                ZoomControls(zoom: zoom, compact: true)
                    .padding(.bottom, TileCaption.buttonSize + Space.xxs)
            }
        }
    }
}
