import AppKit
import SwiftUI

/// Liga as miniaturas só com o Início na tela **e** a janela visível.
@MainActor
final class HomeActivity: ObservableObject {
    private var onScreen = false
    private var windowVisible = false
    private let start: @MainActor () -> Void
    private let stop: @MainActor () -> Void

    init(start: @escaping @MainActor () -> Void = { HomeThumbnails.shared.start() },
         stop: @escaping @MainActor () -> Void = { HomeThumbnails.shared.stop() }) {
        self.start = start
        self.stop = stop
    }

    func screen(_ value: Bool) {
        onScreen = value
        apply()
    }

    func window(_ visible: Bool) {
        windowVisible = visible
        apply()
    }

    private func apply() {
        if onScreen && windowVisible { start() } else { stop() }
    }
}

/// Avisa se a janela em que está aparece na tela: minimizada, coberta, fechada ou sem janela, não.
struct WindowVisibilityWatcher: NSViewRepresentable {
    let onChange: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> WatcherView {
        let view = WatcherView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: WatcherView, context: Context) {
        view.onChange = onChange
    }

    static func dismantleNSView(_ view: WatcherView, coordinator: ()) {
        view.onChange = nil
        view.detach()
    }

    final class WatcherView: NSView {
        var onChange: (@MainActor (Bool) -> Void)?
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard let window else {
                onChange?(false)
                return
            }
            let center = NotificationCenter.default
            observers = [
                center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                },
                center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.onChange?(false) }
                },
            ]
            report()
        }

        func detach() {
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers = []
        }

        private func report() {
            onChange?(window?.occlusionState.contains(.visible) ?? false)
        }
    }
}
