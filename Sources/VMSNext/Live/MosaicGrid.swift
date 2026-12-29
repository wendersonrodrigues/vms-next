import SwiftUI

/// Os quadros do mosaico, no Auto ou num modelo de tela, com arrastar e escolher câmera.
struct MosaicGrid: View {
    @ObservedObject var ui: ContentUIState
    let actions: CameraListActions
    /// Abriu uma câmera (duplo clique ou botão): o foco vai para a imagem.
    let onOpen: () -> Void
    @EnvironmentObject private var store: CameraStore
    @ObservedObject private var layouts = ViewLayoutStore.shared

    var body: some View {
        let mosaic = MosaicContent(ui: ui, store: store, layouts: layouts)
        Group {
            if let template = mosaic.template {
                templateGrid(template, mosaic: mosaic)
            } else {
                autoGrid(mosaic)
            }
        }
        .background(Theme.stageGap)
    }

    private func open(_ tile: GridTile) {
        ui.selection = tile.part == .full ? .camera(tile.camera.id) : .part(tile.camera.id, tile.part)
        onOpen()
    }

    private func tileView(_ tile: GridTile, single: Bool, extraMenu: AnyView? = nil) -> some View {
        let camera = tile.camera
        return CameraTile(camera: camera, quality: single ? .main : .sub, part: tile.part,
                          onEdit: { ui.editing = camera },
                          onSettings: { actions.settings(.of(camera)) },
                          onToggleSplit: { actions.toggleSplit(camera) },
                          onRename: tile.part == .full ? nil : { actions.rename(camera, tile.part) },
                          extraMenu: extraMenu,
                          onOpen: { open(tile) },
                          ptzActive: ui.showsPTZ(camera),
                          onTogglePTZ: { ui.togglePTZ(camera) })
            .id("\(camera.id)-\(tile.part)-\(single)-\(camera.hashValue)")
            .onTapGesture(count: 2) { open(tile) }
    }

    private func autoGrid(_ mosaic: MosaicContent) -> some View {
        let slice = mosaic.tiles
        return GeometryReader { proxy in
            let spacing: CGFloat = 2
            let shape = MosaicRules.autoShape(count: slice.count, size: proxy.size)
            let width = (proxy.size.width - spacing * CGFloat(shape.columns - 1)) / CGFloat(shape.columns)
            let height = (proxy.size.height - spacing * CGFloat(shape.rows - 1)) / CGFloat(shape.rows)
            let single = slice.count == 1

            VStack(spacing: spacing) {
                ForEach(0 ..< shape.rows, id: \.self) { row in
                    HStack(spacing: spacing) {
                        ForEach(0 ..< shape.columns, id: \.self) { column in
                            let index = row * shape.columns + column
                            if index < slice.count {
                                tileView(slice[index], single: single)
                                    .frame(width: width, height: height)
                            }
                        }
                    }
                    // A última linha pode ter menos câmeras: fica centralizada.
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// Modelo de tela: cada quadro na posição e tamanho do modelo. Arraste câmeras da lista (ou de
    /// outro quadro) para cima de um quadro para colocá-las ali.
    private func templateGrid(_ template: ViewTemplate, mosaic: MosaicContent) -> some View {
        let page = min(ui.page, mosaic.pageCount - 1)
        let refs = layouts.tiles(for: template, context: mosaic.context, ordered: mosaic.orderedRefs, page: page)
        let single = template.cells.count == 1
        return GeometryReader { proxy in
            let spacing: CGFloat = 2
            let cellWidth = (proxy.size.width - spacing * CGFloat(template.columns - 1)) / CGFloat(template.columns)
            let cellHeight = (proxy.size.height - spacing * CGFloat(template.rows - 1)) / CGFloat(template.rows)
            ZStack(alignment: .topLeading) {
                ForEach(template.cells.indices, id: \.self) { index in
                    let cell = template.cells[index]
                    cellView(index: index, ref: refs[index], template: template, single: single, page: page, mosaic: mosaic)
                        .frame(width: cellWidth * CGFloat(cell.w) + spacing * CGFloat(cell.w - 1),
                               height: cellHeight * CGFloat(cell.h) + spacing * CGFloat(cell.h - 1))
                        .offset(x: CGFloat(cell.x) * (cellWidth + spacing), y: CGFloat(cell.y) * (cellHeight + spacing))
                }
            }
        }
    }

    @ViewBuilder
    private func cellView(index: Int, ref: TileRef?, template: ViewTemplate, single: Bool, page: Int,
                          mosaic: MosaicContent) -> some View {
        let drop: ([String], CGPoint) -> Bool = { items, _ in
            guard let token = items.first, let dropped = TileRef(token: token), mosaic.tile(for: dropped) != nil else { return false }
            layouts.place(dropped, in: index, template: template, context: mosaic.context, ordered: mosaic.orderedRefs, page: page)
            return true
        }
        if let ref, let tile = mosaic.tile(for: ref) {
            tileView(tile, single: single, extraMenu: AnyView(Group {
                chooseMenu(index: index, template: template, page: page, mosaic: mosaic)
                Button("Tirar deste quadro") {
                    layouts.clear(cell: index, template: template, context: mosaic.context, ordered: mosaic.orderedRefs, page: page)
                }
            }))
            .draggable(ref.token)
            .dropDestination(for: String.self, action: drop)
        } else {
            ZStack {
                Theme.stage
                VStack(spacing: 8) {
                    Image(systemName: "plus.viewfinder").font(.title2)
                    Text("Arraste uma câmera da lista para cá").font(.caption)
                    Menu { chooseMenu(index: index, template: template, page: page, mosaic: mosaic) } label: {
                        MenuLabel(title: String(localized: "Escolher câmera"))
                    }
                    .menuIndicator(.hidden)
                        .fixedSize()
                }
                .foregroundStyle(.white.opacity(0.6))
            }
            .dropDestination(for: String.self, action: drop)
        }
    }

    /// Lista das câmeras do mosaico para pôr num quadro (alternativa ao arrastar).
    @ViewBuilder
    private func chooseMenu(index: Int, template: ViewTemplate, page: Int, mosaic: MosaicContent) -> some View {
        Menu("Mostrar neste quadro") {
            ForEach(mosaic.tiles, id: \.self) { tile in
                Button(tile.camera.title(for: tile.part)) {
                    layouts.place(TileRef(cameraID: tile.camera.id, part: tile.part), in: index, template: template,
                                  context: mosaic.context, ordered: mosaic.orderedRefs, page: page)
                }
            }
        }
    }
}
