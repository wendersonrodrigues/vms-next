import Combine
import SwiftUI

/// Se os modelos cabem no alto e o que aparece ao lado deles. Só publica quando a resposta muda.
/// Com os modelos abertos nada muda: trocar de modelo faria páginas ou o menu empurrarem o botão sob o mouse.
@MainActor
final class MosaicFit: ObservableObject {
    @Published private(set) var narrow = false
    @Published private(set) var hasPages = false
    /// Há câmeras arrumadas à mão neste modelo.
    @Published private(set) var hasOrder = false
    let drawer: DrawerState
    /// 0 = ainda não medido.
    private var width: CGFloat = 0
    private var templates = 0
    private var pages = 1
    private var order = false
    private var held = false
    private var watch: AnyCancellable?

    init(drawer: DrawerState? = nil) {
        self.drawer = drawer ?? DrawerState()
        watch = self.drawer.$open.sink { [weak self] open in
            self?.held = open
            self?.publish()
        }
    }

    func measure(width: CGFloat? = nil, templates: Int? = nil, pages: Int? = nil, order: Bool? = nil) {
        self.width = width ?? self.width
        self.templates = templates ?? self.templates
        self.pages = pages ?? self.pages
        self.order = order ?? self.order
        publish()
    }

    private func publish() {
        guard !held else { return }
        let value = width > 0 && MosaicRules.isNarrow(width: width, templates: templates, pages: pages)
        if value != narrow { narrow = value }
        if (pages > 1) != hasPages { hasPages = pages > 1 }
        if order != hasOrder { hasOrder = order }
    }
}

/// Alto da janela no mosaico: modelos de tela, páginas, ordem da lista, rodízio e modo coluna. Na janela estreita
/// as páginas vêm antes do menu de modelos.
/// Cada item observa o que usa numa `View` própria, porque o `ToolbarContent` nem sempre se atualiza sozinho.
struct MosaicToolbar: ToolbarContent {
    @ObservedObject var ui: ContentUIState
    let pageCount: Int
    let context: String
    let narrow: Bool
    let drawer: DrawerState
    let hasPages: Bool
    /// Há câmeras arrumadas à mão neste modelo.
    let hasOrder: Bool

    var body: some ToolbarContent {
        // Itens separados: se faltar espaço, o sistema não esconde tudo de uma vez.
        if narrow {
            if hasPages { BarItem { MosaicPages(ui: ui, pageCount: pageCount) } }
            BarItem { TemplateMenu(ui: ui) }
        } else {
            // O que entra e sai fica à direita dos modelos, que reservam a largura aberta.
            BarItem { TemplateButtons(ui: ui, drawer: drawer) }
            if hasPages { BarItem { MosaicPages(ui: ui, pageCount: pageCount) } }
            if hasOrder { BarItem { MosaicOrderButton(ui: ui, context: context) } }
        }
        BarItem { RotationButton(ui: ui) }
        if narrow {
            BarItem { MosaicMoreMenu(ui: ui, context: context, hasOrder: hasOrder) }
        } else {
            BarItem { RotationSettingsButton(ui: ui) }
            BarItem { CompactModeButton() }
        }
    }
}

/// ‹ 1 de 3 ›
private struct MosaicPages: View {
    @ObservedObject var ui: ContentUIState
    let pageCount: Int

    var body: some View {
        // Com os modelos abertos o item espera para sair: aqui a contagem já pode ser 1.
        let page = max(0, min(ui.page, pageCount - 1))
        ControlGroupBox(label: String(localized: "Páginas")) {
            Button { ui.page = max(0, ui.page - 1) } label: {
                Label("Página anterior", systemImage: "chevron.left")
            }
            .disabled(ui.page == 0)
            .help("Página anterior (⌥⌘←)")
            Text("\(page + 1) de \(pageCount)")
                .font(ControlMetrics.font(.regular))
                .monospacedDigit()
                .accessibilityLabel(Text("Página \(page + 1) de \(pageCount)"))
            Button { ui.page = min(pageCount - 1, ui.page + 1) } label: {
                Label("Próxima página", systemImage: "chevron.right")
            }
            .disabled(ui.page >= pageCount - 1)
            .help("Próxima página (⌥⌘→)")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(SegmentStyle(idle: .primary, padding: Space.s))
    }
}

/// Desfaz as câmeras arrastadas no modelo escolhido.
@MainActor
private func resetOrder(templateID: String, context: String) {
    let layouts = ViewLayoutStore.shared
    if let template = layouts.template(templateID) { layouts.reset(template: template, context: context) }
}

private struct MosaicOrderButton: View {
    @ObservedObject var ui: ContentUIState
    let context: String

    var body: some View {
        Button { resetOrder(templateID: ui.templateID, context: context) } label: {
            Label("Voltar à ordem da lista", systemImage: "arrow.uturn.backward").labelStyle(.iconOnly)
        }
        .help("Voltar à ordem da lista: desfaz as câmeras arrastadas neste modelo")
    }
}

/// Modelos de tela recolhidos no escolhido.
private struct TemplateButtons: View {
    @ObservedObject var ui: ContentUIState
    let drawer: DrawerState
    @ObservedObject private var layouts = ViewLayoutStore.shared

    var body: some View {
        TemplateDrawer(drawer: drawer, selection: $ui.templateID, custom: layouts.custom,
                       onEdit: { ui.editingTemplate = true })
            .onChange(of: ui.editingTemplate) { if ui.editingTemplate { drawer.dismiss() } }
    }
}

/// Janela estreita: os mesmos modelos num menu.
private struct TemplateMenu: View {
    @ObservedObject var ui: ContentUIState
    @ObservedObject private var layouts = ViewLayoutStore.shared

    var body: some View {
        let template = layouts.template(ui.templateID)
        Menu {
            Picker("Modelo de tela", selection: $ui.templateID) {
                Text("Auto").tag(ViewTemplate.autoID)
                ForEach(ViewTemplate.builtIns + layouts.custom) { Text($0.title).tag($0.id) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("Criar ou editar um modelo…") { ui.editingTemplate = true }
        } label: {
            Label {
                Text(template?.title ?? String(localized: "Auto"))
            } icon: {
                icon(template)
            }
            .labelStyle(.titleAndIcon)
        }
        .fixedSize()
        .help("Modelo de tela")
    }

    /// Rótulo de menu só desenha imagem e texto: a miniatura vira uma imagem que segue a cor do tema.
    private func icon(_ template: ViewTemplate?) -> Image {
        let renderer = ImageRenderer(content: TemplateThumbnail(template: template))
        renderer.scale = 2
        guard let image = renderer.nsImage else { return Image(systemName: "rectangle.split.2x2") }
        image.isTemplate = true
        return Image(nsImage: image)
    }
}

/// Rodízio/Parar; sem telas escolhidas, abre o editor.
private struct RotationButton: View {
    @ObservedObject var ui: ContentUIState
    @ObservedObject private var rotation = RotationStore.shared

    var body: some View {
        let running = rotation.running
        Button {
            if rotation.steps.isEmpty { ui.editingRotation = true } else { rotation.toggle() }
        } label: {
            Label(running ? String(localized: "Parar o rodízio") : String(localized: "Rodízio"),
                  systemImage: running ? "stop.fill" : "arrow.triangle.2.circlepath")
                .labelStyle(.iconOnly)
        }
        .buttonStyle(AppButtonStyle(on: running))
        .help(running ? String(localized: "Parar o rodízio") : String(localized: "Rodízio: passa sozinho pelas telas escolhidas · ⌥⌘R"))
        .accessibilityAddTraits(running ? .isSelected : [])
    }
}

private struct RotationSettingsButton: View {
    @ObservedObject var ui: ContentUIState

    var body: some View {
        Button { ui.editingRotation = true } label: {
            Label("Ajustar o rodízio", systemImage: "slider.horizontal.3").labelStyle(.iconOnly)
        }
        .help("Escolher as telas e o tempo do rodízio")
    }
}

private struct CompactModeButton: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Button { enterCompactMode(openWindow: openWindow, dismissWindow: dismissWindow) } label: {
            Label("Modo coluna", systemImage: "rectangle.portrait.righthalf.inset.filled").labelStyle(.iconOnly)
        }
        .help("Modo coluna: as câmeras empilhadas numa coluna à direita da tela, por cima dos outros apps (⌥⌘K)")
    }
}

/// Janela estreita: o que não é essencial no alto.
private struct MosaicMoreMenu: View {
    @ObservedObject var ui: ContentUIState
    let context: String
    let hasOrder: Bool
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Menu {
            if hasOrder {
                Button("Voltar à ordem da lista") { resetOrder(templateID: ui.templateID, context: context) }
            }
            Button("Ajustar o rodízio…") { ui.editingRotation = true }
            Button("Modo coluna") { enterCompactMode(openWindow: openWindow, dismissWindow: dismissWindow) }
        } label: {
            Label("Mais opções", systemImage: "ellipsis").labelStyle(.iconOnly).frame(height: 16)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Mais opções")
    }
}
