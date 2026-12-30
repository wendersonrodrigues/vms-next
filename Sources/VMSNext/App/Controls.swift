import SwiftUI

// Botões, seletores e linhas escolhidas do app, com as medidas do protótipo aprovado.

extension View {
    /// Veste botões e menus com o desenho do app. Folhas, janelinhas e janelas novas não herdam: repetir nelas.
    func appControls() -> some View {
        font(AppFont.body)
            .buttonStyle(.app)
            .menuStyle(.button)
            .tint(Theme.accent)
    }

    /// O mesmo nas janelinhas (sheet), com o fundo do app no lugar do cinza do sistema, que puxa a cor da mesa.
    func sheetControls() -> some View {
        appControls()
            .scrollContentBackground(.hidden)
            .presentationBackground(Theme.surface)
    }

    /// Linha escolhida de uma lista em azul, por cima do cinza do sistema.
    func rowSelection(_ selected: Bool) -> some View {
        foregroundStyle(selected ? Theme.onSelection : Color.primary)
            // Com o foco na lista o sistema clareia os textos secundários, contando com o azul forte dele.
            .environment(\.backgroundProminence, .standard)
            .listRowBackground(RowSelection(selected: selected))
    }
}

private struct RowSelection: View {
    let selected: Bool

    var body: some View {
        if selected {
            RoundedRectangle(cornerRadius: ControlMetrics.segmentsRadius)
                .fill(Theme.selection)
                .overlay(RoundedRectangle(cornerRadius: ControlMetrics.segmentsRadius).strokeBorder(Theme.selectionLine))
                // A mesma folga da seleção do sistema, que fica por baixo.
                .padding(.horizontal, 10)
        }
    }
}

enum ControlMetrics {
    static let radius: CGFloat = 7
    static let segmentsRadius: CGFloat = 8

    static func isSmall(_ size: ControlSize) -> Bool { size == .small || size == .mini }
    static func height(_ size: ControlSize) -> CGFloat { isSmall(size) ? 26 : size == .large ? 32 : 30 }
    static func font(_: ControlSize) -> Font { AppFont.body.weight(.medium) }
}

// MARK: - Botão

/// Botão do app. O padrão da janela (Return) sai cheio, e o de apagar, em vermelho.
struct AppButtonStyle: ButtonStyle {
    /// Ligado, nos botões de liga e desliga.
    var on = false
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        AppButtonBody(configuration: configuration, on: on, prominent: prominent)
    }
}

extension ButtonStyle where Self == AppButtonStyle {
    static var app: AppButtonStyle { AppButtonStyle() }
    static var appProminent: AppButtonStyle { AppButtonStyle(prominent: true) }
}

private struct AppButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let on: Bool
    let prominent: Bool
    @StateObject private var hover = HoverFlag()
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    @Environment(\.keyboardShortcut) private var shortcut

    var body: some View {
        let destructive = configuration.role == .destructive
        let full = prominent || shortcut == .defaultAction
        let shape = RoundedRectangle(cornerRadius: ControlMetrics.radius)
        configuration.label
            .font(ControlMetrics.font(size))
            .foregroundStyle(full ? Color.white : on ? Theme.onSelection : destructive ? Theme.danger : Color.primary)
            .padding(.horizontal, ControlMetrics.isSmall(size) ? 9 : 11)
            .padding(.vertical, Space.xs)
            .frame(minHeight: ControlMetrics.height(size))
            .background(shape.fill(full ? (destructive ? Theme.danger : Theme.accentFill) : on ? Theme.selection : Theme.control))
            .overlay(shape.fill(Color.primary.opacity(configuration.isPressed ? 0.14 : hover.on && enabled ? 0.08 : 0)))
            .overlay(shape.strokeBorder(full ? .clear : on ? Theme.selectionLine : Theme.stroke))
            .opacity(enabled ? 1 : 0.4)
            .contentShape(shape)
            .onHover { hover.on = $0 }
    }
}

/// Botão de liga e desliga: azul quando ligado.
struct AppToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: { configuration.label }
            .buttonStyle(AppButtonStyle(on: configuration.isOn))
            .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

extension ToggleStyle where Self == AppToggleStyle {
    static var app: AppToggleStyle { AppToggleStyle() }
}

/// Número ao lado do texto de um botão ("Arquivos 58").
struct CountBadge: View {
    let count: Int
    /// Lugar reservado para este número de algarismos: o botão não muda de largura quando o número muda.
    var minDigits = 1

    var body: some View {
        ZStack {
            Text(verbatim: String(repeating: "0", count: minDigits))
                .hidden()
                .accessibilityHidden(true)
            Text(verbatim: "\(count)")
        }
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .opacity(0.75)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.1)))
    }
}

// MARK: - Seletor

struct Segment<Value: Hashable> {
    let value: Value
    let title: String
    var icon: String?
    /// Dica com o mouse em cima; sem ela, a dica é a do seletor.
    var help: String?

    init(_ value: Value, _ title: String, icon: String? = nil, help: String? = nil) {
        self.value = value
        self.title = title
        self.icon = icon
        self.help = help
    }
}

/// Moldura de botões que andam juntos: seletor, data, páginas.
struct ControlGroupBox<Content: View>: View {
    /// Só para o VoiceOver. Sem um grupo com nome, no alto da janela todos os botões sairiam com o rótulo do primeiro.
    let label: String
    var spacing: CGFloat = Space.xxs
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ControlMetrics.segmentsRadius)
        HStack(spacing: spacing, content: content)
            .padding(Space.xxs)
            .background(shape.fill(Theme.control))
            .overlay(shape.strokeBorder(Theme.stroke))
            .fixedSize()
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
    }
}

/// Opções lado a lado, com a escolhida em azul. Valor fora da lista: nenhuma acesa.
struct Segments<Value: Hashable>: View {
    /// Só para o VoiceOver.
    let label: String
    @Binding var selection: Value
    let options: [Segment<Value>]
    /// Só a escolhida mostra o nome; as outras ficam no ícone (todas precisam ter um).
    let collapses: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ label: String, selection: Binding<Value>, collapses: Bool = false, _ options: [Segment<Value>]) {
        self.label = label
        self.collapses = collapses
        _selection = selection
        self.options = options
    }

    var body: some View {
        ControlGroupBox(label: label) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button { selection = option.value } label: {
                    HStack(spacing: 6) {
                        if let icon = option.icon { Image(systemName: icon).accessibilityHidden(true) }
                        if selected || !collapses {
                            Text(option.title).lineLimit(1).fixedSize().transition(.opacity)
                        }
                    }
                }
                .buttonStyle(SegmentStyle(selected: selected))
                .modifier(SegmentHelp(text: option.help))
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .animation(collapses && !reduceMotion ? .easeOut(duration: 0.18) : nil, value: selection)
    }
}

/// Sem dica própria, não põe nenhuma: uma vazia esconderia a do seletor.
private struct SegmentHelp: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text { content.help(text) } else { content }
    }
}

/// Botão dentro de um `ControlGroupBox`.
struct SegmentStyle: ButtonStyle {
    var selected = false
    /// Cor do texto quando não é o escolhido.
    var idle = Color.secondary
    var padding: CGFloat?

    func makeBody(configuration: Configuration) -> some View {
        SegmentBody(configuration: configuration, selected: selected, idle: idle, padding: padding)
    }
}

private struct SegmentBody: View {
    let configuration: ButtonStyleConfiguration
    let selected: Bool
    let idle: Color
    let padding: CGFloat?
    @StateObject private var hover = HoverFlag()
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.small)
        configuration.label
            .font(ControlMetrics.font(size))
            .foregroundStyle(selected ? Theme.onSelection : hover.on && enabled ? Color.primary : idle)
            .padding(.horizontal, padding ?? (ControlMetrics.isSmall(size) ? Space.s : 10))
            .frame(height: ControlMetrics.height(size) - 2 * Space.xxs)
            .background(shape.fill(selected ? Theme.selection : Color.primary.opacity(hover.on && enabled ? 0.08 : 0)))
            .overlay(shape.strokeBorder(selected ? Theme.selectionLine : .clear))
            .opacity(enabled ? 1 : 0.4)
            .contentShape(shape)
            .onHover { hover.on = $0 }
    }
}
