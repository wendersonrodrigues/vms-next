import AppKit
import SwiftUI
import Testing
@testable import VMSNext

private final class Spot: NSView {}

private struct Mark: NSViewRepresentable {
    func makeNSView(context _: Context) -> Spot { Spot() }
    func updateNSView(_: Spot, context _: Context) {}
}

private final class Draft: ObservableObject {
    @Published var value: Int
    var saved: [Int] = []
    var written: [Int] = []
    @Published var shown = true

    init(_ value: Int) { self.value = value }
}

/// Uma caixa e um Salvar com Return, como nas telas.
private struct Harness: View {
    @ObservedObject var draft: Draft
    var range = 0 ... 100

    var body: some View {
        VStack {
            NumberBox("Pré-gravação", value: $draft.value, in: range, unit: "s")
            Button("Salvar") { draft.saved.append(draft.value) }.keyboardShortcut(.defaultAction)
        }
        .frame(width: 300, height: 100)
    }
}

/// Uma caixa que só grava ao sair, anotando cada escrita no valor.
private struct Deferred: View {
    @ObservedObject var draft: Draft
    var whenDone = true

    var body: some View {
        VStack {
            if draft.shown {
                NumberBox("Limite", value: Binding(get: { draft.value }, set: { draft.value = $0; draft.written.append($0) }),
                          in: 1 ... 50, unit: "GB", whenDone: whenDone)
            }
            Button("Fechar") { draft.saved.append(draft.value) }.keyboardShortcut(.defaultAction)
        }
        .frame(width: 300, height: 100)
    }
}

@MainActor private func key(_ characters: String, code: UInt16, _ window: NSWindow) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                     context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
                     keyCode: code)!
}

@MainActor private func host<V: View>(_ view: V, width: CGFloat = 300, height: CGFloat = 100) -> NSWindow {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled],
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: view)
    settle(window)
    return window
}

@MainActor private func settle(_ window: NSWindow) {
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    window.contentView?.layoutSubtreeIfNeeded()
}

@MainActor private func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
    (view as? T).map { [$0] } ?? view.subviews.flatMap { all(type, in: $0) }
}

@MainActor private func box(_ window: NSWindow) -> NumberTextField {
    all(NumberTextField.self, in: window.contentView!)[0]
}

/// Entra na caixa e digita por cima, um caractere de cada vez.
@MainActor private func type(_ text: String, in window: NSWindow) {
    let field = box(window)
    window.makeFirstResponder(field)
    let editor = field.currentEditor() as! NSTextView
    editor.selectAll(nil)
    if text.isEmpty { editor.delete(nil) }
    for character in text {
        editor.insertText(String(character), replacementRange: editor.selectedRange())
    }
    settle(window)
}

@MainActor private func returnKey(_ window: NSWindow) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                     context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
}

@Suite("Peças compactas das Configurações", .serialized) @MainActor
struct CompactFieldsTests {
    @Test func parsesDigits() {
        #expect(NumberEntry.parse("42", in: 0 ... 100) == 42)
        #expect(NumberEntry.parse("abc", in: 0 ... 100) == nil)
        #expect(NumberEntry.parse("", in: 0 ... 100) == nil)
        #expect(NumberEntry.parse("150", in: 0 ... 100) == nil)
        #expect(NumberEntry.parse("-5", in: 0 ... 100) == nil)
        #expect(NumberEntry.parse("-5", in: -10 ... 10) == -5)
        #expect(NumberCodec.integer.filter("-1a2,3", in: 0 ... 100) == "123")
        #expect(NumberCodec.integer.filter("-1-2", in: -10 ... 10) == "-12")
    }

    @Test func emptyReturnsToLast() {
        #expect(NumberEntry.leaving("", last: 7, in: 0 ... 100) == 7)
        #expect(NumberEntry.leaving("-", last: 7, in: -10 ... 100) == 7)
        #expect(NumberEntry.leaving("-5", last: 7, in: 0 ... 100) == 7)
    }

    @Test func outOfRangeClampsOnLeaving() {
        #expect(NumberEntry.parse("150", in: 0 ... 100) == nil)
        #expect(NumberEntry.leaving("150", last: 7, in: 0 ... 100) == 100)
        #expect(NumberEntry.leaving("3", last: 30, in: 10 ... 50) == 10)
        #expect(NumberEntry.leaving("99999999999999999999999", last: 7, in: 0 ... 100) == 100)
    }

    @Test func microToText() {
        #expect(Milliseconds.text(36667, locale: Locale(identifier: "pt_BR")) == "36,667")
        #expect(Milliseconds.text(36667, locale: Locale(identifier: "en_US")) == "36.667")
        #expect(Milliseconds.text(100, locale: Locale(identifier: "pt_BR")) == "0,100")
    }

    @Test func textToMicro() {
        #expect(Milliseconds.micro("36,667") == 36667)
        #expect(Milliseconds.micro("36.667") == 36667)
        #expect(Milliseconds.micro("36") == 36000)
        #expect(Milliseconds.micro(",5") == 500)
        #expect(Milliseconds.micro("36,6665") == 36667)
        #expect(Milliseconds.micro("36,6664") == 36666)
        for bad in ["abc", "", ",", "-1", "1,2,3", "1.234,5"] { #expect(Milliseconds.micro(bad) == nil, "\(bad)") }
    }

    @Test func everyMicroSurvives() {
        for locale in [Locale(identifier: "pt_BR"), Locale(identifier: "en_US")] {
            let broken = (100 ... 80000).filter { Milliseconds.micro(Milliseconds.text($0, locale: locale)) != $0 }
            #expect(broken.isEmpty)
        }
    }

    @Test func unitsAreSpelledAndStartTheTip() {
        for unit in ["ms", "s", "min", "h", "%", "KB", "MB", "GB", "bytes", "kbps", "fps", "px", "°"] {
            #expect(UnitText.spelled(unit) != unit || unit == "bytes", "\(unit)")
        }
        #expect(UnitText.spelled("s", one: true) == "segundo")
        #expect(UnitText.info(unit: "s", range: 0 ... 600, detail: nil) == "Em segundos, de 0 a 600.")
        #expect(UnitText.info(unit: nil, range: 10 ... 50, detail: "Escuro.") == "De 10 a 50. Escuro.")
        #expect(UnitText.info(unit: nil, range: 1 ... 65535, detail: nil) == nil)
        let ms = NumberCodec.milliseconds(locale: Locale(identifier: "pt_BR"))
        #expect(UnitText.intro(unit: "ms", from: ms.bound(100), to: ms.bound(80000))
            == "Em milissegundos (ms), de 0,1 a 80")
    }

    // MARK: A caixa na janela

    @Test func typingChangesTheModelOnlyInsideTheRange() {
        let draft = Draft(30)
        let window = host(Harness(draft: draft, range: 10 ... 50))
        type("7", in: window)
        #expect(draft.value == 30)
        type("45", in: window)
        #expect(draft.value == 45)
        box(window).commit()
        #expect(draft.value == 45)
        type("70", in: window)
        #expect(draft.value == 45)
        box(window).commit()
        #expect(draft.value == 50)
        #expect(box(window).stringValue == "50")
    }

    @Test func emptiedBoxGoesBackToTheValueBeforeTyping() {
        let draft = Draft(36)
        let window = host(Harness(draft: draft))
        type("3", in: window)
        (box(window).currentEditor() as! NSTextView).deleteBackward(nil)
        settle(window)
        box(window).commit()
        #expect(draft.value == 36)
        #expect(box(window).stringValue == "36")
    }

    @Test func untouchedOutOfRangeValueStays() {
        let draft = Draft(200)
        let window = host(Harness(draft: draft))
        window.makeFirstResponder(box(window))
        box(window).commit()
        #expect(draft.value == 200)
    }

    @Test func returnConfirmsAndDoesNotSave() {
        let draft = Draft(30)
        let window = host(Harness(draft: draft))
        // Sem a caixa em edição, o Return salva: o teste prova que o atalho chega até o botão.
        _ = window.performKeyEquivalent(with: returnKey(window))
        settle(window)
        #expect(draft.saved == [30])
        type("150", in: window)
        // O caminho de verdade de uma tecla é pelo app, antes de chegar à janela.
        NSApplication.shared.sendEvent(returnKey(window))
        settle(window)
        #expect(draft.saved == [30])
        #expect(draft.value == 100)
        #expect(box(window).currentEditor() == nil)
    }

    @Test func clickingOutsideCommitsFirst() {
        let draft = Draft(30)
        let window = host(Harness(draft: draft))
        type("150", in: window)
        let click = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 1, y: 1), modifierFlags: [], timestamp: 0,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        NSApplication.shared.sendEvent(click)
        settle(window)
        #expect(draft.value == 100)
        #expect(box(window).currentEditor() == nil)
    }

    @Test func readingTheDeviceUpdatesTheFocusedBox() {
        let draft = Draft(30)
        let window = host(Harness(draft: draft))
        type("150", in: window)
        draft.value = 80
        settle(window)
        #expect(box(window).currentEditor()?.string == "80")
        box(window).commit()
        #expect(draft.value == 80)
    }

    @Test func voiceOverReadsNameAndSpelledValue() {
        let window = host(Harness(draft: Draft(5)))
        let cell = box(window).cell!
        #expect(cell.accessibilityLabel() == "Pré-gravação")
        #expect(cell.accessibilityValue() as? String == "5 segundos")
    }

    // MARK: Gravar só ao sair

    @Test func whenDoneDoesNotWriteWhileTyping() {
        let draft = Draft(30)
        let window = host(Deferred(draft: draft))
        type("50", in: window)
        #expect(draft.written == [])
        box(window).commit()
        #expect(draft.written == [50])
        #expect(box(window).stringValue == "50")
    }

    @Test func whenDoneWritesOnReturnAndOnCommit() {
        let draft = Draft(30)
        let window = host(Deferred(draft: draft))
        type("90", in: window)
        NSApplication.shared.sendEvent(returnKey(window))
        settle(window)
        #expect(draft.written == [50])
        #expect(draft.saved == [])
        type("8", in: window)
        NumberEntry.commit()
        #expect(draft.written == [50, 8])
        type("", in: window)
        NumberEntry.commit()
        #expect(draft.written == [50, 8])
        #expect(box(window).stringValue == "8")
    }

    @Test func escapeGivesUpWhatWasTyped() {
        let draft = Draft(30)
        let window = host(Deferred(draft: draft))
        type("5", in: window)
        NSApplication.shared.sendEvent(key("\u{1b}", code: 53, window))
        settle(window)
        #expect(draft.written == [])
        #expect(box(window).stringValue == "30")
        #expect(box(window).currentEditor() == nil)
    }

    @Test func withoutWhenDoneEveryKeyStillWrites() {
        let draft = Draft(30)
        let window = host(Deferred(draft: draft, whenDone: false))
        type("50", in: window)
        #expect(draft.written == [5, 50])
    }

    @Test func removingTheBoxWhileEditingKeepsWhatWasTyped() {
        let draft = Draft(30)
        let window = host(Deferred(draft: draft))
        type("90", in: window)
        draft.shown = false
        settle(window)
        #expect(all(NumberTextField.self, in: window.contentView!).isEmpty)
        #expect(draft.written == [50])
    }

    @Test func closingTheWindowWhileEditingKeepsWhatWasTyped() {
        let draft = Draft(30)
        let window = host(Deferred(draft: draft))
        type("45", in: window)
        window.close()
        settle(window)
        #expect(draft.written == [45])
    }

    @Test func removingTheBoxAfterEscapeWritesNothing() {
        let draft = Draft(30)
        let window = host(Deferred(draft: draft))
        type("5", in: window)
        NSApplication.shared.sendEvent(key("\u{1b}", code: 53, window))
        draft.shown = false
        settle(window)
        #expect(draft.written == [])
    }

    // MARK: Larguras

    @Test func boxesAlignWithAndWithoutUnit() {
        let window = host(VStack {
            NumberBox("Pré-gravação", value: .constant(5), in: 0 ... 30, unit: "s")
            NumberBox("Porta", value: .constant(80), in: 1 ... 65535)
        }.frame(width: 300), height: 100)
        let edges = all(NumberTextField.self, in: window.contentView!).map { field -> CGFloat in
            field.convert(field.bounds, to: nil).maxX
        }
        // Com unidade, o número termina antes dela; a borda da caixa é o fim da unidade mais a margem.
        let unit = ("s" as NSString).size(withAttributes: [.font: ValueBox.unitFont]).width.rounded(.up)
        #expect(edges.count == 2)
        #expect(abs(edges[0] + Space.xs + unit - edges[1]) <= 1.5, "\(edges)")
    }

    /// Onde as duas metades caem numa linha de um formulário agrupado.
    private func columns<V: View>(_ width: CGFloat, _ row: (AnyView, AnyView) -> V) -> (CGRect, CGRect) {
        let mark = AnyView(Mark().frame(maxWidth: .infinity).frame(height: 10))
        let window = host(Form { Section { row(mark, mark) } }.formStyle(.grouped).frame(width: width, height: 200),
                          width: width, height: 200)
        let frames = all(Spot.self, in: window.contentView!).map { $0.convert($0.bounds, to: nil) }
        return (frames[0], frames[1])
    }

    @Test func pairFitsSmallWindow() {
        let wide = columns(514) { a, b in FieldPair { a } second: { b } }
        #expect(wide.1.minX > wide.0.maxX)
        let narrow = columns(470) { a, b in FieldPair { a } second: { b } }
        #expect(narrow.1.minX == narrow.0.minX)
        let long = columns(650) { a, b in FieldPair(twoFrom: CompactLayout.longPair) { a } second: { b } }
        #expect(long.1.minX == long.0.minX)
        let roomy = columns(660) { a, b in FieldPair(twoFrom: CompactLayout.longPair) { a } second: { b } }
        #expect(roomy.1.minX > roomy.0.maxX)
    }

    @Test func pictureGoesBelowWhenNarrow() {
        let wide = columns(640) { a, b in IllustratedRow { a } picture: { b } }
        #expect(wide.1.minX > wide.0.maxX)
        let narrow = columns(455) { a, b in IllustratedRow { a } picture: { b } }
        #expect(narrow.1.maxY < narrow.0.minY + 1)
    }
}
