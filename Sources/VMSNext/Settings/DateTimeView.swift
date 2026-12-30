import SwiftUI

/// "Sistema e horário" (Config. do sistema no VMS antigo): relógio do equipamento (OPTimeQuery 1452 /
/// OPTimeSetting 1450), sincronização automática (NetWork.NetNTP), formato da data, idioma e padrão de vídeo
/// (General.Location), saída automática (General.General), fuso horário (System.TimeZone) e nome do equipamento
/// (NetWork.NetCommon.HostName, o "Device Name" do VMS antigo; o MachineName de General.General fica "LocalHost").
@MainActor
final class DateTimeModel: SettingsDraft {
    static let dateFormats: [(value: String, label: String)] = [
        ("DDMMYY", String(localized: "Dia/Mês/Ano")), ("MMDDYY", String(localized: "Mês/Dia/Ano")), ("YYMMDD", String(localized: "Ano/Mês/Dia")),
    ]
    static let separators: [(value: String, label: String)] = [("/", String(localized: "/  (barra)")), ("-", String(localized: "-  (traço)")), (".", String(localized: ".  (ponto)"))]
    static let timeFormats: [(value: String, label: String)] = [("24", String(localized: "24 horas")), ("12", String(localized: "12 horas (AM/PM)"))]
    static let languages: [(value: String, label: String)] = [
        ("Brazilian", String(localized: "Português (Brasil)")), ("Portugal", String(localized: "Português (Portugal)")), ("English", String(localized: "Inglês")),
        ("Spanish", String(localized: "Espanhol")), ("SimpChinese", String(localized: "Chinês simplificado")),
    ]
    /// Nomes dos idiomas que a câmera informa em MultiLanguage.
    static let languageNames = [
        "Brazilian": String(localized: "Português (Brasil)"), "Portugal": String(localized: "Português (Portugal)"), "English": String(localized: "Inglês"),
        "Spanish": String(localized: "Espanhol"), "SimpChinese": String(localized: "Chinês simplificado"), "TradChinese": String(localized: "Chinês tradicional"),
        "Russian": String(localized: "Russo"), "Japanese": String(localized: "Japonês"), "Turkey": String(localized: "Turco"), "Turkish": String(localized: "Turco"), "French": String(localized: "Francês"),
        "German": String(localized: "Alemão"), "Italian": String(localized: "Italiano"), "Korean": String(localized: "Coreano"), "Arabic": String(localized: "Árabe"), "Polish": String(localized: "Polonês"),
        "Vietnamese": String(localized: "Vietnamita"), "Thai": String(localized: "Tailandês"), "Hebrew": String(localized: "Hebraico"), "Czech": String(localized: "Tcheco"),
    ]
    static let videoFormats: [(value: String, label: String)] = [("NTSC", String(localized: "NTSC (Brasil, Américas)")), ("PAL", String(localized: "PAL (Europa, Ásia)"))]
    /// Lista de fusos do VMS antigo (tela Config. do sistema), na mesma ordem, em minutos a leste de UTC.
    /// O equipamento guarda em System.TimeZone.timeMin os minutos a OESTE (UTC−03:00 = 180), visto no
    /// CSystemConfig do VMS antigo e no exchangeTable<TimeZone> do libnetsdk.
    static let timeZones: [Int] = [
        -720, -660, -600, -540, -480, -420, -360, -300, -240, -210, -180, -120, -60,
        0, 60, 120, 180, 210, 240, 270, 300, 330, 345, 360, 390, 420, 480, 540, 570, 600, 660, 720, 780,
    ]
    static func timeZoneLabel(_ minutes: Int) -> String {
        let sign = minutes < 0 ? "−" : "+"
        let text = String(format: "UTC%@%02d:%02d", sign, abs(minutes) / 60, abs(minutes) % 60)
        return minutes == -180 ? text + String(localized: " · Brasília") : text
    }
    /// NetWork.NetNTP.TimeZone não é fuso: o VMS antigo usa 13 = servidor escolhido ("Custom") e
    /// 14 = "Auto Select Server" (CNetNTPConfig::onUpdateConfig / on_radioButton_clicked).
    static let ntpCustomServer = 13
    static let ntpAutoServer = 14

    @Published private(set) var loading = false
    @Published private(set) var saving = false
    @Published private(set) var error: String?
    @Published private(set) var notice: String?
    @Published var diagnosticText: String?

    /// Diferença (equipamento − Mac) em segundos, medida ao ler; o relógio na tela anda junto com o do Mac.
    @Published private(set) var offset: TimeInterval?

    @Published private(set) var hasNTP = false
    @Published var ntpEnabled = false
    @Published var ntpServer = ""
    @Published var ntpPeriod = 60

    @Published private(set) var hasLocation = false
    @Published var dateFormat = "DDMMYY"
    @Published var separator = "/"
    @Published var timeFormat = "24"
    @Published private(set) var hasDST = false
    @Published var dstOn = false
    /// Modo do servidor NTP (13 ou 14, ver ntpCustomServer); nil se a câmera usar outro valor.
    @Published var ntpServerMode: Int?
    /// Fuso em minutos a leste de UTC (System.TimeZone); nil se a câmera não tiver essa configuração.
    @Published var timeZoneMinutes: Int?
    @Published var language: String?
    @Published var videoFormat: String?
    /// Idiomas que a câmera aceita (capacidade MultiLanguage), como na lista do VMS antigo.
    @Published private(set) var supportedLanguages: [String]?
    /// "Hd cheio" do VMS antigo (General.General.OverWrite): true = sobrescrever, false = parar.
    @Published var overwrite: Bool?

    @Published private(set) var hasGeneral = false
    @Published var hostName: String?
    @Published var autoLogout: Int?

    let camera: Camera
    private var ntpRaw: Any?
    private var locationRaw: Any?
    private var generalRaw: Any?
    private var commonRaw: Any?
    private var timeZoneRaw: Any?
    private var loadedTimeZone: Int?
    var timeZoneChanged: Bool { timeZoneMinutes != nil && timeZoneMinutes != loadedTimeZone }
    private var tracker = ChangeTracker()

    /// O que o Salvar grava, na forma gravada.
    var values: [String: AnyHashable] {
        var result: [String: AnyHashable] = [:]
        if let ntp = ConfigValue.object(in: ntpRaw) {
            result["ntpEnabled"] = ntpEnabled
            if ntp["Server"] is [String: Any] { result["ntpServer"] = ntpServer.trimmingCharacters(in: .whitespaces) }
            result["ntpPeriod"] = ntpPeriod
            if let ntpServerMode { result["ntpServerMode"] = ntpServerMode }
        }
        if let location = ConfigValue.object(in: locationRaw) {
            result["dateFormat"] = dateFormat
            result["separator"] = separator
            result["timeFormat"] = timeFormat
            if hasDST, location["DSTRule"] is String { result["dst"] = dstOn }
            if let language { result["language"] = language }
            if let videoFormat { result["videoFormat"] = videoFormat }
        }
        if ConfigValue.object(in: commonRaw) != nil, let hostName {
            result["hostName"] = hostName.trimmingCharacters(in: .whitespaces)
        }
        if let general = ConfigValue.object(in: generalRaw) {
            if let autoLogout { result["autoLogout"] = autoLogout }
            if let overwrite, general["OverWrite"] is String { result["overwrite"] = overwrite }
        }
        if ConfigValue.object(in: timeZoneRaw) != nil, let timeZoneMinutes { result["timeZone"] = timeZoneMinutes }
        return result
    }
    var configNames: Set<String> { ["NetWork.NetNTP", "General.Location", "NetWork.NetCommon", "General.General", "System.TimeZone"] }
    var busy: Bool { loading || saving }
    var hasChanges: Bool { tracker.differs(values) }
    var canSave: Bool { (hasNTP || hasLocation || hasGeneral || timeZoneMinutes != nil) && hasChanges }

    /// Trocar o fuso muda o horário local do equipamento (e o das gravações novas): pede confirmação antes.
    var savePrompt: SavePrompt? {
        guard timeZoneChanged else { return nil }
        return SavePrompt(
            title: String(localized: "Trocar o fuso horário para \(Self.timeZoneLabel(timeZoneMinutes ?? 0))?"),
            message: String(localized: "A hora mostrada e gravada pelo equipamento muda junto. Gravações já feitas ficam com o horário antigo."),
            button: String(localized: "Trocar o fuso"))
    }

    /// Estado de uma leitura feita, para os testes (sem falar com o equipamento).
    func markLoaded() {
        ntpRaw = ["Server": ["Name": "pool.ntp.org"]]
        commonRaw = ["HostName": "Camera"]
        timeZoneRaw = ["timeMin": 180]
        hasNTP = true
        hasGeneral = true
        ntpServer = "pool.ntp.org"
        hostName = "Camera"
        timeZoneMinutes = -180
        loadedTimeZone = -180
        tracker.mark(values)
    }

    init(camera: Camera) {
        self.camera = camera
    }

    func deviceTime(at now: Date) -> Date? {
        offset.map { now.addingTimeInterval($0) }
    }

    func load() async {
        loading = true
        error = nil
        notice = nil
        tracker.clear()
        defer { loading = false }
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            await readClock(client)
            ntpRaw = try? await client.getConfig("NetWork.NetNTP")
            if let ntp = ConfigValue.object(in: ntpRaw) {
                hasNTP = true
                ntpEnabled = (ntp["Enable"] as? Bool) ?? (ConfigValue.int(ntp["Enable"]) == 1)
                ntpServer = (ntp["Server"] as? [String: Any])?["Name"] as? String ?? ""
                ntpPeriod = ConfigValue.int(ntp["UpdatePeriod"]) ?? 60
                ntpServerMode = ConfigValue.int(ntp["TimeZone"]).flatMap {
                    [Self.ntpCustomServer, Self.ntpAutoServer].contains($0) ? $0 : nil
                }
            }
            timeZoneRaw = try? await client.getConfig("System.TimeZone")
            timeZoneMinutes = ConfigValue.object(in: timeZoneRaw).flatMap { ConfigValue.int($0["timeMin"]) }.map { -$0 }
            loadedTimeZone = timeZoneMinutes
            locationRaw = try? await client.getConfig("General.Location")
            if let location = ConfigValue.object(in: locationRaw) {
                hasLocation = true
                dateFormat = location["DateFormat"] as? String ?? dateFormat
                separator = location["DateSeparator"] as? String ?? separator
                timeFormat = location["TimeFormat"] as? String ?? timeFormat
                if let rule = location["DSTRule"] as? String {
                    hasDST = true
                    dstOn = rule.lowercased() != "off"
                }
                language = location["Language"] as? String
                videoFormat = location["VideoFormat"] as? String
            }
            supportedLanguages = (try? await client.command(code: 1360, name: "MultiLanguage", payload: nil))?["MultiLanguage"] as? [String]
            generalRaw = try? await client.getConfig("General.General")
            if let general = ConfigValue.object(in: generalRaw) {
                hasGeneral = true
                autoLogout = ConfigValue.int(general["AutoLogout"])
                overwrite = (general["OverWrite"] as? String).map { $0 == "OverWrite" }
            }
            commonRaw = try? await client.getConfig("NetWork.NetCommon")
            if let common = ConfigValue.object(in: commonRaw), let name = common["HostName"] as? String {
                hasGeneral = true
                hostName = name
            }
            tracker.mark(values)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Acerta o relógio do equipamento com o horário local do Mac.
    func syncWithMac() async {
        saving = true
        error = nil
        notice = nil
        defer { saving = false }
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            try await client.command(code: 1450, name: "OPTimeSetting", payload: DeviceTime.string(Date()))
            await readClock(client)
            notice = String(localized: "Relógio acertado com o horário do Mac.")
        } catch {
            self.error = error.localizedDescription
        }
    }

    func save() async {
        saving = true
        error = nil
        notice = nil
        defer { saving = false }
        let sent = values
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            if let raw = ntpRaw, var ntp = ConfigValue.object(in: raw) {
                ntp["Enable"] = ntpEnabled
                if var server = ntp["Server"] as? [String: Any] {
                    server["Name"] = ntpServer.trimmingCharacters(in: .whitespaces)
                    ntp["Server"] = server
                }
                ConfigValue.set(&ntp, "UpdatePeriod", ntpPeriod)
                if let ntpServerMode { ConfigValue.set(&ntp, "TimeZone", ntpServerMode) }
                let updated = ConfigValue.replacingObject(in: raw, with: ntp)
                try await client.setConfig("NetWork.NetNTP", updated)
                ntpRaw = updated
            }
            if let raw = locationRaw, var location = ConfigValue.object(in: raw) {
                location["DateFormat"] = dateFormat
                location["DateSeparator"] = separator
                location["TimeFormat"] = timeFormat
                if hasDST, let current = location["DSTRule"] as? String, (current.lowercased() != "off") != dstOn {
                    location["DSTRule"] = dstOn ? "On" : "Off"
                }
                if let language { location["Language"] = language }
                if let videoFormat { location["VideoFormat"] = videoFormat }
                let updated = ConfigValue.replacingObject(in: raw, with: location)
                try await client.setConfig("General.Location", updated)
                locationRaw = updated
            }
            if let raw = commonRaw, var common = ConfigValue.object(in: raw), let hostName,
               (common["HostName"] as? String) != hostName.trimmingCharacters(in: .whitespaces) {
                common["HostName"] = hostName.trimmingCharacters(in: .whitespaces)
                let updated = ConfigValue.replacingObject(in: raw, with: common)
                try await client.setConfig("NetWork.NetCommon", updated)
                commonRaw = updated
            }
            if let raw = generalRaw, var general = ConfigValue.object(in: raw) {
                if let autoLogout { ConfigValue.set(&general, "AutoLogout", autoLogout) }
                if let overwrite, general["OverWrite"] is String { general["OverWrite"] = overwrite ? "OverWrite" : "StopRecord" }
                let updated = ConfigValue.replacingObject(in: raw, with: general)
                try await client.setConfig("General.General", updated)
                generalRaw = updated
            }
            if timeZoneChanged, let raw = timeZoneRaw, var zone = ConfigValue.object(in: raw), let minutes = timeZoneMinutes {
                ConfigValue.set(&zone, "timeMin", -minutes)
                let updated = ConfigValue.replacingObject(in: raw, with: zone)
                try await client.setConfig("System.TimeZone", updated)
                timeZoneRaw = updated
                loadedTimeZone = minutes
                await readClock(client)
            }
            tracker.mark(sent)
            notice = String(localized: "Configuração aplicada.")
        } catch {
            self.error = error.localizedDescription
        }
    }

    func diagnostic() async -> String {
        await ConfigDiagnostics.dump(camera: camera, requests: [
            (1452, "OPTimeQuery"), (1042, "NetWork.NetNTP"), (1042, "General.Location"), (1042, "General.General"),
            (1042, "NetWork.NetCommon"), (1042, "System.TimeZone"), (1360, "MultiLanguage"),
        ])
    }

    private func readClock(_ client: DVRIPClient) async {
        let asked = Date()
        guard let response = try? await client.command(code: 1452, name: "OPTimeQuery", payload: nil),
              let text = response["OPTimeQuery"] as? String,
              let device = DeviceTime.date(text) else {
            offset = nil
            return
        }
        // Compensa metade do tempo de ida e volta da consulta.
        let roundTrip = Date().timeIntervalSince(asked)
        offset = device.timeIntervalSince(asked.addingTimeInterval(roundTrip / 2))
    }
}

struct DateTimeView: View {
    @StateObject private var model: DateTimeModel
    @StateObject private var ticker = Ticker()

    final class Ticker: ObservableObject {
        @Published var now = Date()
        private var timer: Timer?

        init() {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.now = Date() }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }

        deinit { timer?.invalidate() }
    }

    init(camera: Camera) {
        _model = StateObject(wrappedValue: DateTimeModel(camera: camera))
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.loading {
                ProgressView("Lendo do equipamento…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Form {
                    if model.hasGeneral { deviceSection }
                    clockSection
                    if model.hasNTP { ntpSection }
                    if model.hasLocation { formatSection }
                    if let error = model.error {
                        Section {
                            Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                        }
                    }
                }
                .pageForm()
            }

            Divider()
            SettingsFooter(model)
        }
        .task { await model.load() }
    }

    private var clockSection: some View {
        Section("Relógio") {
            LabeledContent {
                Text(model.deviceTime(at: ticker.now)?.formatted(date: .abbreviated, time: .standard) ?? "—")
                    .monospacedDigit()
            } label: {
                FieldLabel(String(localized: "Horário do equipamento"), detail: String(localized: "É o horário gravado nas gravações e nos alertas."))
            }
            LabeledContent("Horário do Mac") {
                Text(ticker.now.formatted(date: .abbreviated, time: .standard)).monospacedDigit()
            }
            if let offset = model.offset {
                LabeledContent("Diferença") {
                    Text(Self.describe(offset))
                        .foregroundStyle(abs(offset) > 60 ? Theme.warning : Theme.success)
                }
            }
            if let minutes = model.timeZoneMinutes {
                // Lista do VMS antigo; o valor atual sempre aparece, mesmo fora dela.
                let options = DateTimeModel.timeZones.contains(minutes) ? DateTimeModel.timeZones : DateTimeModel.timeZones + [minutes]
                // Opções compridas vão em par só com largura: numa coluna estreita a lista desceria sozinha.
                FieldPair(twoFrom: CompactLayout.longPair) {
                    CompactPicker(String(localized: "Fuso horário"), selection: Binding(get: { minutes }, set: { model.timeZoneMinutes = $0 }),
                                  detail: String(localized: "Define a hora local do equipamento. No Brasil (Brasília) é UTC−03:00.")) {
                        ForEach(options, id: \.self) { Text(DateTimeModel.timeZoneLabel($0)).tag($0) }
                    }
                } second: {}
            }
            Button {
                Task { await model.syncWithMac() }
            } label: {
                Label("Acertar com o horário do Mac", systemImage: "clock.arrow.2.circlepath")
            }
            .disabled(model.saving)
        }
    }

    @ViewBuilder
    private var deviceSection: some View {
        Section("Equipamento") {
            if model.hostName != nil {
                CompactTextField(String(localized: "Nome do equipamento"),
                                 text: Binding(get: { model.hostName ?? "" }, set: { model.hostName = $0 }),
                                 detail: String(localized: "Nome que o equipamento mostra no monitor, no iCSee e nas buscas da rede."))
            }
            if let logout = model.autoLogout {
                FieldPair {
                    NumberBox(String(localized: "Saída automática"),
                              value: Binding(get: { model.autoLogout ?? logout }, set: { model.autoLogout = $0 }),
                              in: 0 ... 60, unit: "min",
                              detail: String(localized: "Tempo sem uso até o menu do monitor ligado ao equipamento pedir a senha de novo. 0 = nunca."))
                } second: {}
            }
        }
    }

    private var ntpSection: some View {
        Section {
            FieldPair(twoFrom: CompactLayout.longPair) {
                CompactToggle(String(localized: "Acertar automaticamente pela internet"), isOn: $model.ntpEnabled,
                              detail: String(localized: "O equipamento consulta um servidor de horário e corrige o relógio sozinho."))
            } second: {
                if let mode = model.ntpServerMode {
                    CompactPicker(String(localized: "Servidor"), selection: Binding(get: { mode }, set: { model.ntpServerMode = $0 }),
                                  detail: String(localized: "No automático o equipamento usa os servidores de horário que já conhece.")) {
                        Text("Escolher automaticamente").tag(DateTimeModel.ntpAutoServer)
                        Text("Usar o servidor abaixo").tag(DateTimeModel.ntpCustomServer)
                    }
                    .disabled(!model.ntpEnabled)
                }
            }
            FieldPair(twoFrom: CompactLayout.longPair) {
                CompactTextField(String(localized: "Servidor de horário"), text: $model.ntpServer,
                                 detail: String(localized: "Para o Brasil, a.ntp.br ou pool.ntp.org funcionam bem."))
                    .disabled(!model.ntpEnabled || model.ntpServerMode == DateTimeModel.ntpAutoServer)
            } second: {
                NumberBox(String(localized: "Conferir a cada"), value: $model.ntpPeriod, in: 1 ... 1440, unit: "min")
                    .disabled(!model.ntpEnabled)
            }
        } header: {
            Text("Sincronização automática")
        }
    }

    private enum FormatField { case date, separator, time, dst, language, overwrite, video }

    /// Ordem da tela; o que o equipamento não informa não entra.
    private var shortFormats: [FormatField] {
        model.hasDST ? [.date, .separator, .time, .dst] : [.date, .separator, .time]
    }

    /// Os de opção comprida.
    private var longFormats: [FormatField] {
        var fields: [FormatField] = []
        if model.language != nil { fields.append(.language) }
        if model.videoFormat != nil { fields.append(.video) }
        // Por último: sozinho na linha toda, não deixa meia linha vazia antes nem depois.
        if model.overwrite != nil { fields.append(.overwrite) }
        return fields
    }

    private var formatSection: some View {
        Section("Formato e idioma") {
            FieldPairs(shortFormats) { formatField($0) }
            // "Disco cheio" tem a opção mais comprida: a linha toda, para não cortar.
            FieldPairs(longFormats, twoFrom: CompactLayout.longPair, wide: { $0 == .overwrite }) { formatField($0) }
        }
    }

    @ViewBuilder
    private func formatField(_ field: FormatField) -> some View {
        switch field {
        case .date:
            CompactPicker(String(localized: "Ordem da data"), selection: $model.dateFormat,
                          detail: String(localized: "Como a data aparece sobre o vídeo e nas telas do equipamento.")) {
                ForEach(DateTimeModel.dateFormats, id: \.value) { Text($0.label).tag($0.value) }
                if !DateTimeModel.dateFormats.contains(where: { $0.value == model.dateFormat }) {
                    Text(model.dateFormat).tag(model.dateFormat)
                }
            }
        case .separator:
            CompactPicker(String(localized: "Separador da data"), selection: $model.separator) {
                ForEach(DateTimeModel.separators, id: \.value) { Text($0.label).tag($0.value) }
                if !DateTimeModel.separators.contains(where: { $0.value == model.separator }) {
                    Text(model.separator).tag(model.separator)
                }
            }
        case .time:
            CompactPicker(String(localized: "Formato da hora"), selection: $model.timeFormat) {
                ForEach(DateTimeModel.timeFormats, id: \.value) { Text($0.label).tag($0.value) }
                if !DateTimeModel.timeFormats.contains(where: { $0.value == model.timeFormat }) {
                    Text(model.timeFormat).tag(model.timeFormat)
                }
            }
        case .dst:
            CompactToggle(String(localized: "Horário de verão"), isOn: $model.dstOn,
                          detail: String(localized: "O Brasil não usa horário de verão desde 2019; deixe desligado."))
        case .language:
            if let language = model.language {
                // Só os idiomas que a câmera tem (MultiLanguage), como no VMS antigo; o atual sempre aparece.
                let codes = model.supportedLanguages.map { $0.contains(language) ? $0 : $0 + [language] }
                    ?? DateTimeModel.languages.map(\.value) + (DateTimeModel.languages.contains { $0.value == language } ? [] : [language])
                CompactPicker(String(localized: "Idioma do equipamento"),
                              selection: Binding(get: { model.language ?? language }, set: { model.language = $0 }),
                              detail: String(localized: "Idioma do menu no monitor ligado ao equipamento. Não muda o VMS Next.")) {
                    ForEach(codes, id: \.self) { Text(DateTimeModel.languageNames[$0] ?? $0).tag($0) }
                }
            }
        case .overwrite:
            if let overwrite = model.overwrite {
                CompactPicker(String(localized: "Disco cheio"),
                              selection: Binding(get: { model.overwrite ?? overwrite }, set: { model.overwrite = $0 }),
                              detail: String(localized: "O que fazer quando o cartão ou o HD enche. Também aparece em Disco.")) {
                    Text("Sobrescrever (apaga as gravações mais antigas)").tag(true)
                    Text("Parar de gravar").tag(false)
                }
            }
        case .video:
            if let video = model.videoFormat {
                CompactPicker(String(localized: "Padrão de vídeo"),
                              selection: Binding(get: { model.videoFormat ?? video }, set: { model.videoFormat = $0 }),
                              detail: String(localized: "Define a taxa de quadros base (NTSC 30 qps, PAL 25 qps). No Brasil use NTSC.")) {
                    ForEach(DateTimeModel.videoFormats, id: \.value) { Text($0.label).tag($0.value) }
                    if !DateTimeModel.videoFormats.contains(where: { $0.value == video }) {
                        Text(video).tag(video)
                    }
                }
            }
        }
    }

    private static func describe(_ offset: TimeInterval) -> String {
        let seconds = Int(offset.rounded())
        if abs(seconds) <= 2 { return String(localized: "Em dia") }
        let ahead = seconds > 0 ? "adiantado" : "atrasado"
        let value = abs(seconds)
        if value < 120 { return "\(value) s \(ahead)" }
        if value < 7200 { return "\(value / 60) min \(ahead)" }
        return "\(value / 3600) h \((value % 3600) / 60) min \(ahead)"
    }
}
