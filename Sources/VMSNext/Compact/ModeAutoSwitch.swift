import AppKit
import SwiftUI

/// Limites (em pt) da troca automática de modo pelo tamanho da janela.
enum ModeSwitchLimits {
    /// Janela do app completo mais estreita que isso vira o modo coluna ao soltar a borda.
    static let compactBelow: CGFloat = 900
    /// Coluna mais larga que isso volta ao app completo ao soltar a borda.
    static let fullAbove: CGFloat = 560
}

/// Aviso centralizado mostrado durante o arrasto da borda, para a pessoa entender o que vai acontecer ao soltar.
struct ModeSwitchHint: View {
    let symbol: String
    let text: LocalizedStringKey

    var body: some View {
        VStack(spacing: Space.s) {
            Image(systemName: symbol)
                .font(.system(size: 54, weight: .light))
            Text(text)
                .font(AppFont.heading)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(16)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

/// Estado da janela principal durante o arrasto da borda: se soltar agora, entra no modo coluna.
@MainActor
final class MainResizeModel: ObservableObject {
    @Published var wouldCompact = false
    /// Entra no modo coluna encostando do lado indicado (preenchido pela ContentView, que tem as ações de janela).
    var enterCompact: ((NSRect?) -> Void)?
}

/// Observa a NSWindow principal: estreitar a borda além do limite entra no modo coluna ao soltar.
struct MainWindowResizeWatcher: NSViewRepresentable {
    let model: MainResizeModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSView {
        let view = WatcherView()
        let coordinator = context.coordinator
        view.onWindow = { window in coordinator.attach(window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    final class WatcherView: NSView {
        var onWindow: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self] in self?.onWindow?(window) }
        }
    }

    @MainActor
    final class Coordinator {
        let model: MainResizeModel
        private weak var window: NSWindow?
        private var observers: [NSObjectProtocol] = []
        /// Frame de antes do arrasto: é para ele que o app completo volta, sem ficar estreito.
        private var startFrame: NSRect?

        init(model: MainResizeModel) { self.model = model }

        deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

        func attach(_ window: NSWindow) {
            guard self.window !== window else { return }
            self.window = window
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: NSWindow.willStartLiveResizeNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.began() }
            })
            observers.append(center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.changed() }
            })
            observers.append(center.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.ended() }
            })
        }

        private func began() {
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            startFrame = window.frame
        }

        private func changed() {
            guard let window, window.inLiveResize, startFrame != nil else { return }
            let value = window.frame.width < ModeSwitchLimits.compactBelow
            if model.wouldCompact != value { model.wouldCompact = value }
        }

        private func ended() {
            model.wouldCompact = false
            guard let window, let start = startFrame else { return }
            startFrame = nil
            guard window.frame.width < ModeSwitchLimits.compactBelow else { return }
            // O app completo reabre no tamanho de antes; a troca vem depois de soltar o mouse.
            window.setFrame(start, display: true)
            let target = CompactWindowModel.entryFrame(forMainFrame: start, screen: window.screen)
            DispatchQueue.main.async { [model] in model.enterCompact?(target) }
        }
    }
}
