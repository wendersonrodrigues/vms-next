import SwiftUI

/// Os ajustes de imagem que dão para mostrar sobre uma foto.
struct ImageSettings: Equatable {
    var brightness, contrast, saturation, hue: Int
    var mirror, flip: Bool
}

/// A diferença entre os ajustes da tela e os que valiam quando a foto foi tirada.
struct PreviewEffect: Equatable {
    var brightness, contrast, saturation, hueDegrees: Double
    var mirror, flip: Bool

    static let none = PreviewEffect(brightness: 0, contrast: 1, saturation: 1, hueDegrees: 0, mirror: false, flip: false)

    static func from(photo: ImageSettings, edited: ImageSettings) -> PreviewEffect {
        PreviewEffect(brightness: Double(edited.brightness - photo.brightness) / 120,
                      contrast: (0.4 + Double(edited.contrast) / 83) / (0.4 + Double(photo.contrast) / 83),
                      saturation: edited.saturation == photo.saturation ? 1
                          : min(Double(edited.saturation) / Double(max(photo.saturation, 1)), 4),
                      hueDegrees: Double(edited.hue - photo.hue) * 3.6,
                      mirror: edited.mirror != photo.mirror, flip: edited.flip != photo.flip)
    }
}

/// A foto da prévia: um pedido por vez, sempre junto dos valores que o equipamento tinha.
@MainActor
final class ImagePreviewModel: ObservableObject {
    struct Photo {
        let image: CGImage
        let settings: ImageSettings
    }

    enum Problem {
        case noAnswer, refused, noPassword

        var reason: String {
            switch self {
            case .noAnswer: return String(localized: "A câmera não respondeu")
            case .refused: return String(localized: "Senha recusada")
            case .noPassword: return String(localized: "Senha não definida")
            }
        }
    }

    @Published private(set) var photo: Photo?
    @Published private(set) var problem: Problem?
    @Published private(set) var loading = false
    /// Cliques em "Tentar de novo": a tela refaz o pedido quando muda.
    @Published private(set) var attempt = 0
    /// Só da tela: não é gravado nem conta como mudança.
    @Published var night = false

    private let grab: @MainActor (Camera) async -> ThumbnailResult
    private let sleep: @MainActor (Duration) async -> Void
    private var cameraID: Camera.ID?
    private var values: ImageSettings?
    private var saves = 0
    /// Os valores mudaram: a câmera precisa de um tempo antes da próxima foto.
    private var mustWait = false
    private var number = 0
    private var running: Task<ThumbnailResult?, Never>?

    init(grab: @escaping @MainActor (Camera) async -> ThumbnailResult,
         sleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.grab = grab
        self.sleep = sleep
    }

    /// `values`: o que o equipamento tem agora. `saves`: quantas gravações deram certo nesta tela.
    /// Cancelar quem chamou cancela o pedido.
    func load(_ camera: Camera, values: ImageSettings, saves: Int = 0) async {
        if camera.id != cameraID {
            cameraID = camera.id
            photo = nil
            problem = nil
            self.values = nil
            self.saves = saves
            mustWait = false
        }
        let saved = saves > self.saves
        if saved || (self.values != nil && self.values != values) { mustWait = true }
        self.saves = saves
        self.values = values
        // Senha recusada ou faltando só tenta pelo botão.
        if saved && problem == .noAnswer { problem = nil }

        number += 1
        let mine = number
        running?.cancel()
        running = nil
        guard problem == nil else {
            loading = false
            return
        }
        loading = true
        let wait = mustWait
        let task = Task { [grab, sleep] () -> ThumbnailResult? in
            if wait { await sleep(.seconds(2)) }
            guard !Task.isCancelled else { return nil }
            let result = await grab(camera)
            return Task.isCancelled ? nil : result
        }
        running = task
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        // Um pedido mais novo tomou o lugar deste.
        guard mine == number else { return }
        loading = false
        running = nil
        guard !Task.isCancelled, let result else { return }
        mustWait = false
        switch result {
        case let .image(image): photo = Photo(image: image, settings: values)
        case .noAnswer: problem = .noAnswer
        case .refused: problem = .refused
        case .noPassword: problem = .noPassword
        }
    }

    func retry() {
        problem = nil
        attempt += 1
    }
}

/// A foto da câmera na tela Imagem, com os ajustes aplicados na hora. Sem foto, a ilustração no mesmo tamanho.
struct ImagePreview: View {
    @ObservedObject var preview: ImagePreviewModel
    let name: String
    let edited: ImageSettings
    /// Como a câmera fica à noite: em cores (luz branca) ou em preto e branco (infravermelho).
    let nightInColor: Bool

    var body: some View {
        VStack(spacing: Space.xs) {
            if let photo = preview.photo {
                box { picture(photo) }
                Text("Imagem de \(name) com os ajustes desta tela. É uma aproximação até salvar.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Simular a noite", isOn: $preview.night)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    // No formulário a marca iria para a outra ponta da linha.
                    .fixedSize()
            } else if preview.problem == nil {
                box { ProgressView().controlSize(.small).environment(\.colorScheme, .dark) }
            } else {
                SettingPreview(brightness: Double(edited.brightness), contrast: Double(edited.contrast),
                               saturation: Double(edited.saturation), hue: Double(edited.hue),
                               mirror: edited.mirror, flip: edited.flip, maxWidth: PhotoLayout.side)
            }
            if let problem = preview.problem {
                HStack(spacing: Space.s) {
                    Label(problem.reason, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warning)
                    Button("Tentar de novo") { preview.retry() }
                }
                .font(.caption)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// 16:9, na largura que a linha der à foto. O mesmo tamanho enquanto carrega, para nada pular.
    private func box(@ViewBuilder _ content: () -> some View) -> some View {
        Theme.stage
            .overlay { content() }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Radius.control))
    }

    /// A imagem inteira (a câmera dividida não é recortada).
    private func picture(_ photo: ImagePreviewModel.Photo) -> some View {
        let effect = PreviewEffect.from(photo: photo.settings, edited: edited)
        return Image(decorative: photo.image, scale: 1)
            .resizable()
            .scaledToFit()
            .saturation(effect.saturation)
            .brightness(effect.brightness)
            .contrast(effect.contrast)
            .hueRotation(.degrees(effect.hueDegrees))
            .saturation(preview.night && !nightInColor ? 0 : 1)
            .colorMultiply(Color(white: preview.night ? (nightInColor ? 0.75 : 0.7) : 1))
            .scaleEffect(x: effect.mirror ? -1 : 1, y: effect.flip ? -1 : 1)
            .overlay(alignment: .topTrailing) {
                if preview.loading {
                    ProgressView().controlSize(.small).environment(\.colorScheme, .dark).padding(Space.s)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Prévia da imagem de \(name)")
            .accessibilityAddTraits(.isImage)
    }
}

/// A foto à esquerda dos ajustes; sem lugar para eles, em cima e centralizada.
struct PhotoLayout: Layout {
    static let side: CGFloat = 300
    /// Com a janela larga, a foto cresce junto.
    static let largeSide: CGFloat = 400
    static func side(in width: CGFloat) -> CGFloat { width >= CompactLayout.large ? largeSide : side }
    /// O menor espaço em que os ajustes ainda cabem ao lado.
    static let adjustments: CGFloat = 220
    /// Os pares das cores ficam em duas colunas também ao lado da foto, onde o limite comum (`CompactLayout.pair`) não caberia.
    static let colorPair: CGFloat = 340

    struct Place: Equatable {
        let width: CGFloat
        let beside: Bool
    }

    /// `width`: a da linha do formulário.
    static func photo(in width: CGFloat) -> Place {
        let side = side(in: width)
        let beside = width - side - Space.l >= adjustments
        return Place(width: beside ? side : min(side, width), beside: beside)
    }

    /// A largura que sobra para os ajustes numa linha de `width`.
    static func rest(in width: CGFloat) -> CGFloat {
        let place = photo(in: width)
        return place.beside ? width - place.width - Space.l : width
    }

    private func frames(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        guard subviews.count == 2 else { return [] }
        let place = Self.photo(in: width)
        let rest = Self.rest(in: width)
        let photo = subviews[0].sizeThatFits(ProposedViewSize(width: place.width, height: nil)).height
        let other = subviews[1].sizeThatFits(ProposedViewSize(width: rest, height: nil)).height
        guard place.beside else {
            return [CGRect(x: (width - place.width) / 2, y: 0, width: place.width, height: photo),
                    CGRect(x: 0, y: photo + Space.m, width: rest, height: other)]
        }
        // O mais baixo fica no meio do mais alto.
        let height = max(photo, other)
        return [CGRect(x: 0, y: (height - photo) / 2, width: place.width, height: photo),
                CGRect(x: place.width + Space.l, y: (height - other) / 2, width: rest, height: other)]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? Self.side
        return CGSize(width: width, height: frames(subviews, width: width).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for (view, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}
