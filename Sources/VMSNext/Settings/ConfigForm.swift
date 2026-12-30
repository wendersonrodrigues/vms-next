import SwiftUI

/// Formulário de configuração descrito por campos (nome da config + caminho dentro do JSON).
/// Campos que o equipamento não envia ficam escondidos, e cada valor é gravado no mesmo tipo
/// em que veio (número, booleano ou texto hexadecimal "0x...").
enum ConfigKey: Hashable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral {
    case key(String)
    case index(Int)

    init(stringLiteral value: String) { self = .key(value) }
    init(integerLiteral value: Int) { self = .index(value) }
}

/// Uma configuração lida da câmera. Quando ela vem como lista (um item por canal), `element` escolhe o item.
struct ConfigSource {
    let name: String
    var element: Int?
}

struct ConfigOption {
    let value: String
    let label: String

    init(_ value: String, _ label: String) {
        self.value = value
        self.label = label
    }
}

struct ConfigCondition {
    let source: Int
    let path: [ConfigKey]
    let values: Set<String>
}

struct ConfigField: Identifiable {
    enum Kind {
        case toggle
        case choice([ConfigOption])
        case number(ClosedRange<Int>, unit: String?)
        case slider(ClosedRange<Int>)
        /// Tempo mínimo (o `path` do campo) e máximo do obturador numa linha só: µs no equipamento, ms na tela.
        case shutterRange(ClosedRange<Int>, most: [ConfigKey])
        case text
        /// Senha (escondida na tela; o diagnóstico também esconde).
        case secret
        /// Somente leitura.
        case info
        /// Somente leitura, IPv4 em hex little-endian (um endereço ou uma lista).
        case ipAddress
    }

    let id = UUID()
    let source: Int
    let path: [ConfigKey]
    let kind: Kind
    let title: String
    var original: String?
    var detail: String?
    /// Campo só editável quando outro campo tem um destes valores (ex.: taxa de bits só em CBR).
    var enabledWhen: ConfigCondition?
    /// Campo travado quando outro campo tem um destes valores (ex.: taxa de bits com Smart Encode ligado).
    var disabledWhen: ConfigCondition?
    /// Valores que este equipamento aceita (lidos das capacidades); nil = todas as opções.
    var allowed: (@MainActor (ConfigFormModel) -> [String]?)?
    /// Opções montadas a partir das capacidades (substituem as fixas quando não são nil).
    var dynamicOptions: (@MainActor (ConfigFormModel) -> [ConfigOption]?)?
    /// Função que o equipamento precisa ter em SystemFunction, ex.: "EncodeFunction.SmartH264V2",
    /// ou na capacidade "Camera", ex.: "Camera.SupportSetLDC" (a capacidade precisa estar em spec.abilities).
    var requires: String?
    /// Outros nomes pelos quais a busca de ajustes acha o campo.
    var searchNames: [String] = []

    var isSecret: Bool {
        if case .secret = kind { return true }
        return false
    }

    /// O tempo máximo do `shutterRange`, para ler e gravar como um campo comum.
    var most: ConfigField? {
        guard case let .shutterRange(range, path) = kind else { return nil }
        return ConfigField(source: source, path: path, kind: .number(range, unit: nil), title: title,
                           enabledWhen: enabledWhen, disabledWhen: disabledWhen)
    }
}

/// Como os campos de uma seção se juntam em linhas.
enum FieldLayout {
    /// Duplas na ordem em que vêm; o tempo do obturador tem a linha só dele.
    static func rows(_ fields: [ConfigField]) -> [[ConfigField]] {
        var rows: [[ConfigField]] = []
        var open = false
        for field in fields {
            if case .shutterRange = field.kind {
                rows.append([field])
                open = false
            } else if open {
                rows[rows.count - 1].append(field)
                open = false
            } else {
                rows.append([field])
                open = true
            }
        }
        return rows
    }

    /// Texto, senha, informação e endereço precisam de mais largura.
    static func isLong(_ field: ConfigField) -> Bool {
        switch field.kind {
        case .text, .secret, .info, .ipAddress: true
        case .toggle, .choice, .number, .slider, .shutterRange: false
        }
    }

    /// Largura da linha a partir da qual os campos dela ficam lado a lado.
    static func twoFrom(_ row: [ConfigField]) -> CGFloat {
        row.contains(where: isLong) ? CompactLayout.longPair : CompactLayout.pair
    }
}

struct ConfigSection: Identifiable {
    let id = UUID()
    let title: String
    /// Explicação da seção, no ⓘ do título.
    var footer: String?
    /// Aviso que não pode ficar escondido no ⓘ: continua escrito embaixo.
    var pinnedFooter = false
    let fields: [ConfigField]
    /// Função que o equipamento precisa ter em SystemFunction, ex.: "NetServerFunction.NetNat".
    var requires: String?
    /// Botão no fim da seção (ex.: testar o envio de e-mail com os valores da tela).
    var action: ConfigAction?
}

/// Ação de uma seção: recebe o formulário (com os valores ainda não aplicados) e devolve o resultado.
struct ConfigAction {
    let title: String
    var help: String?
    let run: @MainActor (ConfigFormModel) async -> String
}

struct ConfigFormSpec {
    var intro: String?
    let sources: [ConfigSource]
    let sections: [ConfigSection]
    /// Mensagem de confirmação antes de aplicar, para mudanças que podem cortar o acesso.
    var confirmApply: String?
    var emptyMessage = String(localized: "Este equipamento não tem estas opções.")
    /// Pergunta se quer reiniciar depois de aplicar, como o VMS antigo faz na codificação (algumas
    /// câmeras respondem "salvo" sem avisar que só aplicam depois de reiniciar).
    var offersRestart = false
    /// Capacidades (ABILITY_GET, 1360) incluídas no diagnóstico, ex.: "EncodeCapability".
    var abilities: [String] = []
    /// Ilustração do efeito dos ajustes (opcional), no topo do formulário.
    var preview: (@MainActor (ConfigFormModel) -> SettingPreview)?
    /// Campos da primeira seção que ficam ao lado da ilustração.
    var besidePreview: [[ConfigKey]] = []
}

@MainActor
final class ConfigFormModel: SettingsDraft {
    @Published private(set) var loading = false
    @Published private(set) var saving = false
    @Published private(set) var error: String?
    @Published private(set) var notice: String?
    @Published var diagnosticText: String?
    /// O equipamento salvou, mas só aplica depois de reiniciar (resposta 603).
    @Published var askingRestart = false
    @Published private(set) var objects: [Int: Any] = [:]
    /// Resultado da última ação de cada seção (pelo título) e a que está rodando.
    @Published var actionResults: [String: String] = [:]
    @Published var runningAction: String?

    /// Configuração de uma fonte como está na tela (com as mudanças ainda não aplicadas).
    func object(_ source: Int) -> Any? { objects[source] }
    /// Capacidades lidas com ABILITY_GET (1360), por nome.
    private(set) var abilities: [String: Any] = [:]

    let camera: Camera
    let spec: ConfigFormSpec
    private var raws: [Int: Any] = [:]
    private var loaded: [Int: Any] = [:]

    init(camera: Camera, spec: ConfigFormSpec) {
        self.camera = camera
        self.spec = spec
    }

    var visibleSections: [ConfigSection] {
        spec.sections.compactMap { section in
            guard section.requires.map(supports) ?? true else { return nil }
            let fields = section.fields.filter { field in
                (value(source: field.source, path: field.path) != nil
                    || field.most.map { value(source: $0.source, path: $0.path) != nil } == true)
                    && (field.requires.map(supports) ?? true)
            }
            return fields.isEmpty ? nil : ConfigSection(title: section.title, footer: section.footer,
                                                        pinnedFooter: section.pinnedFooter, fields: fields,
                                                        action: section.action)
        }
    }

    /// "Camera.X": campo X da capacidade Camera ligado (sem a capacidade, considera que não tem, como o VMS
    /// antigo); o resto vem de SystemFunction.
    func supports(_ path: String) -> Bool {
        if path.hasPrefix("Camera.") {
            let value = (abilities["Camera"] as? [String: Any])?[String(path.dropFirst(7))]
            return (value as? Bool) ?? (ConfigValue.int(value) == 1)
        }
        return DeviceCapabilities.supports(abilities["SystemFunction"] as? [String: Any], path)
    }

    var hasChanges: Bool {
        objects.contains { index, object in
            guard let old = loaded[index] else { return false }
            return !(object as AnyObject).isEqual(old)
        }
    }

    var configNames: Set<String> { Set(spec.sources.map(\.name)) }
    var busy: Bool { loading || saving }
    var importantNotice: String? { askingRestart ? notice : nil }

    /// Só trava o que a pessoa mexeu: um equipamento que já veio com os tempos invertidos não impede
    /// salvar outro ajuste.
    var blockReason: String? {
        for field in spec.sections.flatMap(\.fields) {
            guard let most = field.most,
                  let low = time(field, in: objects), let high = time(most, in: objects), low > high,
                  low != time(field, in: loaded) || high != time(most, in: loaded) else { continue }
            return String(localized: "O tempo mínimo é maior que o máximo.")
        }
        return nil
    }

    private func time(_ field: ConfigField, in objects: [Int: Any]) -> Int? {
        ConfigValue.int(Self.value(at: field.path, in: objects[field.source]))
    }

    /// Guarda o que veio do equipamento, por fonte (os testes entram por aqui, sem rede).
    func read(_ answers: [Int: Any], abilities: [String: Any] = [:]) {
        raws = [:]
        objects = [:]
        for (index, raw) in answers {
            guard let object = Self.element(of: raw, at: spec.sources[index].element) else { continue }
            raws[index] = raw
            objects[index] = object
        }
        loaded = objects
        self.abilities = abilities
    }

    var savePrompt: SavePrompt? {
        spec.confirmApply.map {
            SavePrompt(title: String(localized: "Salvar as mudanças?"), message: $0,
                       button: String(localized: "Salvar"), destructive: true)
        }
    }

    func load() async {
        loading = true
        error = nil
        notice = nil
        defer { loading = false }
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            var answers: [Int: Any] = [:]
            for (index, source) in spec.sources.enumerated() {
                answers[index] = try? await client.getConfig(source.name)
            }
            read(answers)
            if let functions = await DeviceCapabilities.systemFunction(for: camera) { abilities["SystemFunction"] = functions }
            for name in spec.abilities {
                if let response = try? await client.command(code: 1360, name: name, payload: nil), let value = response[name] {
                    abilities[name] = value
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func save() async {
        saving = true
        error = nil
        notice = nil
        defer { saving = false }
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            var needsRestart = false
            var changed = false
            for (index, object) in objects.sorted(by: { $0.key < $1.key }) {
                guard let old = loaded[index], !(object as AnyObject).isEqual(old), let raw = raws[index] else { continue }
                let source = spec.sources[index]
                let updated = Self.replacing(element: source.element, in: raw, with: object)
                if try await client.setConfig(source.name, updated) == 603 { needsRestart = true }
                changed = true
                raws[index] = updated
                loaded[index] = object
            }
            if needsRestart || (changed && spec.offersRestart) {
                notice = String(localized: "Salvo. Vale depois que a câmera reiniciar.")
                askingRestart = true
            } else {
                notice = String(localized: "Configuração aplicada.")
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func diagnostic() async -> String {
        await ConfigDiagnostics.dump(camera: camera, requests: spec.sources.map { (UInt16(1042), $0.name) }
            + spec.abilities.map { (UInt16(1360), $0) } + [(UInt16(1360), "SystemFunction")])
    }

    func restart() async {
        error = nil
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            try await client.command(code: 1450, name: "OPMachine", payload: ["Action": "Reboot"])
            notice = String(localized: "Reiniciando a câmera. Ela volta em cerca de 1 minuto.")
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: - Valores

    func value(source: Int, path: [ConfigKey]) -> Any? {
        Self.value(at: path, in: objects[source])
    }

    private static func value(at path: [ConfigKey], in object: Any?) -> Any? {
        guard var current = object else { return nil }
        for key in path {
            switch key {
            case let .key(name):
                guard let dict = current as? [String: Any], let next = dict[name], !(next is NSNull) else { return nil }
                current = next
            case let .index(position):
                guard let list = current as? [Any], list.indices.contains(position) else { return nil }
                current = list[position]
            }
        }
        return current
    }

    func setValue(_ newValue: Any, source: Int, path: [ConfigKey]) {
        guard let object = objects[source] else { return }
        objects[source] = Self.setting(newValue, at: path[...], in: object)
    }

    func isEnabled(_ field: ConfigField) -> Bool {
        if let blocker = field.disabledWhen,
           let key = Self.choiceKey(value(source: blocker.source, path: blocker.path)), blocker.values.contains(key) {
            return false
        }
        guard let condition = field.enabledWhen else { return true }
        guard let key = Self.choiceKey(value(source: condition.source, path: condition.path)) else { return true }
        return condition.values.contains(key)
    }

    func bool(_ field: ConfigField) -> Binding<Bool> {
        Binding(
            get: { Self.boolValue(self.value(source: field.source, path: field.path)) },
            set: { new in
                let old = self.value(source: field.source, path: field.path)
                self.setValue(Self.encodeBool(new, like: old), source: field.source, path: field.path)
            })
    }

    func int(_ field: ConfigField, range: ClosedRange<Int>) -> Binding<Int> {
        Binding(
            get: { ConfigValue.int(self.value(source: field.source, path: field.path)) ?? range.lowerBound },
            set: { new in
                let old = self.value(source: field.source, path: field.path)
                self.setValue(Self.encodeInt(min(max(new, range.lowerBound), range.upperBound), like: old),
                              source: field.source, path: field.path)
            })
    }

    func double(_ field: ConfigField, range: ClosedRange<Int>) -> Binding<Double> {
        let binding = int(field, range: range)
        return Binding(get: { Double(binding.wrappedValue) }, set: { binding.wrappedValue = Int($0.rounded()) })
    }

    func choice(_ field: ConfigField) -> Binding<String> {
        Binding(
            get: { Self.choiceKey(self.value(source: field.source, path: field.path)) ?? "" },
            set: { new in
                let old = self.value(source: field.source, path: field.path)
                self.setValue(Self.encodeChoice(new, like: old), source: field.source, path: field.path)
            })
    }

    func text(_ field: ConfigField) -> Binding<String> {
        Binding(
            get: { self.value(source: field.source, path: field.path) as? String ?? "" },
            set: { self.setValue($0, source: field.source, path: field.path) })
    }

    /// Opções do campo mais o valor atual do equipamento, se ele não estiver na lista.
    func options(for field: ConfigField, _ options: [ConfigOption]) -> [ConfigOption] {
        var result = field.dynamicOptions?(self) ?? options
        let options = result
        if let allowed = field.allowed?(self), !allowed.isEmpty {
            result = options.filter { allowed.contains($0.value) }
                + allowed.filter { value in !options.contains { $0.value == value } }.map { ConfigOption($0, $0) }
        }
        guard let current = Self.choiceKey(value(source: field.source, path: field.path)),
              !result.contains(where: { $0.value == current }) else { return result }
        return result + [ConfigOption(current, String(localized: "Valor do equipamento (\(current))"))]
    }

    func infoText(_ field: ConfigField) -> String {
        let raw = value(source: field.source, path: field.path)
        if case .ipAddress = field.kind {
            let list = (raw as? [Any]) ?? [raw as Any]
            let ips = list.compactMap { NetworkModel.hexToIP($0) }.filter { $0 != "0.0.0.0" }
            return ips.isEmpty ? "—" : ips.joined(separator: ", ")
        }
        if let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue ? String(localized: "Ligado") : String(localized: "Desligado")
        }
        if let text = raw as? String { return text.isEmpty ? "—" : text }
        if let number = raw as? NSNumber { return number.stringValue }
        if let list = raw as? [Any] { return list.isEmpty ? String(localized: "Nenhum") : list.map { "\($0)" }.joined(separator: ", ") }
        return "—"
    }

    // MARK: - Conversões

    private static func isBool(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    static func choiceKey(_ value: Any?) -> String? {
        if isBool(value) { return (value as! NSNumber).boolValue ? "1" : "0" }
        if let number = value as? NSNumber { return String(number.intValue) }
        if let text = value as? String {
            if text.lowercased().hasPrefix("0x"), let number = ConfigValue.int(text) { return String(number) }
            return text
        }
        return nil
    }

    static func boolValue(_ value: Any?) -> Bool {
        if let number = value as? NSNumber { return number.intValue != 0 }
        return (ConfigValue.int(value) ?? 0) != 0
    }

    static func encodeBool(_ value: Bool, like old: Any?) -> Any {
        if isBool(old) { return value }
        return encodeInt(value ? 1 : 0, like: old)
    }

    static func encodeInt(_ value: Int, like old: Any?) -> Any {
        if let text = old as? String, text.lowercased().hasPrefix("0x") { return String(format: "0x%08X", value) }
        if old is String { return String(value) }
        return value
    }

    static func encodeChoice(_ key: String, like old: Any?) -> Any {
        if isBool(old) { return key == "1" }
        if let number = Int(key) {
            if old is NSNumber { return number }
            if let text = old as? String, text.lowercased().hasPrefix("0x") { return String(format: "0x%08X", number) }
        }
        return key
    }

    private static func element(of raw: Any, at index: Int?) -> Any? {
        guard let list = raw as? [Any] else { return raw }
        let position = index ?? 0
        return list.indices.contains(position) ? list[position] : nil
    }

    private static func replacing(element index: Int?, in raw: Any, with object: Any) -> Any {
        guard var list = raw as? [Any] else { return object }
        let position = index ?? 0
        if list.indices.contains(position) { list[position] = object }
        return list
    }

    private static func setting(_ newValue: Any, at path: ArraySlice<ConfigKey>, in object: Any) -> Any {
        guard let key = path.first else { return newValue }
        let rest = path.dropFirst()
        switch key {
        case let .key(name):
            guard var dict = object as? [String: Any], let child = dict[name] else { return object }
            dict[name] = setting(newValue, at: rest, in: child)
            return dict
        case let .index(position):
            guard var list = object as? [Any], list.indices.contains(position) else { return object }
            list[position] = setting(newValue, at: rest, in: list[position])
            return list
        }
    }
}

struct ConfigFormView: View {
    @StateObject private var model: ConfigFormModel

    init(camera: Camera, spec: ConfigFormSpec) {
        _model = StateObject(wrappedValue: ConfigFormModel(camera: camera, spec: spec))
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.loading {
                ProgressView("Lendo da câmera…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ConfigFormBody(model: model)
            }

            Divider()
            SettingsFooter(model)
        }
        .task { await model.load() }
        .alert("Reiniciar a câmera agora?", isPresented: $model.askingRestart) {
            Button("Reiniciar agora") { Task { await model.restart() } }
            Button("Depois, manualmente", role: .cancel) {}
        } message: {
            Text("A câmera salvou as mudanças, mas só passa a usá-las depois de reiniciar. Enquanto reinicia (cerca de 1 minuto) o vídeo e a gravação param.")
        }
    }
}

/// O formulário em si, sem a leitura nem o rodapé.
struct ConfigFormBody: View {
    @ObservedObject var model: ConfigFormModel

    var body: some View {
        let sections = model.visibleSections
        let first = sections.first
        let beside = first?.fields.filter { model.spec.besidePreview.contains($0.path) } ?? []
        Form {
            // Sem nenhum campo para ficar ao lado, a ilustração aparece sozinha no topo.
            if let preview = model.spec.preview, first != nil, beside.isEmpty {
                Section {
                    HStack {
                        Spacer()
                        preview(model)
                        Spacer()
                    }
                }
            }
            // Pelo título: as seções visíveis são montadas de novo a cada mudança.
            ForEach(sections, id: \.title) { section in
                Section {
                    let illustrated = section.title == first?.title ? beside : []
                    if let preview = model.spec.preview, !illustrated.isEmpty {
                        IllustratedRow {
                            ForEach(illustrated) { cell($0) }
                        } picture: {
                            preview(model)
                        }
                    }
                    let others = section.fields.filter { field in !illustrated.contains { $0.id == field.id } }
                    ForEach(FieldLayout.rows(others), id: \.first!.id) { row($0) }
                    if let action = section.action { actionRow(action, section: section.title) }
                } header: {
                    // A apresentação da tela vai no ⓘ da primeira seção.
                    let info = [section.title == first?.title ? model.spec.intro : nil,
                                section.pinnedFooter ? nil : section.footer].compactMap { $0 }
                    SectionTitle(combined: section.title, info: info.isEmpty ? nil : info.joined(separator: "\n\n"))
                } footer: {
                    if section.pinnedFooter, let footer = section.footer {
                        Text(footer).foregroundStyle(.secondary)
                    }
                }
            }
            if let message = model.error {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                }
            } else if sections.isEmpty {
                Section {
                    Label(model.spec.emptyMessage, systemImage: "info.circle").foregroundStyle(.secondary)
                }
            }
        }
        .pageForm()
    }

    /// Uma linha do formulário: uma dupla, ou um campo sozinho (curto à esquerda, comprido na linha toda).
    @ViewBuilder
    private func row(_ fields: [ConfigField]) -> some View {
        if fields.count == 2 {
            FieldPair(twoFrom: FieldLayout.twoFrom(fields)) { cell(fields[0]) } second: { cell(fields[1]) }
        } else if FieldLayout.isLong(fields[0]) || fields[0].most != nil {
            cell(fields[0])
        } else {
            FieldPair { cell(fields[0]) } second: {}
        }
    }

    private func cell(_ field: ConfigField) -> some View {
        control(field).disabled(!model.isEnabled(field) || model.saving)
    }

    @ViewBuilder
    private func control(_ field: ConfigField) -> some View {
        switch field.kind {
        case .toggle:
            CompactToggle(field.title, isOn: model.bool(field), detail: field.detail)
        case let .choice(options):
            let available = model.options(for: field, options)
            CompactPicker(field.title, selection: model.choice(field), detail: field.detail) {
                ForEach(available, id: \.value) { Text($0.label).tag($0.value) }
            }
            .disabled(available.count < 2)
        case let .number(range, unit):
            NumberBox(field.title, value: model.int(field, range: range), in: range, unit: unit, detail: field.detail)
        case let .slider(range):
            CompactSlider(field.title, detail: field.detail, value: model.double(field, range: range),
                          in: Double(range.lowerBound) ... Double(range.upperBound))
        case let .shutterRange(range, _):
            shutterRow(field, range: range)
        case .text, .secret:
            CompactTextField(field.title, text: model.text(field), detail: field.detail, secret: field.isSecret)
        case .info, .ipAddress:
            CompactInfo(field.title, value: model.infoText(field), detail: field.detail)
        }
    }

    /// "Tempo do obturador ⓘ [0,100 ms] a [36,667 ms]"; o equipamento com um tempo só mostra uma caixa.
    private func shutterRow(_ field: ConfigField, range: ClosedRange<Int>) -> some View {
        let least = model.value(source: field.source, path: field.path) == nil ? nil : field
        let most = field.most.flatMap { model.value(source: $0.source, path: $0.path) == nil ? nil : $0 }
        func box(_ name: String, _ time: ConfigField) -> some View {
            ValueBox(name, value: model.int(time, range: range), in: range, codec: .milliseconds(), unit: "ms",
                     help: field.detail)
        }
        return HStack(spacing: Space.s) {
            InfoTitle(title: field.title, info: field.detail)
                // As caixas já dizem o nome e a explicação ao VoiceOver.
                .accessibilityHidden(true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let least { box(String(localized: "Tempo mínimo do obturador"), least) }
            if least != nil, most != nil { Text("a").foregroundStyle(.secondary) }
            if let most { box(String(localized: "Tempo máximo do obturador"), most) }
        }
        .compactRow()
    }

    /// Botão da seção (testar e-mail/FTP) e o resultado da última vez, com os valores que estão na tela.
    private func actionRow(_ action: ConfigAction, section: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Button {
                Task {
                    model.runningAction = section
                    model.actionResults[section] = await action.run(model)
                    model.runningAction = nil
                }
            } label: {
                Text(action.title)
            }
            .disabled(model.runningAction != nil || model.saving)
            .help(action.help ?? "")
            if model.runningAction == section { ProgressView().controlSize(.small) }
            if let result = model.actionResults[section] {
                Text(result).font(AppFont.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
