import AppKit
import SwiftUI

/// Entra no modo coluna: abre a janela da coluna e fecha a principal. Usado pelo menu, pelo botão do mosaico e
/// pelo painel da barra de menus.
/// `frame` (opcional) é onde a coluna abre desta vez, em vez do frame guardado (troca pelo tamanho da janela).
@MainActor
func enterCompactMode(openWindow: OpenWindowAction, dismissWindow: DismissWindowAction, frame: NSRect? = nil) {
    CompactWindowModel.pendingFrame = frame
    CompactSettings.shared.wasCompact = true
    openWindow(id: "compact")
    NSApp.activate(ignoringOtherApps: true)
    dismissWindow(id: "main")
}

/// Estado da janela da coluna: qual câmera está expandida e o ajuste do tamanho da janela ao expandir.
/// A coluna fica onde está (encostada à direita) e a janela cresce para a esquerda.
@MainActor
final class CompactWindowModel: ObservableObject {
    @Published var expanded: GridTile?
    /// Se soltar a borda agora, a coluna larga demais volta ao app completo (mostra o aviso).
    @Published var wouldExpandToFull = false
    weak var window: NSWindow?
    /// Volta ao app completo (preenchido pela CompactColumnView, que tem as ações de janela).
    var backToFull: (() -> Void)?
    /// Frame em que a coluna abre na próxima vez (consumido em restoreFrame), em vez do guardado.
    static var pendingFrame: NSRect?
    /// Frame da coluna antes de começar a arrastar a borda; nil com câmera expandida (janela larga de propósito).
    private var liveStartFrame: NSRect?
    /// Largura da coluna antes de expandir (a coluna mantém essa largura enquanto há câmera expandida).
    private(set) var columnWidth: CGFloat = 300

    private static let frameKey = "compact.frame"

    private var animate: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func toggle(_ tile: GridTile) {
        if expanded == tile { close() } else { expand(tile) }
    }

    func expand(_ tile: GridTile) {
        // Trocar de câmera com uma já expandida só troca o conteúdo; a janela não mexe.
        guard expanded == nil, let window else { expanded = tile; return }
        let frame = window.frame
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? frame
        columnWidth = frame.width
        let panel = min(visible.width - columnWidth - 16, max(640, (frame.height * 0.6 * 16 / 9).rounded()))
        let x = max(visible.minX, frame.maxX - columnWidth - panel)
        let target = NSRect(x: x, y: frame.minY, width: frame.maxX - x, height: frame.height)
        expanded = tile
        window.setFrame(target, display: true, animate: animate)
    }

    func close() {
        guard expanded != nil else { return }
        expanded = nil
        guard let window else { return }
        let frame = window.frame
        // Volta ao frame da coluna, ainda encostada onde a borda direita estava.
        let target = NSRect(x: frame.maxX - columnWidth, y: frame.minY, width: columnWidth, height: frame.height)
        window.setFrame(target, display: true, animate: animate)
        persist(target)
    }

    /// Frame da coluna ao entrar pelo tamanho da janela: do lado da tela em que a janela principal estava
    /// (centro na metade direita encosta à direita), altura útil inteira, margem 8 pt.
    static func entryFrame(forMainFrame main: NSRect, screen: NSScreen?) -> NSRect? {
        let screen = screen ?? NSScreen.screens.first { $0.frame.intersects(main) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return nil }
        var width: CGFloat = 300
        if let text = UserDefaults.standard.string(forKey: frameKey) {
            let saved = NSRectFromString(text).width
            if saved >= 200, saved <= ModeSwitchLimits.fullAbove { width = saved }
        }
        let right = main.midX > visible.midX
        let x = right ? visible.maxX - width - 8 : visible.minX + 8
        return NSRect(x: x, y: visible.minY + 8, width: width, height: visible.height - 16)
    }

    // MARK: Arrasto da borda

    func liveResizeBegan() {
        guard let window else { return }
        liveStartFrame = expanded == nil ? window.frame : nil
    }

    func liveResizeChanged() {
        guard let window, window.inLiveResize, liveStartFrame != nil else { return }
        let value = window.frame.width > ModeSwitchLimits.fullAbove
        if wouldExpandToFull != value { wouldExpandToFull = value }
    }

    func liveResizeEnded() {
        wouldExpandToFull = false
        guard let window else { return }
        defer { liveStartFrame = nil }
        if let start = liveStartFrame, window.frame.width > ModeSwitchLimits.fullAbove {
            // Guarda a coluna de antes do arrasto (não a larga) e troca depois de soltar o mouse.
            window.setFrame(start, display: true)
            persist(start)
            DispatchQueue.main.async { [weak self] in self?.backToFull?() }
        } else {
            saveFrame()
        }
    }

    /// Encosta a coluna à direita da tela, com a altura útil inteira e 8 pt de margem.
    func dockRight() {
        guard let window else { return }
        close()
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? window.frame
        let width = window.frame.width
        let target = NSRect(x: visible.maxX - width - 8, y: visible.minY + 8, width: width, height: visible.height - 16)
        window.setFrame(target, display: true, animate: animate)
        persist(target)
    }

    /// Guarda o frame da coluna (nunca o da janela expandida) para reabrir no mesmo lugar.
    func saveFrame() {
        guard expanded == nil, let frame = window?.frame else { return }
        persist(frame)
    }

    private func persist(_ frame: NSRect) {
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: Self.frameKey)
    }

    /// Primeira vez: encostada à direita, altura útil inteira. Depois: o frame guardado, se ainda couber numa tela.
    func restoreFrame(of window: NSWindow) {
        if let pending = Self.pendingFrame {
            Self.pendingFrame = nil
            window.setFrame(pending, display: false)
            persist(pending)
            return
        }
        if let text = UserDefaults.standard.string(forKey: Self.frameKey) {
            let saved = NSRectFromString(text)
            if saved.width >= 100, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(saved) }) {
                window.setFrame(saved, display: false)
                return
            }
        }
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width: CGFloat = 300
        window.setFrame(NSRect(x: visible.maxX - width - 8, y: visible.minY + 8, width: width, height: visible.height - 16),
                        display: false)
        saveFrame()
    }
}

/// Raiz do modo coluna: só as câmeras empilhadas, sem barra lateral nem barras em cada quadro.
struct CompactColumnView: View {
    @EnvironmentObject private var store: CameraStore
    @ObservedObject private var settings = CompactSettings.shared
    @StateObject private var model = CompactWindowModel()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let spacing: CGFloat = 6
    private let margin: CGFloat = 8
    private let headerHeight: CGFloat = 32

    private var tiles: [GridTile] { settings.tiles(in: store) }

    var body: some View {
        HStack(spacing: 0) {
            if let tile = model.expanded {
                CompactExpandedView(tile: tile) { model.close() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            column
                .frame(width: model.expanded != nil ? model.columnWidth : nil)
                .frame(minWidth: model.expanded != nil ? nil : 200, maxHeight: .infinity)
        }
        .frame(minHeight: 160)
        .background(Color(white: 0.06))
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .background(CompactWindowAccessor(model: model, alwaysOnTop: settings.alwaysOnTop))
        .overlay {
            if model.wouldExpandToFull {
                ModeSwitchHint(symbol: "square.grid.2x2", text: "Solte para voltar ao app completo")
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: model.wouldExpandToFull)
        .onAppear { model.backToFull = { backToFull() } }
        // Câmera apagada ou fora do conjunto escolhido: fecha o painel expandido.
        .onChange(of: store.cameras.contains { $0.id == model.expanded?.camera.id }) { _, exists in
            if !exists { model.close() }
        }
        .background {
            if model.expanded != nil {
                Button("") { model.close() }
                    .keyboardShortcut(.escape, modifiers: [])
                    .opacity(0).frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: Coluna

    private var column: some View {
        VStack(spacing: 0) {
            header
            if tiles.isEmpty {
                ContentUnavailableView {
                    Label("Sem câmeras", systemImage: "video.slash")
                } description: {
                    Text("Não há câmeras neste conjunto.")
                } actions: {
                    Button("Abrir o app completo") { backToFull() }
                }
                .frame(maxHeight: .infinity)
            } else {
                GeometryReader { geo in
                    let width = max(geo.size.width - margin * 2, 40)
                    let count = CGFloat(tiles.count)
                    if settings.fitHeight {
                        let available = geo.size.height - margin * 2 - spacing * (count - 1)
                        let height = max(30, min(width * 9 / 16, available / count))
                        stack(width: width, height: height).padding(margin)
                    } else {
                        ScrollView(.vertical, showsIndicators: false) {
                            stack(width: width, height: width * 9 / 16).padding(margin)
                        }
                    }
                }
            }
        }
    }

    /// VStack (não Lazy) para o vídeo não reconectar ao rolar.
    private func stack(width: CGFloat, height: CGFloat) -> some View {
        VStack(spacing: spacing) {
            ForEach(tiles, id: \.self) { tile in
                CompactTile(tile: tile, selected: model.expanded == tile,
                            onTap: { model.toggle(tile) }, onOpenFull: { backToFull() })
                    .frame(width: width, height: height)
            }
        }
    }

    // MARK: Cabeçalho

    private var header: some View {
        HStack(spacing: Space.xs) {
            Spacer(minLength: model.expanded == nil ? 70 : 0)
            headerButton(settings.alwaysOnTop ? "pin.fill" : "pin",
                         help: String(localized: "Manter na frente dos outros apps"), on: settings.alwaysOnTop) {
                settings.alwaysOnTop.toggle()
            }
            optionsMenu
            headerButton("square.grid.2x2", help: String(localized: "Voltar ao app completo")) { backToFull() }
        }
        .padding(.horizontal, Space.s)
        .frame(height: headerHeight)
    }

    private func headerButton(_ symbol: String, help: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(on ? 1 : 0.7))
                .frame(width: 28, height: 24)
        }
        .buttonStyle(.hover)
        .focusable(false)
        .focusEffectDisabled()
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var optionsMenu: some View {
        Menu {
            Section("Mostrar") {
                sourceItem("all", String(localized: "Todas as câmeras"))
                sourceItem("standalone", String(localized: "Câmeras avulsas"))
                ForEach(store.groups, id: \.self) { sourceItem("group:\($0)", $0) }
            }
            Toggle("Encaixar todas na altura", isOn: $settings.fitHeight)
            Toggle("Nomes sempre visíveis", isOn: $settings.showNames)
            Divider()
            Button("Encostar à direita da tela") { model.dockRight() }
            Divider()
            Button("Abrir o app completo") { backToFull() }
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 28, height: 24)
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .focusable(false)
        .focusEffectDisabled()
        .fixedSize()
        .help("Opções da coluna")
        .accessibilityLabel("Opções da coluna")
    }

    private func sourceItem(_ token: String, _ title: String) -> some View {
        Button {
            settings.source = token
            model.close()
        } label: {
            if settings.source == token { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    private func backToFull() {
        settings.wasCompact = false
        showMainWindow(openWindow)
        // dismissWindow passa pelo SwiftUI (onDisappear dos quadros solta os vídeos); close() direto não garante.
        dismissWindow(id: "compact")
    }
}

// MARK: - Acesso à janela

/// Acerta a NSWindow que o SwiftUI criou: sempre à frente (opcional), arrastável pelo fundo, fundo escuro, e
/// guarda onde ela ficou. Não depende do Xcode: usa só NSViewRepresentable.
struct CompactWindowAccessor: NSViewRepresentable {
    let model: CompactWindowModel
    let alwaysOnTop: Bool

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSView {
        let view = AccessorView()
        let coordinator = context.coordinator
        view.onWindow = { window in coordinator.attach(window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.alwaysOnTop = alwaysOnTop
        context.coordinator.applyLevel()
    }

    final class AccessorView: NSView {
        var onWindow: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self] in self?.onWindow?(window) }
        }
    }

    @MainActor
    final class Coordinator {
        let model: CompactWindowModel
        var alwaysOnTop = true
        private weak var window: NSWindow?
        private var observers: [NSObjectProtocol] = []

        init(model: CompactWindowModel) { self.model = model }

        deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

        func attach(_ window: NSWindow) {
            guard self.window !== window else { return }
            self.window = window
            model.window = window
            window.isMovableByWindowBackground = true
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            window.backgroundColor = NSColor(white: 0.06, alpha: 1)
            // A posição é nossa: sem restauração do sistema brigando com ela.
            window.isRestorable = false
            applyLevel()
            model.restoreFrame(of: window)

            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak model] _ in
                MainActor.assumeIsolated { model?.saveFrame() }
            })
            observers.append(center.addObserver(forName: NSWindow.willStartLiveResizeNotification, object: window, queue: .main) { [weak model] _ in
                MainActor.assumeIsolated { model?.liveResizeBegan() }
            })
            observers.append(center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak model] _ in
                MainActor.assumeIsolated { model?.liveResizeChanged() }
            })
            observers.append(center.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: window, queue: .main) { [weak model] _ in
                MainActor.assumeIsolated { model?.liveResizeEnded() }
            })
            // Fechar pelo botão vermelho sai do modo coluna: o app não fica preso nele ao abrir de novo.
            observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { CompactSettings.shared.wasCompact = false }
            })
        }

        func applyLevel() {
            window?.level = alwaysOnTop ? .floating : .normal
        }
    }
}
