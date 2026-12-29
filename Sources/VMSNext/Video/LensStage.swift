import AVFoundation
import SwiftUI

/// Lentes do vídeo de uma câmera dividida: de quem é a divisão, o que está na tela e o modo escolhido.
@MainActor
final class LensState: ObservableObject {
    /// Câmera escolhida na lista quando o vídeo tocou (não o canal do NVR de onde ele pode vir).
    @Published private(set) var camera: Camera?
    /// Lente escolhida na lista para essa câmera.
    @Published private(set) var part: SplitPart = .full
    /// Como a câmera inteira aparece; nil = a imagem original, sem corte, como no ao vivo.
    @Published var layout: LensLayout? {
        didSet { defaults.set(layout?.rawValue, forKey: key) }
    }
    /// As duas trocadas de lugar (clique na lente do canto).
    @Published var swapped = false
    /// Última lente em que o zoom foi mexido.
    @Published var lastZoomed: SplitPart?
    private var listCameraID: Camera.ID?
    private var listPart: SplitPart = .full
    /// Onde o modo escolhido fica guardado: cada tela tem a sua chave.
    private let key: String
    private let defaults: UserDefaults

    init(key: String = "playback.lensMode", defaults: UserDefaults = .standard) {
        self.key = key
        self.defaults = defaults
        _layout = Published(initialValue: LensLayout(rawValue: defaults.string(forKey: key) ?? ""))
    }

    /// A lista ao lado mudou: a lente dela só vale para o vídeo se a câmera for a mesma.
    func listChanged(cameraID: Camera.ID?, part: SplitPart) {
        listCameraID = cameraID
        listPart = part
        if cameraID == camera?.id { self.part = part }
    }

    func videoOpened(_ camera: Camera) {
        if camera.id != self.camera?.id { swapped = false }
        self.camera = camera
        part = camera.id == listCameraID ? listPart : .full
    }

    /// Câmera dividida escolhida inteira: dá para trocar entre a imagem original e as lentes separadas.
    var isWholeSplit: Bool { camera?.split != nil && part == .full }

    /// Lentes recortadas na tela; vazio = imagem sem corte.
    var parts: [SplitPart] {
        guard let split = camera?.split else { return [] }
        if part != .full { return [part] }
        return layout == nil ? [] : split.parts
    }

    /// A lente pequena do canto, que não tem zoom.
    var smallPart: SplitPart? {
        let parts = parts
        guard layout == .corner, parts.count == 2 else { return nil }
        return swapped ? parts[0] : parts[1]
    }

    /// Lente dos botões de zoom: a única, a grande do canto ou a última mexida.
    var controlsPart: SplitPart {
        let parts = parts
        if parts.count == 2, let small = smallPart { return parts.first { $0 != small } ?? .full }
        if parts.count == 2 { return lastZoomed ?? (swapped ? parts[1] : parts[0]) }
        return parts.first ?? .full
    }

    /// Lente que a foto recorta: a única ou a ampliada (a última mexida, se as duas estão); nil = imagem inteira.
    func photoPart(isZoomed: (SplitPart) -> Bool) -> SplitPart? {
        let parts = parts
        guard parts.count == 2 else { return parts.first }
        let zoomed = parts.filter { $0 != smallPart && isZoomed($0) }
        return zoomed.first { $0 == lastZoomed } ?? zoomed.first
    }
}

/// Imagem de uma câmera, inteira ou em lentes, com zoom e os botões de zoom. Comum às Gravações e ao Ao vivo.
struct LensStage<Middle: View>: View {
    let layer: AVSampleBufferDisplayLayer
    /// Segunda camada, para a lente de baixo; nil = só a primeira lente.
    let mirror: AVSampleBufferDisplayLayer?
    let videoSize: CGSize?
    @ObservedObject var lens: LensState
    /// Zoom da imagem inteira e da lente de cima.
    @ObservedObject var zoom: DigitalZoom
    /// Zoom da lente de baixo.
    @ObservedObject var bottomZoom: DigitalZoom
    /// Ajuste de imagem, em todas as lentes.
    var adjustment: ImageAdjustment
    /// Altura coberta embaixo: a lente do canto e os botões de zoom ficam acima.
    var bottomInset: CGFloat
    /// false = sem vídeo: imagem inteira, sem zoom.
    var enabled: Bool
    /// Clique na imagem, sem arrastar.
    var onTap: (() -> Void)?
    /// O que fica entre a imagem e os botões de zoom.
    private let middle: Middle

    init(layer: AVSampleBufferDisplayLayer, mirror: AVSampleBufferDisplayLayer?, videoSize: CGSize?,
         lens: LensState, zoom: DigitalZoom, bottomZoom: DigitalZoom, adjustment: ImageAdjustment = ImageAdjustment(),
         bottomInset: CGFloat = 0, enabled: Bool = true, onTap: (() -> Void)? = nil, @ViewBuilder middle: () -> Middle) {
        self.layer = layer
        self.mirror = mirror
        self.videoSize = videoSize
        self.lens = lens
        self.zoom = zoom
        self.bottomZoom = bottomZoom
        self.adjustment = adjustment
        self.bottomInset = bottomInset
        self.enabled = enabled
        self.onTap = onTap
        self.middle = middle()
    }

    /// Lentes desenhadas; vazio = imagem inteira. Sem a segunda camada, só a primeira.
    private var lenses: [SplitPart] {
        guard enabled else { return [] }
        let parts = lens.parts
        return parts.count == 2 && mirror == nil ? [parts[0]] : parts
    }

    private func zoom(of part: SplitPart) -> DigitalZoom { part == .bottom ? bottomZoom : zoom }

    var body: some View {
        ZStack {
            GeometryReader { proxy in
                if lenses.isEmpty {
                    VideoLayerView(layer: layer, zoom: zoom.scale, pan: zoom.pan, adjustment: adjustment,
                                   onScrollZoom: enabled ? { zoom.zoom(by: $0, at: $1, in: $2) } : nil)
                        .gesture(enabled ? gesture(zoom) : nil)
                        .onAppear { zoom.viewSize = proxy.size }
                        .onChange(of: proxy.size) { zoom.viewSize = proxy.size }
                } else {
                    let frames = lensFrames(in: proxy.size, bottomInset: bottomInset)
                    ZStack {
                        ForEach(lenses, id: \.self) { part in
                            lensView(part, rect: frames[part] ?? .zero)
                        }
                    }
                }
            }
            middle
            if enabled { zoomControls(bottomInset: bottomInset) }
        }
        // Da imagem original para as lentes (ou de uma lente para outra), a parte ampliada não é mais a mesma.
        .onChange(of: lens.parts) {
            zoom.reset()
            bottomZoom.reset()
        }
        .onChange(of: [zoom.scale, zoom.pan.width, zoom.pan.height]) { lens.lastZoomed = .top }
        .onChange(of: [bottomZoom.scale, bottomZoom.pan.width, bottomZoom.pan.height]) { lens.lastZoomed = .bottom }
    }

    // MARK: - Lentes

    private func lensFrames(in size: CGSize, bottomInset: CGFloat) -> [SplitPart: CGRect] {
        // Uma lente só ocupa a área toda em qualquer modo.
        var frames = (lens.layout ?? .side).frames(parts: lenses, swapped: lens.swapped, video: videoSize ?? .zero, in: size)
        // A lente do canto fica acima da barra de tempo.
        if lenses.count == 2, let small = lens.smallPart, var rect = frames[small] {
            rect.origin.y = max(min(rect.minY, size.height - bottomInset - LensLayout.cornerMargin - rect.height), 0)
            frames[small] = rect
        }
        return frames
    }

    /// Uma lente no seu retângulo. Sozinha, usa a camada principal; com as duas, a de baixo usa a segunda.
    private func lensView(_ part: SplitPart, rect: CGRect) -> some View {
        let small = lenses.count == 2 && part == lens.smallPart
        let zoom = zoom(of: part)
        let layer = (lenses.count == 2 && part == .bottom ? mirror : nil) ?? self.layer
        return VideoLayerView(layer: layer, crop: part, videoSize: videoSize,
                              zoom: small ? 1 : zoom.scale, pan: small ? .zero : zoom.pan, adjustment: adjustment,
                              onScrollZoom: small ? nil : { zoom.zoom(by: $0, at: $1, in: $2) })
            .gesture(small ? nil : gesture(zoom))
            .overlay {
                if small { swapButton }
            }
            .frame(width: rect.width, height: rect.height)
            .onAppear { zoom.viewSize = rect.size }
            .onChange(of: rect.size) { zoom.viewSize = rect.size }
            .position(x: rect.midX, y: rect.midY)
            .zIndex(small ? 1 : 0)
    }

    /// Arrastar move a imagem ampliada; soltar no mesmo lugar é um clique.
    private func gesture(_ zoom: DigitalZoom) -> some Gesture {
        zoom.gesture.exclusively(before: TapGesture().onEnded { onTap?() })
    }

    private var swapButton: some View {
        Button { lens.swapped.toggle() } label: {
            Rectangle().strokeBorder(.white.opacity(0.6), lineWidth: 1).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Trocar as lentes")
        .accessibilityLabel("Trocar as lentes")
    }

    /// Botões de zoom da lente da vez. Em área baixa, saem da frente da lente do canto.
    private func zoomControls(bottomInset: CGFloat) -> some View {
        GeometryReader { proxy in
            // Altura dos três botões de ZoomControls, centralizados na área livre.
            let bottom = (proxy.size.height - bottomInset + 140) / 2
            let small = lenses.count == 2 ? lens.smallPart.flatMap { lensFrames(in: proxy.size, bottomInset: bottomInset)[$0] } : nil
            let shift = small.map { $0.minY < bottom ? $0.width + LensLayout.cornerMargin : 0 } ?? 0
            ZoomControls(zoom: zoom(of: lenses.isEmpty ? .full : lens.controlsPart))
                .padding(.bottom, bottomInset)
                .padding(.trailing, shift)
        }
    }
}

extension LensStage where Middle == EmptyView {
    init(layer: AVSampleBufferDisplayLayer, mirror: AVSampleBufferDisplayLayer?, videoSize: CGSize?,
         lens: LensState, zoom: DigitalZoom, bottomZoom: DigitalZoom, adjustment: ImageAdjustment = ImageAdjustment(),
         bottomInset: CGFloat = 0, enabled: Bool = true) {
        self.init(layer: layer, mirror: mirror, videoSize: videoSize, lens: lens, zoom: zoom, bottomZoom: bottomZoom,
                  adjustment: adjustment, bottomInset: bottomInset, enabled: enabled) { EmptyView() }
    }
}

/// Imagem original ou lentes separadas; quem usa decide quando aparece e onde.
struct LensLayoutPicker: View {
    @ObservedObject var lens: LensState
    /// Apagado (vídeo tocando e mouse fora da imagem).
    let faded: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        HStack(spacing: Space.xxs) {
            ForEach([nil] + LensLayout.allCases, id: \.self) { layout in
                let selected = lens.layout == layout
                let label = layout?.label ?? String(localized: "Imagem original")
                Button { lens.layout = layout } label: {
                    Image(systemName: layout?.icon ?? "rectangle.portrait")
                        .frame(width: 30, height: 24)
                        .background(.white.opacity(selected ? 0.3 : 0), in: RoundedRectangle(cornerRadius: Radius.small))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(label)
                .accessibilityLabel(label)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .foregroundStyle(.white)
        .padding(2)
        .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: Radius.small))
        // Com VoiceOver o seletor não apaga: apagado, ele sairia do alcance.
        .opacity(faded && !voiceOver ? 0 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: faded)
    }
}

private extension LensLayout {
    var icon: String {
        switch self {
        case .side: return "rectangle.split.2x1"
        case .stacked: return "rectangle.split.1x2"
        case .corner: return "rectangle.inset.bottomright.filled"
        }
    }

    var label: String {
        switch self {
        case .side: return String(localized: "Lentes lado a lado")
        case .stacked: return String(localized: "Lentes empilhadas")
        case .corner: return String(localized: "Uma lente no canto")
        }
    }
}
