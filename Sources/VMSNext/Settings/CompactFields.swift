import AppKit
import SwiftUI

// Peças compactas de formulário. Servem ao app inteiro: nada aqui depende das telas de Configurações.

// MARK: - Texto ↔ número

/// Como uma caixa lê e escreve o número que guarda.
struct NumberCodec {
    /// O que a caixa mostra.
    let text: (Int) -> String
    /// Lê o digitado, sem olhar a faixa.
    let value: (String) -> Int?
    /// O limite escrito no ⓘ.
    let bound: (Int) -> String
    /// O que se pode digitar além dos algarismos (o sinal depende da faixa).
    let separators: String

    static let integer = NumberCodec(text: { String($0) }, value: integerValue, bound: { String($0) }, separators: "")

    /// Valor em microssegundos, caixa em milissegundos.
    static func milliseconds(locale: Locale = .current) -> NumberCodec {
        NumberCodec(text: { Milliseconds.text($0, locale: locale) }, value: Milliseconds.micro,
                    bound: { micro in
                        var text = Milliseconds.text(micro, locale: locale)
                        while text.hasSuffix("0") { text.removeLast() }
                        if let last = text.last, !last.isNumber { text.removeLast() }
                        return text
                    }, separators: ",.")
    }

    private static func integerValue(_ text: String) -> Int? {
        let text = text.trimmingCharacters(in: .whitespaces)
        let digits = text.hasPrefix("-") ? text.dropFirst() : text[...]
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        // Número grande demais vira o extremo, para o limite da faixa valer.
        return Int(text) ?? (text.hasPrefix("-") ? Int.min : Int.max)
    }

    /// Tira o que não pode ser digitado.
    func filter(_ text: String, in range: ClosedRange<Int>) -> String {
        var result = ""
        for character in text {
            if (character.isASCII && character.isNumber) || separators.contains(character)
                || (character == "-" && result.isEmpty && range.lowerBound < 0) {
                result.append(character)
            }
        }
        return result
    }

    private func signed(_ text: String, in range: ClosedRange<Int>) -> Int? {
        if range.lowerBound >= 0, text.contains("-") { return nil }
        return value(text)
    }

    /// O número, só se o texto já é um número dentro da faixa.
    func parse(_ text: String, in range: ClosedRange<Int>) -> Int? {
        signed(text, in: range).flatMap { range.contains($0) ? $0 : nil }
    }

    /// Ao sair da caixa: ajusta ao limite; vazio (ou sem número) volta ao valor de antes.
    func leaving(_ text: String, last: Int, in range: ClosedRange<Int>) -> Int {
        guard let number = signed(text, in: range) else { return last }
        return min(max(number, range.lowerBound), range.upperBound)
    }
}

/// Regras da caixa de número inteiro.
enum NumberEntry {
    static func parse(_ text: String, in range: ClosedRange<Int>) -> Int? {
        NumberCodec.integer.parse(text, in: range)
    }

    static func leaving(_ text: String, last: Int, in range: ClosedRange<Int>) -> Int {
        NumberCodec.integer.leaving(text, last: last, in: range)
    }

    /// Fecha a caixa que estiver em edição, já com o valor ajustado. Chamar antes de gravar ou reler por atalho.
    @MainActor static func commit() {
        NumberTextField.editing?.commit()
    }
}

// MARK: - Unidades e ⓘ

/// As unidades curtas das caixas ditas por extenso, e o começo do ⓘ.
enum UnitText {
    /// `one`: no singular. Unidade desconhecida volta como veio.
    static func spelled(_ unit: String, one: Bool = false) -> String {
        switch unit.trimmingCharacters(in: .whitespaces) {
        case "ms": return one ? String(localized: "milissegundo") : String(localized: "milissegundos")
        case "s": return one ? String(localized: "segundo") : String(localized: "segundos")
        case "min": return one ? String(localized: "minuto") : String(localized: "minutos")
        case "h": return one ? String(localized: "hora") : String(localized: "horas")
        case "%": return String(localized: "por cento")
        case "KB": return one ? String(localized: "kilobyte") : String(localized: "kilobytes")
        case "MB": return one ? String(localized: "megabyte") : String(localized: "megabytes")
        case "GB": return one ? String(localized: "gigabyte") : String(localized: "gigabytes")
        case "bytes": return one ? "byte" : "bytes"
        case "kbps": return String(localized: "kilobits por segundo")
        case "fps": return String(localized: "quadros por segundo")
        case "dias", String(localized: "dias"): return one ? String(localized: "dia") : String(localized: "dias")
        case "px": return one ? "pixel" : "pixels"
        case "fotos", String(localized: "fotos"): return one ? String(localized: "foto") : String(localized: "fotos")
        case "°": return one ? String(localized: "grau") : String(localized: "graus")
        default: return unit
        }
    }

    /// Sem pontuação no fim: "Em segundos, de 0 a 600". Em ms vai a sigla junto.
    static func intro(unit: String?, from: String, to: String) -> String {
        guard let unit else { return String(localized: "De \(from) a \(to)") }
        let name = unit == "ms" ? "\(spelled(unit)) (ms)" : spelled(unit)
        return String(localized: "Em \(name), de \(from) a \(to)")
    }

    /// Texto do ⓘ: o começo e depois o que a tela explica. Sem unidade e sem explicação, não há ⓘ.
    static func info(unit: String?, range: ClosedRange<Int>, detail: String?, codec: NumberCodec = .integer) -> String? {
        let detail = detail?.isEmpty == true ? nil : detail
        guard unit != nil || detail != nil else { return nil }
        let start = intro(unit: unit, from: codec.bound(range.lowerBound), to: codec.bound(range.upperBound)) + "."
        return detail.map { "\(start) \($0)" } ?? start
    }
}

// MARK: - Nome e ⓘ

/// ⓘ ao lado de um ajuste: a explicação aparece ao parar o mouse em cima ou ao clicar.
struct InfoTip: View {
    let text: String

    @StateObject private var hover = HoverFlag()
    @StateObject private var shown = HoverFlag()

    var body: some View {
        Image(systemName: "info.circle")
            .font(.system(size: 12))
            .foregroundStyle(hover.on ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
            .frame(width: 20, height: 18)
            .contentShape(Rectangle())
            .onHover { hover.on = $0 }
            .onTapGesture { shown.on = true }
            // A pequena espera evita uma fila de balões ao atravessar a tela com o mouse.
            .task(id: hover.on) {
                try? await Task.sleep(for: .milliseconds(hover.on ? 250 : 100))
                if !Task.isCancelled, shown.on != hover.on { shown.on = hover.on }
            }
            .popover(isPresented: $shown.on, arrowEdge: .top) {
                Text(text)
                    .font(AppFont.body)
                    .frame(width: 280, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(Space.m)
            }
            .accessibilityHidden(true)
    }
}

/// Nome com o ⓘ preso à última palavra: quebrando a linha, os dois descem juntos.
struct InfoTitle: View {
    let title: String
    let info: String?

    var body: some View {
        if let info {
            let words = title.split(separator: " ").map(String.init)
            WordFlow {
                ForEach(Array(words.dropLast().enumerated()), id: \.offset) { Text($0.element) }
                HStack(spacing: Space.xxs) {
                    Text(words.last ?? "")
                    InfoTip(text: info)
                }
            }
        } else {
            Text(title).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Palavras em linhas, como um texto.
private struct WordFlow: Layout {
    private static let space = (" " as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: AppFont.size)]).width

    private func lines(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = [], line: [Int] = []
        var x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0, widest: CGFloat = 0
        func close() {
            // Palavra e ⓘ têm alturas diferentes: centra cada um na linha.
            for index in line { frames[index].origin.y = y + (height - frames[index].height) / 2 }
            y += height
            line = []
            x = 0
            height = 0
        }
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            if !line.isEmpty, x + size.width > width + 0.5 { close() }
            frames.append(CGRect(origin: CGPoint(x: x, y: 0), size: size))
            line.append(index)
            widest = max(widest, x + size.width)
            x += size.width + Self.space
            height = max(height, size.height)
        }
        close()
        return (frames, CGSize(width: widest, height: y))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        lines(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for (view, frame) in zip(subviews, lines(subviews, width: bounds.width).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

// MARK: - Caixa de número

/// Só a caixa, sem o nome ao lado: número e unidade dentro dela. `label` é o nome para o VoiceOver.
struct ValueBox: View {
    private let label: String
    @Binding private var value: Int
    private let range: ClosedRange<Int>
    private let codec: NumberCodec
    private let unit: String?
    private let help: String?
    private let width: CGFloat?
    private let whenDone: Bool

    @StateObject private var focus = HoverFlag()
    @Environment(\.isEnabled) private var enabled

    /// `whenDone`: para ajuste que vale na hora (sem Salvar). Só grava ao sair da caixa, com Return ou em
    /// `NumberEntry.commit()`; Esc desiste. Digitar "50" não passa por "5".
    init(_ label: String, value: Binding<Int>, in range: ClosedRange<Int>, codec: NumberCodec = .integer,
         unit: String? = nil, help: String? = nil, width: CGFloat? = nil, whenDone: Bool = false) {
        self.label = label
        _value = value
        self.range = range
        self.codec = codec
        self.unit = unit
        self.help = help
        self.width = width
        self.whenDone = whenDone
    }

    static let font = NSFont.monospacedDigitSystemFont(ofSize: AppFont.size, weight: .regular)
    static let unitFont = NSFont.systemFont(ofSize: 11)

    /// Cabe o maior número da faixa mais a unidade.
    static func width(range: ClosedRange<Int>, codec: NumberCodec, unit: String?) -> CGFloat {
        func measure(_ text: String, _ font: NSFont) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: font]).width
        }
        let number = max(measure(codec.text(range.lowerBound), font), measure(codec.text(range.upperBound), font))
        let suffix = unit.map { measure($0, unitFont) + Space.xs } ?? 0
        // 8 de margem de cada lado e a folga do campo do AppKit.
        return max(52, (number + suffix + 2 * Space.s + 8).rounded(.up))
    }

    var body: some View {
        // O grau fica junto do número.
        HStack(spacing: unit == "°" ? 1 : Space.xs) {
            NumberInput(label: label, spokenUnit: unit, help: help, value: $value, range: range, codec: codec, focus: focus,
                        whenDone: whenDone)
            if let unit {
                Text(unit)
                    .font(Font(Self.unitFont))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                    .fixedSize()
            }
        }
        .padding(.horizontal, Space.s)
        .frame(width: width ?? Self.width(range: range, codec: codec, unit: unit), height: ControlMetrics.height(.small))
        .background(RoundedRectangle(cornerRadius: Radius.small).fill(Theme.fieldFill))
        .overlay(RoundedRectangle(cornerRadius: Radius.small)
            .strokeBorder(focus.on ? Theme.accent : Theme.fieldStroke, lineWidth: focus.on ? 2 : 1))
        .opacity(enabled ? 1 : 0.45)
    }
}

/// Uma linha de ajuste numérico: nome (e ⓘ) à esquerda, caixa à direita.
struct NumberBox: View {
    private let title: String
    @Binding private var value: Int
    private let range: ClosedRange<Int>
    private let codec: NumberCodec
    private let unit: String?
    private let info: String?
    private let width: CGFloat?
    /// Explicação que fica escrita embaixo do nome; no ⓘ ficam só a unidade e a faixa.
    private let written: String?
    private let whenDone: Bool

    init(_ title: String, value: Binding<Int>, in range: ClosedRange<Int>, unit: String? = nil, detail: String? = nil,
         width: CGFloat? = nil, pinned: Bool = false, whenDone: Bool = false) {
        self.init(title, value: value, in: range, codec: .integer, unit: unit, detail: detail, width: width, pinned: pinned,
                  whenDone: whenDone)
    }

    init(_ title: String, value: Binding<Int>, in range: ClosedRange<Int>, codec: NumberCodec, unit: String? = nil,
         detail: String? = nil, width: CGFloat? = nil, pinned: Bool = false, whenDone: Bool = false) {
        self.title = title
        _value = value
        self.range = range
        self.codec = codec
        self.unit = unit
        info = UnitText.info(unit: unit, range: range, detail: pinned ? nil : detail, codec: codec)
        written = pinned ? detail : nil
        self.width = width
        self.whenDone = whenDone
    }

    var body: some View {
        HStack(spacing: Space.s) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                InfoTitle(title: title, info: info)
                if let written {
                    Text(written)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // A caixa já diz o nome e a explicação ao VoiceOver.
            .accessibilityHidden(true)
            .frame(maxWidth: .infinity, alignment: .leading)
            ValueBox(title, value: $value, in: range, codec: codec, unit: unit,
                     help: [info, written].compactMap { $0 }.joined(separator: " ").nonEmptyHelp, width: width,
                     whenDone: whenDone)
        }
        .compactRow()
    }
}

private extension String {
    var nonEmptyHelp: String? { isEmpty ? nil : self }
}

/// Campo do AppKit: seleciona tudo ao entrar, ajusta ao sair e não deixa o Return chegar ao botão padrão.
private struct NumberInput: NSViewRepresentable {
    let label: String
    let spokenUnit: String?
    let help: String?
    @Binding var value: Int
    let range: ClosedRange<Int>
    let codec: NumberCodec
    let focus: HoverFlag
    let whenDone: Bool

    func makeNSView(context _: Context) -> NumberTextField {
        let field = NumberTextField()
        field.delegate = field
        return field
    }

    func updateNSView(_ field: NumberTextField, context: Context) {
        field.input = self
        field.isEnabled = context.environment.isEnabled
        field.cell?.setAccessibilityLabel(label)
        field.cell?.setAccessibilityHelp(help)
        field.show(value)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NumberTextField, context _: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 40, height: nsView.intrinsicContentSize.height)
    }
}

final class NumberTextField: NSTextField, NSTextFieldDelegate {
    /// A caixa em edição, se houver.
    static weak var editing: NumberTextField?

    fileprivate var input: NumberInput?
    /// O valor que a caixa conhece: diferente disso, mudou por fora (uma leitura do equipamento).
    private var seen: Int?
    /// O valor de antes de digitar, para a caixa esvaziada.
    private var before = 0
    /// Só o que foi digitado é ajustado: valor fora da faixa vindo do equipamento fica como está.
    private var typed = false
    private var events: Any?
    private var closing: Any?

    override class var cellClass: AnyClass? {
        get { NumberCell.self }
        set {}
    }

    init() {
        super.init(frame: .zero)
        isBordered = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        alignment = .right
        font = ValueBox.font
        textColor = .labelColor
        usesSingleLineMode = true
        cell?.isScrollable = true
        cell?.wraps = false
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    fileprivate func show(_ value: Int) {
        guard let input else { return }
        (cell as? NumberCell)?.spoken = input.spokenUnit.map {
            "\(input.codec.text(value)) \(UnitText.spelled($0, one: input.codec.bound(value) == "1"))"
        }
        let changed = value != seen
        seen = value
        if changed {
            before = value
            typed = false
        }
        let text = input.codec.text(value)
        if let editor = currentEditor() {
            guard changed else { return }
            editor.string = text
            editor.selectAll(nil)
        } else if stringValue != text {
            stringValue = text
        }
    }

    private func write(_ value: Int) {
        guard let input, input.value != value else { return }
        seen = value
        input.value = value
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        before = input?.value ?? 0
        typed = false
        Self.editing = self
        input?.focus.on = true
        if events == nil {
            events = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
                self?.intercept(event) ?? event
            }
        }
        // Fechar a janela não tira o foco da caixa: onde só se grava ao sair, o digitado se perderia.
        if closing == nil, input?.whenDone == true {
            closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window,
                                                             queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.commit() }
            }
        }
        return true
    }

    override func mouseDown(with event: NSEvent) {
        // Ao entrar, tudo selecionado; já dentro, o clique põe o cursor.
        if currentEditor() == nil, isEnabled {
            selectText(nil)
        } else {
            super.mouseDown(with: event)
        }
    }

    func controlTextDidChange(_: Notification) {
        guard let input, let editor = currentEditor() else { return }
        let text = input.codec.filter(editor.string, in: input.range)
        if text != editor.string { editor.string = text }
        typed = true
        if !input.whenDone, let number = input.codec.parse(text, in: input.range) { write(number) }
    }

    override func textDidEndEditing(_ notification: Notification) {
        let text = currentEditor()?.string ?? stringValue
        super.textDidEndEditing(notification)
        stopWatching()
        guard let input else { return }
        if typed {
            typed = false
            write(input.codec.leaving(text, last: before, in: input.range))
        }
        stringValue = input.codec.text(seen ?? input.value)
    }

    /// Confirma o texto e sai da caixa.
    func commit() {
        guard currentEditor() != nil else { return }
        window?.makeFirstResponder(nil)
    }

    /// Antes de o evento chegar à janela. O SwiftUI atende o Return do botão padrão antes do campo, e clicar fora
    /// (no Salvar, por exemplo) não tira o foco sozinho no Mac.
    private func intercept(_ event: NSEvent) -> NSEvent? {
        if event.type == .keyDown {
            // Onde nada foi gravado ainda, Esc desiste do digitado (e não fecha a folha junto).
            if input?.whenDone == true, event.window === window, event.charactersIgnoringModifiers == "\u{1b}" {
                typed = false
                commit()
                return nil
            }
            // Return só confirma a caixa: não grava.
            let enter = event.charactersIgnoringModifiers == "\r" || event.charactersIgnoringModifiers == "\u{3}"
            guard enter, event.window === window, event.modifierFlags.intersection([.command, .option, .control]).isEmpty
            else { return event }
            commit()
            return nil
        }
        if event.window !== window || !bounds.contains(convert(event.locationInWindow, from: nil)) { commit() }
        return event
    }

    private func stopWatching() {
        if let events { NSEvent.removeMonitor(events) }
        events = nil
        if let closing { NotificationCenter.default.removeObserver(closing) }
        closing = nil
        if Self.editing === self { Self.editing = nil }
        input?.focus.on = false
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { stopWatching() }
    }
}

/// O VoiceOver lê o valor com a unidade por extenso ("Pré-gravação, 5 segundos").
private final class NumberCell: NSTextFieldCell {
    var spoken: String?

    override func accessibilityValue() -> Any? { spoken ?? super.accessibilityValue() }
}

// MARK: - Deslizante

/// Nome, ⓘ e caixa em cima; o controle deslizante embaixo.
struct CompactSlider: View {
    private let title: String
    private let detail: String?
    @Binding private var value: Double
    private let range: ClosedRange<Double>

    init(_ title: String, detail: String?, value: Binding<Double>, in range: ClosedRange<Double>) {
        self.title = title
        self.detail = detail
        _value = value
        self.range = range
    }

    var body: some View {
        let whole = Int(range.lowerBound.rounded()) ... Int(range.upperBound.rounded())
        VStack(alignment: .leading, spacing: Space.xs) {
            NumberBox(title, value: Binding(get: { Int(value.rounded()) }, set: { value = Double($0) }), in: whole,
                      detail: detail)
            // Arredonda aqui: com `step`, o macOS desenharia um risco por valor. Um valor do equipamento fora da
            // faixa não pode travar o controle.
            Slider(value: Binding(get: { value }, set: { value = $0.rounded() }),
                   in: min(range.lowerBound, value) ... max(range.upperBound, value)) {
                Text(title)
            }
            .labelsHidden()
        }
    }
}

extension View {
    /// Linha de uma peça de formulário, com o conteúdo centrado.
    func compactRow() -> some View { frame(minHeight: CompactLayout.rowHeight) }
}

// MARK: - Chave, texto e informação

/// Chave com o nome à esquerda. Fora de uma linha simples do formulário, ela precisa pedir o mesmo desenho.
struct CompactToggle: View {
    private let title: String
    @Binding private var isOn: Bool
    private let detail: String?
    private let pinned: Bool

    /// `pinned`: a explicação fica escrita embaixo do nome, fora do ⓘ.
    init(_ title: String, isOn: Binding<Bool>, detail: String? = nil, pinned: Bool = false) {
        self.title = title
        _isOn = isOn
        self.detail = detail
        self.pinned = pinned
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            FieldLabel(title, detail: detail, pinned: pinned).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .compactRow()
    }
}

/// Nome (e ⓘ) à esquerda, lista à direita. Sem largura para os dois, a lista desce: a opção escolhida não
/// pode aparecer cortada. `options` são os itens da lista (`Text(…).tag(…)`). `pinned`: a explicação fica
/// escrita embaixo, fora do ⓘ.
struct CompactPicker<Value: Hashable, Options: View>: View {
    private let title: String
    @Binding private var selection: Value
    private let detail: String?
    private let pinned: Bool
    private let options: Options

    init(_ title: String, selection: Binding<Value>, detail: String? = nil, pinned: Bool = false,
         @ViewBuilder options: () -> Options) {
        self.title = title
        _selection = selection
        self.detail = detail
        self.pinned = pinned
        self.options = options()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            LabelControlLayout {
                InfoTitle(title: title, info: pinned ? nil : detail)
                    // A lista já diz o nome e a explicação ao VoiceOver.
                    .accessibilityHidden(true)
                Picker(title, selection: $selection) { options }
                    .labelsHidden()
                    .accessibilityHint(detail ?? "")
            }
            if pinned, let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Nome e controle na mesma linha enquanto o controle cabe inteiro e o nome não passa de duas linhas.
private struct LabelControlLayout: Layout {
    private static let narrowestName: CGFloat = 80
    private static let twoLines: CGFloat = 36

    private func frames(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        let ideal = subviews[1].sizeThatFits(.unspecified)
        let control = CGSize(width: min(ideal.width, width), height: ideal.height)
        let rest = width - control.width - Space.s
        let beside = subviews[0].sizeThatFits(ProposedViewSize(width: max(rest, 0), height: nil))
        if rest >= Self.narrowestName, beside.height <= Self.twoLines {
            let height = max(beside.height, control.height, CompactLayout.rowHeight)
            return [CGRect(x: 0, y: (height - beside.height) / 2, width: rest, height: beside.height),
                    CGRect(x: width - control.width, y: (height - control.height) / 2,
                           width: control.width, height: control.height)]
        }
        let name = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        // Descida a lista, o nome continua na linha de base do vizinho.
        let line = max(name.height, CompactLayout.rowHeight)
        return [CGRect(x: 0, y: (line - name.height) / 2, width: width, height: name.height),
                CGRect(x: width - control.width, y: line + Space.xs, width: control.width, height: control.height)]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? CompactLayout.pair / 2
        return CGSize(width: width, height: max(CompactLayout.rowHeight, frames(subviews, width: width).map(\.maxY).max() ?? 0))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for (view, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}

/// Nome (e ⓘ) à esquerda, caixa de texto ou de senha à direita.
struct CompactTextField: View {
    private let title: String
    @Binding private var text: String
    private let detail: String?
    private let secret: Bool
    private let monospaced: Bool
    private let wide: Bool

    /// `monospaced`: endereços, em que os algarismos precisam alinhar. `wide`: texto comprido, a caixa toma a
    /// sobra da linha.
    init(_ title: String, text: Binding<String>, detail: String? = nil, secret: Bool = false, monospaced: Bool = false,
         wide: Bool = false) {
        self.title = title
        _text = text
        self.detail = detail
        self.secret = secret
        self.monospaced = monospaced
        self.wide = wide
    }

    var body: some View {
        HStack(spacing: Space.s) {
            InfoTitle(title: title, info: detail)
                // A caixa já diz o nome e a explicação ao VoiceOver.
                .accessibilityHidden(true)
                .fixedSize(horizontal: wide, vertical: false)
                .frame(maxWidth: wide ? nil : .infinity, alignment: .leading)
            Group {
                if secret {
                    SecureField(title, text: $text)
                } else {
                    TextField(title, text: $text)
                }
            }
            .font(.system(size: AppFont.size, design: monospaced ? .monospaced : .default))
            .accessibilityHint(detail ?? "")
            .textBox()
            .frame(minWidth: 168, idealWidth: 168, maxWidth: wide ? .infinity : 240)
        }
        .compactRow()
    }
}

extension View {
    /// O desenho da caixa de texto, para um `TextField` ou `SecureField` que a tela monta por conta própria.
    func textBox() -> some View { modifier(TextBoxStyle()) }
}

private struct TextBoxStyle: ViewModifier {
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content
            .labelsHidden()
            .textFieldStyle(.plain)
            .multilineTextAlignment(.leading)
            .focused($focused)
            .padding(.horizontal, Space.s)
            .frame(height: ControlMetrics.height(.small))
            .background(RoundedRectangle(cornerRadius: Radius.small).fill(Theme.fieldFill))
            .overlay(RoundedRectangle(cornerRadius: Radius.small)
                .strokeBorder(focused ? Theme.accent : Theme.fieldStroke, lineWidth: focused ? 2 : 1))
            .opacity(enabled ? 1 : 0.45)
    }
}

/// Nome (e ⓘ) à esquerda, valor só de leitura à direita.
struct CompactInfo: View {
    private let title: String
    private let value: String
    private let detail: String?

    init(_ title: String, value: String, detail: String? = nil) {
        self.title = title
        self.value = value
        self.detail = detail
    }

    /// Valor que não cabe ao lado do nome numa coluna: a informação pede a linha toda.
    static func isLong(_ value: String) -> Bool { value.count > 24 }

    var body: some View {
        HStack(spacing: Space.s) {
            InfoTitle(title: title, info: detail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(value)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .compactRow()
        // Para o VoiceOver é uma coisa só; a seleção com o mouse continua no texto.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityHint(detail ?? "")
    }
}

// MARK: - Duas colunas e ilustração

/// Larguras em que o formulário muda de forma. As peças medem a linha que receberam, que num formulário agrupado
/// é `formMargins` mais estreita que o conteúdo da tela (os valores pedidos são do conteúdo).
enum CompactLayout {
    static let formMargins: CGFloat = 60
    /// Altura mínima da linha de cada peça (a da caixa, a mais alta): os nomes de uma dupla ficam alinhados.
    static let rowHeight = ControlMetrics.height(.small)
    /// Conteúdo abaixo de 480: uma coluna só.
    static let pair: CGFloat = 480 - formMargins
    /// Texto longo, data com hora e tempo do obturador só vão em par com 660 de conteúdo.
    static let longPair: CGFloat = 660 - formMargins
    /// Conteúdo a partir de 940: fotos e ilustrações maiores.
    static let large: CGFloat = 940 - formMargins
    /// Conteúdo abaixo de 460: a ilustração desce para baixo das opções.
    static let illustrated: CGFloat = 460 - formMargins
}

/// Dois ajustes curtos lado a lado. Com `twoFrom: CompactLayout.longPair`, os compridos.
struct FieldPair<A: View, B: View>: View {
    private let twoFrom: CGFloat
    private let first: A
    private let second: B

    init(twoFrom: CGFloat = CompactLayout.pair, @ViewBuilder first: () -> A, @ViewBuilder second: () -> B) {
        self.twoFrom = twoFrom
        self.first = first()
        self.second = second()
    }

    var body: some View {
        PairLayout(twoFrom: twoFrom) {
            VStack(alignment: .leading, spacing: Space.s) { first }
            VStack(alignment: .leading, spacing: Space.s) { second }
        }
    }
}

/// Uma lista de tamanho variável em duas colunas: cada par é uma linha do formulário. A linha é conhecida pelo
/// primeiro item, para a caixa não perder o foco quando a tela se redesenha. `wide`: o item que ocupa a linha toda.
struct FieldPairs<ID: Hashable, Content: View>: View {
    private let ids: [ID]
    private let twoFrom: CGFloat
    private let wide: (ID) -> Bool
    private let content: (ID) -> Content

    init(_ ids: [ID], twoFrom: CGFloat = CompactLayout.pair, wide: @escaping (ID) -> Bool = { _ in false },
         @ViewBuilder content: @escaping (ID) -> Content) {
        self.ids = ids
        self.twoFrom = twoFrom
        self.wide = wide
        self.content = content
    }

    static func rows(_ ids: [ID], wide: (ID) -> Bool = { _ in false }) -> [[ID]] {
        var rows: [[ID]] = []
        var open = false
        for id in ids {
            if wide(id) {
                rows.append([id])
                open = false
            } else if open {
                rows[rows.count - 1].append(id)
                open = false
            } else {
                rows.append([id])
                open = true
            }
        }
        return rows
    }

    var body: some View {
        ForEach(Self.rows(ids, wide: wide), id: \.[0]) { row in
            if wide(row[0]) {
                content(row[0])
            } else {
                FieldPair(twoFrom: twoFrom) {
                    content(row[0])
                } second: {
                    if row.count > 1 { content(row[1]) }
                }
            }
        }
    }
}

struct PairLayout: Layout {
    var twoFrom: CGFloat

    func frames(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        let two = width >= twoFrom
        let gap = width >= CompactLayout.longPair ? Space.xxxl : Space.xxl
        let column = two ? (width - gap) / 2 : width
        var y: CGFloat = 0
        return subviews.enumerated().map { index, view in
            let height = view.sizeThatFits(ProposedViewSize(width: column, height: nil)).height
            let frame = CGRect(x: two ? CGFloat(index) * (column + gap) : 0, y: y, width: column, height: height)
            // Lado a lado, os dois começam na mesma linha.
            if !two { y += height + (height > 0 ? Space.m : 0) }
            return frame
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? twoFrom
        // Empilhado, a coluna vazia não deixa vão embaixo.
        return CGSize(width: width, height: frames(subviews, width: width).filter { $0.height > 0 }.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for (view, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}

/// Opções à esquerda e a ilustração à direita; estreito, a ilustração vai para baixo.
struct IllustratedRow<C: View, P: View>: View {
    private let content: C
    private let picture: P

    init(@ViewBuilder content: () -> C, @ViewBuilder picture: () -> P) {
        self.content = content()
        self.picture = picture()
    }

    var body: some View {
        IllustratedLayout {
            VStack(alignment: .leading, spacing: Space.s) { content }
            VStack(spacing: Space.xs) { picture }
        }
    }
}

struct IllustratedLayout: Layout {
    func frames(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        guard subviews.count == 2 else { return [] }
        let beside = width >= CompactLayout.illustrated
        let picture = min(width, width >= CompactLayout.large ? 340 : width >= CompactLayout.longPair ? 264 : 220)
        let content = beside ? width - picture - Space.l : width
        let top = subviews[0].sizeThatFits(ProposedViewSize(width: content, height: nil)).height
        let art = subviews[1].sizeThatFits(ProposedViewSize(width: picture, height: nil)).height
        return [CGRect(x: 0, y: 0, width: content, height: top),
                CGRect(x: beside ? width - picture : (width - picture) / 2, y: beside ? 0 : top + Space.m,
                       width: picture, height: art)]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? CompactLayout.illustrated
        return CGSize(width: width, height: frames(subviews, width: width).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for (view, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}
