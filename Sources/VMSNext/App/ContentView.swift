import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var store: CameraStore
    @StateObject private var ui = ContentUIState()
    @StateObject private var resize = MainResizeModel()
    @StateObject private var unsaved = UnsavedChanges()
    @ObservedObject private var alarms = AlarmCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        // A coluna de telas fica fora da barra lateral: esconder a barra só esconde a lista de câmeras.
        HStack(spacing: 0) {
            // Vídeo em tela cheia: só o que está em volta some; a barra lateral e o detalhe ficam onde estão.
            if !ui.videoFullscreen {
                NavigationRail(mode: $ui.mode, unread: alarms.unread)
                Divider()
            }
            NavigationSplitView(columnVisibility: columnVisibility) {
                CameraListView(ui: ui, actions: listActions)
                    .navigationSplitViewColumnWidth(min: 200, ideal: 216, max: 360)
                    // O botão do sistema dá lugar ao nosso, ao lado dos botões da janela.
                    .toolbar(removing: .sidebarToggle)
            } detail: {
                detail
                    .modifier(UnsavedNotice(unsaved: unsaved, hidden: ui.videoFullscreen))
            }
            .toolbar { SteadyToolbar() }
            // Barra do topo com as cores do tema (não o cinza do sistema).
            .toolbarBackground(Theme.surface, for: .windowToolbar)
            .toolbarBackground(.visible, for: .windowToolbar)
            .toolbar(ui.videoFullscreen ? .hidden : .automatic, for: .windowToolbar)
        }
        .environmentObject(unsaved)
        // A largura da janela inteira: a do detalhe mudaria ao recolher a lista, e o painel ficaria piscando.
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { ui.fit(windowWidth: $0) }
        .background(VideoFullscreen(isOn: $ui.videoFullscreen))
        .background(TitleBarAccessory(ui: ui, hidden: ui.videoFullscreen))
        .background(NoInitialFocus())
        .onChange(of: ScreenHistory.Place(mode: ui.mode, selection: ui.selection)) { _, place in
            ui.history.visit(place, quiet: RotationStore.shared.running)
        }
        .background(MainWindowResizeWatcher(model: resize))
        .overlay {
            if resize.wouldCompact {
                ModeSwitchHint(symbol: "rectangle.portrait.righthalf.inset.filled", text: "Solte para entrar no modo coluna")
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: resize.wouldCompact)
        .onAppear {
            resize.enterCompact = { frame in
                enterCompactMode(openWindow: openWindow, dismissWindow: dismissWindow, frame: frame)
            }
        }
        .onChange(of: ui.mode) { _, new in
            if new == .events { alarms.markAllRead() }
            // O PTZ do mosaico fecha ao sair do ao vivo.
            if new != .live { ui.mosaicPTZCamera = nil }
        }
        .sheet(item: $ui.editing) { camera in
            CameraEditor(camera: camera).sheetControls()
        }
        .sheet(isPresented: Binding(get: { ui.syncingGroup != nil }, set: { if !$0 { ui.syncingGroup = nil } })) {
            if let group = ui.syncingGroup { RecorderSyncSheet(group: group).sheetControls() }
        }
        .task {
            AlarmCenter.shared.start(store: store)
            ClockSync.runIfEnabled(store: store)
            AutoSnapshot.shared.reschedule()
            LocalRecorder.shared.start(store: store)
            RotationStore.shared.apply = { step in
                ui.page = 0
                if step.context.hasPrefix("group:") {
                    ui.selection = .group(String(step.context.dropFirst(6)))
                } else {
                    ui.selection = .all
                }
                // O rodízio troca o modelo sem mudar o que ficou guardado para cada tela.
                ui.showTemplate(step.templateID)
                ui.mode = .live
            }
        }
        // Situação dos equipamentos: ao abrir, quando a lista muda e quando uma senha muda.
        .onChange(of: store.cameras, initial: true) { _, cameras in
            Task { await DeviceMonitor.shared.refreshIfNeeded(cameras: cameras) }
        }
        .onChange(of: store.passwordRevision) {
            Task { await DeviceMonitor.shared.refresh(cameras: store.cameras) }
        }
        // Menus com atalhos (AppCommands) leem o estado desta janela.
        .focusedSceneObject(ui)
        .onChange(of: ui.selection, initial: true) { _, _ in
            ui.gridSelection = store.camera(for: ui.selection).map { camera in camera.group.map { .group($0) } ?? .all }
        }
        // Vale mesmo com a lista escondida.
        .onChange(of: ui.selection) {
            ui.page = 0
            // Escolher uma câmera na lista volta para o ao vivo (as gravações têm a própria escolha; em Eventos é o filtro).
            // Quem troca a seleção e a tela juntas já saiu daqui quando isto roda.
            if [.home, .devices, .preferences].contains(ui.mode) { ui.mode = .live }
        }
        .onChange(of: alarms.eventsRequest) { openEventsIfRequested() }
        .onAppear {
            openEventsIfRequested()
            // App fechado no modo coluna: reabre nele (uma vez por execução; quem voltou ao completo não é puxado de novo).
            let compact = CompactSettings.shared
            if !compact.launchHandled {
                compact.launchHandled = true
                if AppPreferences.shared.restoreState && compact.wasCompact {
                    enterCompactMode(openWindow: openWindow, dismissWindow: dismissWindow)
                }
            }
        }
        .sheet(isPresented: $ui.editingRotation) {
            RotationEditor().sheetControls()
        }
        .sheet(isPresented: $ui.editingTemplate) {
            TemplateEditor { ui.templateID = $0.id }.sheetControls()
        }
        .alert("Renomear quadro", isPresented: Binding(get: { ui.renaming != nil }, set: { if !$0 { ui.renaming = nil } })) {
            TextField("Nome", text: Binding(get: { ui.renaming?.text ?? "" }, set: { ui.renaming?.text = $0 }))
            Button("Salvar") { applyRename() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("O nome vale só no VMS Next; a câmera continua com o nome oficial.")
        }
        .alert("VMS Next", isPresented: Binding(get: { ui.alertMessage != nil }, set: { if !$0 { ui.alertMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(ui.alertMessage ?? "")
        }
    }

    // MARK: - Barra lateral

    private var listActions: CameraListActions {
        CameraListActions(settings: { openSettings($0) },
                          toggleSplit: { toggleSplit($0) },
                          rename: { rename($0, part: $1) },
                          importCameras: importCameras,
                          exportCameras: exportCameras)
    }

    /// Só grava a escolha nas telas com lista, para ela sobreviver à troca de tela.
    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(get: {
                    ContentUIState.visibility(mode: ui.mode, listHidden: ui.listHidden, videoFullscreen: ui.videoFullscreen,
                                              listSqueezed: ui.listSqueezed, listRequested: ui.listRequested)
                },
                set: { value in
                    // Recolhida pelo painel Arquivos ou nas Configurações estreitas, o que a barra informa não é
                    // escolha da pessoa.
                    guard !ui.ignoresColumnWrites, !ui.listSqueezed, !ui.settingsNarrow, ui.mode.usesCameraList,
                          value != ContentUIState.visibility(mode: ui.mode, listHidden: ui.listHidden,
                                                             listSqueezed: ui.listSqueezed) else { return }
                    ui.listHidden = value == .detailOnly
                })
    }

    private func toggleSplit(_ camera: Camera) {
        var updated = camera
        updated.split = camera.split == nil
            ? CameraSplit(topName: String(localized: "\(camera.name) · cima"),
                          bottomName: String(localized: "\(camera.name) · baixo")) : nil
        if updated.split == nil, case let .part(id, _) = ui.selection, id == camera.id { ui.selection = .camera(id) }
        store.upsert(updated)
    }

    private func rename(_ camera: Camera, part: SplitPart) {
        ui.renaming = RenameRequest(cameraID: camera.id, part: part, text: camera.title(for: part))
    }

    private func applyRename() {
        guard let request = ui.renaming,
              var camera = store.cameras.first(where: { $0.id == request.cameraID }), var split = camera.split else { return }
        let name = request.text.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if request.part == .top { split.topName = name } else { split.bottomName = name }
        camera.split = split
        store.upsert(camera)
    }

    /// Configurações do que está escolhido na lista: câmera, canal ou NVR inteiro.
    private var selectedSettingsTarget: SettingsTarget? {
        switch ui.selection {
        case let .camera(id), let .part(id, _):
            return store.cameras.first { $0.id == id }.map(SettingsTarget.of)
        case let .group(name):
            return store.channels(in: name).first.map { SettingsTarget(camera: $0, scope: .recorder) }
        case .all, nil:
            return nil
        }
    }

    private var settingsTitle: String {
        guard let target = selectedSettingsTarget else { return String(localized: "Configurações") }
        switch target.scope {
        case .recorder: return String(localized: "Configurações do NVR · \(target.title)")
        case .channel: return String(localized: "Configurações do canal · \(target.title)")
        case .camera: return String(localized: "Configurações da câmera · \(target.title)")
        }
    }

    /// Abre as configurações embutidas, escolhendo o equipamento na lista.
    private func openSettings(_ target: SettingsTarget?) {
        guard let target else { return }
        if target.scope == .recorder, let group = target.camera.group {
            ui.selection = .group(group)
        } else {
            ui.selection = .camera(target.camera.id)
        }
        ui.mode = .settings
    }

    /// NVR escolhido na lista (o grupo inteiro), para as Gravações mostrarem todos os canais.
    private var selectedRecorder: String? {
        if case let .group(name) = ui.selection { return name }
        return nil
    }

    // MARK: - Telas

    @ViewBuilder
    private var detail: some View {
        if store.cameras.isEmpty, ![.devices, .preferences].contains(ui.mode) {
            ContentUnavailableView {
                Label("Nenhuma câmera", systemImage: "video.slash")
            } description: {
                Text("Procure as câmeras na sua rede, adicione uma pelo IP ou importe a lista de outro Mac.")
            } actions: {
                Button("Procurar na rede") { ui.mode = .devices }
                    .buttonStyle(.appProminent)
                Button("Nova câmera…") { ui.editing = Camera(name: String(localized: "Nova câmera"), host: "192.168.0.") }
                Button("Importar câmeras…", action: importCameras)
            }
        } else if ui.mode == .home {
            HomeView(onOpenLive: { item in
                         ui.selection = item
                         ui.mode = .live
                     },
                     onOpenRecording: openRecording,
                     // "Ver eventos" abre com todas as câmeras; um alerta abre naquele alerta.
                     onOpenEvents: { id in open(id.map(EventsRequest.alert) ?? .list) },
                     onSettings: { camera, recorder in
                         openSettings(recorder ? SettingsTarget(camera: camera, scope: .recorder) : .of(camera))
                     })
        } else if ui.mode == .settings {
            SettingsPane(target: selectedSettingsTarget, category: $ui.settingsCategory,
                         showsCategories: !ui.listRequested)
                .navigationTitle(settingsTitle)
        } else if ui.mode == .recordings {
            PlaybackView(cameraID: store.camera(for: ui.selection)?.id, recorder: selectedRecorder,
                         request: $ui.playbackRequest, fullscreen: $ui.videoFullscreen,
                         part: ui.selection?.part ?? .full,
                         filesOpen: $ui.filesOpen, filesOverlay: ui.filesOverlay,
                         onOpenFile: { file in
                             ui.selection = .camera(file.camera.id)
                             ui.playbackRequest = PlaybackRequest(cameraID: file.camera.id, date: file.recording.begin, file: file)
                         })
                .navigationTitle("Gravações")
        } else if ui.mode == .events {
            EventsView(center: AlarmCenter.shared, selection: $ui.selection, requested: $ui.requestedAlert,
                       onOpenCamera: { id in
                ui.selection = .camera(id)
                ui.mode = .live
            }, onOpenRecording: openRecording)
            .navigationTitle("Eventos")
        } else if ui.mode == .devices {
            DevicesView(onEdit: { ui.editing = $0 },
                        onSettings: { camera in
                            openSettings(camera.group == nil
                                ? .of(camera) : SettingsTarget(camera: camera, scope: .recorder))
                        })
        } else if ui.mode == .preferences {
            PreferencesView(section: $ui.preferencesSection, onOpenEvents: { open(.list) })
                .navigationTitle("Preferências")
        } else {
            LiveScreen(ui: ui, actions: listActions)
        }
    }

    /// Abre a gravação da câmera naquele momento (Início e Eventos).
    private func openRecording(_ id: Camera.ID, _ date: Date) {
        ui.selection = .camera(id)
        ui.playbackRequest = PlaybackRequest(cameraID: id, date: date)
        ui.mode = .recordings
    }

    /// Clique numa notificação ou num alerta da barra de menus.
    private func openEventsIfRequested() {
        guard let request = alarms.eventsRequest else { return }
        alarms.eventsRequest = nil
        open(request)
    }

    /// Abre Eventos. Com um alerta pedido, quem ajusta o filtro é a própria tela.
    private func open(_ request: EventsRequest) {
        switch request {
        case .list: ui.selection = .all
        case let .alert(id): ui.requestedAlert = id
        }
        ui.mode = .events
    }

    private func exportCameras() {
        let prefs = AppPreferences.shared
        guard let url = prefs.destination(named: String(localized: "Câmeras do VMS Next \(AppPreferences.stamp(Date()))"), in: prefs.downloadFolder, type: .json)
        else { return }
        do {
            try store.exportData().write(to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
            AppLog.shared.add(.file, String(localized: "Lista de câmeras exportada: \(url.lastPathComponent)"))
        } catch {
            ui.alertMessage = error.localizedDescription
        }
    }

    private func importCameras() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let count = try store.importData(Data(contentsOf: url))
            AppLog.shared.add(.file, String(localized: "Lista de câmeras importada: \(count) nova(s)"))
            ui.alertMessage = count == 0
                ? String(localized: "Nenhuma câmera nova no arquivo.")
                : String(localized: "\(count) câmera(s) importada(s). As senhas não vão no arquivo: defina a de cada equipamento (\"Definir senha\" no mosaico).")
        } catch {
            ui.alertMessage = String(localized: "Arquivo inválido: \(error.localizedDescription)")
        }
    }
}

/// Estado da janela principal (o macro @State do SwiftUI exige o Xcode; ObservableObject funciona só com o Swift).
final class ContentUIState: ObservableObject {
    /// Modelo de tela do mosaico (ViewTemplate.autoID = automático).
    @Published var templateID = ViewTemplate.autoID {
        didSet {
            if !applyingContext, let key = gridKey { templateByContext[key] = templateID }
            save()
        }
    }
    /// Modelo escolhido para cada mosaico: todas as câmeras ("all") e cada NVR ("group:Nome").
    private var templateByContext: [String: String] = [:] {
        didSet { UserDefaults.standard.set(templateByContext, forKey: Self.templatesKey) }
    }
    private var applyingContext = false
    private static let templatesKey = "ui.templateByContext"

    /// Mosaico da seleção atual: a própria seleção, ou o mosaico de onde a câmera em tela única veio.
    private var gridKey: String? {
        switch selection {
        case .all?, .group?: return selection?.token
        default: return gridSelection?.token
        }
    }

    /// Troca o modelo na tela sem guardar como escolha daquele mosaico (rodízio).
    func showTemplate(_ id: String) {
        applyingContext = true
        templateID = id
        applyingContext = false
    }
    @Published var editingTemplate = false
    @Published var editingRotation = false
    /// Seção aberta nas Preferências (não fica salva).
    @Published var preferencesSection = PreferencesSection.appearance
    /// Lista de câmeras escondida pelo usuário (vale nas telas que usam a lista; não fica salva).
    @Published var listHidden = false
    /// Busca da lista de câmeras.
    @Published var cameraQuery = ""
    /// Câmera, canal ou NVR esperando a confirmação para sair da lista.
    @Published var removing: SidebarItem?

    /// Gravações ou Ao vivo com o vídeo em tela cheia (não fica salvo).
    @Published var videoFullscreen = false {
        didSet {
            if videoFullscreen != oldValue { columnHoldUntil = Date().addingTimeInterval(1.5) }
        }
    }
    private var columnHoldUntil = Date.distantPast
    /// Painel Arquivos das Gravações aberto (não fica salvo).
    @Published var filesOpen = false {
        didSet { fitFiles() }
    }
    /// Lista de câmeras recolhida para o painel (Gravações) ou as categorias (Configurações) caberem.
    @Published private(set) var listSqueezed = false {
        didSet {
            // Enquanto ela volta, o que a barra lateral informa também não é escolha da pessoa.
            if listSqueezed != oldValue { columnHoldUntil = Date().addingTimeInterval(1.5) }
        }
    }
    @Published private(set) var filesOverlay = false
    /// Configurações numa janela estreita, com um equipamento escolhido.
    @Published private(set) var settingsNarrow = false
    /// Ali, a pessoa pediu a lista de equipamentos no lugar das categorias (não fica salvo).
    @Published private(set) var listRequested = false {
        didSet {
            if listRequested != oldValue { columnHoldUntil = Date().addingTimeInterval(1.5) }
        }
    }
    private var windowWidth = CGFloat.infinity

    func fit(windowWidth width: CGFloat) {
        windowWidth = width
        fitFiles()
    }

    func toggleRequestedList() {
        listRequested.toggle()
        fitFiles()
    }

    /// Sem equipamento escolhido não há categorias, e a lista é o que se precisa.
    private var hasChoice: Bool { selection != nil && selection != .all }

    /// Só publica quando muda.
    private func fitFiles() {
        let narrow = Self.settingsIsNarrow(mode: mode, windowWidth: windowWidth, hasChoice: hasChoice)
        if narrow != settingsNarrow { settingsNarrow = narrow }
        // Alargar a janela ou sair das Configurações volta às categorias.
        if !narrow, listRequested { listRequested = false }
        let squeezed = Self.squeezesList(mode: mode, windowWidth: windowWidth, filesOpen: filesOpen,
                                         hasChoice: hasChoice, listRequested: listRequested)
        if squeezed != listSqueezed { listSqueezed = squeezed }
        let overlay = FilesLayout.overlaysVideo(windowWidth: windowWidth)
        if overlay != filesOverlay { filesOverlay = overlay }
    }
    /// Em tela cheia e enquanto ela se desfaz, o que a barra lateral informa não é escolha da pessoa.
    var ignoresColumnWrites: Bool { videoFullscreen || Date() < columnHoldUntil }

    static func visibility(mode: ViewMode, listHidden: Bool,
                           videoFullscreen: Bool = false,
                           listSqueezed: Bool = false,
                           listRequested: Bool = false) -> NavigationSplitViewVisibility {
        mode.usesCameraList && (!listHidden || listRequested) && !videoFullscreen && !listSqueezed ? .all : .detailOnly
    }

    static func settingsIsNarrow(mode: ViewMode, windowWidth: CGFloat, hasChoice: Bool) -> Bool {
        mode == .settings && hasChoice && SettingsLayout.squeezesList(windowWidth: windowWidth)
    }

    /// A lista se recolhe sozinha (sem mudar `listHidden`, que é a escolha salva da pessoa).
    static func squeezesList(mode: ViewMode, windowWidth: CGFloat, filesOpen: Bool,
                             hasChoice: Bool, listRequested: Bool) -> Bool {
        if mode == .recordings { return FilesLayout.squeezesList(windowWidth: windowWidth, open: filesOpen) }
        return settingsIsNarrow(mode: mode, windowWidth: windowWidth, hasChoice: hasChoice) && !listRequested
    }
    @Published var page = 0
    /// Páginas do mosaico atual (o menu Mosaico usa para saber se há próxima página).
    @Published var pageCount = 1
    /// Para onde "Voltar ao mosaico" leva quando uma câmera está em tela única; nil no mosaico.
    @Published var gridSelection: SidebarItem?
    @Published var selection: SidebarItem? = .all {
        didSet {
            // Cada mosaico volta com o modelo que foi escolhido nele.
            if selection != oldValue, let item = selection, item == .all || item.isGroup {
                showTemplate(templateByContext[item.token] ?? ViewTemplate.autoID)
            }
            // Escolher um equipamento volta às categorias.
            listRequested = false
            fitFiles()
            save()
        }
    }
    @Published var editing: Camera?
    /// NVR cuja lista de canais está sendo comparada com a do próprio NVR.
    @Published var syncingGroup: String?
    /// Categoria de Configurações que a pessoa escolheu (nil = nenhuma ainda: abre a primeira). Fica a mesma
    /// ao trocar de câmera; quando o equipamento não a tem, a tela mostra a primeira sem gravá-la aqui.
    @Published var settingsCategory: SettingsCategory?
    @Published var renaming: RenameRequest?
    /// Pedido vindo de Eventos: abrir a gravação desta câmera neste momento.
    @Published var playbackRequest: PlaybackRequest?
    /// Pedido de fora (notificação, barra de menus): abrir Eventos neste alerta.
    @Published var requestedAlert: AlarmEvent.ID?
    /// Itens da lista recolhidos (o resto fica aberto).
    @Published var collapsed: Set<String> = []
    @Published var alertMessage: String?
    /// Câmera com o PTZ aberto (mosaico ou tela única; só uma por vez), no pé da lista de câmeras.
    @Published var mosaicPTZCamera: Camera.ID?
    /// Altura do conteúdo do painel de PTZ, para ele ocupar só o necessário (rola só se não couber).
    @Published var ptzPanelHeight: CGFloat = 0
    /// Qualidade da câmera em tela cheia (o mosaico usa sempre o vídeo extra, mais leve).
    @Published var singleQuality: StreamQuality = .main
    /// O app sempre abre no Início, que mostra se as câmeras estão conectadas antes do mosaico.
    @Published var mode: ViewMode = .home {
        didSet {
            if mode != oldValue { videoFullscreen = false }
            fitFiles()
            save()
        }
    }

    /// Telas por onde a pessoa passou (não fica salvo).
    @Published var history = ScreenHistory(.init(mode: .home, selection: nil))

    func goBack() { if let place = history.goBack() { show(place) } }
    func goForward() { if let place = history.goForward() { show(place) } }

    private func show(_ place: ScreenHistory.Place) {
        // Nas telas sem lista a escolha fica como está: trocá-la levaria para o Ao vivo.
        if place.mode.usesCameraList, selection != place.selection { selection = place.selection }
        if mode != place.mode { mode = place.mode }
    }

    private var showsListNext: Bool { settingsNarrow ? listSqueezed : listHidden || listSqueezed }
    var canToggleList: Bool { mode.usesCameraList && !videoFullscreen }
    var listToggleTitle: String {
        showsListNext ? String(localized: "Mostrar a lista de câmeras")
            : settingsNarrow ? String(localized: "Voltar às categorias de ajustes")
            : String(localized: "Esconder a lista de câmeras")
    }

    func toggleList() {
        guard canToggleList else { return }
        withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .default) {
            // Configurações estreitas: a lista troca de lugar com as categorias, sem mexer na escolha salva.
            if settingsNarrow {
                toggleRequestedList()
            // Recolhida pelo painel Arquivos: fechar o painel traz a lista de volta.
            } else if listSqueezed {
                listHidden = false
                filesOpen = false
            } else {
                listHidden.toggle()
            }
        }
    }

    private static let stateKey = "ui.lastState"
    private var restoring = false

    /// "Retomar ao estado anterior": volta para a tela, a câmera e o modelo de quando o app foi fechado.
    @MainActor
    init() {
        let prefs = AppPreferences.shared
        singleQuality = prefs.singleQualityHD ? .main : .sub
        templateByContext = UserDefaults.standard.dictionary(forKey: Self.templatesKey) as? [String: String] ?? [:]
        guard prefs.restoreState, let saved = UserDefaults.standard.dictionary(forKey: Self.stateKey) else { return }
        restoring = true
        if let raw = saved["template"] as? String { templateID = raw }
        if let raw = saved["selection"] as? String { selection = SidebarItem(token: raw) ?? .all }
        restoring = false
    }

    /// Abre ou fecha o PTZ desta câmera no pé da lista; abre a lista se ela estiver escondida.
    /// Em tela cheia, sai dela e abre.
    func togglePTZ(_ camera: Camera) {
        mosaicPTZCamera = MosaicRules.openPTZ(current: mosaicPTZCamera, tapped: camera.id, fullscreen: videoFullscreen)
        videoFullscreen = false
        if mosaicPTZCamera != nil { listHidden = false }
    }

    /// O botão e a borda do PTZ: em tela cheia o painel não aparece.
    func showsPTZ(_ camera: Camera) -> Bool { !videoFullscreen && mosaicPTZCamera == camera.id }

    func backToGrid(from camera: Camera) {
        selection = camera.group.map { .group($0) } ?? .all
    }

    private func save() {
        guard !restoring else { return }
        UserDefaults.standard.set([
            "mode": mode.rawValue, "template": templateID, "selection": selection?.token ?? "all",
        ], forKey: Self.stateKey)
    }
}

/// Telas da coluna à esquerda.
extension ViewMode {
    var title: String {
        switch self {
        case .home: return String(localized: "Início")
        case .live: return String(localized: "Ao vivo")
        case .recordings: return String(localized: "Gravações")
        case .events: return String(localized: "Eventos")
        case .devices: return String(localized: "Dispositivos")
        case .settings: return String(localized: "Configurações")
        case .preferences: return String(localized: "Preferências")
        }
    }

    /// Ícone de traço da coluna.
    var symbol: String {
        switch self {
        case .home: return "house"
        case .live: return "video"
        case .recordings: return "play.rectangle.on.rectangle"
        case .events: return "bell"
        case .devices: return "externaldrive.connected.to.line.below"
        case .settings: return "slider.horizontal.3"
        case .preferences: return "gearshape"
        }
    }

    /// Telas em que a lista de câmeras ao lado faz sentido.
    var usesCameraList: Bool {
        switch self {
        case .live, .recordings, .events, .settings: return true
        case .home, .devices, .preferences: return false
        }
    }
}

enum ViewMode: String {
    case home
    case live
    case recordings
    case events
    case devices
    case settings
    case preferences
}

/// Item da barra lateral: todas as câmeras avulsas, um NVR (mosaico dos canais) ou uma câmera/canal.
enum SidebarItem: Hashable {
    case all
    case group(String)

    var isGroup: Bool { if case .group = self { return true } else { return false } }
    case camera(Camera.ID)
    /// Uma metade de câmera dividida (split virtual).
    case part(Camera.ID, SplitPart)

    /// Metade escolhida (split virtual); a câmera inteira mostra a imagem toda.
    var part: SplitPart {
        if case let .part(_, part) = self { return part }
        return .full
    }

    /// Texto para guardar a seleção entre aberturas do app.
    var token: String {
        switch self {
        case .all: return "all"
        case let .group(name): return "group:\(name)"
        case let .camera(id): return "camera:\(id.uuidString)"
        case let .part(id, part): return "part:\(id.uuidString):\(part.rawValue)"
        }
    }

    init?(token: String) {
        let pieces = token.split(separator: ":", maxSplits: 1).map(String.init)
        switch pieces.first {
        case "all": self = .all
        case "group" where pieces.count == 2: self = .group(pieces[1])
        case "camera" where pieces.count == 2:
            guard let id = UUID(uuidString: pieces[1]) else { return nil }
            self = .camera(id)
        case "part" where pieces.count == 2:
            let rest = pieces[1].split(separator: ":").map(String.init)
            guard rest.count == 2, let id = UUID(uuidString: rest[0]), let part = SplitPart(rawValue: rest[1]) else { return nil }
            self = .part(id, part)
        default: return nil
        }
    }
}

extension CameraStore {
    /// Câmera em tela única, quando a seleção é uma câmera (ou metade dela).
    func camera(for item: SidebarItem?) -> Camera? {
        switch item {
        case let .camera(id), let .part(id, _): return cameras.first { $0.id == id }
        default: return nil
        }
    }
}

extension SettingsTarget {
    /// Configurações de uma câmera avulsa ou de um canal de NVR.
    static func of(_ camera: Camera) -> SettingsTarget {
        SettingsTarget(camera: camera, scope: camera.group == nil ? .camera : .channel)
    }
}

struct GridTile: Hashable {
    let camera: Camera
    let part: SplitPart
}

struct PlaybackRequest: Equatable {
    let id = UUID()
    let cameraID: Camera.ID
    let date: Date
    /// Toca este arquivo baixado, em vez de procurar a gravação do momento.
    var file: PlayableFile?

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}

struct RenameRequest {
    let cameraID: Camera.ID
    let part: SplitPart
    var text: String
}

struct SidebarNode: Identifiable, Hashable {
    let id: SidebarItem
    let title: String
    let icon: String
    var children: [SidebarNode]?
}
