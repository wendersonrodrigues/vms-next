import SwiftUI

/// Nome da câmera e botões sobre a base da imagem de um quadro do mosaico. Com a imagem na tela, aparecem só com o
/// mouse no quadro: a maioria das câmeras já escreve o nome na própria imagem.
/// Recebe só dados e ações: não observa a câmera nem cria conexão.
struct TileCaption: View {
    struct Audio {
        let id: UUID
        let set: (Bool) -> Void
        let follow: UUID
    }

    static let buttonSize: CGFloat = 28

    let title: String
    /// Metade do split que o quadro mostra: põe o ícone da lente antes do nome.
    var part: SplitPart = .full
    /// Nome oficial da câmera, nas metades do split.
    var officialName: String?
    let recording: Bool
    let hasPTZ: Bool
    let ptzActive: Bool
    var audio: Audio?
    /// Mouse no quadro (ou VoiceOver ligado).
    let showsButtons: Bool
    let showsName: Bool
    let onPTZ: () -> Void
    let onPhoto: () -> Void
    let onRecord: () -> Void
    var onOpen: (() -> Void)?

    @ObservedObject private var focus = AudioFocus.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let actions = MosaicRules.actions(width: proxy.size.width, hasPTZ: hasPTZ, hasSound: audio != nil)
            HStack(alignment: .center, spacing: 0) {
                names
                    .padding(.horizontal, Space.s)
                    .background(Self.box.opacity(showsName || recording ? 1 : 0))
                    .allowsHitTesting(false)
                Spacer(minLength: Space.xs)
                HStack(spacing: 0) {
                    // A identidade por ação mantém o alto-falante montado quando os outros entram ou saem.
                    ForEach(actions, id: \.self) { action in
                        let visible = showsButtons || (action == .sound && soundOn)
                        button(action)
                            .opacity(visible ? 1 : 0)
                            .allowsHitTesting(visible)
                    }
                }
                .background(alignment: .trailing) {
                    // Só com o som ligado, o fundo encolhe até o alto-falante.
                    Self.box
                        .frame(width: showsButtons ? nil : Self.buttonSize)
                        .opacity(showsButtons || soundOn ? 1 : 0)
                }
            }
            .padding(Space.xs)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
        }
        .frame(height: Self.buttonSize + 2 * Space.xs)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: showsButtons)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: showsName)
    }

    private static var box: some View { RoundedRectangle(cornerRadius: Radius.small).fill(.black.opacity(0.65)) }

    private var soundOn: Bool { audio.map { focus.owner == $0.id } ?? false }

    /// O nome oficial some antes do nome do quadro; depois, o texto "REC" (fica o ponto).
    private var names: some View {
        ViewThatFits(in: .horizontal) {
            nameRow(recText: true, official: officialName)
            nameRow(recText: true, official: nil)
            nameRow(recText: false, official: nil)
        }
        .frame(height: Self.buttonSize)
    }

    private func nameRow(recText: Bool, official: String?) -> some View {
        HStack(spacing: 6) {
            if recording {
                HStack(spacing: 3) {
                    Circle().fill(Color.red).frame(width: 8, height: 8)
                    if recText { Text(verbatim: "REC").font(.caption.weight(.bold)) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Gravando no Mac")
            }
            // O nome já é o rótulo da imagem para o VoiceOver.
            HStack(spacing: 5) {
                if let icon = part.icon { Image(systemName: icon).font(.system(size: 12)) }
                Text(title)
                    .font(AppFont.heading)
                    .lineLimit(1)
            }
            .accessibilityHidden(true)
            .opacity(showsName ? 1 : 0)
            if let official {
                Text(official)
                    .lineLimit(1)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                    .accessibilityLabel("Câmera \(official)")
                    .opacity(showsName ? 1 : 0)
            }
        }
    }

    @ViewBuilder
    private func button(_ action: TileAction) -> some View {
        switch action {
        case .ptz:
            iconButton("arrow.up.and.down.and.arrow.left.and.right", active: ptzActive,
                       help: ptzActive ? String(localized: "Fechar os controles de PTZ desta câmera") : String(localized: "Abrir os controles de PTZ desta câmera"),
                       name: String(localized: "PTZ, \(title)"), action: onPTZ)
                .accessibilityAddTraits(ptzActive ? .isSelected : [])
        case .sound:
            if let audio {
                SpeakerButton(id: audio.id, setAudio: audio.set, follow: audio.follow)
                    .buttonStyle(TileButtonStyle())
                    .accessibilityLabel(soundOn ? String(localized: "Desligar o som, \(title)") : String(localized: "Ligar o som, \(title)"))
            }
        case .photo:
            iconButton("camera", help: String(localized: "Salvar foto"), name: String(localized: "Salvar foto, \(title)"), action: onPhoto)
        case .record:
            iconButton(recording ? "stop.circle.fill" : "record.circle", active: recording, tint: .red,
                       help: recording ? String(localized: "Parar gravação no Mac") : String(localized: "Gravar no Mac"),
                       name: recording ? String(localized: "Parar gravação no Mac, \(title)") : String(localized: "Gravar no Mac, \(title)"),
                       action: onRecord)
        case .open:
            if let onOpen {
                iconButton("arrow.up.left.and.arrow.down.right",
                           help: String(localized: "Abrir em tela única (também com duplo clique)"),
                           name: String(localized: "Abrir em tela única, \(title)"), action: onOpen)
            }
        }
    }

    private func iconButton(_ icon: String, active: Bool = false, tint: Color = Theme.accentFill, help: String,
                            name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon) }
            .buttonStyle(TileButtonStyle(active: active, tint: tint))
            .help(help)
            .accessibilityLabel(name)
    }
}

/// Botão de ícone sobre o vídeo: 28 pt, clareia com o mouse e fica colorido quando ligado.
private struct TileButtonStyle: ButtonStyle {
    var active = false
    var tint: Color = Theme.accentFill

    func makeBody(configuration: Configuration) -> some View {
        TileButtonBody(configuration: configuration, active: active, tint: tint)
    }
}

private struct TileButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let active: Bool
    let tint: Color
    @StateObject private var hover = HoverFlag()

    var body: some View {
        configuration.label
            .font(AppFont.heading)
            .frame(width: TileCaption.buttonSize, height: TileCaption.buttonSize)
            .background(RoundedRectangle(cornerRadius: Radius.small)
                .fill(active ? tint : Color.white.opacity(hover.on ? 0.18 : 0)))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
            .onHover { hover.on = $0 }
    }
}
