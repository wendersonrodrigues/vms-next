import AppKit
import SwiftUI

/// Acompanha o "vídeo em tela cheia": põe a própria janela em tela cheia do macOS ao entrar e a tira ao sair
/// (se ela já estava em tela cheia, continua). Sair pelo botão verde ou ⌃⌘F, ou fechar a janela, desliga.
struct VideoFullscreen: NSViewRepresentable {
    @Binding var isOn: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WindowReader {
        let view = WindowReader()
        let coordinator = context.coordinator
        view.onWindow = { coordinator.attach($0) }
        return view
    }

    func updateNSView(_ view: WindowReader, context: Context) {
        context.coordinator.binding = $isOn
        context.coordinator.request(isOn)
    }

    static func dismantleNSView(_ view: WindowReader, coordinator: Coordinator) {
        coordinator.finish()
    }

    final class WindowReader: NSView {
        var onWindow: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self] in self?.onWindow?(window) }
        }
    }

    @MainActor
    final class Coordinator {
        var binding: Binding<Bool>?
        private weak var window: NSWindow?
        private var observers: [NSObjectProtocol] = []
        /// O último estado pedido.
        private var isOn = false
        /// A janela já estava em tela cheia ao entrar: continua assim na saída.
        private var wasFullScreen = false
        /// Estado que a janela ainda tem de alcançar. O macOS ignora `toggleFullScreen` durante a animação:
        /// o pedido fica aqui e é conferido quando a transição acaba.
        private var target: Bool?
        /// Já há um toggle marcado para a próxima volta da main queue.
        private var scheduled = false
        /// Número da transição em andamento (entre o will e o did); nil fora dela.
        private var transition: Int?
        private var transitions = 0

        private var isFullScreen: Bool { window?.styleMask.contains(.fullScreen) == true }

        func attach(_ window: NSWindow) {
            guard self.window !== window else { return }
            removeObservers()
            self.window = window
            target = nil
            transition = nil
            observe(NSWindow.willEnterFullScreenNotification) { $0.userWillEnter() }
            observe(NSWindow.willExitFullScreenNotification) { $0.userWillExit() }
            observe(NSWindow.didEnterFullScreenNotification) { $0.settled(fullScreen: true) }
            observe(NSWindow.didExitFullScreenNotification) { $0.settled(fullScreen: false) }
            observe(NSWindow.willCloseNotification) { $0.closing() }
            if isOn { enter() }
        }

        func request(_ on: Bool) {
            guard on != isOn else { return }
            isOn = on
            if on {
                enter()
            } else {
                target = wasFullScreen
                reconcile()
            }
        }

        /// A tela saiu da árvore (ex.: sessão bloqueada): não deixa a janela presa em tela cheia.
        func finish() {
            if isOn, !wasFullScreen, isFullScreen { window?.toggleFullScreen(nil) }
            isOn = false
            target = nil
            removeObservers()
        }

        private func enter() {
            guard window != nil else { return }
            // Com uma transição nossa pendente, vale o que foi guardado na primeira entrada.
            if target == nil { wasFullScreen = isFullScreen }
            target = true
            reconcile()
        }

        /// O toggle fica para a próxima volta da main queue: chamado de dentro do `updateNSView`, ele dispararia
        /// layout e notificações no meio da atualização do SwiftUI.
        private func reconcile() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                // Durante uma transição o macOS ignora o pedido: `settled` volta aqui quando ela acabar.
                guard self.transition == nil, let window = self.window, let target = self.target,
                      self.isFullScreen != target else { return }
                window.toggleFullScreen(nil)
            }
        }

        private func beginTransition() {
            transitions += 1
            let current = transitions
            transition = current
            // A falha ao entrar ou sair não tem notificação: sem isto, nenhum toggle aconteceria depois dela.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                if self?.transition == current { self?.transition = nil }
            }
        }

        /// Começo de transição: uma que não é nossa passa por cima do que estava pendente.
        private func userWillEnter() {
            beginTransition()
            if target != true { target = nil }
        }

        private func userWillExit() {
            beginTransition()
            guard target != false else { return }
            target = nil
            turnOff()
        }

        private func settled(fullScreen: Bool) {
            transition = nil
            guard let target else { return }
            if target == fullScreen {
                self.target = nil
            } else {
                // O pedido mudou no meio da animação: acerta agora.
                reconcile()
            }
        }

        private func closing() {
            target = nil
            turnOff()
        }

        private func turnOff() {
            guard isOn else { return }
            isOn = false
            binding?.wrappedValue = false
        }

        private func observe(_ name: Notification.Name, _ action: @escaping @MainActor (Coordinator) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            })
        }

        private func removeObservers() {
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers = []
        }

        deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }
    }
}
