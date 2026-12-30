import AppKit

/// Barra de rolagem do app: um traço fino que flutua sobre o conteúdo, sem o trilho do sistema, também com mouse.
final class ThinScroller: NSScroller {
    static let thickness: CGFloat = 6

    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override func drawKnobSlot(in _: NSRect, highlight _: Bool) {}

    override func drawKnob() {
        let bar = Self.bar(in: rect(for: .knob), vertical: bounds.height > bounds.width)
        guard bar.width > 0, bar.height > 0 else { return }
        NSColor.labelColor.withAlphaComponent(0.3).setFill()
        NSBezierPath(roundedRect: bar, xRadius: Self.thickness / 2, yRadius: Self.thickness / 2).fill()
    }

    /// O traço dentro do espaço que o sistema dá à barra.
    static func bar(in knob: NSRect, vertical: Bool) -> NSRect {
        vertical
            ? NSRect(x: knob.midX - thickness / 2, y: knob.minY, width: thickness, height: knob.height)
            : NSRect(x: knob.minX, y: knob.midY - thickness / 2, width: knob.width, height: thickness)
    }

    /// Vale para todas as listas, telas e janelas do app. O SwiftUI não deixa trocar a barra dele, então a troca é
    /// feita quando cada área de rolagem se arruma.
    @MainActor static func install() { _ = installed }

    @MainActor private static let installed: Void = {
        guard let system = class_getInstanceMethod(NSScrollView.self, #selector(NSScrollView.tile)),
              let ours = class_getInstanceMethod(NSScrollView.self, #selector(NSScrollView.tileWithThinScrollers))
        else { return }
        method_exchangeImplementations(system, ours)
    }()

    @MainActor fileprivate static func dress(_ view: NSScrollView) {
        if view.scrollerStyle != .overlay { view.scrollerStyle = .overlay }
        if view.hasVerticalScroller, let old = view.verticalScroller, !(old is ThinScroller) {
            view.verticalScroller = make(like: old)
        }
        if view.hasHorizontalScroller, let old = view.horizontalScroller, !(old is ThinScroller) {
            view.horizontalScroller = make(like: old)
        }
    }

    @MainActor private static func make(like old: NSScroller) -> ThinScroller {
        // Nasce com o formato da antiga: é por ele que o NSScroller sabe se fica em pé ou deitado.
        let new = ThinScroller(frame: old.frame)
        new.controlSize = old.controlSize
        new.scrollerStyle = .overlay
        return new
    }
}

extension NSScrollView {
    /// Trocado com `tile`: a chamada de dentro é a do sistema.
    @objc fileprivate func tileWithThinScrollers() {
        ThinScroller.dress(self)
        tileWithThinScrollers()
    }
}
