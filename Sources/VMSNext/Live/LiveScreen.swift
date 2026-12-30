import SwiftUI

/// Ao vivo: o mosaico ou, com uma câmera escolhida, a tela única.
struct LiveScreen: View {
    @ObservedObject var ui: ContentUIState
    let actions: CameraListActions
    @EnvironmentObject private var store: CameraStore
    @ObservedObject private var layouts = ViewLayoutStore.shared
    @StateObject private var fit = MosaicFit()
    /// Imagem em foco: F entra e sai da tela cheia, Esc volta ao mosaico (sem atrapalhar a lista e a busca).
    @FocusState private var imageFocused: Bool

    private var mosaic: MosaicContent { MosaicContent(ui: ui, store: store, layouts: layouts) }

    var body: some View {
        // Um contêiner só em volta do mosaico ou da tela única: o foco sobrevive à troca entre eles, e a
        // tela cheia não recria o vídeo.
        ZStack { screen }
            .focusable()
            .focusEffectDisabled()
            .focused($imageFocused)
            .simultaneousGesture(TapGesture().onEnded { imageFocused = true })
            .onKeyPress(characters: CharacterSet(charactersIn: "fF"), phases: .down) { press in
                guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
                ui.videoFullscreen.toggle()
                return .handled
            }
            // Em tela cheia o Esc é do botão escondido, abaixo.
            .onKeyPress(.escape) {
                guard MosaicRules.escape(fullscreen: ui.videoFullscreen, single: singleCamera != nil) == .backToGrid,
                      let camera = singleCamera else { return .ignored }
                ui.backToGrid(from: camera)
                return .handled
            }
            .background {
                if ui.videoFullscreen {
                    Button("Sair da tela cheia") { ui.videoFullscreen = false }
                        .keyboardShortcut(.cancelAction)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
            }
            .onChange(of: ui.videoFullscreen) { if ui.videoFullscreen { imageFocused = true } }
            // Sem câmeras a tela sai da árvore: a janela não fica presa em tela cheia.
            .onDisappear { ui.videoFullscreen = false }
            // O menu Mosaico usa para saber se há próxima página.
            .onChange(of: mosaic.pageCount, initial: true) { _, count in
                ui.pageCount = count
                fit.measure(pages: count)
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { fit.measure(width: $0) }
            // Auto + prontos + personalizados + o botão de criar, e o de voltar à ordem da lista quando aparece.
            .onChange(of: ViewTemplate.builtIns.count + layouts.custom.count + (mosaic.arranged ? 3 : 2), initial: true) { _, count in
                fit.measure(templates: count)
            }
            .onChange(of: mosaic.arranged, initial: true) { _, arranged in fit.measure(order: arranged) }
    }

    /// Câmera em tela única; nil no mosaico.
    private var singleCamera: Camera? { store.camera(for: ui.selection) }

    @ViewBuilder
    private var screen: some View {
        if let camera = singleCamera {
            single(camera, part: ui.selection?.part ?? .full)
        } else {
            let mosaic = self.mosaic
            MosaicGrid(ui: ui, actions: actions, onOpen: { imageFocused = true })
                .navigationTitle(mosaic.title)
                .toolbar {
                    MosaicToolbar(ui: ui, pageCount: mosaic.pageCount, context: mosaic.context, narrow: fit.narrow,
                                  drawer: fit.drawer, hasPages: fit.hasPages, hasOrder: fit.hasOrder)
                }
        }
    }

    // MARK: - Tela única

    private func single(_ camera: Camera, part: SplitPart) -> some View {
        LiveSingleView(camera: camera, part: part, quality: $ui.singleQuality,
                       ptzActive: ui.showsPTZ(camera), fullscreen: ui.videoFullscreen,
                       onEdit: { ui.editing = camera },
                       onSettings: { actions.settings(.of(camera)) },
                       onToggleSplit: { actions.toggleSplit(camera) },
                       // Mesma câmera e lente: a seleção já é a das Gravações.
                       onRecordings: { ui.mode = .recordings },
                       onBack: { ui.backToGrid(from: camera) },
                       onPTZ: { ui.togglePTZ(camera) },
                       onFullscreen: { ui.videoFullscreen.toggle() },
                       onRename: part == .full ? nil : { actions.rename(camera, part) })
            // Sem a lente: trocar de lente não reconecta.
            .id("\(camera.id)-\(ui.singleQuality)-\(camera.hashValue)")
            .navigationTitle(camera.title(for: part))
            .toolbar {
                singleToolbar
            }
    }

    @ToolbarContentBuilder
    private var singleToolbar: some ToolbarContent {
        BarItem {
            Button {
                if let camera = store.camera(for: ui.selection) { ui.backToGrid(from: camera) }
            } label: {
                Image(systemName: "square.grid.2x2")
            }
            .help("Voltar ao mosaico")
            .accessibilityLabel("Voltar ao mosaico")
        }
    }
}

/// O que o mosaico mostra agora: uma fonte só para a barra, as páginas e os quadros.
@MainActor
struct MosaicContent {
    /// Quadros: câmeras divididas ocupam dois (cima e baixo) com o mesmo vídeo.
    let tiles: [GridTile]
    let title: String
    /// Cada mosaico (câmeras avulsas ou um NVR) guarda as próprias posições.
    let context: String
    /// Modelo de tela escolhido; nil = automático.
    let template: ViewTemplate?
    /// Há câmeras arrumadas à mão neste modelo.
    let arranged: Bool
    let pageCount: Int

    init(ui: ContentUIState, store: CameraStore, layouts: ViewLayoutStore) {
        // Canais do NVR selecionado ou, fora dele, só as câmeras avulsas.
        let cameras: [Camera]
        if case let .group(name) = ui.selection {
            cameras = store.channels(in: name)
            title = name
            context = "group:\(name)"
        } else {
            cameras = store.standaloneCameras
            title = String(localized: "Câmeras")
            context = "all"
        }
        tiles = cameras.flatMap { camera in
            (camera.split?.parts ?? [.full]).map { GridTile(camera: camera, part: $0) }
        }
        let template = layouts.template(ui.templateID)
        self.template = template
        let arranged = template.map { [context] in layouts.hasAssignments($0, context: context) } ?? false
        self.arranged = arranged
        pageCount = MosaicRules.pageCount(tiles: tiles.count, cells: template?.cells.count, arranged: arranged)
    }

    var orderedRefs: [TileRef] { tiles.map { TileRef(cameraID: $0.camera.id, part: $0.part) } }

    func tile(for ref: TileRef) -> GridTile? {
        tiles.first { $0.camera.id == ref.cameraID && $0.part == ref.part }
    }
}
