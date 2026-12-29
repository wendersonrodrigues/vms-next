import AppKit
import SwiftUI

/// Texto do campo de horário (ObservableObject no lugar de @State, que precisa do Xcode).
final class TimeFieldText: ObservableObject {
    @Published var text = ""
}

/// Campo de horário da linha do tempo. Fora do foco mostra a hora do vídeo; com o foco, o relógio não mexe no que a
/// pessoa digita. É um NSTextField para selecionar tudo ao clicar e tratar Enter e Esc.
struct TimeJumpField: NSViewRepresentable {
    @ObservedObject var model: TimeFieldText
    /// Hora do vídeo (vazio sem vídeo no dia mostrado).
    let clock: String
    /// Enter: false = não deu para entender, o texto continua selecionado.
    let onSubmit: (String) -> Bool
    /// Depois do Enter aceito ou do Esc: o foco volta para a imagem.
    let onDone: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .default
        field.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.placeholderString = String(localized: "Horário")
        field.toolTip = String(localized: "Ir para um horário (por exemplo, 16:32:08) e tecle Enter")
        field.setAccessibilityLabel(String(localized: "Horário do vídeo"))
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.currentEditor() == nil, field.stringValue != clock { field.stringValue = clock }
    }

    final class Field: NSTextField {
        /// Só o clique que dá o foco chega aqui (depois, os cliques vão para o editor do campo).
        override func mouseDown(with event: NSEvent) {
            super.mouseDown(with: event)
            currentEditor()?.selectAll(nil)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: TimeJumpField

        init(_ parent: TimeJumpField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.model.text = field.stringValue
        }

        /// Saiu do campo sem Enter: volta a mostrar a hora do vídeo.
        func controlTextDidEndEditing(_ notification: Notification) {
            (notification.object as? NSTextField)?.stringValue = parent.clock
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.model.text = textView.string
                if parent.onSubmit(parent.model.text) {
                    leave(control)
                } else {
                    textView.selectAll(nil)
                }
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                leave(control)
                return true
            default:
                return false
            }
        }

        private func leave(_ control: NSControl) {
            control.window?.makeFirstResponder(nil)
            control.stringValue = parent.clock
            parent.onDone()
        }
    }
}
