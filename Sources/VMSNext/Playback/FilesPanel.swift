import AppKit
import SwiftUI

/// Estado do painel Arquivos. Se ele está aberto, quem sabe é o `ContentUIState`.
final class FilesState: ObservableObject {
    /// Tabela por cima do vídeo e da linha do tempo.
    @Published var expanded = false
    /// Filtro por tipo, só do painel.
    @Published var kind: Recording.Kind?
    /// Escolhidos na tabela.
    @Published var picked: Set<Recording.ID> = []
    /// Com o mouse sobre a lista, ela não rola sozinha.
    var hovering = false
    /// Seta do teclado: rola mesmo com o mouse em cima.
    var steppedByKey = false
}

/// Quanto o painel toma da janela.
enum FilesLayout {
    static let width: CGFloat = 302
    /// Recolhe a lista de câmeras para o painel caber.
    static func squeezesList(windowWidth: CGFloat, open: Bool) -> Bool { open && windowWidth <= 1230 }
    /// Janela estreita: o painel fica por cima do vídeo.
    static func overlaysVideo(windowWidth: CGFloat) -> Bool { windowWidth <= 980 }
}

/// Textos de quantidade, tamanho e duração.
enum FilesSummary {
    /// "12 vídeos, 340 MB"; vazio sem nenhum.
    static func text(_ list: [Recording], photos: Bool) -> String {
        guard !list.isEmpty else { return "" }
        let count = list.count
        let number = photos ? (count == 1 ? String(localized: "1 foto") : String(localized: "\(count) fotos"))
                            : (count == 1 ? String(localized: "1 vídeo") : String(localized: "\(count) vídeos"))
        return "\(number), \(size(sizeKB: list.reduce(0) { $0 + $1.sizeKB }))"
    }

    static func size(sizeKB: Int) -> String {
        let mb = Double(sizeKB) / 1024
        if mb >= 1024 { return String(format: "%.1f GB", mb / 1024) }
        return String(format: mb >= 10 ? "%.0f MB" : "%.1f MB", mb)
    }

    /// "1:05" ou "1:02:05".
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds.rounded()), 0)
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}

/// Regras da lista do painel.
enum FilesList {
    /// Tipos que existem no dia, na ordem das faixas.
    static func kinds(in list: [Recording]) -> [Recording.Kind] {
        let present = Set(list.map(\.kind))
        return Recording.Kind.timelineOrder.filter { present.contains($0) }
    }

    /// Um tipo que o dia não tem vale como "Todos".
    static func visible(_ list: [Recording], kind: Recording.Kind?) -> [Recording] {
        guard let kind, list.contains(where: { $0.kind == kind }) else { return list }
        return list.filter { $0.kind == kind }
    }

    /// Para onde as setas levam; nil = já está na ponta.
    static func moved(from id: Recording.ID?, in list: [Recording], forward: Bool) -> Recording? {
        guard let index = list.firstIndex(where: { $0.id == id }) else { return forward ? list.first : list.last }
        let next = index + (forward ? 1 : -1)
        return list.indices.contains(next) ? list[next] : nil
    }

    /// Dos escolhidos à vista, os que ainda não estão no Mac por inteiro nem na fila.
    static func downloadable(_ list: [Recording], picked: Set<Recording.ID>, isWhole: (Recording) -> Bool,
                             isQueued: (Recording) -> Bool) -> [Recording]
    {
        list.filter { picked.contains($0.id) && !isWhole($0) && !isQueued($0) }
    }
}

/// Vídeo e linha do tempo com o painel ao lado; expandido, a tabela por cima de tudo.
struct FilesColumns<Main: View>: View {
    /// Painel ao lado (não em janela estreita).
    let side: Bool
    let expanded: Bool
    let panel: (_ expanded: Bool) -> FilesPanel
    @ViewBuilder let main: Main

    var body: some View {
        HStack(spacing: 0) {
            main
            if side {
                Divider()
                // Expandido, o painel continua aqui embaixo (coberto): na volta não é refeito.
                panel(false)
                    .frame(width: FilesLayout.width)
            }
        }
        .overlay {
            if expanded { panel(true) }
        }
    }
}

/// A tabela entra um ciclo depois do resto do painel expandido, que aparece na hora.
private final class TableGate: ObservableObject {
    @Published var ready = false
}

/// Arquivos: os gravados no dia, para tocar ou baixar. Ao lado do vídeo ou, expandido, como tabela por cima dele.
struct FilesPanel: View {
    @ObservedObject var browser: RecordingBrowser
    @ObservedObject var downloaded: DownloadedRecordings
    @ObservedObject var files: FilesState
    /// Já pelo filtro "só baixados".
    let recordings: [Recording]
    let camera: Camera?
    let expanded: Bool
    let onPlay: (Recording) -> Void
    /// Clique na barra fina de um baixado.
    let onPlayFrom: (Recording, Date) -> Void
    /// Toca um arquivo da lista Downloads, de qualquer câmera e dia.
    let onPlayFile: (PlayableFile) -> Void
    let onClose: () -> Void
    // Os de sempre; os testes passam os deles.
    @ObservedObject var previews = RecordingPreviews.shared
    var queue = DownloadQueue.shared
    var dayFormat = AppPreferences.shared.dayFormat
    /// O dos próximos downloads.
    var format = AppPreferences.shared.recordingFormat
    /// Lista ao lado escondida sob a tabela: continua montada, mas não responde a nada.
    var covered = false

    @StateObject private var gate = TableGate()
    @Environment(\.previewBubble) private var bubble

    private var list: [Recording] { FilesList.visible(recordings, kind: files.kind) }

    var body: some View {
        VStack(spacing: 0) {
            header
            filters
            Divider()
            content
            DownloadsList(queue: queue, onPlay: onPlayFile)
        }
        .background(Theme.sidebar)
        // `disabled` tira o foco do teclado; a opacidade zero, o desenho e as dicas.
        .opacity(covered ? 0 : 1)
        .disabled(covered)
        .allowsHitTesting(!covered)
        .accessibilityHidden(covered)
        .onChange(of: covered) {
            guard covered else { return }
            files.hovering = false
            bubble?.hide()
        }
        // Tipo que não existe no dia novo volta para "Todos" (só depois de a busca acabar).
        .onChange(of: browser.searching) { dropMissingKind() }
        .onChange(of: FilesList.kinds(in: recordings)) { dropMissingKind() }
    }

    private func dropMissingKind() {
        guard !browser.searching, let kind = files.kind, !recordings.contains(where: { $0.kind == kind }) else { return }
        files.kind = nil
    }

    // MARK: - Cabeçalho e filtros

    private var header: some View {
        HStack(spacing: Space.s) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Arquivos").font(AppFont.heading)
                if let camera {
                    Text("\(camera.displayName) · \(Self.origin(camera)) · \(dayFormat.text(browser.day, year: false))")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
            Button(expanded ? "Recolher" : "Expandir") { files.expanded.toggle() }
                .controlSize(.small)
                .help(expanded ? String(localized: "Voltar para o vídeo") : String(localized: "Ver em tabela e escolher vários"))
            Button(action: onClose) { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("Fechar os arquivos")
                .accessibilityLabel("Fechar os arquivos")
        }
        .padding(.leading, Space.m)
        .padding([.trailing, .vertical], Space.s)
    }

    /// De onde vêm as gravações deste equipamento.
    static func origin(_ camera: Camera) -> String {
        camera.group != nil ? "NVR" : String(localized: "Cartão")
    }

    private var filters: some View {
        let layout = expanded ? AnyLayout(HStackLayout(spacing: Space.m)) : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s))
        return layout {
            kindFilter
            downloadedToggle
            if expanded { Spacer(minLength: 0) }
        }
        .controlSize(.small)
        .padding(.horizontal, Space.m)
        .padding(.bottom, Space.s)
    }

    private var kindFilter: some View {
        let kinds = FilesList.kinds(in: recordings)
        let selection = Binding<Recording.Kind?>(get: { files.kind.flatMap { kinds.contains($0) ? $0 : nil } },
                                                 set: { files.kind = $0 })
        let options = [Segment(Recording.Kind?.none, String(localized: "Todos"))] + kinds.map { Segment(Optional($0), $0.label) }
        return ViewThatFits(in: .horizontal) {
            Segments(String(localized: "Tipo"), selection: selection, options)
            Menu {
                Picker("Tipo", selection: selection) {
                    ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                MenuLabel(title: selection.wrappedValue?.label ?? String(localized: "Todos"))
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Tipo")
        }
    }

    /// O mesmo filtro "só baixados" da linha do tempo, com a soma do que está no Mac.
    private var downloadedToggle: some View {
        let names = camera.map { downloaded.downloadedFiles(in: browser.recordings, camera: $0) } ?? []
        let saved = browser.recordings.filter { names.contains($0.fileName) }
        let isOn = browser.filter.onlyDownloaded
        return Toggle(isOn: $browser.filter.onlyDownloaded) {
            HStack(spacing: Space.s) {
                Label("Baixados", systemImage: "arrow.down.circle").labelStyle(.titleAndIcon)
                if !expanded { Spacer(minLength: 0) }
                Text(FilesSummary.text(saved, photos: browser.photos)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: expanded ? nil : .infinity)
        }
        .toggleStyle(.app)
        .disabled(saved.isEmpty && !isOn)
        .help(isOn ? String(localized: "Mostrar todos os trechos") : String(localized: "Mostrar só o que já está no Mac"))
    }

    // MARK: - Lista

    @ViewBuilder
    private var content: some View {
        if list.isEmpty {
            VStack(spacing: Space.s) {
                if browser.searching {
                    ProgressView().controlSize(.small)
                } else {
                    Text(emptyText).font(AppFont.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .padding(Space.l)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if expanded {
            if gate.ready {
                FilesTable(browser: browser, downloaded: downloaded, files: files, list: list, camera: camera,
                           onPlay: onPlay, queue: queue, format: format)
            } else {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onAppear { DispatchQueue.main.async { [gate] in gate.ready = true } }
            }
        } else {
            rows
        }
    }

    private var emptyText: String {
        if camera == nil { return String(localized: "Escolha uma câmera ou canal na lista ao lado.") }
        if browser.filter.onlyDownloaded { return RecordingBrowser.noDownloadsNotice(photos: browser.photos) }
        return browser.photos ? String(localized: "Nenhuma foto neste dia.") : String(localized: "Nenhuma gravação neste dia.")
    }

    private var rows: some View {
        // Uma vez por desenho e já guardado: o painel se redesenha com o relógio do vídeo, sem ler o disco.
        let saved = camera.map { downloaded.downloadedFiles(in: browser.recordings, camera: $0) } ?? []
        return ScrollViewReader { proxy in
            ScrollView {
                // Os lugares na fila mudam sem redesenhar o painel; a porcentagem, só a linha que baixa.
                Watching(object: queue.places) {
                    LazyVStack(spacing: Space.xxs) {
                        // O pedido vai junto com a gravação: só assim a linha é refeita quando ele muda.
                        ForEach(items) { item in
                            row(item.recording, saved: saved.contains(item.recording.fileName), request: item.request)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, Space.xs)
                }
            }
            .onHover { files.hovering = $0 && !covered }
            .onDisappear { files.hovering = false }
            .onAppear { if let id = browser.selected { proxy.scrollTo(id) } }
            .onChange(of: browser.selected) {
                let byKey = files.steppedByKey
                files.steppedByKey = false
                if let id = browser.selected, byKey || !files.hovering { proxy.scrollTo(id) }
                // Só as setas mudam a seleção sem marcar: as outras já tocam (ou não devem tocar do início).
                // A marca é gasta mesmo coberta, para não valer na próxima seleção; coberta, a lista não toca nada.
                if browser.consumeSuppressedPlay() || covered { return }
                if let recording = list.first(where: { $0.id == browser.selected }) { onPlay(recording) }
            }
        }
    }

    private struct Item: Identifiable {
        let recording: Recording
        let request: FileRequest?
        var id: Recording.ID { recording.id }
    }

    private var items: [Item] {
        list.map { recording in
            Item(recording: recording, request: camera.map { FileRequest(recording, camera: $0, queue: queue) })
        }
    }

    private func row(_ recording: Recording, saved: Bool, request: FileRequest?) -> some View {
        let partial = saved && (camera.map { downloaded.grew(recording, camera: $0) } ?? false)
        return FileRow(recording: recording, selected: browser.selected == recording.id,
                       downloaded: saved, partial: partial,
                       savedFormat: saved ? camera.flatMap { downloaded.formatName(of: recording, camera: $0) } : nil,
                       cover: camera.flatMap { previews.cover(of: recording, camera: $0) },
                       camera: camera,
                       request: request, format: format,
                       onPlay: { play(recording) },
                       onPlayFrom: { onPlayFrom(recording, $0) },
                       onDownload: { if let camera { browser.download(recording, camera: camera) } },
                       onDownloadAgain: { downloadAgain(recording, $0) },
                       onReveal: { reveal(recording) },
                       onCancel: { queue.cancel($0) },
                       onRetry: { queue.retry($0) })
            .contextMenu {
                Button(recording.isPhoto ? "Abrir" : "Reproduzir") { play(recording) }
                if saved {
                    Button("Mostrar no Finder") { reveal(recording) }
                    DownloadAgainButtons(isPhoto: recording.isPhoto) { downloadAgain(recording, $0) }
                } else {
                    Button(recording.isPhoto ? String(localized: "Baixar a foto") : format.downloadTitle) {
                        if let camera { browser.download(recording, camera: camera) }
                    }
                }
            }
    }

    private func downloadAgain(_ recording: Recording, _ format: DownloadFormat?) {
        if let camera { browser.download(recording, camera: camera, again: true, format: format) }
    }

    /// Só no clique procura o arquivo; se ele sumiu, não faz nada.
    private func reveal(_ recording: Recording) {
        guard let camera, let url = downloaded.file(of: recording, camera: camera) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Clique na linha: toca mesmo que já seja a marcada.
    private func play(_ recording: Recording) {
        browser.selectWithoutPlaying(recording.id)
        onPlay(recording)
    }
}

/// "Baixar de novo" nos menus de um arquivo que já está no Mac: um vídeo escolhe o formato, uma foto só tem um.
struct DownloadAgainButtons: View {
    let isPhoto: Bool
    let action: (DownloadFormat?) -> Void

    var body: some View {
        if isPhoto {
            Button("Baixar de novo") { action(nil) }
        } else {
            ForEach(DownloadFormat.allCases, id: \.self) { format in
                Button(format.againTitle) { action(format) }
            }
        }
    }
}

/// Uma linha do painel: o trecho (clicar toca) e o botão de baixar.
private struct FileRow: View {
    let recording: Recording
    let selected: Bool
    let downloaded: Bool
    /// Baixada enquanto ainda gravava: o arquivo do equipamento cresceu depois.
    let partial: Bool
    /// O formato do arquivo no Mac.
    let savedFormat: String?
    /// Capa já na memória; sem ela, o ícone do tipo.
    let cover: NSImage?
    let camera: Camera?
    /// O pedido desta gravação na fila; nil sem câmera.
    let request: FileRequest?
    /// O dos próximos downloads.
    let format: DownloadFormat
    let onPlay: () -> Void
    let onPlayFrom: (Date) -> Void
    /// Baixar (again = outra cópia de um arquivo já baixado).
    let onDownload: () -> Void
    let onDownloadAgain: (DownloadFormat?) -> Void
    let onReveal: () -> Void
    let onCancel: (RecordingDownload) -> Void
    let onRetry: (RecordingDownload) -> Void

    private var situation: FileSituation {
        request?.situation(saved: downloaded, partial: partial)
            ?? FileSituation(text: nil, spoken: nil, icon: downloaded && !partial ? .done : .download)
    }

    /// Com um download em andamento, acompanha só ele.
    @ViewBuilder
    private func following<Content: View>(@ViewBuilder _ content: @escaping (FileSituation) -> Content) -> some View {
        if let job = request?.job {
            Watching(object: job) { content(situation) }
        } else {
            content(situation)
        }
    }

    var body: some View {
        VStack(spacing: Space.xxs) {
            line
            if downloaded, !recording.isPhoto, let camera {
                PreviewStrip(recording: recording, camera: camera, onPlay: onPlayFrom)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, Space.xs)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: Radius.small).fill(selected ? Theme.selection : .clear))
        .overlay(RoundedRectangle(cornerRadius: Radius.small).strokeBorder(selected ? Theme.selectionLine : .clear))
    }

    private var line: some View {
        HStack(spacing: Space.xs) {
            Button(action: onPlay) {
                HStack(spacing: 10) {
                    thumbnail.modifier(ExpandsOnHover(recording: recording, camera: camera, cover: cover, downloaded: downloaded))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                            Text(recording.begin.formatted(date: .omitted, time: .standard)).fontWeight(.semibold)
                                .layoutPriority(1)
                            Text(recording.kind.label).font(.caption).foregroundStyle(.secondary)
                                // Com mais de uma hora, a duração toma o lugar: encolhe um pouco antes de cortar.
                                .minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            if !recording.isPhoto {
                                Text(FilesSummary.duration(recording.end.timeIntervalSince(recording.begin)))
                                    .foregroundStyle(.secondary)
                                    .layoutPriority(1)
                            }
                        }
                        following(details).font(.caption)
                    }
                    .lineLimit(1)
                    .monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            // O menu do ✓ é mais largo que os outros ícones: a mesma largura alinha as linhas.
            following(actionButton).frame(width: 18)
        }
    }

    /// Onde o vídeo está e, ao lado, o formato do arquivo no Mac ou a situação do pedido.
    @ViewBuilder
    private func details(_ situation: FileSituation) -> some View {
        let size = Text(FilesSummary.size(sizeKB: recording.sizeKB)).foregroundStyle(.secondary)
        if situation.text != nil {
            // Uma falha já tem o triângulo dela.
            let status = HStack(spacing: Space.xs) {
                if situation.icon != .retry, situation.icon != .warning { place }
                FileSituationText(situation: situation, reason: request?.reason)
            }
            // Sem largura para os dois, sai o tamanho.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.xs) {
                    status.fixedSize()
                    Spacer(minLength: Space.xs)
                    size
                }
                HStack(spacing: 0) {
                    status
                    Spacer(minLength: 0)
                }
            }
        } else {
            HStack(spacing: Space.xs) {
                place
                if downloaded {
                    Text([partial ? String(localized: "Incompleto") : nil, savedFormat].compactMap { $0 }.joined(separator: " · "))
                        .foregroundStyle(partial ? Theme.warning : Theme.success)
                }
                Spacer(minLength: Space.xs)
                size
            }
        }
    }

    /// Capa do vídeo; sem ela, o ícone do tipo.
    private var thumbnail: some View {
        Group {
            if let cover {
                Image(nsImage: cover).resizable().scaledToFill()
            } else {
                Image(systemName: recording.isPhoto ? "photo" : recording.kind.icon)
                    .foregroundStyle(recording.kind.color)
            }
        }
        .frame(width: 60, height: 36)
        .background(Theme.surfaceHigh)
        .overlay(alignment: .bottom) { recording.kind.color.frame(height: 3) }
        .clipShape(RoundedRectangle(cornerRadius: Radius.small))
        .accessibilityHidden(true)
    }

    /// No Mac ou só no equipamento: o nome aparece com o mouse em cima.
    private var place: some View {
        let (icon, color, help): (String, Color, LocalizedStringKey) = if partial {
            ("clock.arrow.circlepath", Theme.warning, "Baixado enquanto ainda gravava; baixe de novo para ter o trecho todo")
        } else if downloaded {
            ("internaldrive.fill", Theme.success, "Já baixado no Mac")
        } else {
            ("cloud", .secondary, "Ainda não está no Mac")
        }
        return Image(systemName: icon)
            .foregroundStyle(color)
            // Nuvem e disco têm larguras diferentes: o texto ao lado fica alinhado.
            .frame(width: 18)
            .contentShape(Rectangle())
            .help(help)
            .accessibilityLabel(help)
    }

    private var cancelHelp: LocalizedStringKey {
        request?.joined == true ? "Cancelar o grupo inteiro" : "Cancelar o download"
    }

    /// Baixar, cancelar ou tentar de novo, direto da lista; já baixado, o menu tem "Mostrar no Finder" e "Baixar de novo" em cada formato.
    @ViewBuilder
    private func actionButton(_ situation: FileSituation) -> some View {
        switch situation.icon {
        case .done:
            Menu {
                Button("Mostrar no Finder", action: onReveal)
                DownloadAgainButtons(isPhoto: recording.isPhoto, action: onDownloadAgain)
            } label: {
                Image(systemName: "checkmark.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(Theme.success)
            .help("Já baixado: mostrar no Finder ou baixar de novo")
            .accessibilityLabel("Opções do arquivo baixado")
        case .download:
            Button(action: onDownload) { Image(systemName: "arrow.down.circle") }
                .buttonStyle(.borderless)
                .help(partial ? String(localized: "Baixar de novo, com o trecho todo")
                    : (recording.isPhoto ? String(localized: "Baixar a foto") : format.downloadTitle))
                .accessibilityLabel(partial ? "Baixar de novo" : "Baixar")
        case .clock, .ring, .warning:
            Button { if let job = request?.job { onCancel(job) } } label: {
                switch situation.icon {
                case .ring: ProgressRing(value: request?.job?.progress ?? 0)
                case .warning: Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                default: Image(systemName: "clock")
                }
            }
            .buttonStyle(.borderless)
            .help(cancelHelp)
            .accessibilityLabel(cancelHelp)
        case .retry:
            Button { if let job = request?.failed { onRetry(job) } } label: { Image(systemName: "arrow.clockwise.circle") }
                .buttonStyle(.borderless)
                .help("Tentar de novo")
                .accessibilityLabel("Tentar de novo")
        }
    }
}

/// Mouse na miniatura: a mesma imagem no balão grande da linha do tempo. Sem capa nem arquivo no Mac, nada a mostrar.
private struct ExpandsOnHover: ViewModifier {
    let recording: Recording
    let camera: Camera?
    let cover: NSImage?
    let downloaded: Bool

    @Environment(\.previewBubble) private var bubble
    @StateObject private var frame = BubbleFrame()
    @StateObject private var hover = HoverFlag()

    func body(content: Content) -> some View {
        content
            .readBubbleFrame { frame.rect = $0 }
            .onHover { inside in
                hover.on = inside
                if inside { show() } else { bubble?.hide(recording.id) }
            }
            // A capa chegou com o mouse já em cima.
            .onChange(of: cover) { if hover.on { show() } }
            // Rolou para fora com o mouse em cima: o balão não fica para trás.
            .onDisappear { if hover.on { bubble?.hide(recording.id) } }
    }

    private func show() {
        guard cover != nil || (downloaded && !recording.isPhoto) else { return }
        bubble?.show(at: CGPoint(x: frame.rect.midX, y: frame.rect.minY), time: recording.begin,
                     recording: recording, camera: camera, cover: cover)
    }
}

/// Barra fina de um arquivo baixado: passar o mouse mostra o quadro do ponto; clicar toca dali.
private struct PreviewStrip: View {
    let recording: Recording
    let camera: Camera
    let onPlay: (Date) -> Void

    @Environment(\.previewBubble) private var bubble
    @StateObject private var frame = BubbleFrame()
    @StateObject private var hover = HoverFlag()

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            Capsule()
                .fill(Color.primary.opacity(hover.on ? 0.35 : 0.15))
                .frame(height: hover.on ? 5 : 3)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case let .active(point):
                        hover.on = true
                        bubble?.show(at: CGPoint(x: frame.rect.minX + point.x, y: frame.rect.minY),
                                     time: date(at: point.x, width: width), recording: recording, camera: camera)
                    case .ended:
                        hover.on = false
                        bubble?.hide()
                    }
                }
                .onTapGesture(coordinateSpace: .local) { onPlay(date(at: $0.x, width: width)) }
        }
        .frame(height: 10)
        .readBubbleFrame { frame.rect = $0 }
        // Rolou para fora com o mouse em cima: o balão não fica para trás.
        .onDisappear { if hover.on { bubble?.hide() } }
        // Pelo VoiceOver, a linha toca o vídeo e a barra de tempo anda nele.
        .accessibilityHidden(true)
    }

    private func date(at x: CGFloat, width: CGFloat) -> Date {
        let fraction = width > 0 ? Double(min(max(x / width, 0), 1)) : 0
        return recording.begin.addingTimeInterval(fraction * recording.end.timeIntervalSince(recording.begin))
    }
}
