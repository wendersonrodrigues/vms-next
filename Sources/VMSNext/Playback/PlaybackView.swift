import SwiftUI

/// Guarda o balão sem publicar nada: só o próprio balão se redesenha com o mouse.
private final class PreviewBubbleHolder: ObservableObject {
    @MainActor lazy var bubble = PreviewBubble(previews: .shared)
}

/// Popovers abertos (ObservableObject no lugar de @State, que precisa do Xcode).
final class PlaybackPopovers: ObservableObject {
    @Published var tags = false
    /// Vídeo e instante guardados quando a janelinha de tags abriu; fora da view, para não serem refeitos.
    @Published var tagState: TagPopoverState?
    @Published var adjustment = false
    /// A janelinha "Formato de download…".
    @Published var format = false
    /// Câmera com cartão e NVR: de qual buscar agora (começa pelo NVR).
    @Published var useCard = false
    /// Área estreita: data curta, para caber no alto.
    @Published var narrow = false
}

struct PlaybackView: View {
    /// Câmera escolhida na lista ao lado da janela principal.
    let cameraID: Camera.ID?
    /// NVR escolhido na lista (o grupo, sem um canal): linha do tempo de todos os canais.
    var recorder: String? = nil
    /// Vindo de Eventos: abre a gravação que contém este momento.
    @Binding var request: PlaybackRequest?
    /// Só a imagem e os controles, com a janela na tela inteira.
    @Binding var fullscreen: Bool
    /// Lente escolhida na lista (câmera dividida); a câmera inteira mostra as duas.
    var part: SplitPart = .full
    /// Painel Arquivos aberto (quem guarda é a janela, que recolhe a lista de câmeras por causa dele).
    @Binding var filesOpen: Bool
    /// Janela estreita: o painel fica por cima do vídeo.
    var filesOverlay = false
    /// Um arquivo da lista Downloads de outra câmera: a janela troca a câmera e devolve o pedido em `request`.
    let onOpenFile: (PlayableFile) -> Void

    @EnvironmentObject private var store: CameraStore
    @StateObject private var browser = RecordingBrowser()
    @StateObject private var player = RecordingPlayer()
    @StateObject private var measure = CoverMeasure(grabber: CoverGrabber(line: .app))
    @StateObject private var dayCovers = DayCoversHolder()
    @StateObject private var zoom = DigitalZoom()
    /// Zoom da lente de baixo (o de cima é o `zoom`).
    @StateObject private var bottomZoom = DigitalZoom()
    @StateObject private var lens = LensState()
    @StateObject private var popovers = PlaybackPopovers()
    @StateObject private var timelineZoom = TimelineZoom()
    @StateObject private var imageAdjustment = ImageAdjustmentStore()
    @StateObject private var sequence = SequenceController()
    @StateObject private var files = FilesState()
    @StateObject private var previewBubble = PreviewBubbleHolder()
    @ObservedObject private var tags = RecordingTags.shared
    @ObservedObject private var downloaded = DownloadedRecordings.shared
    /// Para a barra acompanhar o formato de data escolhido.
    @ObservedObject private var preferences = AppPreferences.shared
    /// Vídeo em foco: espaço toca/pausa, ← e → voltam e avançam 10 s (sem atrapalhar a lista e os campos).
    @FocusState private var playerFocused: Bool

    private var selectedCamera: Camera? {
        if isGroup { return groupChannels.first { $0.id == browser.groupChannel } }
        return store.cameras.first { $0.id == cameraID }
    }

    /// NVR inteiro escolhido na lista.
    private var isGroup: Bool { cameraID == nil && recorder != nil }
    private var groupChannels: [Camera] { recorder.map { store.channels(in: $0) } ?? [] }

    /// Equipamento onde a busca é feita: a câmera escolhida ou, se ela grava no NVR, o canal ligado a ela.
    /// Com cartão e NVR, segue a chave do cabeçalho.
    private var camera: Camera? {
        guard let selected = selectedCamera else { return nil }
        guard let channel = store.linkedChannel(for: selected) else { return selected }
        // Câmera ONVIF: o cartão dela não é lido, então as gravações vêm sempre do canal do NVR.
        if selected.isOnvif { return channel }
        switch selected.recordingsFrom {
        case .camera: return selected
        case .nvr: return channel
        case .both: return popovers.useCard ? selected : channel
        }
    }

    /// Câmera com gravação nos dois lugares (e um canal do NVR ligado): mostra a chave Cartão | NVR.
    private var hasBothSources: Bool {
        guard let selected = selectedCamera else { return false }
        return !selected.isOnvif && selected.recordingsFrom == .both && store.linkedChannel(for: selected) != nil
    }

    private var fromNVR: Bool { camera?.id != selectedCamera?.id }

    private var savedNames: Set<String> {
        camera.map { downloaded.downloadedFiles(in: browser.recordings, camera: $0) } ?? []
    }

    /// O que a tela mostra e por onde anda (filtro "só baixados"). `browser.recordings` é o dia inteiro.
    private var shown: [Recording] {
        browser.filter.onlyDownloaded ? browser.shown(downloaded: savedNames) : browser.recordings
    }

    /// Vídeo e linha do tempo, com o painel Arquivos ao lado ou por cima.
    private var columns: some View {
        // Vídeo em cima e a linha do tempo do dia embaixo, na largura toda: nada de painel com largura fixa,
        // que em janela estreita empurrava a lista de câmeras para fora.
        GeometryReader { proxy in
            // Área baixa (janela pequena): os controles encolhem.
            let low = proxy.size.height < 640
            FilesColumns(side: showsFiles && !filesOverlay, expanded: filesExpanded,
                         panel: { filesPanel(expanded: $0) }) {
                VStack(spacing: 0) {
                    videoArea(low: low)
                    if !fullscreen { timeline(areaHeight: proxy.size.height) }
                }
                .accessibilityHidden(filesExpanded)
            }
        }
    }

    private var screen: some View {
        columns
            .environment(\.previewBubble, previewBubble.bubble)
            .overlay { PreviewBubbleLayer(bubble: previewBubble.bubble) }
            .coordinateSpace(name: PreviewBubble.space)
            // Esc recolhe a tabela ou fecha o painel que está por cima do vídeo.
            .background {
                if showsFiles && (files.expanded || filesOverlay) {
                    Button("Fechar os arquivos") {
                        if files.expanded { files.expanded = false } else { filesOpen = false }
                    }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .accessibilityHidden(true)
                }
            }
            // Tabela por cima: o vídeo pausa, mesmo o que ainda estava conectando.
            .onChange(of: [filesExpanded, player.status == .playing]) {
                guard filesExpanded else { return }
                playerFocused = false
                if player.status == .playing { player.togglePlay() }
            }
            .onChange(of: filesOpen) { if !filesOpen { files.expanded = false } }
            .onChange(of: [searchKey, browser.groupChannel?.uuidString ?? ""]) { files.picked = [] }
    }

    var body: some View {
        screen
            .navigationSubtitle((isGroup ? recorder : selectedCamera?.displayName) ?? "")
            .onGeometryChange(for: Bool.self, of: { $0.size.width < 640 }) { popovers.narrow = $0 }
            .toolbar { dayToolbar }
            // Esc sai da tela cheia (com um popover aberto, o Esc é dele).
            .background {
                if fullscreen {
                    Button("Sair da tela cheia") { fullscreen = false }
                        .keyboardShortcut(.cancelAction)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
            }
            .onChange(of: fullscreen) {
                guard fullscreen else { return }
                playerFocused = true
            }
            .modifier(StopsCoverMeasure(measure: measure, searchKey: searchKey, channel: browser.groupChannel,
                                        usesDevice: player.usesDevice))
            .modifier(FeedsDayCovers(covers: dayCovers.covers, input: coversInput, usesDevice: player.usesDevice))
            .onDisappear {
                measure.stop()
                dayCovers.covers.stop()
                player.stop()
                // Nada do que ainda esteja abrindo pode deixar um equipamento marcado como tocando.
                player.onWillUseDevice = nil
                player.onDevice = nil
                DownloadQueue.shared.setPlaying(device: nil)
                fullscreen = false
            }
            // A câmera vem da lista ao lado: ao trocar de câmera ou de dia, busca de novo.
            .task(id: searchKey) {
                // Dia seguinte aberto pelo aviso do fim: ele já busca, e o tipo escolhido continua.
                if sequence.keepsSearch(searchKey, browser: browser) { return }
                // Outra câmera, NVR, dia ou vídeo/foto: anterior e próximo voltam a seguir o vídeo.
                browser.filter.kind = nil
                guard !browser.openingRequest else { return }
                browser.closePhoto()
                await searchDay()
            }
            .onChange(of: cameraID) {
                popovers.useCard = false
                browser.alarmMarker = nil
            }
            .onChange(of: recorder) { if !isGroup { browser.leaveGroup() } }
            .onChange(of: browser.groupChannel) { browser.filter.kind = nil }
            // Sem nenhum baixado do tipo escolhido, a faixa dele some: anterior e próximo deixam o tipo.
            .onChange(of: browser.filter.onlyDownloaded) {
                if let kind = browser.filter.kind, !shown.contains(where: { $0.kind == kind }) { browser.filter.kind = nil }
            }
            .modifier(FollowsNeedle(second: player.progress.second, zoom: timelineZoom, day: browser.day))
            // Lente da lista: só muda o que está na tela, sem buscar nem recomeçar o vídeo.
            .onChange(of: [selectedCamera?.id.uuidString ?? "", part.rawValue]) {
                lens.listChanged(cameraID: selectedCamera?.id, part: part)
            }
            .onAppear {
                player.onNotice = { [browser] in browser.notify($0) }
                player.onFirstFrame = { RecordingPreviews.shared.videoShowed($0, recording: $1, camera: $2) }
                dayCovers.player = player
                player.onWillUseDevice = { [covers = dayCovers.covers, measure] camera in
                    covers.videoWillOpen()
                    measure.stop()
                    // O download do mesmo equipamento solta a conexão já; o vídeo não espera por ele.
                    DownloadQueue.shared.setPlaying(device: DeviceTurns.key(camera))
                }
                player.onDevice = { DownloadQueue.shared.setPlaying(device: $0) }
                lens.listChanged(cameraID: selectedCamera?.id, part: part)
                openRequest()
            }
            .onChange(of: request) { openRequest() }
            .sheet(isPresented: Binding(get: { browser.diagnosticText != nil }, set: { if !$0 { browser.diagnosticText = nil } })) {
                DiagnosticSheet(text: browser.diagnosticText ?? "").sheetControls()
            }
    }

    /// Muda a câmera (ou o NVR inteiro), o dia, o stream ou vídeo/foto: busca de novo. No NVR, trocar de canal
    /// não busca (as linhas de todos já estão carregadas).
    private var searchKey: String {
        let target = isGroup ? "nvr:\(recorder ?? "")" : (camera?.id.uuidString ?? "")
        return "\(target)-\(Calendar.current.startOfDay(for: browser.day).timeIntervalSince1970)-\(browser.stream)-\(browser.photos)"
    }

    /// O que a geração das miniaturas vê: o dia inteiro, e só quando a lista é mesmo desta câmera.
    private var coversInput: DayCoversInput {
        let day = Calendar.current.startOfDay(for: browser.day).timeIntervalSince1970
        return DayCoversInput(context: "\(camera?.id.uuidString ?? "")-\(day)-\(browser.stream)-\(browser.photos)",
                              camera: camera,
                              recordings: camera.map(browser.holds) == true ? browser.recordings : [])
    }

    /// O que, mudando, tira o aviso do fim do trecho (além do próprio player).
    private var offerKey: String {
        "\(searchKey)-\(browser.groupChannel?.uuidString ?? "")-\(browser.photoRecording?.id ?? "")-\(browser.filter.onlyDownloaded)"
    }

    // MARK: - Arquivos

    /// Em tela cheia o painel some, e volta igual ao sair.
    private var showsFiles: Bool { filesOpen && !fullscreen }
    private var filesExpanded: Bool { showsFiles && files.expanded }

    private func filesPanel(expanded: Bool) -> FilesPanel {
        FilesPanel(browser: browser, downloaded: downloaded, files: files, recordings: shown, camera: camera,
                   expanded: expanded, onPlay: { play($0) }, onPlayFrom: { play($0, from: $1) },
                   onPlayFile: playFile,
                   onClose: { filesOpen = false }, covered: !expanded && filesExpanded)
    }

    /// ↑ e ↓ com o foco no vídeo andam pela lista do painel, que toca o escolhido.
    private func moveInFiles(forward: Bool) -> KeyPress.Result {
        guard showsFiles, !files.expanded,
              let next = FilesList.moved(from: browser.selected, in: FilesList.visible(shown, kind: files.kind),
                                         forward: forward) else { return .ignored }
        files.steppedByKey = true
        browser.selected = next.id
        return .handled
    }

    // MARK: - Partes da tela

    private func videoArea(low: Bool) -> some View {
        VStack(spacing: 0) {
            PlayerStage(browser: browser, player: player, zoom: zoom, bottomZoom: bottomZoom, lens: lens,
                        adjustment: imageAdjustment.value, focused: $playerFocused,
                        onStep: { step(forward: $0) },
                        onTags: openTags,
                        onFullscreen: toggleFullscreen,
                        offerStart: sequence.offerStart, onContinue: continueAfterEnd)
                // Janela estreita: o painel cobre só a imagem, deixando a barra e a linha do tempo livres.
                .overlay(alignment: .trailing) {
                    if showsFiles && filesOverlay {
                        filesPanel(expanded: false)
                            .frame(width: FilesLayout.width)
                            .shadow(radius: 12)
                    }
                }
            PlayerBar(player: player, adjustment: imageAdjustment, adjustmentPresented: $popovers.adjustment,
                      height: low ? 48 : 56, photoOpen: browser.photoRecording != nil,
                      step: barStep, tags: barTags, download: barDownload, fullscreen: barFullscreen, onPhoto: takePhoto)
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { moveInFiles(forward: $0.key == .downArrow) }
        // No fim do trecho: segue sozinho ou oferece o próximo. Qualquer outra coisa na tela tira o aviso.
        .onChange(of: player.status) { sequence.ended(sequenceScreen) }
        .onChange(of: offerKey) { sequence.cancel(browser) }
    }

    private var barStep: PlayerBarStep {
        PlayerBarStep(isPhoto: browser.photoRecording != nil, kind: browser.filter.kind ?? steppingKind,
                      canGoBack: neighbor(forward: false) != nil, canGoForward: neighbor(forward: true) != nil) {
            step(forward: $0)
        }
    }

    private var barTags: PlayerBarTags {
        let count = currentRecording.flatMap { recording in camera.map { tags.tags(of: recording, camera: $0).count } } ?? 0
        return PlayerBarTags(camera: camera, count: count, isPresented: $popovers.tags, state: popovers.tagState,
                             open: openTags) {
            open(camera: $0, at: $1, exact: true, second: $2)
        }
    }

    /// Botão Tags e tecla T.
    private func openTags() {
        guard camera != nil, !popovers.tags else { return }
        let current = currentRecording
        popovers.tagState = TagPopoverState(current: current, second: current.flatMap(tagSecond))
        popovers.tags = true
    }

    /// Onde o vídeo está, para marcar uma tag: só com ele tocando ou pausado, e sem foto por cima.
    private func tagSecond(_ recording: Recording) -> TimeInterval? {
        guard browser.photoRecording == nil, player.status == .playing || player.status == .paused,
              player.recording?.id == recording.id, player.camera?.id == camera?.id else { return nil }
        return TaggedRecording.instant(player.clock, in: recording)
    }

    /// Clique numa marca: toca a gravação dela a partir do instante.
    private func playMoment(_ moment: TagMoment) {
        browser.closePhoto()
        playerFocused = true
        playFollowing(moment.recording, from: RecordingSequence.start(of: moment.recording, at: moment.date))
    }

    private var barDownload: PlayerBarDownload {
        PlayerBarDownload(isAvailable: downloadTarget != nil, isDownloaded: currentIsDownloaded, isPartial: currentIsPartial,
                          isPhoto: downloadTarget?.recording.isPhoto == true) {
            if let target = downloadTarget { browser.download(target.recording, camera: target.camera) }
        } again: { format in
            if let target = downloadTarget { browser.download(target.recording, camera: target.camera, again: true, format: format) }
        }
    }

    private var barFullscreen: PlayerBarFullscreen {
        PlayerBarFullscreen(isOn: fullscreen, canEnter: canEnterFullscreen, toggle: toggleFullscreen)
    }

    /// Só com um vídeo ou uma foto aberta.
    private var canEnterFullscreen: Bool { player.recording != nil || browser.photoRecording != nil }

    private func toggleFullscreen() {
        guard fullscreen || canEnterFullscreen else { return }
        fullscreen.toggle()
    }

    private func timeline(areaHeight: CGFloat) -> some View {
        TimelinePanel(browser: browser, player: player, popovers: popovers, timelineZoom: timelineZoom,
                      tags: tags, downloaded: downloaded, measure: measure, covers: dayCovers.covers,
                      cameras: TimelineCameras(camera: camera, selected: selectedCamera, isGroup: isGroup,
                                               channels: groupChannels, hasBothSources: hasBothSources, fromNVR: fromNVR),
                      areaHeight: areaHeight,
                      onPlayAt: { play(at: $0, preferring: $1, tolerance: $2) },
                      onPlayMoment: playMoment,
                      onJump: jump,
                      onLeaveTimeField: { DispatchQueue.main.async { playerFocused = true } },
                      onRefresh: refresh,
                      onDiagnose: diagnose,
                      onMeasure: measureCovers,
                      onShowQueue: { filesOpen = true })
    }

    // MARK: - Barra do topo

    private var isToday: Bool { Calendar.current.isDateInToday(browser.day) }

    /// ‹ dia ›, Hoje e o painel lateral, na barra da janela.
    @ToolbarContentBuilder
    private var dayToolbar: some ToolbarContent {
        BarItem {
            DayGroup(day: browser.day, camera: camera, format: preferences.dayFormat, year: !popovers.narrow,
                     isToday: isToday, fullscreen: fullscreen, onShift: shiftDay, onSelect: { browser.day = $0 })
        }
        BarItem(gap: Space.m) {
            Button { browser.day = Date() } label: {
                Text("Hoje").fontWeight(.regular).foregroundStyle(DayGroup.quiet)
            }
            .disabled(isToday)
        }
        BarItem(gap: Space.m) { Theme.stroke.frame(width: 1, height: 18).accessibilityHidden(true) }
        BarItem(gap: Space.m) { filesButton.padding(.trailing, Space.xs) }
    }

    private var filesButton: some View {
        Toggle(isOn: $filesOpen) {
            SidePanelLabel(count: shown.count)
        }
        .toggleStyle(.app)
        // Rótulo fixo: o VoiceOver ficava lendo o primeiro número.
        .accessibilityLabel("Arquivos")
        .accessibilityValue(Text(verbatim: "\(shown.count)"))
        .help("Mostrar ou esconder o painel lateral: arquivos e downloads")
    }

    // MARK: - Ações

    private func refresh() {
        Task { await searchDay() }
    }

    /// Busca o dia mostrado; false = outra busca passou na frente (no NVR inteiro, quem chama confere).
    @discardableResult
    private func searchDay() async -> Bool {
        dayCovers.covers.dismissNote()
        if isGroup {
            await browser.searchGroup(channels: groupChannels)
        } else if let camera {
            return await browser.search(camera: camera)
        }
        return true
    }

    private func diagnose() {
        guard let camera else { return }
        Task { browser.diagnosticText = await browser.diagnose(camera: camera) }
    }

    private func measureCovers() {
        guard let camera, browser.holds(camera), dayCovers.covers.phase == .idle else { return }
        let recordings = browser.recordings
        let saved = downloaded.downloadedFiles(in: recordings, camera: camera)
        Task {
            // nil = parada: nada abre.
            if let text = await measure.run(recordings, saved: saved, camera: camera) { browser.diagnosticText = text }
        }
    }

    private func shiftDay(_ days: Int) {
        browser.day = DayStep.shifted(browser.day, by: days)
    }

    /// Tipo do vídeo tocando, que anterior e próximo seguem; nil com foto aberta ou se o dia não tem esse tipo.
    private var steppingKind: Recording.Kind? {
        guard browser.photoRecording == nil, let kind = player.recording?.kind,
              shown.contains(where: { $0.kind == kind }) else { return nil }
        return kind
    }

    /// Para onde anterior/próximo vão, a partir da foto aberta ou do vídeo tocando; nil = não há.
    private func neighbor(forward: Bool) -> Recording? {
        let playing = player.recording.flatMap { playing in browser.recordings.first { $0.id == playing.id } }
        let clock = player.clock.flatMap { Calendar.current.isDate($0, inSameDayAs: browser.day) ? $0 : nil }
        // Só olha o disco quando o filtro pede.
        let saved: Set<String> = browser.filter.onlyDownloaded ? savedNames : []
        let list = browser.filter.playable(browser.recordings, playing: steppingKind, downloaded: saved)
        return RecordingSequence.neighbor(of: browser.photoRecording ?? playing, at: clock, in: list, forward: forward)
    }

    /// Anterior (`false`) ou próximo (`true`): botões da barra e ⇧← ⇧→.
    private func step(forward: Bool) {
        guard let match = neighbor(forward: forward) else { return }
        browser.selectWithoutPlaying(match.id)
        play(match)
    }

    /// Clique na linha do tempo: toca o trecho escolhido por `RecordingSequence.recording(at:)`, do ponto de
    /// `TimelineClick` (`direct`: sempre do momento pedido). Na faixa de um tipo, troca para ele mesmo que outro esteja
    /// tocando (~8 px de folga).
    @discardableResult
    private func play(at date: Date, preferring kind: Recording.Kind?, tolerance: TimeInterval = 0,
                      direct: Bool = false) -> Recording? {
        guard let camera,
              let match = RecordingSequence.recording(at: date, in: shown, preferring: kind,
                                                      tolerance: tolerance) else { return nil }
        // Pausado, mudar a agulha dentro do mesmo vídeo só mostra a imagem do ponto.
        let paused = player.status == .paused && player.recording?.id == match.id && player.camera?.id == camera.id
        let start = browser.click(match, camera: camera.id, at: date, direct: direct || paused) {
            isOnMac(match, camera: camera, at: $0)
        }
        willPlay(match)
        if match.isPhoto {
            player.stop()
            playerFocused = true
            Task { await browser.showPhoto(match, camera: camera) }
            return match
        }
        browser.closePhoto()
        playerFocused = true
        // Depois de `willPlay`, que esquece o aviso do clique anterior.
        if !direct { timelineZoom.expectClick(at: start.timeIntervalSince(Calendar.current.startOfDay(for: browser.day))) }
        browser.openLatest { await startVideo(match, camera: camera, from: start, paused: paused) }
        return match
    }

    /// Baixado por inteiro ou com o ponto já guardado: o vídeo vai até lá sem esperar o equipamento.
    private func isOnMac(_ recording: Recording, camera: Camera, at point: Date) -> Bool {
        (downloaded.file(of: recording, camera: camera) != nil && !downloaded.isPartial(recording, camera: camera))
            || PlaybackCache.shared.peek(PlaybackCache.key(recording, camera), covering: point) != nil
    }

    private func play(_ recording: Recording) {
        guard let camera else { return }
        willPlay(recording)
        if recording.isPhoto {
            player.stop()
            playerFocused = true
            Task { await browser.showPhoto(recording, camera: camera) }
            return
        }
        browser.closePhoto()
        playerFocused = true
        browser.openLatest { await startVideo(recording, camera: camera) }
    }

    /// Clique na barra fina de um arquivo baixado: toca do ponto.
    private func play(_ recording: Recording, from date: Date) {
        guard let camera else { return }
        browser.selectWithoutPlaying(recording.id)
        willPlay(recording)
        browser.closePhoto()
        playerFocused = true
        browser.openLatest { await startVideo(recording, camera: camera, from: RecordingSequence.start(of: recording, at: date)) }
    }

    /// Tocar um arquivo da lista Downloads. Se ele é de outra câmera, a tela vai para ela antes.
    private func playFile(_ file: PlayableFile) {
        guard FileManager.default.fileExists(atPath: file.url.path) else {
            return browser.notify(String(localized: "O arquivo não está mais na pasta em que foi salvo."))
        }
        let owner = file.camera.id
        if camera?.id != owner {
            if isGroup, groupChannels.contains(where: { $0.id == owner }) {
                browser.selectChannel(owner)
            } else if hasBothSources, let selected = selectedCamera,
                      selected.id == owner || store.linkedChannel(for: selected)?.id == owner {
                popovers.useCard = selected.id == owner
            } else if store.cameras.contains(where: { $0.id == owner }) {
                return onOpenFile(file)
            }
        }
        show(file)
    }

    /// Com a câmera certa na tela: vai para o dia do arquivo e toca. A busca do dia segue à parte.
    private func show(_ file: PlayableFile) {
        // Com a tabela por cima, o vídeo tocaria escondido e pausado.
        files.expanded = false
        browser.closePhoto()
        if browser.photos { browser.photos = false }
        if browser.stream != file.recording.stream { browser.stream = file.recording.stream }
        if !Calendar.current.isDate(browser.day, inSameDayAs: file.recording.begin) {
            browser.alarmMarker = nil
            browser.day = file.recording.begin
        }
        browser.selectWithoutPlaying(file.listed.id)
        willPlay(file.recording)
        playerFocused = true
        browser.openLatest { await startVideo(file.recording, camera: file.camera, file: file) }
    }

    private var sequenceScreen: SequenceController.Screen {
        SequenceController.Screen(browser: browser, player: player, camera: { camera }, shown: { shown },
                                  searchKey: { searchKey }, search: { await searchDay() },
                                  play: { playFollowing($0, from: $1) })
    }

    /// O trecho que vem depois: marca na lista e toca com a mesma velocidade, som e lente.
    private func playFollowing(_ recording: Recording, from start: Date) {
        guard let camera else { return }
        browser.selectWithoutPlaying(recording.id)
        willPlay(recording)
        browser.openLatest { await startVideo(recording, camera: camera, from: start) }
    }

    /// Botão do aviso do fim do trecho.
    private func continueAfterEnd(_ offer: ContinueOffer) {
        playerFocused = true
        switch offer {
        case let .recording(next, _): playFollowing(next, from: sequence.offerStart ?? next.begin)
        case let .nextDay(day): sequence.openDay(day, screen: sequenceScreen)
        case .endOfDay: break
        }
    }

    /// Todo vídeo aberto pela tela passa por aqui: guarda a divisão da câmera da lista e liga (ou desliga) a segunda
    /// camada antes de tocar. Mudar isso com um vídeo aberto faria a sessão saltar, e um vídeo pausado voltaria a
    /// tocar: o anterior para antes.
    private func startVideo(_ recording: Recording, camera: Camera, from start: Date? = nil,
                            paused: Bool = false, file: PlayableFile? = nil) async {
        // O vídeo tem prioridade sobre a geração e a medição.
        dayCovers.covers.videoWillOpen()
        measure.stop()
        sequence.videoStarted(browser)
        if let selected = selectedCamera {
            lens.videoOpened(selected)
            let mirrored = selected.split != nil
            if player.mirrored != mirrored {
                player.stop()
                player.mirrored = mirrored
            }
        }
        await player.play(recording, camera: camera, from: start, paused: paused, file: file)
    }

    /// Antes de tocar: o aviso do horário pedido some e, se o trecho é de outro tipo, anterior e próximo deixam o
    /// tipo escolhido.
    private func willPlay(_ recording: Recording) {
        browser.dismissNotice()
        browser.selectedOn = camera?.id
        timelineZoom.expectClick(at: nil)
        if let kind = browser.filter.kind, recording.kind != kind { browser.filter.kind = nil }
    }

    /// Enter no campo de horário, dentro do dia (e do canal) mostrado; false = não deu para entender.
    private func jump(to text: String) -> Bool {
        guard let second = TimeEntry.parse(text) else {
            browser.notify(String(localized: "Digite o horário como 16:32:08"))
            return false
        }
        guard camera != nil, !browser.searching else { return true }
        guard let last = shown.map(\.end).max() else {
            // Só baixados, e nenhum: o aviso é o do filtro, sem apagar o que já está na tela.
            if browser.filter.onlyDownloaded {
                if browser.message == nil { browser.notify(RecordingBrowser.noDownloadsNotice(photos: browser.photos)) }
                return true
            }
            // Dia vazio: vale o aviso que já está na tela.
            if browser.message == nil {
                browser.notify(browser.photos ? String(localized: "Nenhuma foto neste dia.")
                    : String(localized: "Nenhuma gravação neste dia."))
            }
            return true
        }
        let date = Calendar.current.startOfDay(for: browser.day).addingTimeInterval(second)
        guard let match = play(at: date, preferring: steppingKind, direct: true) else {
            browser.notify(String(localized: "Não há gravação depois das \(RecordingTimeline.clockText(last))"))
            return true
        }
        // O zoom acompanha o ponto novo.
        let shown = max(match.begin, date)
        timelineZoom.show(span: timelineZoom.span,
                          around: shown.timeIntervalSince(Calendar.current.startOfDay(for: browser.day)))
        if match.begin > date, !match.isPhoto {
            browser.notify(String(localized: "Sem gravação às \(RecordingTimeline.clockText(date)); tocando a partir de \(RecordingTimeline.clockText(match.begin))"))
        }
        return true
    }

    // MARK: - Player

    /// O que o botão Baixar baixa: o vídeo tocando ou a foto aberta. O arquivo junto só existe no Mac.
    private var downloadTarget: (recording: Recording, camera: Camera)? {
        if let photo = browser.photoRecording, let camera { return (photo, camera) }
        if !player.playsMerged, let recording = player.recording, let camera = player.camera { return (recording, camera) }
        return nil
    }

    private var currentIsDownloaded: Bool {
        guard let target = downloadTarget else { return false }
        return downloaded.file(of: target.recording, camera: target.camera) != nil && !currentIsPartial
    }

    /// Baixado enquanto ainda gravava: o Baixar volta a baixar.
    private var currentIsPartial: Bool {
        guard let target = downloadTarget else { return false }
        return downloaded.isPartial(target.recording, camera: target.camera)
    }

    /// Vídeo que está tocando (ou o escolhido na lista), para as tags.
    private var currentRecording: Recording? {
        if let playing = player.recording, browser.recordings.contains(where: { $0.id == playing.id }) { return playing }
        return browser.selected.flatMap { id in browser.recordings.first { $0.id == id } }
    }

    /// Busca o dia do alerta e toca a gravação que contém o momento (começando alguns segundos antes).
    private func openRequest() {
        guard let request, request.cameraID == cameraID, let camera else { return }
        self.request = nil
        if let file = request.file { return show(file) }
        open(camera: camera, at: request.date, exact: false)
    }

    /// Vai para o dia do momento, busca e toca a gravação que o contém. Alertas começam 5 s antes;
    /// um vídeo com tag começa no início dele (`exact`) ou, numa marca, no `second` marcado.
    private func open(camera: Camera, at date: Date, exact: Bool, second: TimeInterval? = nil) {
        sequence.abandonOpening()
        // Com a tabela por cima, o vídeo pedido tocaria escondido e pausado.
        files.expanded = false
        browser.openingRequest = true
        // Alerta ou vídeo com tag: o que ele pede tem de aparecer, baixado ou não.
        browser.filter.onlyDownloaded = false
        // Uma foto aberta não fica por cima do vídeo que vai tocar.
        browser.closePhoto()
        browser.day = date
        // Alerta: marca o horário na linha do tempo, e a agulha vai direto para ele.
        browser.alarmMarker = exact ? nil : date
        Task {
            let current = await browser.search(camera: camera)
            browser.openingRequest = false
            guard current else { return }
            if exact {
                let target = date.addingTimeInterval(1)
                // A de mesmo início é a que tem a tag; uma contínua que começou antes também cobre o momento.
                guard let match = browser.recordings.first(where: {
                    !$0.isPhoto && RecordingSequence.second($0.begin) == RecordingSequence.second(date)
                })
                    ?? browser.recordings.first(where: { $0.begin <= target && target <= $0.end })
                    ?? browser.recordings.first(where: { $0.begin >= target }) else {
                    if browser.message == nil { browser.message = String(localized: "Nenhuma gravação neste momento.") }
                    return
                }
                browser.selectWithoutPlaying(match.id)
                willPlay(match)
                let from = second.map { RecordingSequence.start(of: match, at: date.addingTimeInterval($0)) }
                await startVideo(match, camera: camera, from: from)
                return
            }
            // Qualquer trecho que tenha o horário do alerta (contínua, movimento ou alarme), começando bem nele.
            // A contínua vem primeiro: é a que tem também o que aconteceu antes e depois.
            let covering = browser.recordings.filter { $0.begin <= date && date <= $0.end }
            let order: [Recording.Kind] = [.regular, .alarm, .motion, .manual, .other]
            let best = covering.min { RecordingSequence.rank($0, order) < RecordingSequence.rank($1, order) }
            if let best {
                browser.selectWithoutPlaying(best.id)
                willPlay(best)
                await startVideo(best, camera: camera, from: max(date.addingTimeInterval(-2), best.begin))
                return
            }
            // Sem gravação bem no horário: o trecho mais perto (antes ou depois), avisando.
            guard let nearest = browser.recordings.min(by: {
                RecordingSequence.distance($0, to: date) < RecordingSequence.distance($1, to: date)
            }) else {
                if browser.message == nil { browser.message = String(localized: "Nenhuma gravação neste dia.") }
                return
            }
            willPlay(nearest)
            browser.notify(String(localized: "Sem gravação às \(date.formatted(date: .omitted, time: .standard)); tocando o trecho mais perto."))
            browser.selectWithoutPlaying(nearest.id)
            let from = nearest.end < date ? max(nearest.end.addingTimeInterval(-10), nearest.begin) : nearest.begin
            await startVideo(nearest, camera: camera, from: from)
        }
    }

    /// Foto do quadro atual (pausar antes ajuda a escolher o momento exato).
    private func takePhoto() {
        // Câmera dividida: sai a lente única ou a ampliada; com as duas sem zoom, a imagem inteira.
        let shot = lens.photoPart { ($0 == .bottom ? bottomZoom : zoom).scale > 1 }
        let shotZoom = shot == .bottom ? bottomZoom : zoom
        let zoomed = (lens.parts.isEmpty || shot != nil) && shotZoom.scale > 1
        let title = shot.flatMap { lens.camera?.title(for: $0) } ?? player.camera?.displayName ?? "Gravação"
        let stamp = (player.clock ?? Date()).formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))h\(minute: .twoDigits)m\(second: .twoDigits)s",
            timeZone: .current, calendar: .current))
        let name = "\(title) \(stamp)\(zoomed ? " zoom" : "")"
        do {
            if let url = try FrameSnapshot.save(from: player.layer.sampleBufferRenderer, name: name,
                                                zoom: zoomed ? shotZoom : nil, crop: shot ?? .full) {
                browser.photoMessage = String(localized: "Foto salva: \(url.lastPathComponent)")
            }
        } catch {
            browser.photoMessage = error.localizedDescription
        }
    }
}

/// O que para a medição das miniaturas, sem resultado.
private struct StopsCoverMeasure: ViewModifier {
    let measure: CoverMeasure
    /// Câmera, dia, stream, origem e vídeo/foto.
    let searchKey: String
    /// Canal escolhido no NVR inteiro.
    let channel: Camera.ID?
    /// Repetir ou tentar de novo não passam por `startVideo`.
    let usesDevice: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: searchKey) { measure.stop() }
            .onChange(of: channel) { measure.stop() }
            .onChange(of: usesDevice) { _, now in if now { measure.stop() } }
            .onReceive(DownloadQueue.shared.$turns) { measure.downloadsChanged($0.map { ($0.device, $0.state) }) }
    }
}

/// Leva o dia à geração das miniaturas e a faz soltar o equipamento.
private struct FeedsDayCovers: ViewModifier {
    let covers: DayCovers
    let input: DayCoversInput
    /// Garantia para o vídeo que pede ao equipamento sem avisar.
    let usesDevice: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: input, initial: true) {
                covers.show(input.recordings, camera: input.camera, context: input.context)
            }
            .onChange(of: usesDevice) { _, now in if now { covers.videoWillOpen() } }
            .onReceive(DownloadQueue.shared.$turns) { covers.downloadsChanged($0.map { ($0.device, $0.state) }) }
    }
}

/// A linha do tempo ampliada acompanha a agulha.
private struct FollowsNeedle: ViewModifier {
    @ObservedObject var second: PlaybackProgress.Second
    let zoom: TimelineZoom
    let day: Date

    func body(content: Content) -> some View {
        content.onChange(of: second.clock) { _, clock in
            if let clock { zoom.reveal(clock.timeIntervalSince(Calendar.current.startOfDay(for: day))) }
        }
    }
}
