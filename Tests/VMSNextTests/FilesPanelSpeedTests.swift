import AppKit
import SwiftUI
import Testing
@testable import VMSNext

/// Expandir e recolher os Arquivos: a lista lateral continua montada por baixo da tabela.
/// Janela fora da tela, gravações inventadas e nada dos objetos de verdade.
@MainActor @Suite(.serialized) struct FilesPanelSpeedTests {
    /// Os tempos só são impressos: num Mac carregado, um limite justo falharia à toa.
    @Test(arguments: [48, 168]) func listSurvivesExpansion(count: Int) async throws {
        let screen = Screen(count: count)
        defer { screen.close() }
        try await screen.wait { screen.list != nil && (screen.list?.documentView?.frame.height ?? 0) > 1000 }
        let list = try #require(screen.list)
        list.contentView.scroll(to: NSPoint(x: 0, y: 500))
        list.reflectScrolledClipView(list.contentView)
        screen.browser.selectWithoutPlaying(screen.recordings[12].id)
        try await screen.settle()
        let offset = list.contentView.bounds.origin.y
        let selected = screen.browser.selected

        // Três voltas: a primeira paga o aquecimento, e o estado tem de aguentar as seguintes.
        for round in 1 ... 3 {
            let start = ContinuousClock.now
            screen.files.expanded = true
            screen.draw()
            let panel = start.duration(to: .now)
            try await screen.wait { screen.table != nil && screen.table?.numberOfRows == count }
            screen.draw()
            let table = start.duration(to: .now)
            try await screen.settle()

            let back = ContinuousClock.now
            screen.files.expanded = false
            screen.draw()
            try await screen.wait { screen.table == nil }
            let collapse = back.duration(to: .now)
            try await screen.settle()
            print("Arquivos \(count), volta \(round): painel \(panel.ms), tabela \(table.ms), recolher \(collapse.ms)")

            #expect(screen.list === list, "a lista lateral foi refeita")
            #expect(screen.list?.contentView.bounds.origin.y == offset)
            #expect(screen.browser.selected == selected)
        }
        #expect(screen.played.isEmpty)
    }

    /// A porcentagem muda 4 vezes por segundo: só a linha que baixa acompanha.
    @Test func progressDoesNotRedrawTheList() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let screen = Screen(count: 48, queue: bench.queue)
        defer { screen.close() }
        try await screen.settle()

        // Entrar na fila muda a situação das linhas.
        var before = screen.rowsDrawn
        bench.queue.add([screen.recordings[2]], camera: screen.camera, format: .mp4)
        let job = try #require(bench.queue.jobs.first)
        let fetch = try await bench.opened(1)
        try await screen.wait { screen.rowsDrawn > before }

        before = screen.rowsDrawn
        var steps: Set<Double> = []
        for second in 0 ..< 8 {
            bench.now += 1
            fetch.deliver(FakeStream.gops(second * 5, second * 5 + 4, size: 200_000))
            steps.insert(job.progress)
            try await screen.settle()
        }
        #expect(steps.count > 4)
        #expect(screen.rowsDrawn == before)
    }

    /// Só a espera pelo vídeo mudou, sem nada entrar nem sair: as linhas mostram mesmo assim.
    @Test func listHearsTheWait() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        let screen = Screen(count: 48, queue: bench.queue)
        defer { screen.close() }
        var busy = screen.camera
        busy.id = UUID()
        bench.queue.add([bench.video(1)], camera: busy, format: .mp4)
        _ = try await bench.opened(1)
        bench.queue.add([screen.recordings[2]], camera: screen.camera, format: .mp4)
        try await screen.settle()
        try await screen.settle()
        let before = screen.rowsDrawn
        bench.queue.setPlaying(device: DeviceTurns.key(screen.camera))
        try await screen.wait { screen.rowsDrawn > before }
    }

    @Test func coveredListNeverPlays() async throws {
        let screen = Screen(count: 48)
        defer { screen.close() }
        try await screen.wait { screen.list != nil }
        try await screen.settle()
        let ids = screen.recordings.map(\.id)

        screen.files.hovering = true
        screen.files.expanded = true
        try await screen.wait { screen.table != nil }
        try await screen.settle()
        #expect(!screen.files.hovering)

        // Seleção mudando com a lista coberta: nada toca, nem depois de recolher.
        screen.browser.selected = ids[3]
        try await screen.settle()
        screen.browser.selectWithoutPlaying(ids[4])
        try await screen.settle()
        screen.files.expanded = false
        try await screen.settle()
        #expect(screen.played.isEmpty)
        screen.browser.selected = ids[5]
        try await screen.settle()
        #expect(screen.played == [ids[5]])

        // Abrir pela tabela recolhe e marca no mesmo ciclo: só a tabela toca, e a marca não sobra.
        screen.files.expanded = true
        try await screen.wait { screen.table != nil }
        screen.files.expanded = false
        screen.browser.selectWithoutPlaying(ids[20])
        try await screen.settle()
        #expect(screen.played == [ids[5]])
        screen.browser.selected = ids[21]
        try await screen.settle()
        screen.browser.selected = ids[20]
        try await screen.settle()
        #expect(screen.played == [ids[5], ids[21], ids[20]])
    }

    @Test func quickToggleStillShowsTheTable() async throws {
        let screen = Screen(count: 48)
        defer { screen.close() }
        try await screen.settle()
        for _ in 0 ..< 3 {
            screen.files.expanded = true
            screen.draw()
            screen.files.expanded = false
            screen.draw()
        }
        screen.files.expanded = true
        screen.draw()
        try await screen.wait { screen.table?.numberOfRows == 48 }
        screen.files.expanded = false
        try await screen.wait { screen.table == nil }
    }
}

private extension Duration {
    var ms: String { String(format: "%.0f ms", Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15) }
}

private final class Counter { var count = 0 }

/// O painel dentro da mesma moldura da tela de Gravações.
@MainActor private final class Screen {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let browser = RecordingBrowser()
    let files = FilesState()
    let queue: DownloadQueue
    let downloaded: DownloadedRecordings
    let previews: RecordingPreviews
    let recordings: [Recording]
    let camera = Camera(name: "Teste", host: "192.0.2.10")
    var played: [Recording.ID] = []
    /// Linhas sem capa desenhadas: cada uma pergunta onde está o arquivo baixado.
    var rowsDrawn: Int { drawn.count }
    private let drawn: Counter
    private let window: NSWindow

    init(count: Int, queue: DownloadQueue? = nil) {
        self.queue = queue ?? DownloadQueue()
        let drawn = Counter()
        let base = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        recordings = (0 ..< count).map {
            Recording(fileName: "\($0)[\($0.isMultiple(of: 3) ? "M" : "R")].h264", begin: base + Double($0) * 500,
                      end: base + Double($0) * 500 + 300, sizeKB: 40_000, channel: 0)
        }
        downloaded = DownloadedRecordings(fileURL: folder.appendingPathComponent("baixados.json"))
        previews = RecordingPreviews(store: CoverStore(folder: folder.appendingPathComponent("capas")),
                                     cache: PlaybackCache(folder: folder.appendingPathComponent("cache"), limitMB: { 100 }, freeMB: { 10_000 },
                                                          reserveMB: { 100 }),
                                     savedPath: { _ in drawn.count += 1; return nil })
        self.drawn = drawn
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 700), styleMask: [.titled],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Harness(screen: self, files: files, browser: browser))
        draw()
    }

    func close() {
        window.contentView = nil
        window.close()
        try? FileManager.default.removeItem(at: folder)
    }

    /// Um ciclo de desenho.
    func draw() {
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
    }

    func wait(_ done: () -> Bool) async throws {
        for _ in 0 ..< 2000 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(1))
            draw()
        }
        Issue.record("a tela não chegou ao estado esperado")
    }

    /// Deixa os avisos de mudança correrem, cedendo a linha principal aos outros testes.
    func settle() async throws {
        for _ in 0 ..< 10 {
            try await Task.sleep(for: .milliseconds(10))
            draw()
        }
    }

    private func views<T: NSView>(_ type: T.Type) -> [T] {
        func walk(_ view: NSView) -> [T] { (view as? T).map { [$0] } ?? view.subviews.flatMap(walk) }
        return window.contentView.map(walk) ?? []
    }

    var table: NSTableView? { views(NSTableView.self).first }
    /// A rolagem da lista lateral (a da tabela tem a `NSTableView` dentro).
    var list: NSScrollView? {
        views(NSScrollView.self).first { !($0.documentView is NSTableView) && ($0.documentView?.frame.height ?? 0) > 100 }
    }
}

private struct Harness: View {
    unowned let screen: Screen
    @ObservedObject var files: FilesState
    @ObservedObject var browser: RecordingBrowser

    var body: some View {
        FilesColumns(side: true, expanded: files.expanded, panel: panel) { Color.black }
    }

    private func panel(expanded: Bool) -> FilesPanel {
        FilesPanel(browser: browser, downloaded: screen.downloaded, files: files, recordings: screen.recordings,
                   camera: screen.camera, expanded: expanded, onPlay: { screen.played.append($0.id) },
                   onPlayFrom: { _, _ in }, onPlayFile: { _ in }, onClose: {}, previews: screen.previews, queue: screen.queue,
                   dayFormat: DayFormat.allCases[0], format: .mp4, covered: !expanded && files.expanded)
    }
}
