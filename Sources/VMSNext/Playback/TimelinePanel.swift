import SwiftUI

/// De que câmera (ou NVR inteiro) a linha do tempo é.
struct TimelineCameras {
    /// Onde a busca é feita; no NVR inteiro, o canal escolhido.
    let camera: Camera?
    /// A câmera escolhida na lista (difere de `camera` quando as gravações vêm do NVR).
    let selected: Camera?
    let isGroup: Bool
    let channels: [Camera]
    let hasBothSources: Bool
    let fromNVR: Bool
}

/// Painel de baixo: origem e tipo, resumo do dia, horário e zoom, faixas, o dia em miniatura e a linha dos downloads.
struct TimelinePanel: View {
    @ObservedObject var browser: RecordingBrowser
    @ObservedObject var player: RecordingPlayer
    @ObservedObject var popovers: PlaybackPopovers
    @ObservedObject var timelineZoom: TimelineZoom
    @ObservedObject var tags: RecordingTags
    @ObservedObject var downloaded: DownloadedRecordings
    @ObservedObject var measure: CoverMeasure
    @ObservedObject var covers: DayCovers
    @ObservedObject private var queue = DownloadQueue.shared
    /// O formato de download, no menu ⋯.
    @ObservedObject private var preferences = AppPreferences.shared
    let cameras: TimelineCameras
    /// Altura da tela de Gravações: decide os tamanhos e quando as faixas dos canais rolam.
    let areaHeight: CGFloat
    /// Clique na linha do tempo.
    let onPlayAt: (_ date: Date, _ kind: Recording.Kind?, _ tolerance: TimeInterval) -> Void
    /// Clique numa marca de tag: toca dali.
    let onPlayMoment: (_ moment: TagMoment) -> Void
    /// Enter no campo de horário; false = não deu para entender.
    let onJump: (_ text: String) -> Bool
    /// O campo de horário devolve o foco à imagem.
    let onLeaveTimeField: () -> Void
    let onRefresh: () -> Void
    let onDiagnose: () -> Void
    let onMeasure: () -> Void
    /// "Ver fila": abre o painel Arquivos.
    let onShowQueue: () -> Void

    @StateObject private var timeText = TimeFieldText()

    private var camera: Camera? { cameras.camera }
    private var low: Bool { areaHeight < 640 }
    private var hasTimeline: Bool { cameras.isGroup || camera != nil }

    /// Hora do vídeo, só se for do dia mostrado.
    private var clock: Date? {
        player.clock.flatMap { Calendar.current.isDate($0, inSameDayAs: browser.day) ? $0 : nil }
    }

    /// Arquivos da câmera (ou do canal escolhido) que estão no Mac.
    private var savedNames: Set<String> {
        camera.map { downloaded.downloadedFiles(in: browser.recordings, camera: $0) } ?? []
    }

    /// A lista à vista, pelo filtro "só baixados".
    private var shown: [Recording] {
        browser.filter.onlyDownloaded ? browser.shown(downloaded: savedNames) : browser.recordings
    }

    /// Um canal do NVR, pelo mesmo filtro, e os arquivos dele que estão no Mac.
    private func shown(channel: Camera) -> (list: [Recording], saved: Set<String>) {
        let all = browser.channelRecordings[channel.id] ?? []
        let saved = downloaded.downloadedFiles(in: all, camera: channel)
        return (browser.filter.visible(all, downloaded: saved), saved)
    }

    /// Filtro ligado e nada à vista (no NVR inteiro, em nenhum canal).
    private var noDownloads: Bool {
        guard browser.filter.onlyDownloaded else { return false }
        if !cameras.isGroup { return shown.isEmpty }
        return cameras.channels.allSatisfy { shown(channel: $0).list.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: low ? 6 : Space.s) {
            sourceRow
            if hasTimeline {
                toolRow
                timeline
                if timelineZoom.isZoomed {
                    DayOverview(day: browser.day, recordings: shown, photos: browser.photos,
                                playhead: player.progress.second, zoom: timelineZoom)
                        .padding(.leading, RecordingTimeline.labelWidth)
                }
            }
            if let message = browser.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            if let note = covers.note {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            // À parte do aviso do equipamento, que não é apagado por este.
            let empty = RecordingBrowser.noDownloadsNotice(photos: browser.photos)
            if hasTimeline, noDownloads, browser.message != empty {
                Text(empty).font(.caption).foregroundStyle(.secondary)
            }
            if let progress = measure.progress {
                HStack(spacing: Space.s) {
                    Text("Medindo miniaturas: \(progress.done) de \(progress.total)")
                        .font(.caption)
                        .monospacedDigit()
                    Spacer(minLength: 0)
                    Button("Parar") { measure.stop() }.controlSize(.small)
                }
            }
            DownloadStrip(onShowQueue: onShowQueue)
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, low ? Space.s : Space.m)
        .background(Theme.surface)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: - Origem e tipo

    private var sourceRow: some View {
        HStack(spacing: Space.s) {
            if !hasTimeline {
                Label("Escolha uma câmera ou canal na lista ao lado.", systemImage: "arrow.left")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                if cameras.hasBothSources {
                    Segments(String(localized: "Origem"), selection: $popovers.useCard, collapses: true,
                             [Segment(false, "NVR", icon: "server.rack", help: String(localized: "NVR: gravações guardadas no gravador")),
                              Segment(true, String(localized: "Cartão"), icon: "sdcard",
                                      help: String(localized: "Cartão: gravações guardadas na própria câmera"))])
                } else if !cameras.isGroup, cameras.fromNVR, let selectedCamera = cameras.selected {
                    Text("gravações de \(selectedCamera.name) no NVR")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help("Esta câmera está configurada para buscar as gravações no NVR (Editar câmera → Gravações).")
                }
                // Imagem grande e imagem pequena no mesmo quadro: alta qualidade e arquivo menor.
                Segments(String(localized: "Stream"), selection: $browser.stream, collapses: true,
                         [Segment(0, String(localized: "Principal"), icon: "rectangle.inset.filled",
                                  help: String(localized: "Principal: alta qualidade")),
                          Segment(1, String(localized: "Extra"), icon: "rectangle.center.inset.filled",
                                  help: String(localized: "Extra: arquivo menor"))])
                Segments(String(localized: "Tipo de arquivo"), selection: $browser.photos, collapses: true,
                         [Segment(false, String(localized: "Vídeo"), icon: "film",
                                  help: String(localized: "Vídeos guardados no equipamento")),
                          Segment(true, String(localized: "Foto"), icon: "photo",
                                  help: String(localized: "Fotos guardadas no equipamento"))])
            }
            if browser.searching { ProgressView().controlSize(.small) }
            Spacer(minLength: 0)
            moreMenu
        }
        // Área baixa: controles menores, para o vídeo não perder altura.
        .controlSize(low ? .small : .regular)
    }

    private var moreMenu: some View {
        Menu {
            Button("Buscar de novo") { onRefresh() }
                .disabled(!hasTimeline || browser.searching)
            Menu("Informações do vídeo") {
                Text(player.info)
            }
            .disabled(player.info.isEmpty)
            Button("Formato de download: \(preferences.recordingFormat.label)…") { popovers.format = true }
            Button("Diagnóstico da busca…") { onDiagnose() }
                .disabled(camera == nil || browser.searching)
            Button("Medir miniaturas…") { onMeasure() }
                .disabled(!canMeasure)
        } label: {
            Image(systemName: "ellipsis").frame(height: 16)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Mais opções")
        .accessibilityLabel("Mais opções")
        .sheet(isPresented: $popovers.format) {
            DownloadFormatSheet(format: $preferences.recordingFormat).sheetControls()
        }
    }

    /// Há o que medir e o equipamento está livre.
    private var canMeasure: Bool {
        guard let camera, !camera.isOnvif, !browser.photos, !browser.searching, !player.usesDevice,
              measure.progress == nil, covers.phase == .idle, browser.holds(camera),
              !CoverMeasureRules.downloading(camera, jobs: queue.turns.map { ($0.device, $0.state) }) else { return false }
        // Os que já estão no Mac não são medidos.
        return !CoverMeasureRules.sample(browser.recordings, saved: savedNames).isEmpty
    }

    // MARK: - Resumo, horário e zoom

    private var toolRow: some View {
        // Contado uma vez por desenho: o texto, a dica e o VoiceOver usam o mesmo.
        let summary = self.summary
        return HStack(spacing: Space.s) {
            summaryLine(summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                // Sobra lugar para o tipo seguido; gerando, a contagem tem preferência.
                .frame(minWidth: browser.filter.kind != nil && covers.phase == .idle ? 60 : 0, maxWidth: .infinity,
                       alignment: .leading)
                .help(summary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(summary)
            macButtons
            timeField
            Segments(String(localized: "Zoom da linha do tempo"), selection: zoomPreset,
                     zip(TimelineZoom.presets, ["24 h", "6 h", "1 h", "15 min"]).map { Segment($0, $1) })
            .help("Quanto do dia aparece (ou role a roda do mouse em cima da linha do tempo)")
            HStack(spacing: Space.xxs) {
                // Para quem não tem roda lateral no mouse: anda meia janela para cada lado (ou arraste a linha).
                panButton("chevron.left", help: String(localized: "Voltar na linha do tempo (ou arraste a linha para os lados)")) {
                    timelineZoom.pan(by: -timelineZoom.span / 2)
                }
                .disabled(!timelineZoom.isZoomed || timelineZoom.atStart)
                panButton("chevron.right", help: String(localized: "Avançar na linha do tempo (ou arraste a linha para os lados)")) {
                    timelineZoom.pan(by: timelineZoom.span / 2)
                }
                .disabled(!timelineZoom.isZoomed || timelineZoom.atEnd)
            }
        }
        .controlSize(.small)
    }

    /// Com um tipo escolhido e sem espaço para o resumo inteiro, fica só o tipo seguido, para o nome não sumir.
    @ViewBuilder
    private func summaryLine(_ summary: Text) -> some View {
        if let kind = browser.filter.kind {
            ViewThatFits(in: .horizontal) {
                summary
                Text("Seguindo \(kind.label)").fontWeight(.semibold).foregroundStyle(kind.color)
            }
        } else {
            summary
        }
    }

    /// "Anterior e próximo seguem …" (com um tipo escolhido) e quantos há de cada tipo no dia.
    private var summary: Text {
        let counts = Text(DaySummary(shown, photos: browser.photos).text)
        guard let kind = browser.filter.kind else { return counts }
        let follow = Text("Anterior e próximo seguem \(kind.label)").fontWeight(.semibold).foregroundStyle(kind.color)
        return Text("\(follow) · \(counts)")
    }

    /// Quantos há de cada tipo, contados numa passada só.
    struct DaySummary {
        let text: String

        init(_ recordings: [Recording], photos: Bool) {
            guard !recordings.isEmpty else {
                text = ""
                return
            }
            if photos {
                let count = recordings.count
                text = count == 1 ? String(localized: "1 foto") : String(localized: "\(count) fotos")
                return
            }
            var counts: [Recording.Kind: Int] = [:]
            for recording in recordings { counts[recording.kind, default: 0] += 1 }
            text = Recording.Kind.timelineOrder.compactMap { kind -> String? in
                guard let count = counts[kind] else { return nil }
                let one = count == 1
                switch kind {
                case .alarm: return one ? String(localized: "1 alarme") : String(localized: "\(count) alarmes")
                case .motion: return one ? String(localized: "1 movimento") : String(localized: "\(count) movimentos")
                case .manual: return one ? String(localized: "1 manual") : String(localized: "\(count) manuais")
                case .regular: return one ? String(localized: "1 contínua") : String(localized: "\(count) contínuas")
                case .other: return one ? String(localized: "1 gravação") : String(localized: "\(count) gravações")
                }
            }.joined(separator: ", ")
        }
    }

    /// "Baixados" e miniaturas: sem espaço, um e depois o outro ficam só com ícone e número, e nada sai da janela.
    private var macButtons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s) {
                downloadedToggle(compact: false)
                coversButton(compact: false)
            }
            HStack(spacing: Space.s) {
                downloadedToggle(compact: false)
                coversButton(compact: true)
            }
            HStack(spacing: Space.s) {
                downloadedToggle(compact: true)
                coversButton(compact: true)
            }
        }
        .layoutPriority(1)
    }

    /// Liga o filtro "só baixados". Sem nenhum no Mac, só serve para desligar.
    private func downloadedToggle(compact: Bool) -> some View {
        let saved = savedNames
        let count = browser.recordings.filter { saved.contains($0.fileName) }.count
        let isOn = browser.filter.onlyDownloaded
        let name = String(localized: "Baixados (\(count))")
        let help = isOn ? String(localized: "Mostrar todos os trechos") : String(localized: "Mostrar só o que já está no Mac")
        return Toggle(isOn: $browser.filter.onlyDownloaded) {
            Label(compact ? "\(count)" : name, systemImage: "arrow.down.circle")
                .labelStyle(.titleAndIcon)
        }
        .toggleStyle(.app)
        .fixedSize()
        .disabled(count == 0 && !isOn)
        .help(compact ? "\(name)\n\(help)" : help)
        .accessibilityLabel(name)
    }

    /// Botão das miniaturas, ao lado de "Baixados".
    @ViewBuilder
    private func coversButton(compact: Bool) -> some View {
        if let camera,
           DayCoversButton.isShown(camera: camera, photos: browser.photos,
                                   hasVideos: browser.holds(camera) && browser.recordings.contains { !$0.isPhoto },
                                   phase: covers.phase)
        {
            let state = DayCoversButton.of(covers.phase, left: covers.left, scope: .of(camera),
                                           measuring: measure.progress != nil, searching: browser.searching)
            DayCoversButtonView(state: state, compact: compact) {
                if state.stops { covers.stop() } else { covers.start() }
            }
        }
    }

    private var timeField: some View {
        HStack(spacing: 6) {
            Image(systemName: "clock").foregroundStyle(.secondary).accessibilityHidden(true)
            ClockField(second: player.progress.second, day: browser.day, text: timeText,
                       onSubmit: onJump, onDone: onLeaveTimeField)
                .frame(width: 66)
        }
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: ControlMetrics.radius).fill(Theme.control))
        .overlay(RoundedRectangle(cornerRadius: ControlMetrics.radius).strokeBorder(Theme.stroke))
    }

    /// Marca o zoom pronto que está à vista; no zoom livre (roda do mouse), nenhum.
    private var zoomPreset: Binding<TimeInterval?> {
        Binding(get: { TimelineZoom.presets.first { abs($0 - timelineZoom.span) <= 1 } },
                set: { span in
                    guard let span else { return }
                    // Centraliza na agulha; sem ela, no meio da parte à vista.
                    let needle = clock.map { $0.timeIntervalSince(Calendar.current.startOfDay(for: browser.day)) }
                    timelineZoom.show(span: span, around: needle ?? timelineZoom.start + timelineZoom.span / 2)
                })
    }

    private func panButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 16, height: 16)
        }
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: - Faixas

    private var timeline: some View {
        RecordingTimeline(day: browser.day, rows: rows, camera: camera, rowHeight: rowHeight,
                          maxRowsHeight: cameras.isGroup ? areaHeight * 0.4 : .infinity,
                          zoom: timelineZoom, playhead: player.progress.second, alarm: browser.alarmMarker,
                          playing: player.recording?.id,
                          activeKind: cameras.isGroup ? nil : player.recording?.kind,
                          filterKind: browser.filter.kind, chosenChannel: browser.groupChannel, photos: browser.photos,
                          onPlayMoment: { moment, channel in
                              if let channel { browser.selectChannel(channel.id) }
                              onPlayMoment(moment)
                          },
                          onRemoveMoment: { moment, channel in
                              if let owner = channel ?? camera { tags.removeMoment(moment, camera: owner) }
                          },
                          onToggleKind: { browser.filter.kind = browser.filter.kind == $0 ? nil : $0 },
                          onChooseChannel: { browser.selectChannel($0) },
                          secondClickHint: needsSecondClick) { date, row, tolerance in
            if let channel = row?.channel { browser.selectChannel(channel.id) }
            onPlayAt(date, row?.kind, tolerance)
        }
    }

    /// Trecho já escolhido que não está no Mac neste ponto. Só memória: é chamado a cada movimento do mouse.
    private func needsSecondClick(_ recording: Recording, camera: Camera, saved: Bool, at point: Date) -> Bool {
        browser.isChosen(recording.id, camera: camera.id)
            && !(saved && !downloaded.grew(recording, camera: camera))
            && PlaybackCache.shared.peek(PlaybackCache.key(recording, camera), covering: point) == nil
    }

    private var rows: [TimelineRow] {
        if cameras.isGroup {
            return cameras.channels.map { channel in
                let (list, saved) = shown(channel: channel)
                return TimelineRow(kind: nil, channel: channel, recordings: list,
                                   tagged: tags.taggedFiles(in: list, camera: channel),
                                   downloaded: saved,
                                   moments: tags.moments(in: list, camera: channel))
            }
        }
        guard let camera else { return [] }
        let list = shown
        let tagged = tags.taggedFiles(in: list, camera: camera)
        let saved = savedNames
        let present = Set(list.map(\.kind))
        let kinds = Recording.Kind.timelineOrder.filter { present.contains($0) }
        return (kinds.isEmpty ? [.regular] : kinds).map { kind in
            let ofKind = list.filter { $0.kind == kind }
            return TimelineRow(kind: kind, recordings: ofKind, tagged: tagged, downloaded: saved,
                               moments: tags.moments(in: ofKind, camera: camera))
        }
    }

    private var rowHeight: CGFloat {
        if cameras.isGroup { return low ? 20 : 26 }
        if low { return 32 }
        return Set(shown.map(\.kind)).count >= 4 ? 34 : 40
    }
}

/// O campo de horário com a hora do vídeo, se for do dia mostrado.
private struct ClockField: View {
    @ObservedObject var second: PlaybackProgress.Second
    let day: Date
    let text: TimeFieldText
    let onSubmit: (_ text: String) -> Bool
    let onDone: () -> Void

    var body: some View {
        let clock = second.clock.flatMap { Calendar.current.isDate($0, inSameDayAs: day) ? $0 : nil }
        TimeJumpField(model: text, clock: clock.map(RecordingTimeline.clockText) ?? "", onSubmit: onSubmit, onDone: onDone)
    }
}
