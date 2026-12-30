import SwiftUI

/// O que a lista de câmeras pede para a janela principal fazer.
struct CameraListActions {
    let settings: (SettingsTarget) -> Void
    let toggleSplit: (Camera) -> Void
    let rename: (Camera, SplitPart) -> Void
    let importCameras: () -> Void
    let exportCameras: () -> Void
}

/// Lista de câmeras ao lado das telas: busca, câmeras, gravadores, PTZ e o pé "Equipamentos".
struct CameraListView: View {
    @EnvironmentObject private var store: CameraStore
    @ObservedObject var ui: ContentUIState
    let actions: CameraListActions
    @ObservedObject private var monitor = DeviceMonitor.shared
    @ObservedObject private var recorder = LocalRecorder.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searchFocused: Bool

    var body: some View {
        // No ao vivo, o PTZ da câmera escolhida no mosaico fica no pé da lista (a lista rola por cima).
        GeometryReader { proxy in
            VStack(spacing: 0) {
                searchBar
                cameraList
                // Até 60% da altura: com muitas câmeras, a lista continua rolando por cima do painel.
                sidebarPTZ(height: min(580, proxy.size.height * 0.6))
                Divider()
                DevicesFooter(monitor: monitor) { ui.mode = .devices }
            }
        }
        .background(Theme.sidebar)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: ui.mosaicPTZCamera)
        .alert(String(localized: "Remover “\(removingName)” da lista?"),
               isPresented: Binding(get: { ui.removing != nil }, set: { if !$0 { ui.removing = nil } }),
               presenting: ui.removing) { item in
            Button("Remover", role: .destructive) { remove(item) }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("As gravações e as configurações do equipamento não são apagadas.")
        }
    }

    // MARK: - Topo

    private var searchBar: some View {
        HStack(spacing: Space.s) {
            HStack(spacing: Space.s) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Buscar câmera", text: $ui.cameraQuery)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onExitCommand { ui.cameraQuery = "" }
            }
            .padding(.horizontal, Space.s)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: Radius.small).fill(Theme.surfaceHigh))
            .overlay(RoundedRectangle(cornerRadius: Radius.small)
                .stroke(searchFocused ? Theme.accent : Theme.stroke, lineWidth: searchFocused ? 2 : 1))
            addMenu
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
    }

    private var addMenu: some View {
        Menu {
            Button("Nova câmera…") { ui.editing = Camera(name: String(localized: "Nova câmera"), host: "192.168.0.") }
            Button("Procurar câmeras na rede…") { ui.mode = .devices }
            Divider()
            Button("Importar câmeras…", action: actions.importCameras)
            Button("Exportar câmeras…", action: actions.exportCameras)
                .disabled(store.cameras.isEmpty)
        } label: {
            Label("Adicionar", systemImage: "plus")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Adicionar câmeras, ou importar e exportar a lista para outro Mac")
    }

    // MARK: - Lista

    /// Ignora nil: a câmera aberta não muda quando a busca a tira da lista.
    private var selection: Binding<SidebarItem?> {
        Binding(get: { ui.selection }, set: { if let item = $0 { ui.selection = item } })
    }

    private var cameraList: some View {
        let searching = CameraListFilter.isActive(ui.cameraQuery)
        let cameras = CameraListFilter.nodes(store.standaloneCameras.map(cameraNode), matching: ui.cameraQuery)
        let recorders = CameraListFilter.nodes(store.groups.map(recorderNode), matching: ui.cameraQuery)
        return List(selection: selection) {
            if !searching {
                allRow.tag(SidebarItem.all).rowSelection(ui.selection == .all)
            }
            if !cameras.isEmpty {
                Section("Câmeras") {
                    ForEach(cameras) { node in nodeRow(node, searching: searching) }
                        // Com busca não reordena: os índices filtrados embaralhariam a lista.
                        .onMove(perform: searching ? nil : store.moveStandalone)
                }
            }
            if !recorders.isEmpty {
                Section("Gravadores") {
                    ForEach(recorders) { node in nodeRow(node, searching: searching) }
                        .onMove(perform: searching ? nil : store.moveGroups)
                }
            }
            if searching, cameras.isEmpty, recorders.isEmpty {
                Text("Nenhuma câmera com “\(ui.cameraQuery.trimmingCharacters(in: .whitespacesAndNewlines))”.")
                    .foregroundStyle(.secondary)
                    .selectionDisabled()
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.sidebar)
    }

    private var allRow: some View {
        HStack(spacing: Space.s) {
            HStack(spacing: MenuMetrics.gap) {
                MenuIcon(name: "square.grid.2x2")
                Text("Todas as câmeras").font(AppFont.body).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text("\(store.standaloneCameras.count)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(height: MenuMetrics.row)
        .accessibilityElement(children: .combine)
        .help("Mosaico de todas as câmeras avulsas. Arraste os itens abaixo para mudar a ordem.")
    }

    private func recorderNode(_ group: String) -> SidebarNode {
        SidebarNode(id: .group(group), title: group, icon: "server.rack",
                    children: store.channels(in: group).map(cameraNode))
    }

    /// Câmera na lista; dividida (split virtual), mostra as duas metades dentro dela.
    private func cameraNode(_ camera: Camera) -> SidebarNode {
        guard let split = camera.split else {
            return SidebarNode(id: .camera(camera.id), title: camera.name, icon: "video")
        }
        return SidebarNode(id: .camera(camera.id), title: camera.name, icon: "video", children: split.parts.map { part in
            SidebarNode(id: .part(camera.id, part), title: camera.title(for: part), icon: part.icon ?? "video")
        })
    }

    /// Arrastar as metades na lista: com duas, qualquer movimento troca a ordem.
    private func moveParts(of id: Camera.ID, from source: IndexSet, to destination: Int) {
        guard var camera = store.cameras.first(where: { $0.id == id }), var split = camera.split else { return }
        var parts = split.parts
        parts.move(fromOffsets: source, toOffset: destination)
        split.bottomFirst = parts.first == .bottom
        camera.split = split
        store.upsert(camera)
    }

    /// Linha da lista. NVRs e câmeras divididas abrem os itens de dentro; os canais de um NVR
    /// também podem ser reordenados arrastando.
    private func nodeRow(_ node: SidebarNode, searching: Bool) -> AnyView {
        var detail: String?
        if case let .group(name) = node.id {
            let count = store.channels(in: name).count
            detail = count == 1 ? String(localized: "1 canal") : String(localized: "\(count) canais")
        }
        let row = CameraRow(title: node.title, icon: node.icon, detail: detail, status: status(of: node.id),
                            onSettings: settingsAction(for: node.id), hidesButtons: node.children != nil) {
            menu(for: node.id)
        }
        .tag(node.id)
        .rowSelection(ui.selection == node.id)
        .contextMenu { menu(for: node.id) }
        guard let children = node.children else {
            // Câmeras e metades podem ser arrastadas para um quadro do modelo de tela.
            switch node.id {
            case let .camera(id): return AnyView(row.draggable(TileRef(cameraID: id, part: .full).token))
            case let .part(id, part): return AnyView(row.draggable(TileRef(cameraID: id, part: part).token))
            default: return AnyView(row)
            }
        }
        var move: ((IndexSet, Int) -> Void)?
        if !searching {
            if case let .group(name) = node.id {
                move = { store.moveChannels(in: name, from: $0, to: $1) }
            } else if case let .camera(id) = node.id {
                move = { moveParts(of: id, from: $0, to: $1) }
            }
        }
        // A busca abre os grupos sem mexer no que estava recolhido.
        return AnyView(DisclosureGroup(isExpanded: searching ? .constant(true) : expanded("\(node.id)")) {
            ForEach(children) { child in nodeRow(child, searching: searching) }
                .onMove(perform: move)
        } label: {
            row.preference(key: GroupRowKey.self, value: node.id)
        }
        // Vai para cada linha do grupo, também as de dentro: só a do próprio grupo mostra os botões.
        .overlayPreferenceValue(GroupRowKey.self, alignment: .trailing) { id in
            if id == node.id {
                GroupRowButtons(title: node.title, onSettings: settingsAction(for: node.id)) { menu(for: node.id) }
            }
        })
    }

    private func expanded(_ key: String) -> Binding<Bool> {
        Binding(get: { !ui.collapsed.contains(key) },
                set: { if $0 { ui.collapsed.remove(key) } else { ui.collapsed.insert(key) } })
    }

    /// Só câmeras e canais têm situação; NVR e metades, não.
    private func status(of item: SidebarItem) -> RowStatus? {
        guard case let .camera(id) = item, let camera = store.cameras.first(where: { $0.id == id }) else { return nil }
        if recorder.isRecording(camera) { return .recording }
        switch monitor.state(of: camera) {
        case .connected: return .connected
        case .offline: return .offline
        case .unknown: return .unknown
        }
    }

    // MARK: - Menu da linha

    /// O botão Configurações da linha e o do menu dela: câmera, canal ou o NVR inteiro.
    private func settingsAction(for item: SidebarItem) -> (() -> Void)? {
        let target: SettingsTarget?
        switch item {
        case let .camera(id):
            target = store.cameras.first { $0.id == id }
                .map { SettingsTarget(camera: $0, scope: $0.group == nil ? .camera : .channel) }
        case let .group(name):
            target = store.channels(in: name).first.map { SettingsTarget(camera: $0, scope: .recorder) }
        case .all, .part:
            target = nil
        }
        return target.map { target in { actions.settings(target) } }
    }

    /// O mesmo menu no "⋯" e no botão direito.
    @ViewBuilder
    private func menu(for item: SidebarItem) -> some View {
        switch item {
        case .all:
            EmptyView()
        case let .part(id, part):
            if let camera = store.cameras.first(where: { $0.id == id }) {
                Button("Renomear este quadro…") { actions.rename(camera, part) }
                Button("Desfazer divisão") { actions.toggleSplit(camera) }
            }
        case let .camera(id):
            if let camera = store.cameras.first(where: { $0.id == id }) {
                Button("Ver ao vivo") { open(item, in: .live) }
                Button("Gravações") { open(item, in: .recordings) }
                Button("Configurações…") { settingsAction(for: item)?() }
                Divider()
                Button(recorder.isRecording(camera) ? String(localized: "Parar gravação no Mac") : String(localized: "Gravar no Mac")) {
                    recorder.toggle(camera)
                }
                Button("Editar…") { ui.editing = camera }
                Button(camera.split == nil ? String(localized: "Dividir em duas (split virtual)") : String(localized: "Desfazer divisão")) {
                    actions.toggleSplit(camera)
                }
                Divider()
                Button("Remover", role: .destructive) { ui.removing = item }
            }
        case let .group(name):
            if let first = store.channels(in: name).first {
                Button("Ver ao vivo") { open(item, in: .live) }
                Button("Gravações de todos os canais") { open(item, in: .recordings) }
                Button("Configurações do NVR…") { settingsAction(for: item)?() }
                Divider()
                Button("Sincronizar canais com o NVR…") { ui.syncingGroup = name }
                Button("Adicionar canal…") {
                    var camera = first
                    camera.id = UUID()
                    camera.channel = (store.channels(in: name).map(\.channel).max() ?? 0) + 1
                    camera.name = "Canal \(camera.channel)"
                    camera.sameAs = nil
                    camera.split = nil
                    ui.editing = camera
                }
                Divider()
                Button("Remover NVR", role: .destructive) { ui.removing = item }
            }
        }
    }

    private func open(_ item: SidebarItem, in mode: ViewMode) {
        ui.selection = item
        ui.mode = mode
    }

    // MARK: - Remover

    private var removingName: String {
        switch ui.removing {
        case let .camera(id), let .part(id, _): return store.cameras.first { $0.id == id }?.displayName ?? ""
        case let .group(name): return name
        case .all, nil: return ""
        }
    }

    /// Se o que sai estava escolhido (ou uma metade ou canal dele), a escolha vai para "Todas as câmeras".
    private func remove(_ item: SidebarItem) {
        var chosen: Camera.ID?
        switch ui.selection {
        case let .camera(id), let .part(id, _): chosen = id
        default: break
        }
        switch item {
        case let .camera(id):
            guard let camera = store.cameras.first(where: { $0.id == id }) else { return }
            if chosen == id { ui.selection = .all }
            store.remove(camera)
            // Era o último canal do NVR escolhido: o NVR some junto.
            if case let .group(name) = ui.selection, store.channels(in: name).isEmpty { ui.selection = .all }
        case let .group(name):
            if ui.selection == item || store.channels(in: name).contains(where: { $0.id == chosen }) { ui.selection = .all }
            store.removeGroup(name)
        case .all, .part:
            break
        }
    }

    // MARK: - PTZ

    @ViewBuilder
    private func sidebarPTZ(height: CGFloat) -> some View {
        if ui.mode == .live, let id = ui.mosaicPTZCamera, let camera = store.cameras.first(where: { $0.id == id }) {
            VStack(spacing: 0) {
                Divider()
                ScrollView {
                    PTZPanel(camera: camera, nvrChannel: store.linkedChannel(for: camera)) { ui.mosaicPTZCamera = nil }
                        .id(camera.id)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { ui.ptzPanelHeight = $0 }
                }
                // Só a altura do conteúdo, encostado na base; com pouco espaço, no máximo `height` e rola.
                .frame(height: ui.ptzPanelHeight > 0 ? min(ui.ptzPanelHeight, height) : height)
            }
            .background(Theme.surface)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// Situação mostrada à direita da linha.
private enum RowStatus {
    case recording, connected, offline, unknown

    /// Vai na dica e no VoiceOver: a cor sozinha não basta.
    var text: String {
        switch self {
        case .recording: return String(localized: "Gravando no Mac")
        case .connected: return String(localized: "Conectada")
        case .offline: return String(localized: "Sem resposta")
        case .unknown: return String(localized: "Ainda não verificada")
        }
    }

    var color: Color {
        switch self {
        case .recording: return .red
        case .connected: return Theme.success
        case .offline, .unknown: return .secondary
        }
    }

    var size: CGFloat { self == .recording ? 8 : 6 }
}

/// Linha de câmera, canal, metade ou NVR: com o mouse em cima, o fim dela dá lugar a Configurações e ao "⋯".
private struct CameraRow<Actions: View>: View {
    let title: String
    let icon: String
    let detail: String?
    let status: RowStatus?
    /// nil nas metades: as configurações são as da câmera inteira.
    let onSettings: (() -> Void)?
    /// Linha que abre subitens: o VoiceOver usa os botões de `GroupRowButtons`.
    let hidesButtons: Bool
    @ViewBuilder let actions: () -> Actions
    @StateObject private var hover = HoverFlag()

    private static var buttonWidth: CGFloat { 24 }
    private var buttonsWidth: CGFloat { onSettings == nil ? Self.buttonWidth : 2 * Self.buttonWidth }

    var body: some View {
        // O vermelho fica à vista junto dos botões; os outros dão lugar a eles.
        let keepsDot = status == .recording
        HStack(spacing: Space.xs) {
            HStack(spacing: MenuMetrics.gap) {
                MenuIcon(name: icon)
                // Corta no meio: os dois quadros de um canal só diferem no fim do nome.
                Text(title).font(AppFont.body).lineLimit(1).truncationMode(.middle)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(status?.text ?? detail ?? "")
            Spacer(minLength: 0)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            if let status {
                Circle()
                    .fill(status.color)
                    .frame(width: status.size, height: status.size)
                    .frame(width: 10)
                    .opacity(keepsDot && hover.on ? 0 : 1)
                    .accessibilityHidden(true)
            }
        }
        // Os botões ficam por cima do fim da linha, que se apaga: o nome não muda de lugar.
        .mask {
            HStack(spacing: 0) {
                Rectangle()
                if hover.on {
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 16)
                    Color.clear.frame(width: buttonsWidth + (keepsDot ? 14 : 0))
                }
            }
        }
        .overlay(alignment: .trailing) { buttons(showsDot: keepsDot).accessibilityHidden(hidesButtons) }
        .frame(height: MenuMetrics.row)
        .contentShape(Rectangle())
        .onHover { hover.on = $0 }
        .help([title, status?.text].compactMap { $0 }.joined(separator: " · "))
    }

    private func buttons(showsDot: Bool) -> some View {
        HStack(spacing: 0) {
            if showsDot {
                Circle().fill(Color.red).frame(width: 8, height: 8).padding(.trailing, 6).accessibilityHidden(true)
            }
            if let onSettings {
                Button(action: onSettings) {
                    Image(systemName: ViewMode.settings.symbol)
                        .frame(width: Self.buttonWidth, height: MenuMetrics.row)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(String(localized: "Configurações de \(title)"))
                .accessibilityLabel(String(localized: "Configurações de \(title)"))
            }
            Menu {
                actions()
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: Self.buttonWidth, height: MenuMetrics.row)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(String(localized: "Opções de \(title)"))
            .accessibilityLabel(String(localized: "Opções de \(title)"))
        }
        // O contorno do teclado apareceria sozinho, com os botões invisíveis.
        .focusable(false)
        .focusEffectDisabled()
        // Quase transparente, não escondido: o VoiceOver alcança os botões sem o mouse em cima.
        .opacity(hover.on ? 1 : 0.001)
    }
}

/// Marca a linha do grupo, para os botões dela não aparecerem nas linhas de dentro.
private struct GroupRowKey: PreferenceKey {
    static let defaultValue: SidebarItem? = nil

    static func reduce(value: inout SidebarItem?, nextValue: () -> SidebarItem?) {
        value = value ?? nextValue()
    }
}

/// Os botões da linha que abre subitens, só para o VoiceOver. O macOS junta num botão só tudo o que está dentro
/// de uma linha dessas, então eles ficam por cima dela, sem receber o mouse.
private struct GroupRowButtons<Actions: View>: View {
    let title: String
    let onSettings: (() -> Void)?
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 0) {
            if let onSettings {
                Button(action: onSettings) { Color.clear.frame(width: 24, height: MenuMetrics.row) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Configurações de \(title)"))
            }
            Menu {
                actions()
            } label: {
                Color.clear.frame(width: 24, height: MenuMetrics.row)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(String(localized: "Opções de \(title)"))
        }
        .focusable(false)
        .focusEffectDisabled()
        .opacity(0.001)
        .allowsHitTesting(false)
        .accessibilitySortPriority(-1)
    }
}

/// Pé da lista: quantos equipamentos estão conectados; abre Dispositivos.
private struct DevicesFooter: View {
    @ObservedObject var monitor: DeviceMonitor
    let action: () -> Void
    @StateObject private var hover = HoverFlag()

    private var color: Color {
        let pending = monitor.devices.contains { $0.online == nil }
        // Antes da primeira verificação ainda não há o que dizer.
        if monitor.devices.isEmpty || (pending && (monitor.checking || monitor.devices.allSatisfy { $0.online == nil })) {
            return .secondary
        }
        return monitor.onlineCount == monitor.devices.count ? Theme.success : Theme.warning
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                Image(systemName: ViewMode.devices.symbol)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text("Equipamentos").fontWeight(.semibold)
                    HStack(spacing: Space.xs) {
                        Circle()
                            .fill(color)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)
                        Text(monitor.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            .background(Color.primary.opacity(hover.on ? 0.06 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .help("Ver os equipamentos")
    }
}
