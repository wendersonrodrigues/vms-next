import SwiftUI

/// O balão da prévia: um só, da linha do tempo, da barra de tempo e das miniaturas e barras do painel. Só ele observa este
/// estado, para o mouse não redesenhar a tela.
@MainActor
final class PreviewBubble: ObservableObject {
    /// Espaço de coordenadas onde o balão é desenhado.
    nonisolated static let space = "previews"
    /// Tempo com o mouse no mesmo segundo antes de buscar a imagem.
    private static let pause: Duration = .milliseconds(80)

    struct Shown: Equatable {
        /// Ponto acima do qual o balão fica.
        var anchor: CGPoint
        var time: Date
        var picture: RecordingPreviews.Picture?
        /// O que o clique faz aqui, quando não é o esperado.
        var hint: String?
    }

    @Published private(set) var shown: Shown?

    private let previews: RecordingPreviews
    /// Vídeo e segundo do pedido em curso.
    private var request = ""
    private var recording: Recording.ID?
    private var task: Task<Void, Never>?

    init(previews: RecordingPreviews) {
        self.previews = previews
    }

    /// `recording` nil (ou sem câmera) = só o horário. `cover`: a capa já à vista na miniatura, mostrada na hora e sem
    /// buscar mais nada.
    func show(at anchor: CGPoint, time: Date, recording: Recording?, camera: Camera?, cover: NSImage? = nil,
              hint: String? = nil) {
        let second = Int(time.timeIntervalSince1970.rounded(.down))
        let next = "\(camera?.id.uuidString ?? "")|\(recording?.id ?? "")|\(second)|\(cover != nil)"
        if next == request, var current = shown {
            current.anchor = anchor
            current.time = time
            current.hint = hint
            if current != shown { shown = current }
            return
        }
        request = next
        self.recording = recording?.id
        task?.cancel()
        var picture: RecordingPreviews.Picture?
        if let cover {
            picture = .cover(cover)
        } else if let recording, let camera {
            picture = previews.remembered(recording, camera: camera, at: time)
        }
        // A imagem de outro ponto nunca fica com o horário novo.
        shown = Shown(anchor: anchor, time: time, picture: picture, hint: hint)
        guard picture == nil, let recording, let camera else { return }
        task = Task { [previews] in
            try? await Task.sleep(for: Self.pause)
            guard !Task.isCancelled else { return }
            let picture = await previews.preview(of: recording, camera: camera, at: time)
            guard !Task.isCancelled, next == request else { return }
            shown?.picture = picture
        }
    }

    /// Some só se ainda é deste vídeo: indo de uma miniatura a outra, a nova pode avisar antes de a antiga sair.
    func hide(_ recording: Recording.ID) {
        if self.recording == recording { hide() }
    }

    func hide() {
        task?.cancel()
        request = ""
        recording = nil
        if shown != nil { shown = nil }
    }
}

extension EnvironmentValues {
    private struct PreviewBubbleKey: EnvironmentKey {
        static let defaultValue: PreviewBubble? = nil
    }

    /// Quem mostra a prévia recebe o balão por aqui, sem observá-lo.
    var previewBubble: PreviewBubble? {
        get { self[PreviewBubbleKey.self] }
        set { self[PreviewBubbleKey.self] = newValue }
    }
}

/// Onde uma área fica no espaço do balão (não publica nada).
final class BubbleFrame: ObservableObject {
    var rect = CGRect.zero
}

extension View {
    func readBubbleFrame(_ action: @escaping (CGRect) -> Void) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.onChange(of: proxy.frame(in: .named(PreviewBubble.space)), initial: true) { _, rect in
                    action(rect)
                }
            }
        }
    }
}

/// Por cima da tela de Gravações: o balão acima do ponto, sempre dentro dela e sem pegar cliques.
struct PreviewBubbleLayer: View {
    @ObservedObject var bubble: PreviewBubble
    private static let margin: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.clear
                if let shown = bubble.shown {
                    balloon(shown)
                        .alignmentGuide(.leading) { size in
                            let most = max(proxy.size.width - size.width - Self.margin, Self.margin)
                            return -min(max(shown.anchor.x - size.width / 2, Self.margin), most)
                        }
                        .alignmentGuide(.top) { size in
                            -max(shown.anchor.y - size.height - Self.margin, Self.margin)
                        }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func balloon(_ shown: PreviewBubble.Shown) -> some View {
        VStack(spacing: Space.xxs) {
            switch shown.picture {
            case let .frame(image):
                picture(image)
            case let .cover(image):
                picture(image)
                Text("capa do vídeo").font(.caption2).foregroundStyle(.white.opacity(0.7))
            case nil:
                EmptyView()
            }
            Text(shown.time.formatted(date: .omitted, time: .standard))
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
            if let hint = shown.hint {
                Text(hint).font(.caption2).foregroundStyle(.white.opacity(0.85))
            }
        }
        .padding(Space.xs)
        .background(RoundedRectangle(cornerRadius: Radius.small).fill(.black))
        .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(.white.opacity(0.2)))
        .fixedSize()
    }

    private func picture(_ image: NSImage) -> some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: 160)
    }
}
