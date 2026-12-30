import AppKit
import SwiftUI
import Testing
@testable import VMSNext

@MainActor
@Suite struct ConfigFormLayoutTests {
    private let camera = Camera(name: "Frente", host: "192.0.2.10")
    private let level = ConfigCondition(source: 0, path: ["ExposureParam", "Level"], values: ["0"])

    private func field(_ name: String, _ kind: ConfigField.Kind = .toggle) -> ConfigField {
        ConfigField(source: 0, path: [.key(name)], kind: kind, title: name)
    }

    private func titles(_ fields: [ConfigField]) -> [[String]] {
        FieldLayout.rows(fields).map { $0.map(\.title) }
    }

    private var shutter: ConfigField {
        field("s", .shutterRange(100 ... 80000, most: ["MostTime"]))
    }

    @Test func pairsShortFields() {
        let fields = [field("a"), field("b", .choice([])), field("c", .number(0 ... 9, unit: nil)), field("d", .slider(0 ... 9))]
        #expect(titles(fields) == [["a", "b"], ["c", "d"]])
        #expect(FieldLayout.rows(fields).map(FieldLayout.twoFrom) == [CompactLayout.pair, CompactLayout.pair])
    }

    /// Texto, senha, informação e endereço só dividem a linha com 660 de conteúdo.
    @Test func longFieldsStayAlone() {
        let narrow = 514 - CompactLayout.formMargins, wide = 660 - CompactLayout.formMargins
        for kind in [ConfigField.Kind.text, .secret, .info, .ipAddress] {
            for fields in [[field("a", kind), field("b")], [field("a"), field("b", kind)]] {
                let twoFrom = FieldLayout.twoFrom(FieldLayout.rows(fields)[0])
                #expect(narrow < twoFrom)
                #expect(wide >= twoFrom)
            }
        }
        // O obturador tem a linha só dele, em qualquer largura.
        #expect(titles([field("a"), shutter, field("b"), field("c")]) == [["a"], ["s"], ["b", "c"]])
    }

    @Test func oddFieldStaysLeft() {
        #expect(titles([field("a"), field("b"), field("c")]) == [["a", "b"], ["c"]])
        #expect(titles([]).isEmpty)
    }

    /// Na mesma dupla, um nome de uma linha fica na mesma linha de base: todas as peças têm a mesma altura.
    @Test func shortNamedRowsHaveTheSameHeight() {
        func height(_ view: some View) -> CGFloat {
            NSHostingView(rootView: view.frame(width: 284)).fittingSize.height
        }
        let heights = [
            height(CompactToggle("Nome", isOn: .constant(true))),
            height(CompactToggle("Nome", isOn: .constant(true), detail: "Explicação")),
            height(CompactPicker("Nome", selection: .constant(1)) { Text("Um").tag(1) }),
            height(CompactInfo("Nome", value: "80")),
            height(CompactTextField("Nome", text: .constant("a"))),
            height(CompactTextField("Nome", text: .constant("a"), secret: true)),
            height(NumberBox("Nome", value: .constant(5), in: 0 ... 9)),
            height(NumberBox("Nome", value: .constant(5), in: 0 ... 9, unit: "s", detail: "Explicação")),
        ]
        #expect(heights == Array(repeating: CompactLayout.rowHeight, count: heights.count))
    }

    // MARK: - Obturador

    private func exposure(least: Any?, most: Any?, level: Int = 0) -> ConfigFormModel {
        var params: [String: Any] = ["Level": level]
        params["LeastTime"] = least
        params["MostTime"] = most
        let model = ConfigFormModel(camera: camera, spec: ConfigFormSpecs.exposure(camera: camera))
        model.read([0: ["ExposureParam": params]])
        return model
    }

    private func shutterField(_ model: ConfigFormModel) throws -> ConfigField {
        try #require(model.visibleSections.flatMap(\.fields).first {
            if case .shutterRange = $0.kind { return true }
            return false
        })
    }

    private func params(_ model: ConfigFormModel) -> NSDictionary? {
        (model.object(0) as? [String: Any])?["ExposureParam"] as? NSDictionary
    }

    /// Mostrar as caixas não mexe no que foi lido: nem o texto hexadecimal, nem um valor fora da faixa.
    @Test func untouchedShutterKeepsRawValue() throws {
        let model = exposure(least: "0x00000064", most: 200_000)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 514, height: 600), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ConfigFormBody(model: model))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(params(model) == ["Level": 0, "LeastTime": "0x00000064", "MostTime": 200_000] as NSDictionary)
        #expect(!model.hasChanges)
        #expect(model.blockReason == nil)

        // Mudado, grava em microssegundos e no tipo em que veio.
        let field = try shutterField(model)
        model.int(field, range: 100 ... 80000).wrappedValue = 36667
        #expect(params(model)?["LeastTime"] as? String == "0x00008F3B")
        #expect(params(model)?["MostTime"] as? Int == 200_000)
    }

    @Test func minAboveMaxBlocksSave() throws {
        let message = "O tempo mínimo é maior que o máximo."
        let model = exposure(least: 100, most: 40000)
        let field = try shutterField(model)
        let most = try #require(field.most)
        model.int(field, range: 100 ... 80000).wrappedValue = 50000
        #expect(model.blockReason == message)
        model.int(most, range: 100 ... 80000).wrappedValue = 50000
        #expect(model.blockReason == nil)
        model.int(most, range: 100 ... 80000).wrappedValue = 200
        #expect(model.blockReason == message)
    }

    /// O equipamento que já veio invertido não impede salvar outro ajuste.
    @Test func invertedFromDeviceDoesNotBlockUntilTouched() throws {
        let model = exposure(least: 50000, most: 100)
        #expect(model.blockReason == nil)
        model.setValue(1, source: 0, path: ["ExposureParam", "Level"])
        #expect(model.hasChanges)
        #expect(model.blockReason == nil)
        model.int(try shutterField(model), range: 100 ... 80000).wrappedValue = 60000
        #expect(model.blockReason != nil)
    }

    /// Com um tempo só no equipamento, o campo continua lá.
    @Test func singleShutterTimeStillShows() throws {
        #expect(try shutterField(exposure(least: 100, most: nil)).path == ["ExposureParam", "LeastTime"])
        #expect(throws: Never.self) { try shutterField(exposure(least: nil, most: 100)) }
        #expect(exposure(least: nil, most: 100).blockReason == nil)
    }

    @Test func everyExposureFieldIsStillThere() {
        let spec = ConfigFormSpecs.exposure(camera: camera)
        let paths = spec.sections.flatMap(\.fields).flatMap { field in
            [field.path, field.most?.path].compactMap { path in
                path.map { "\(field.source) " + $0.map(\.text).joined(separator: ".") }
            }
        }
        #expect(paths == [
            "0 ExposureParam.Level", "0 ExposureParam.LeastTime", "0 ExposureParam.MostTime", "0 ElecLevel",
            "0 AeSensitivity", "0 EsShutter", "0 ApertureMode",
            "0 GainParam.AutoGain", "0 GainParam.Gain", "1 BroadTrends.AutoGain", "1 BroadTrends.Gain",
            "0 WhiteBalance", "1 Style", "0 Day_nfLevel", "0 Night_nfLevel",
            "2 enable", "2 Enable", "2 level", "2 Level", "1 PreventOverExpo",
            "1 CorridorMode", "1 LDCValue",
            "0 IRCUTMode", "0 IrcutSwap",
        ])
        #expect(spec.besidePreview == [["ExposureParam", "Level"], ["EsShutter"], ["ApertureMode"]])
        let words = SettingsSearch.words(.exposure)
        for name in ["Tempo do obturador", "Tempo mínimo do obturador", "Tempo máximo do obturador", "Horário"] {
            #expect(words.contains(name))
        }
    }
}

private extension ConfigKey {
    var text: String {
        switch self {
        case let .key(name): name
        case let .index(position): String(position)
        }
    }
}
