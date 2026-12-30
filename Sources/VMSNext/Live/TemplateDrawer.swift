import SwiftUI

/// Abre e fecha dos modelos de tela: com o mouse há uma espera, para quem só passa por cima; com o teclado é na hora.
@MainActor
final class DrawerState: ObservableObject {
    /// Agenda uma ação e devolve como cancelá-la.
    typealias Schedule = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> (@MainActor () -> Void)

    static let clock: Schedule = { delay, action in
        let task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { action() }
        }
        return { task.cancel() }
    }

    static let plusID = "plus"

    @Published private(set) var open = false
    private let schedule: Schedule
    /// Abrir ou fechar esperando o mouse.
    private var cancelPointer: (@MainActor () -> Void)?
    /// Fechar depois da escolha: o mouse não adia.
    private var cancelChoice: (@MainActor () -> Void)?
    private var inside = false
    private var focused = false
    /// Acabou de escolher ou recolher: só reabre quando o mouse sair e voltar.
    private var blocked = false
    private var pinned = ""

    init(schedule: Schedule? = nil) {
        self.schedule = schedule ?? Self.clock
    }

    func hover(_ inside: Bool) {
        self.inside = inside
        cancelPointer?()
        cancelPointer = nil
        if inside {
            guard !open, !blocked else { return }
            cancelPointer = schedule(0.12) { [weak self] in self?.set(true) }
        } else {
            blocked = false
            guard open, !focused, cancelChoice == nil else { return }
            cancelPointer = schedule(0.35) { [weak self] in self?.set(false) }
        }
    }

    func focus(_ inside: Bool) {
        focused = inside
        if inside {
            reveal()
        } else if !self.inside {
            cancel()
            set(false)
        }
    }

    /// Clique no modelo fechado (quem usa toque não tem o mouse parado em cima).
    func reveal() {
        cancel()
        blocked = false
        set(true)
    }

    func chosen() {
        cancel()
        cancelChoice = schedule(0.25) { [weak self] in
            guard let self else { return }
            cancelChoice = nil
            blocked = inside
            set(false)
        }
    }

    /// Esc, ou outra coisa abriu por cima.
    func dismiss() {
        cancel()
        blocked = inside
        set(false)
    }

    /// O grupo saiu da barra (janela estreita, tela única).
    func reset() {
        cancel()
        inside = false
        focused = false
        blocked = false
        set(false)
    }

    /// O modelo que fica parado à direita: o escolhido na hora de abrir. Se ele mudasse de lugar no clique,
    /// o botão sairia de baixo do mouse.
    func pin(_ selected: String) -> String {
        if !open || pinned.isEmpty { pinned = selected }
        return pinned
    }

    /// Botões à vista, na ordem da tela.
    static func items(all: [String], pinned: String, selected: String, open: Bool) -> [String] {
        open ? all.filter { $0 != pinned } + [plusID, pinned] : [selected]
    }

    private func cancel() {
        cancelPointer?()
        cancelChoice?()
        cancelPointer = nil
        cancelChoice = nil
    }

    private func set(_ value: Bool) {
        if open != value { open = value }
    }
}

/// Item focado pelas setas.
private final class DrawerCursor: ObservableObject {
    @Published var id = ""
}

/// Só o modelo escolhido à vista; abre para a esquerda com todos. O item da barra reserva sempre a largura
/// aberta: mudando de tamanho, a barra do sistema anima pelo centro e os botões andam debaixo do mouse.
struct TemplateDrawer: View {
    @ObservedObject var drawer: DrawerState
    @Binding var selection: String
    let custom: [ViewTemplate]
    let onEdit: () -> Void
    @StateObject private var cursor = DrawerCursor()
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var templates: [ViewTemplate] { ViewTemplate.builtIns + custom }
    private var ids: [String] { [ViewTemplate.autoID] + templates.map(\.id) }
    /// Modelo apagado conta como Auto, como no mosaico.
    private var selected: String { ids.contains(selection) ? selection : ViewTemplate.autoID }

    private var items: [String] {
        DrawerState.items(all: ids, pinned: drawer.pin(selected), selected: selected, open: drawer.open)
    }

    /// Botões de 32 com a folga do estilo, o espaço entre eles e a moldura.
    private var openWidth: CGFloat {
        let count = CGFloat(ids.count + 1)
        return count * (32 + 2 * Space.xxs) + (count - 1) * Space.xxs + 2 * Space.xxs
    }

    var body: some View {
        group
            .onHover { drawer.hover($0) }
            // Só com a navegação por teclado do macOS, como os botões: o clique não dá foco e não prende o grupo aberto.
            .focusable(true, interactions: .activate)
            .focused($focused)
            .focusEffectDisabled()
            .onChange(of: focused) {
                cursor.id = selected
                drawer.focus(focused)
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .space, .return, .escape], action: key)
            .accessibilityRepresentation { spoken }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: drawer.open)
            // A parte vazia não tem fundo nem clique.
            .frame(width: openWidth, alignment: .trailing)
            .onDisappear { drawer.reset() }
    }

    var group: some View {
        ControlGroupBox(label: String(localized: "Modelo de tela")) {
            ForEach(items, id: \.self) { id in
                Group {
                    if id == DrawerState.plusID { plus } else { button(id) }
                }
                .overlay {
                    // Fechado, só há um botão: o anel fica nele mesmo que o modelo mude por fora.
                    if focused, cursor.id == id || !drawer.open {
                        RoundedRectangle(cornerRadius: Radius.small).strokeBorder(Theme.accent, lineWidth: 2)
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private var plus: some View {
        Button(action: onEdit) {
            Image(systemName: "plus").frame(width: 32)
        }
        .buttonStyle(SegmentStyle(padding: Space.xxs))
        .focusable(false)
        .help("Criar ou editar um modelo personalizado")
        .accessibilityLabel("Criar ou editar modelo de tela")
    }

    private func button(_ id: String) -> some View {
        let template = templates.first { $0.id == id }
        // Fechado não leva o fundo de escolhido: é o único à vista.
        let marked = drawer.open && selected == id
        return Button {
            if drawer.open { choose(id) } else { drawer.reveal() }
        } label: {
            TemplateThumbnail(template: template, selected: marked)
                .frame(width: 32)
        }
        .buttonStyle(SegmentStyle(selected: marked, idle: .primary, padding: Space.xxs))
        .focusable(false)
        .help(template?.title ?? String(localized: "Auto: todas as câmeras, no melhor tamanho"))
        .accessibilityLabel(template?.title ?? String(localized: "Auto"))
        .accessibilityAddTraits(selected == id ? .isSelected : [])
    }

    private func choose(_ id: String) {
        selection = id
        cursor.id = id
        drawer.chosen()
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
        if press.key == .escape {
            guard drawer.open else { return .ignored }
            drawer.dismiss()
            cursor.id = selected
            return .handled
        }
        guard drawer.open else {
            cursor.id = selected
            drawer.focus(true)
            return .handled
        }
        let items = items
        let index = items.firstIndex(of: cursor.id) ?? items.count - 1
        switch press.key {
        case .leftArrow: cursor.id = items[max(0, index - 1)]
        case .rightArrow: cursor.id = items[min(items.count - 1, index + 1)]
        default: if items[index] == DrawerState.plusID { onEdit() } else { choose(items[index]) }
        }
        return .handled
    }

    /// Para o VoiceOver, um seletor com todas as opções: não é preciso abrir nada.
    private var spoken: some View {
        HStack {
            Picker("Modelo de tela", selection: $selection) {
                Text("Auto").tag(ViewTemplate.autoID)
                ForEach(templates) { Text($0.title).tag($0.id) }
            }
            Button("Criar ou editar modelo de tela", action: onEdit)
        }
    }
}
