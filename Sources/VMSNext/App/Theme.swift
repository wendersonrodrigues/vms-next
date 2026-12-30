import AppKit
import SwiftUI

/// Cores do app. No modo escuro: fundo quase preto azulado, cards em grafite com borda sutil e destaque
/// azul-violeta, combinando com os ícones. No modo claro, tons equivalentes mais claros; as cores usadas em texto
/// são mais escuras no claro para passar de 4,5:1 de contraste (WCAG). Com "Aumentar contraste" ligado no macOS,
/// bordas e textos coloridos ficam mais fortes.
enum Theme {
    private static func dynamic(dark: NSColor, light: NSColor,
                                darkHighContrast: NSColor? = nil, lightHighContrast: NSColor? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.darkAqua, .aqua, .accessibilityHighContrastDarkAqua,
                                               .accessibilityHighContrastAqua]) {
            case .accessibilityHighContrastDarkAqua: return darkHighContrast ?? dark
            case .accessibilityHighContrastAqua: return lightHighContrast ?? light
            case .darkAqua: return dark
            default: return light
            }
        })
    }

    private static func hex(_ value: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
    }

    /// Fundo da janela.
    static let background = dynamic(dark: hex(0x0A0B10), light: hex(0xF2F3F7))
    /// Lista de câmeras e painéis laterais.
    static let sidebar = dynamic(dark: hex(0x0F1117), light: hex(0xE9EBF1))
    /// Cards e barras.
    static let surface = dynamic(dark: hex(0x15171F), light: hex(0xFFFFFF))
    /// Cards dentro de cards, botões e o painel de PTZ.
    static let surfaceHigh = dynamic(dark: hex(0x1D202A), light: hex(0xF6F7FA))
    /// Atrás dos vídeos: o grafite dos cards, no lugar do preto puro. Escuro também no tema claro, porque os textos
    /// e botões por cima da imagem são brancos.
    static let stageColor = hex(0x15171F)
    static let stage = Color(nsColor: stageColor)
    /// Entre os quadros da coluna.
    static let stageGap = Color(nsColor: hex(0x0A0B10))
    /// Em volta dos vídeos ao vivo: a cor da lista ao lado, a mesma nos quadros, entre eles e onde não há câmera.
    static let canvas = sidebar
    /// Texto do banner do Início no tema claro.
    static let bannerInk = Color(nsColor: hex(0x151A33))
    /// Borda sutil dos cards (bem marcada com "Aumentar contraste").
    static let stroke = dynamic(dark: NSColor.white.withAlphaComponent(0.07), light: NSColor.black.withAlphaComponent(0.08),
                                darkHighContrast: NSColor.white.withAlphaComponent(0.5),
                                lightHighContrast: NSColor.black.withAlphaComponent(0.5))
    /// Destaque (botões, seleção, interruptores, links). É o único destaque do app: não usar `Color.accentColor`,
    /// que segue a cor escolhida no macOS. Claro #3550D8 (5,8:1 no fundo claro); escuro #6886FF (4,7:1 nos botões).
    static let accent = dynamic(dark: hex(0x6886FF), light: hex(0x3550D8),
                                darkHighContrast: hex(0x8FA6FF), lightHighContrast: hex(0x2A40B0))
    /// Só como fundo de texto ou ícone branco. No escuro é mais fechado que o `accent`: #4766EC (4,8:1).
    static let accentFill = dynamic(dark: hex(0x4766EC), light: hex(0x3550D8),
                                    darkHighContrast: hex(0x3F5EE0), lightHighContrast: hex(0x2A40B0))
    /// Caixa de digitar: afundada e com borda que se vê nos dois temas.
    static let fieldFill = dynamic(dark: hex(0x0A0B10), light: hex(0xFFFFFF))
    static let fieldStroke = dynamic(dark: NSColor.white.withAlphaComponent(0.18), light: NSColor.black.withAlphaComponent(0.2),
                                     darkHighContrast: NSColor.white.withAlphaComponent(0.6),
                                     lightHighContrast: NSColor.black.withAlphaComponent(0.6))
    /// Botões e seletores.
    static let control = dynamic(dark: hex(0x22252E), light: hex(0xEEF0F5))
    /// O escolhido (tela aberta, linha da lista, opção do seletor, botão ligado): fundo, borda e texto.
    static let selection = dynamic(dark: hex(0x1D2A55), light: hex(0xDBE2FF))
    static let selectionLine = dynamic(dark: hex(0x5B7CFF, 0.5), light: hex(0x3550D8, 0.4),
                                       darkHighContrast: hex(0x8FA6FF), lightHighContrast: hex(0x2A40B0))
    static let onSelection = dynamic(dark: hex(0xFFFFFF), light: hex(0x1B2C86))
    /// Apagar e formatar, em texto.
    static let danger = dynamic(dark: hex(0xFF6259), light: hex(0xC9302A),
                                darkHighContrast: hex(0xFF8A83), lightHighContrast: hex(0xA02019))
    static let accentEnd = dynamic(dark: hex(0xA35BFF), light: hex(0x7A3FD6))
    /// O que já tocou na barra de tempo do vídeo; fica sobre a imagem, igual nos dois temas.
    static let played = Color(nsColor: hex(0xFF263B))
    /// Avisos e erros em texto. O laranja do sistema dá só 2,2:1 no fundo claro; aqui #AD4E00 (5,4:1).
    static let warning = dynamic(dark: hex(0xFF9F0A), light: hex(0xAD4E00),
                                 darkHighContrast: hex(0xFFB340), lightHighContrast: hex(0x8F4000))
    /// "Deu certo" em texto. O verde do sistema dá 2,2:1 no fundo claro; aqui #1D7932 (5,5:1).
    static let success = dynamic(dark: hex(0x30D158), light: hex(0x1D7932),
                                 darkHighContrast: hex(0x5BE37D), lightHighContrast: hex(0x155F27))
    static let accentGradient = LinearGradient(colors: [accentFill, accentEnd], startPoint: .topLeading, endPoint: .bottomTrailing)

    /// Fundo de card: grafite com um leve brilho no alto, como nos painéis de referência.
    static var cardFill: some ShapeStyle {
        LinearGradient(colors: [surfaceHigh, surface], startPoint: .top, endPoint: .bottom)
    }
}

/// Letras do app. Um tamanho só para textos, listas, campos e botões; o que muda é o peso. Os textos de apoio usam
/// `.caption` (10) e os títulos de tela, `title`.
enum AppFont {
    static let size: CGFloat = 12
    static let body = Font.system(size: size)
    /// Nome de seção, de card e de janelinha.
    static let heading = Font.system(size: size, weight: .semibold)
    static let title = Font.system(size: 15, weight: .semibold)
}

/// Linha dos menus laterais (Configurações, Preferências e lista de câmeras): ícone fino, folga e nome.
enum MenuMetrics {
    static let icon: CGFloat = 14
    /// Largura fixa: os nomes começam alinhados, qualquer que seja o desenho do ícone.
    static let iconWidth: CGFloat = 18
    static let gap: CGFloat = 10
    /// O sistema soma 4 pt em cima e embaixo de cada linha.
    static let row: CGFloat = 24
}

/// Conteúdo de uma linha de menu lateral.
struct MenuRow: View {
    let title: String
    let icon: String

    var body: some View {
        HStack(spacing: MenuMetrics.gap) {
            MenuIcon(name: icon)
            Text(title).font(AppFont.body).lineLimit(1)
        }
        .frame(height: MenuMetrics.row)
    }
}

/// Ícone dos menus laterais, com o traço fino. "video" é a câmera do app.
struct MenuIcon: View {
    let name: String

    var body: some View {
        Group {
            if name == "video" {
                CameraGlyph(size: MenuMetrics.icon)
            } else {
                Image(systemName: name).font(.system(size: MenuMetrics.icon, weight: .light))
            }
        }
        .foregroundStyle(.secondary)
        .frame(width: MenuMetrics.iconWidth)
        .accessibilityHidden(true)
    }
}

/// Escala de margens do app (passos de 4 pt, como no macOS). Use só estes valores em `.padding`.
enum Space {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
    static let xxxl: CGFloat = 32
}

/// Arredondamentos do app: controles pequenos, botões e miniaturas, cards e banner.
enum Radius {
    static let small: CGFloat = 6
    static let control: CGFloat = 10
    static let card: CGFloat = 16
    static let large: CGFloat = 22
}

extension View {
    /// Card padrão do app (cantos arredondados, fundo grafite e borda sutil).
    func themedCard(radius: CGFloat = Radius.card) -> some View {
        background(RoundedRectangle(cornerRadius: radius).fill(Theme.cardFill))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Theme.stroke))
    }
}

// MARK: - Reação ao mouse

final class HoverFlag: ObservableObject {
    @Published var on = false
}

/// Botão que reage ao mouse: ganha um fundo leve e cresce um pouco; ao clicar, encolhe.
struct HoverButtonStyle: ButtonStyle {
    var radius: CGFloat = Radius.control
    /// Falso nas imagens: só crescem, sem o fundo.
    var fills = true

    func makeBody(configuration: Configuration) -> some View {
        HoverBody(label: configuration.label, pressed: configuration.isPressed, radius: radius, fills: fills)
    }
}

private struct HoverBody<Label: View>: View {
    let label: Label
    let pressed: Bool
    let radius: CGFloat
    var fills = true
    @StateObject private var hover = HoverFlag()
    @Environment(\.isEnabled) private var enabled
    /// "Reduzir movimento" do macOS: sem crescer e sem animação; só o fundo leve.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = hover.on && enabled
        label
            .background(RoundedRectangle(cornerRadius: radius).fill(Color.primary.opacity(active && fills ? 0.08 : 0)))
            .scaleEffect(reduceMotion ? 1 : (pressed ? 0.95 : (active ? 1.04 : 1)))
            .opacity(enabled ? 1 : 0.4)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: active)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: pressed)
            .onHover { hover.on = $0 }
            .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == HoverButtonStyle {
    static var hover: HoverButtonStyle { HoverButtonStyle() }
    /// Miniaturas: só o zoom.
    static var hoverZoom: HoverButtonStyle { HoverButtonStyle(fills: false) }
}

/// Botão das barras de baixo (ao vivo e gravações): ícone, texto opcional e destaque quando ligado.
struct BarButton: View {
    let icon: String
    var title: String?
    var active = false
    /// Cor cheia quando ligado; nil = o azul de "escolhido".
    var tint: Color?
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            BarButtonLabel(icon: icon, title: title, active: active, tint: tint)
        }
        .buttonStyle(HoverButtonStyle(radius: ControlMetrics.radius))
        .help(help)
        // VoiceOver: o texto do botão ou, nos só de ícone, a dica; e se está ligado.
        .accessibilityLabel(title ?? help)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Botão só de ícone das barras de baixo, para os que não são `BarButton` (som e Falar).
struct BarIconStyle: ButtonStyle {
    /// Cor do ícone; nil = a dos outros botões.
    var tint: Color?
    var fill: Color?

    func makeBody(configuration: Configuration) -> some View {
        HoverBody(label: configuration.label
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(tint ?? Color.primary.opacity(0.85))
                    .modifier(BarBox(padding: Space.s, fill: fill ?? Theme.control)),
                  pressed: configuration.isPressed, radius: ControlMetrics.radius)
    }
}

/// Moldura dos botões das barras de baixo.
private struct BarBox: ViewModifier {
    let padding: CGFloat
    let fill: Color
    var line = Theme.stroke

    func body(content: Content) -> some View {
        // Largura mínima: os só de ícone ficam do mesmo tamanho.
        content
            .frame(minWidth: 22)
            .padding(.horizontal, padding)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: ControlMetrics.radius).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: ControlMetrics.radius).strokeBorder(line))
    }
}

/// Desenho de um botão das barras de baixo (também nos menus delas).
struct BarButtonLabel: View {
    var icon: String?
    var title: String?
    var active = false
    /// Cor cheia quando ligado; nil = o azul de "escolhido".
    var tint: Color?

    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.system(size: 15, weight: .medium)) }
            if let title { Text(title).font(AppFont.body.weight(.medium)) }
        }
        .foregroundStyle(!active ? Color.primary.opacity(0.85) : tint == nil ? Theme.onSelection : .white)
        .modifier(BarBox(padding: title == nil ? Space.s : Space.m, fill: active ? tint ?? Theme.selection : Theme.control,
                         line: active && tint == nil ? Theme.selectionLine : Theme.stroke))
    }
}

/// Logo do app (Resources/Icons/logo.png, o mesmo desenho do ícone do Dock): um só para o modo claro e o escuro.
struct AppLogo: View {
    var size: CGFloat

    private static let image: NSImage? = Bundle.main.resourceURL
        .flatMap { NSImage(contentsOf: $0.appendingPathComponent("Icons/logo.png")) }

    var body: some View {
        Image(nsImage: Self.image ?? NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Câmera do app (o mesmo desenho do ícone da barra de menus, Resources/Icons/menubar_normal.png), no lugar do
/// símbolo "video". É "template": segue a cor do texto, inclusive o branco da linha selecionada.
struct CameraGlyph: View {
    var size: CGFloat = 16

    private static let image: NSImage? = {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("Icons/menubar_normal.png"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = true
        return image
    }()

    var body: some View {
        if let image = Self.image {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "video")
        }
    }
}
