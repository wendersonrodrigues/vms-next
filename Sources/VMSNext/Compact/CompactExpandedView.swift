import SwiftUI

/// Qualidade escolhida na câmera expandida (ObservableObject no lugar de @State, que precisa do Xcode).
@MainActor
final class ExpandedQuality: ObservableObject {
    @Published var quality: StreamQuality = AppPreferences.shared.singleQualityHD ? .main : .sub
}

/// Controles que só aparecem com o mouse por cima (e por 2 s ao abrir).
final class ExpandedChrome: ObservableObject {
    @Published var intro = true
    @Published var hover = false
    @Published var ptzOpen = false
    @Published var hasPTZ = false
    @Published var hasTalk = false
}

/// A câmera expandida ao lado da coluna: vídeo grande com zoom e uma cápsula de controles no hover.
struct CompactExpandedView: View {
    let tile: GridTile
    /// Espaço à esquerda no topo, para o nome não ficar embaixo dos botões vermelho/amarelo/verde da janela.
    var leadingInset: CGFloat = 76
    let onClose: () -> Void
    @StateObject private var holder = ExpandedQuality()

    var body: some View {
        // Trocar HD/SD recria o quadro (e a conexão), como na tela única do app completo.
        CompactExpandedContent(tile: tile, holder: holder, leadingInset: leadingInset, onClose: onClose)
            .id("\(tile.camera.id)-\(tile.part)-\(holder.quality.rawValue)")
    }
}

private struct CompactExpandedContent: View {
    let tile: GridTile
    @ObservedObject var holder: ExpandedQuality
    let leadingInset: CGFloat
    let onClose: () -> Void

    @EnvironmentObject private var store: CameraStore
    @StateObject private var lease: StreamLease
    @StateObject private var zoom = DigitalZoom()
    @StateObject private var chrome = ExpandedChrome()
    @StateObject private var fallback = SoundFallback()
    @ObservedObject private var recorder = LocalRecorder.shared
    @ObservedObject private var talk = TalkSession.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var camera: Camera { tile.camera }
    private var part: SplitPart { tile.part }
    private var stream: LiveStream { lease.stream }
    private var showChrome: Bool { chrome.hover || chrome.intro || chrome.ptzOpen || talk.isTalking(camera) }

    init(tile: GridTile, holder: ExpandedQuality, leadingInset: CGFloat, onClose: @escaping () -> Void) {
        self.tile = tile
        self.holder = holder
        self.leadingInset = leadingInset
        self.onClose = onClose
        _lease = StateObject(wrappedValue: StreamLease(key: LiveStreamHub.key(tile.camera, holder.quality)))
    }

    var body: some View {
        ZStack {
            Color.black
            VideoLayerView(layer: part == .bottom ? stream.mirrorLayer() : stream.displayLayer, crop: part,
                           videoSize: stream.videoSize, zoom: zoom.scale, pan: zoom.pan,
                           onScrollZoom: { zoom.zoom(by: $0, at: $1, in: $2) })
                .gesture(zoom.gesture)
                .accessibilityElement()
                .accessibilityLabel(camera.title(for: part))
                .accessibilityValue(accessibilityStatus)
                .accessibilityAddTraits(.isImage)
            statusOverlay
            ZoomControls(zoom: zoom, compact: true)
            topBar
            bottomBar
        }
        .onHover { chrome.hover = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: showChrome)
        .onAppear {
            let first = LiveStreamHub.shared.acquire(lease.key, name: camera.title(for: part))
            start(force: first)
        }
        .onChange(of: stream.hasAudio) { if stream.hasAudio { fallback.sdGotAudio() } }
        .onDisappear {
            fallback.turnOff()
            LiveStreamHub.shared.release(lease.key)
            if talk.cameraID == camera.id { talk.stop() }
        }
        .onChange(of: store.passwordRevision) { start(force: true) }
        .task { try? await Task.sleep(nanoseconds: 2_000_000_000); chrome.intro = false }
        .task(id: "\(camera.id)-\(camera.ptz)-\(camera.sameAs?.uuidString ?? "")-\(store.linkedChannel(for: camera)?.id.uuidString ?? "")") {
            chrome.hasPTZ = await DeviceCapabilities.hasPTZ(camera, in: store.cameras)
            chrome.hasTalk = await DeviceCapabilities.hasTalk(camera)
        }
    }

    // MARK: Barras

    private var topBar: some View {
        HStack(spacing: Space.s) {
            Text(camera.title(for: part))
                .font(.callout.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.xs)
                .background(.ultraThinMaterial, in: Capsule())
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 30, height: 30)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .help("Fechar a câmera expandida (Esc)")
            .accessibilityLabel("Fechar a câmera expandida")
        }
        .foregroundStyle(.white)
        .padding(.leading, leadingInset)
        .padding(.trailing, Space.s)
        .padding(.top, Space.s)
        .frame(maxHeight: .infinity, alignment: .top)
        .opacity(showChrome ? 1 : 0)
        .allowsHitTesting(showChrome)
    }

    private var bottomBar: some View {
        HStack(spacing: Space.xs) {
            SpeakerButton(id: stream.audioID, setAudio: setAudio, silent: fallback.isSilent(sd: stream))
                .buttonStyle(.hover)
                .frame(width: 34, height: 30)
            if chrome.hasTalk { talkButton }
            iconButton(holder.quality == .main ? "HD" : "SD", isText: true,
                       help: holder.quality == .main ? String(localized: "HD (vídeo principal): clique para usar o SD, mais leve")
                                                     : String(localized: "SD (vídeo extra, mais leve): clique para usar o HD")) {
                holder.quality = holder.quality == .main ? .sub : .main
            }
            iconButton("camera", help: String(localized: "Salvar uma foto do que está na tela (com zoom, só a parte ampliada)")) { takePhoto() }
            let isRecording = recorder.isRecording(camera)
            iconButton(isRecording ? "stop.circle.fill" : "record.circle", tint: isRecording ? .red : .white,
                       help: isRecording ? String(localized: "Parar a gravação no Mac") : String(localized: "Gravar esta câmera no disco do Mac")) {
                recorder.toggle(camera)
            }
            if chrome.hasPTZ {
                iconButton("arrow.up.and.down.and.arrow.left.and.right", help: String(localized: "Controles de PTZ")) {
                    chrome.ptzOpen.toggle()
                }
                .popover(isPresented: $chrome.ptzOpen) {
                    PTZPanel(camera: camera, nvrChannel: store.linkedChannel(for: camera)) { chrome.ptzOpen = false }
                        .frame(width: 300)
                        .padding(Space.m)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, Space.s)
        .padding(.vertical, Space.xs)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
        .padding(Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .environment(\.colorScheme, .dark)
        .opacity(showChrome ? 1 : 0)
        .allowsHitTesting(showChrome)
    }

    private func iconButton(_ symbol: String, isText: Bool = false, tint: Color = .white, help: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if isText {
                    Text(symbol).font(.system(size: 13, weight: .bold))
                } else {
                    Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                }
            }
            .foregroundStyle(tint)
            .frame(width: 34, height: 30)
        }
        .buttonStyle(.hover)
        .help(help)
        .accessibilityLabel(isText ? (symbol == "HD" ? String(localized: "Qualidade HD") : String(localized: "Qualidade SD")) : help)
    }

    /// Falar pela câmera (mesma lógica da tela única do app completo): vermelho enquanto fala.
    private var talkButton: some View {
        let active = talk.isTalking(camera)
        let failed: String? = { if case let .failed(message) = talk.status, talk.cameraID == camera.id { return message }; return nil }()
        return Button {
            talk.toggle(camera)
        } label: {
            ZStack {
                if active, talk.status == .talking {
                    Circle().fill(Color.red.opacity(0.25 + Double(min(talk.level * 3, 1)) * 0.5)).frame(width: 28, height: 28)
                }
                if talk.status == .connecting, talk.cameraID == camera.id {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: active ? "mic.fill" : "mic")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(active ? Color.red : (failed != nil ? Theme.warning : Color.white))
                }
            }
            .frame(width: 34, height: 30)
        }
        .buttonStyle(.hover)
        .help(failed ?? (active ? String(localized: "Parar de falar") : String(localized: "Falar pela câmera: sua voz sai no alto-falante dela")))
        .accessibilityLabel(active ? String(localized: "Parar de falar") : String(localized: "Falar pela câmera"))
    }

    // MARK: Vídeo

    @ViewBuilder
    private var statusOverlay: some View {
        switch stream.status {
        case .idle, .playing:
            EmptyView()
        case .connecting:
            VStack(spacing: Space.s) {
                ProgressView().controlSize(.small)
                Text("Conectando…")
            }
            .font(.caption).foregroundStyle(.white.opacity(0.8))
        case .needsPassword:
            Label("Senha não definida", systemImage: "key.fill").font(.caption).foregroundStyle(.white)
        case let .failed(message, _):
            VStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundStyle(.yellow)
                Text(message).multilineTextAlignment(.center)
            }
            .font(.caption).foregroundStyle(.white).padding()
        }
    }

    private var accessibilityStatus: String {
        switch stream.status {
        case .idle, .playing: return String(localized: "Ao vivo")
        case .connecting: return String(localized: "Conectando")
        case .needsPassword: return String(localized: "Senha não definida")
        case let .failed(message, _): return String(localized: "Sem conexão: \(message)")
        }
    }

    /// Liga ou desliga o som; em SD sem áudio, puxa o do vídeo principal em segundo plano enquanto ligado.
    private func setAudio(_ on: Bool) {
        stream.setAudio(on)
        if on, holder.quality == .sub {
            fallback.turnOn(sd: stream, camera: camera, name: camera.title(for: part), store: store)
        } else {
            fallback.turnOff()
        }
    }

    private func start(force: Bool = false) {
        guard force || stream.needsStart else { return }
        stream.start(camera: camera, quality: holder.quality, password: store.password(for: camera),
                     source: store.resolvedLiveSource(for: camera))
    }

    /// Foto como aparece na tela (com zoom, só a parte ampliada), na pasta de fotos das Preferências.
    private func takePhoto() {
        let zoomed = zoom.scale > 1
        let renderer = (part == .bottom ? stream.mirrorLayer() : stream.displayLayer).sampleBufferRenderer
        let name = "\(camera.title(for: part)) \(AppPreferences.stamp(Date()))\(zoomed ? " zoom" : "")"
        do {
            if try FrameSnapshot.save(from: renderer, name: name, zoom: zoomed ? zoom : nil, crop: part) != nil {
                NSSound(named: "Grab")?.play()
            }
        } catch {
            NSSound.beep()
        }
    }
}
