import AppKit
import SwiftUI

/// Por onde a pessoa passou no app, para as setas do alto da janela.
struct ScreenHistory: Equatable {
    struct Place: Equatable {
        let mode: ViewMode
        /// Só nas telas com lista; nas outras a escolha não aparece.
        let selection: SidebarItem?

        init(mode: ViewMode, selection: SidebarItem?) {
            self.mode = mode
            self.selection = mode.usesCameraList ? selection : nil
        }
    }

    private static let limit = 50
    /// Escolher uma câmera no Início troca a câmera e depois a tela: duas mudanças seguidas são um passo só.
    private static let settle: TimeInterval = 0.3

    private(set) var current: Place
    private(set) var back: [Place] = []
    private(set) var forward: [Place] = []
    private var changed = Date.distantPast

    init(_ place: Place) { current = place }

    /// `quiet`: mudou sozinho (rodízio), não é um passo da pessoa.
    mutating func visit(_ place: Place, quiet: Bool = false, now: Date = Date()) {
        guard place != current else { return }
        defer { current = place }
        if quiet { return }
        if now.timeIntervalSince(changed) >= Self.settle {
            back.append(current)
            if back.count > Self.limit { back.removeFirst() }
            forward.removeAll()
        }
        changed = now
        // A segunda mudança levou de volta para onde estava.
        if back.last == place { back.removeLast() }
    }

    mutating func goBack() -> Place? {
        guard let place = back.popLast() else { return nil }
        forward.append(current)
        current = place
        changed = .distantPast
        return place
    }

    mutating func goForward() -> Place? {
        guard let place = forward.popLast() else { return nil }
        back.append(current)
        current = place
        changed = .distantPast
        return place
    }
}

/// Recolher a lista, voltar e avançar: sempre ao lado dos botões do macOS, com a lista aberta ou recolhida.
private struct TitleBarButtons: View {
    static let size = CGSize(width: 104, height: 28)

    @ObservedObject var ui: ContentUIState

    var body: some View {
        HStack(spacing: Space.xxs) {
            button("sidebar.left", ui.listToggleTitle, enabled: ui.canToggleList) { ui.toggleList() }
            button("arrow.left", String(localized: "Voltar (⌘[)"), enabled: !ui.history.back.isEmpty) { ui.goBack() }
            button("arrow.right", String(localized: "Avançar (⌘])"), enabled: !ui.history.forward.isEmpty) { ui.goForward() }
        }
        .padding(.leading, Space.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func button(_ icon: String, _ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 26)
        }
        .buttonStyle(HoverButtonStyle(radius: Radius.small))
        .disabled(!enabled)
        .help(title)
        .accessibilityLabel(title)
    }
}

/// Preferências do app: engrenagem no canto direito, igual em todas as telas e longe das Configurações das câmeras.
private struct PreferencesButton: View {
    static let size = CGSize(width: 46, height: 28)

    @ObservedObject var ui: ContentUIState

    var body: some View {
        let open = ui.mode == .preferences
        Button {
            // Aberta, o segundo clique volta para a tela de antes.
            if open, !ui.history.back.isEmpty { ui.goBack() } else { ui.mode = .preferences }
        } label: {
            Image(systemName: ViewMode.preferences.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(open ? AnyShapeStyle(Theme.onSelection) : AnyShapeStyle(.secondary))
                .frame(width: 30, height: 28)
                .background(RoundedRectangle(cornerRadius: ControlMetrics.radius).fill(open ? Theme.selection : .clear))
                .overlay(RoundedRectangle(cornerRadius: ControlMetrics.radius).strokeBorder(open ? Theme.selectionLine : .clear))
        }
        .buttonStyle(HoverButtonStyle(radius: ControlMetrics.radius))
        .help("Preferências do app (⌘,)")
        .accessibilityLabel("Preferências do app")
        .accessibilityAddTraits(open ? .isSelected : [])
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Põe os botões na barra de título da janela. Fora da barra de ferramentas, que muda de lugar com a lista.
struct TitleBarAccessory: NSViewRepresentable {
    let ui: ContentUIState
    let hidden: Bool

    @MainActor
    final class Coordinator {
        let leading = NSTitlebarAccessoryViewController()
        let trailing = NSTitlebarAccessoryViewController()
        var all: [NSTitlebarAccessoryViewController] { [leading, trailing] }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> VideoFullscreen.WindowReader {
        let coordinator = context.coordinator
        let buttons = NSHostingView(rootView: TitleBarButtons(ui: ui).tint(Theme.accent))
        buttons.frame = NSRect(origin: .zero, size: TitleBarButtons.size)
        coordinator.leading.layoutAttribute = .leading
        coordinator.leading.view = buttons
        let preferences = NSHostingView(rootView: PreferencesButton(ui: ui).tint(Theme.accent))
        preferences.frame = NSRect(origin: .zero, size: PreferencesButton.size)
        coordinator.trailing.layoutAttribute = .trailing
        coordinator.trailing.view = preferences
        let view = VideoFullscreen.WindowReader()
        view.onWindow = { window in
            for controller in coordinator.all where !window.titlebarAccessoryViewControllers.contains(controller) {
                window.addTitlebarAccessoryViewController(controller)
            }
        }
        return view
    }

    func updateNSView(_ view: VideoFullscreen.WindowReader, context: Context) {
        for controller in context.coordinator.all where controller.isHidden != hidden { controller.isHidden = hidden }
    }

    static func dismantleNSView(_ view: VideoFullscreen.WindowReader, coordinator: Coordinator) {
        view.onWindow = nil
        coordinator.all.forEach { $0.removeFromParent() }
    }
}

/// Com a navegação por teclado do Mac ligada, a janela abriria com o contorno de foco preso no Início.
/// Aqui o primeiro foco fica com uma view invisível, e o Tab segue o caminho de sempre.
struct NoInitialFocus: NSViewRepresentable {
    final class Holder: NSView {
        // Precisa aceitar o foco: sem ninguém com ele, o macOS o devolve ao Início ao reexibir a janela.
        override var acceptsFirstResponder: Bool { true }
        // Fora do caminho do Tab e do mouse.
        override var canBecomeKeyView: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.initialFirstResponder = self
        }
    }

    func makeNSView(context: Context) -> Holder { Holder() }
    func updateNSView(_ view: Holder, context: Context) {}
}

/// "vms" pequeno em cima do NEXT do ícone (Resources/Icons/next.png).
struct WordmarkLogo: View {
    private static let next: NSImage? = {
        let image = Bundle.main.resourceURL.flatMap { NSImage(contentsOf: $0.appendingPathComponent("Icons/next.png")) }
        image?.isTemplate = true
        return image
    }()

    var body: some View {
        VStack(spacing: 1) {
            Text(verbatim: "vms")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
            if let next = Self.next {
                Image(nsImage: next)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 46)
                    .foregroundStyle(Theme.accent)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "VMS Next"))
    }
}
