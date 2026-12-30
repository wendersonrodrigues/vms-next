import SwiftUI

/// "Detecção inteligente" (Smart alert no VMS antigo): detecção de movimento (Detect.MotionDetect.[canal])
/// e de pessoas (Detect.HumanDetection.[canal]). As ações e o período ficam no EventHandler da detecção
/// de movimento, que vale para os dois. Só aparecem os campos que o equipamento enviar: na câmera há mais
/// opções do que no NVR, como no VMS antigo.
@MainActor
final class SmartAlertModel: SettingsDraft {
    enum ActionGroup: String, CaseIterable {
        case record = "Gravar e fotografar"
        case notify = "Avisos"
        case external = "Sirene, relé e PTZ"
        case legacy = "Opções antigas (pouco usadas)"

        var title: String {
            switch self {
            case .record: return String(localized: "Gravar e fotografar")
            case .notify: return String(localized: "Avisos")
            case .external: return String(localized: "Sirene, relé e PTZ")
            case .legacy: return String(localized: "Opções antigas (pouco usadas)")
            }
        }
    }

    struct Spec {
        let key: String
        let title: String
        var original: String?
        let detail: String
        let group: ActionGroup
        /// Faixa aceita pelo VMS antigo (CVDMotionDetect::onSaveConfig: gravação de 10 a 300 s).
        var range: ClosedRange<Int> = 0 ... 600
    }

    struct Action: Identifiable {
        let spec: Spec
        var isOn: Bool
        var id: String { spec.key }
    }

    struct Delay: Identifiable {
        let spec: Spec
        var seconds: Int
        var id: String { spec.key }
    }

    /// Ações do EventHandler, com nomes claros e o que cada uma faz.
    nonisolated static let actionSpecs: [Spec] = [
        Spec(key: "RecordEnable", title: String(localized: "Gravar vídeo"), original: "Gravação",
             detail: String(localized: "Grava este canal enquanto o alarme estiver ativo."), group: .record),
        Spec(key: "SnapEnable", title: String(localized: "Tirar foto"), original: "Tirar foto",
             detail: String(localized: "Salva uma foto do momento em que o alarme disparou."), group: .record),
        Spec(key: "MsgtoNetEnable", title: String(localized: "Avisar programas no computador"), original: "MsgtoNet",
             detail: String(localized: "Envia o alerta para programas conectados pela rede, como o VMS Next. Deixe ligado para os alertas chegarem aqui."), group: .notify),
        Spec(key: "MessageEnable", title: String(localized: "Notificação no celular"), original: "Notificações",
             detail: String(localized: "Envia o alerta para o app do celular (iCSee/XMEye)."), group: .notify),
        Spec(key: "MailEnable", title: String(localized: "Enviar e-mail"), original: "Enviar e-mail",
             detail: String(localized: "Manda um e-mail a cada alarme. Precisa de e-mail configurado no equipamento."), group: .notify),
        Spec(key: "FTPEnable", title: String(localized: "Enviar para servidor FTP"), original: "FTP",
             detail: String(localized: "Envia fotos/vídeos do alarme para um servidor FTP configurado no equipamento."), group: .notify),
        Spec(key: "LogEnable", title: String(localized: "Registrar no histórico"), original: "Escrever log",
             detail: String(localized: "Anota o alarme no registro de eventos do próprio equipamento."), group: .notify),
        Spec(key: "SaveSerEnable", title: String(localized: "Opção interna do NVR"), original: "SaveSer",
             detail: String(localized: "Função do equipamento sem documentação. Mantenha como está."), group: .legacy),
        Spec(key: "TipEnable", title: String(localized: "Aviso na tela do gravador"), original: "Tip",
             detail: String(localized: "Mostra um aviso no monitor ligado ao NVR/câmera."), group: .notify),
        Spec(key: "BeepEnable", title: String(localized: "Bipe no gravador"), original: "Buzzer",
             detail: String(localized: "Faz o NVR apitar quando o alarme dispara."), group: .notify),
        Spec(key: "VoiceEnable", title: String(localized: "Aviso sonoro na câmera"), original: "Voice",
             detail: String(localized: "Toca um som pelo alto-falante da câmera, se ela tiver."), group: .notify),
        Spec(key: "AlarmOutEnable", title: String(localized: "Acionar saída de alarme"), original: "Saída de alarme",
             detail: String(localized: "Liga uma sirene ou relé conectado à saída de alarme do equipamento."), group: .external),
        Spec(key: "PtzEnable", title: String(localized: "Mover câmera PTZ"), original: "Ativação de PTZ",
             detail: String(localized: "Leva uma câmera PTZ para um preset quando o alarme dispara."), group: .external),
        Spec(key: "TourEnable", title: String(localized: "Iniciar ronda PTZ"), original: "Tour",
             detail: String(localized: "Faz a câmera PTZ percorrer os presets da ronda."), group: .external),
        Spec(key: "ShortMsgEnable", title: "SMS", original: "ShortMsg",
             detail: String(localized: "Envio por SMS; só funciona em equipamentos com chip de celular."), group: .legacy),
        Spec(key: "MMSEnable", title: "MMS", original: "MMS",
             detail: String(localized: "Envio por MMS; só funciona em equipamentos com chip de celular."), group: .legacy),
        Spec(key: "MultimediaMsgEnable", title: String(localized: "Mensagem multimídia"), original: "MultimediaMsg",
             detail: String(localized: "Recurso antigo de envio de mídia; normalmente sem uso."), group: .legacy),
        Spec(key: "MatrixEnable", title: String(localized: "Matriz de vídeo"), original: "Matrix",
             detail: String(localized: "Troca a imagem de uma matriz de monitores; normalmente sem uso."), group: .legacy),
        Spec(key: "ShowInfo", title: String(localized: "Mostrar informação na imagem"), original: "ShowInfo",
             detail: String(localized: "Escreve o tipo de alarme sobre o vídeo."), group: .legacy),
    ]

    nonisolated static let delaySpecs: [Spec] = [
        Spec(key: "EventLatch", title: String(localized: "Intervalo entre alarmes"), original: "Intervalo",
             detail: String(localized: "Tempo mínimo entre dois alarmes seguidos. Evita uma enxurrada de avisos."), group: .notify),
        Spec(key: "RecordLatch", title: String(localized: "Continuar gravando por"), original: "Record Delay",
             detail: String(localized: "Quanto tempo a gravação continua depois que o movimento termina."), group: .record,
             range: 10 ... 300),
        Spec(key: "AlarmOutLatch", title: String(localized: "Manter a saída ligada por"), original: "Atraso",
             detail: String(localized: "Quanto tempo a sirene ou o relé fica ligado depois do alarme."), group: .external),
        Spec(key: "Dejitter", title: String(localized: "Filtro de oscilação"), original: "Dejitter",
             detail: String(localized: "Ignora disparos muito curtos. 0 = desligado."), group: .legacy, range: 0 ... 60),
        Spec(key: "CheckDiskInterval", title: String(localized: "Repetir o aviso a cada"), original: "Timed Alarm",
             detail: String(localized: "Enquanto o problema continuar, o equipamento volta a avisar nesse intervalo."), group: .legacy),
    ]

    /// "Ativação de PTZ" do VMS antigo: EventHandler.PtzLink tem, para cada canal, [tipo, número].
    struct PTZLink: Equatable {
        var type: String
        var number: Int
    }
    nonisolated static let ptzLinkTypes: [(value: String, label: String)] = [
        ("None", String(localized: "Nenhum")), ("Preset", String(localized: "Predefinido (preset)")), ("Tour", String(localized: "Ronda")), ("Pattern", String(localized: "Padrão")),
    ]

    nonisolated static func readPTZLink(_ handler: [String: Any], index: Int) -> PTZLink? {
        guard let list = handler["PtzLink"] as? [[Any]], list.indices.contains(index), list[index].count >= 2,
              let type = list[index][0] as? String else { return nil }
        return PTZLink(type: type, number: ConfigValue.int(list[index][1]) ?? 0)
    }

    nonisolated static func writePTZLink(_ link: PTZLink?, into handler: inout [String: Any], index: Int) {
        guard let link, var list = handler["PtzLink"] as? [[Any]], list.indices.contains(index) else { return }
        list[index] = [link.type, link.number]
        handler["PtzLink"] = list
    }

    /// Mesmos nomes da Sensibilidade do VMS antigo.
    nonisolated static let levelNames = [1: String(localized: "Muito baixa"), 2: String(localized: "Baixa"), 3: String(localized: "Média"), 4: String(localized: "Alta"), 5: String(localized: "Muito alta"), 6: String(localized: "Ultra alta")]

    /// Como no VMS antigo, só aparecem as ações que o equipamento tem: bipe e aviso na tela somem com
    /// TipShow.NoBeepTipShow, o aviso sonoro exige SupportAlarmVoiceTips, a saída de alarme exige
    /// sirene/relé e as opções antigas (SMS, MMS, matriz…) não aparecem. Escondidas, ficam como estão.
    /// Das antigas, só "Mostrar informação na imagem" e "Filtro de oscilação" aparecem, em "Opções avançadas"
    /// (não existem no VMS antigo; ficam a pedido do usuário).
    nonisolated static let advancedKeys: Set<String> = ["ShowInfo", "Dejitter"]

    nonisolated static func isShown(_ spec: Spec, profile: DeviceCapabilities.Profile) -> Bool {
        if spec.group == .legacy { return advancedKeys.contains(spec.key) }
        switch spec.key {
        case "TipEnable", "BeepEnable": return !profile.has("TipShow.NoBeepTipShow")
        case "VoiceEnable": return profile.functions == nil || profile.has("OtherFunction.SupportAlarmVoiceTips")
        case "AlarmOutEnable", "AlarmOutLatch": return (profile.alarmOutputs ?? 1) > 0
        default: return true
        }
    }

    @Published private(set) var loading = false
    @Published private(set) var saving = false
    @Published private(set) var error: String?
    @Published private(set) var notice: String?
    @Published var diagnosticText: String?

    @Published private(set) var hasMotion = false
    @Published var motionEnabled = false
    @Published var motionLevel = 3

    @Published private(set) var hasHuman = false
    @Published var humanEnabled = false
    @Published private(set) var hasHumanSensitivity = false
    @Published var humanSensitivity = 2
    @Published private(set) var hasShowTrack = false
    @Published var showTrack = false
    @Published private(set) var hasShowRule = false
    @Published var showRule = false
    @Published private(set) var ruleSummary: String?
    /// Área/linha em edição (abre a tela de desenho).
    @Published var editingRule: RuleDraft?

    @Published var actions: [Action] = []
    @Published var delays: [Delay] = []
    /// Ação PTZ ao detectar (para o próprio canal); nil se a câmera não tiver PtzLink.
    @Published var ptzLink: PTZLink?
    private var profile = DeviceCapabilities.Profile.empty
    @Published private(set) var hasPeriod = false
    @Published var period: [[Int]] = ScheduleCodec.emptyWeek()

    // Voz do alarme (câmeras novas): qual som tocar, de quanto em quanto tempo e em que horários.
    /// Vozes que a câmera tem (Ability.VoiceTipType): número e nome.
    @Published private(set) var voices: [(id: Int, name: String)] = []
    @Published var voiceType: Int?
    @Published var voiceInterval: Int?
    /// Detect.AlarmVoicePeriod: horários em que a voz pode tocar (nil = a câmera não tem).
    @Published private(set) var hasVoicePeriod = false
    @Published var voicePeriod: [[Int]] = ScheduleCodec.emptyWeek()
    private var voicePeriodRaw: Any?
    private var voicePeriodName: String { "Detect.AlarmVoicePeriod.[\(camera.channel - 1)]" }

    /// Nomes em português das vozes que as câmeras mandam em inglês.
    nonisolated static let voiceNames: [String: String] = [
        "Bell Alarm": String(localized: "Sino de alarme"),
        "You have entered the monitoring area": String(localized: "\"Você entrou na área monitorada\""),
        "The custom": String(localized: "Personalizada (gravada no app do celular)"),
    ]

    var voiceEnabled: Bool { actions.contains { $0.spec.key == "VoiceEnable" && $0.isOn } }

    let camera: Camera
    private var motionRaw: Any?
    private var humanRaw: Any?
    private var sectionsPerDay = 6
    private var motionName: String { "Detect.MotionDetect.[\(camera.channel - 1)]" }
    var humanConfigName: String { humanName }
    private var humanName: String { "Detect.HumanDetection.[\(camera.channel - 1)]" }

    private var tracker = ChangeTracker()

    /// O que o Salvar grava, na forma gravada. O prefixo da chave diz de qual configuração é.
    var values: [String: AnyHashable] {
        var result: [String: AnyHashable] = [:]
        if let motion = ConfigValue.object(in: motionRaw) {
            result["motion.enabled"] = motionEnabled
            if motion["Level"] != nil { result["motion.level"] = motionLevel }
            if let handler = motion["EventHandler"] as? [String: Any] {
                for action in actions { result["motion.action.\(action.spec.key)"] = action.isOn }
                for delay in delays where handler[delay.spec.key] != nil { result["motion.delay.\(delay.spec.key)"] = delay.seconds }
                if let ptzLink, Self.readPTZLink(handler, index: 0) != nil {
                    result["motion.ptz"] = [AnyHashable(ptzLink.type), AnyHashable(ptzLink.number)]
                }
                if let voiceType, handler["VoiceType"] != nil { result["motion.voiceType"] = voiceType }
                if let voiceInterval, handler["VoiceTipInterval"] != nil { result["motion.voiceInterval"] = voiceInterval }
                if hasPeriod, handler["TimeSection"] is [[String]] { result["motion.period"] = period }
            }
        }
        if let human = ConfigValue.object(in: humanRaw) {
            result["human.enabled"] = humanEnabled
            if hasHumanSensitivity, human["Sensitivity"] != nil { result["human.sensitivity"] = humanSensitivity }
            if hasShowTrack, human["ShowTrack"] != nil { result["human.showTrack"] = showTrack }
            if hasShowRule { result["human.showRule"] = showRule }
        }
        if hasVoicePeriod, voicePeriodRaw != nil { result["voice.period"] = voicePeriod }
        return result
    }
    var configNames: Set<String> { [motionName, humanName, voicePeriodName] }
    var busy: Bool { loading || saving }
    var hasChanges: Bool { tracker.differs(values) }
    var canSave: Bool { (hasMotion || hasHuman) && hasChanges }
    var blockReason: String? { validationError }

    /// Depois de gravar a área de aviso: só a detecção de pessoas foi gravada e relida.
    func markHumanSaved() {
        tracker.mark(values.filter { $0.key.hasPrefix("human.") })
    }

    /// Estado de uma leitura feita, para os testes (sem falar com o equipamento).
    func markLoaded() {
        let handler: [String: Any] = [
            "RecordEnable": true,
            "TimeSection": Array(repeating: Array(repeating: "0 00:00:00-24:00:00", count: 6), count: 7),
        ]
        motionRaw = ["Enable": true, "Level": 3, "EventHandler": handler] as [String: Any]
        humanRaw = ["Enable": false, "Sensitivity": 2]
        readMotion()
        readHuman()
        tracker.mark(values)
    }

    init(camera: Camera) {
        self.camera = camera
    }

    var validationError: String? {
        (hasPeriod ? ScheduleCodec.validate(period, maxSections: sectionsPerDay) : nil)
            ?? (hasVoicePeriod ? ScheduleCodec.validate(voicePeriod, maxSections: 6) : nil)
    }

    var levelOptions: [Int] { Array(Set(Array(1 ... 6) + [motionLevel])).sorted() }
    var humanSensitivityOptions: [Int] { Array(Set(Array(1 ... 3) + [humanSensitivity])).sorted() }

    func actions(in group: ActionGroup) -> [Binding<Action>] {
        actions.indices.filter { actions[$0].spec.group == group && Self.isShown(actions[$0].spec, profile: profile) }.map { index in
            Binding(get: { self.actions[index] }, set: { self.actions[index] = $0 })
        }
    }

    func delays(in group: ActionGroup) -> [Binding<Delay>] {
        delays.indices.filter { delays[$0].spec.group == group && Self.isShown(delays[$0].spec, profile: profile) }.map { index in
            Binding(get: { self.delays[index] }, set: { self.delays[index] = $0 })
        }
    }

    func load() async {
        loading = true
        error = nil
        notice = nil
        tracker.clear()
        defer { loading = false }
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            profile = await DeviceCapabilities.profile(for: camera)
            motionRaw = try await optional(client, motionName)
            humanRaw = try await optional(client, humanName)
            readMotion()
            readHuman()
            await readVoice(client)
            if !hasMotion && !hasHuman {
                error = String(localized: "Este equipamento não informou detecção de movimento nem de pessoas para o canal \(camera.channel). Use \"Diagnóstico…\" e me envie o resultado.")
            }
            tracker.mark(values)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func save() async {
        if let validationError {
            error = validationError
            return
        }
        let sent = values
        saving = true
        error = nil
        notice = nil
        defer { saving = false }
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            if let raw = motionRaw, var motion = ConfigValue.object(in: raw) {
                motion["Enable"] = motionEnabled
                ConfigValue.set(&motion, "Level", motionLevel)
                if var handler = motion["EventHandler"] as? [String: Any] {
                    for action in actions { handler[action.spec.key] = action.isOn }
                    for delay in delays { ConfigValue.set(&handler, delay.spec.key, delay.seconds) }
                    Self.writePTZLink(ptzLink, into: &handler, index: 0)
                    if let voiceType { ConfigValue.set(&handler, "VoiceType", voiceType) }
                    if let voiceInterval { ConfigValue.set(&handler, "VoiceTipInterval", voiceInterval) }
                    if hasPeriod, var sections = handler["TimeSection"] as? [[String]] {
                        var noMasks: [[Any]]? = nil
                        ScheduleCodec.encode(period, sections: &sections, masks: &noMasks)
                        handler["TimeSection"] = sections
                    }
                    motion["EventHandler"] = handler
                }
                let updated = ConfigValue.replacingObject(in: raw, with: motion)
                try await client.setConfig(motionName, updated)
                motionRaw = updated
            }
            if let raw = humanRaw, var human = ConfigValue.object(in: raw) {
                human["Enable"] = humanEnabled
                if hasHumanSensitivity { ConfigValue.set(&human, "Sensitivity", humanSensitivity) }
                if hasShowTrack { ConfigValue.set(&human, "ShowTrack", showTrack ? 1 : 0) }
                if hasShowRule { human["ShowRule"] = showRule }
                let updated = ConfigValue.replacingObject(in: raw, with: human)
                try await client.setConfig(humanName, updated)
                humanRaw = updated
            }
            if hasVoicePeriod, let raw = voicePeriodRaw, var sections = raw as? [[String]] {
                var noMasks: [[Any]]? = nil
                ScheduleCodec.encode(voicePeriod, sections: &sections, masks: &noMasks)
                try await client.setConfig(voicePeriodName, sections)
                voicePeriodRaw = sections
            }
            tracker.mark(sent)
            notice = String(localized: "Detecção inteligente aplicada.")
        } catch {
            self.error = error.localizedDescription
        }
    }

    func diagnostic() async -> String {
        let ch = camera.channel - 1
        return await ConfigDiagnostics.dump(camera: camera, requests: [
            (1042, motionName), (1042, humanName),
            (1042, "Detect.BlindDetect.[\(ch)]"), (1042, "Detect.LossDetect.[\(ch)]"),
            (1042, "Ability.VoiceTipType"), (1042, voicePeriodName),
        ])
    }

    // MARK: - Leitura

    private func readMotion() {
        guard let motion = ConfigValue.object(in: motionRaw) else {
            hasMotion = false
            return
        }
        hasMotion = true
        motionEnabled = Self.bool(motion["Enable"])
        motionLevel = ConfigValue.int(motion["Level"]) ?? 3

        let handler = motion["EventHandler"] as? [String: Any] ?? [:]
        let knownKeys = Set(Self.actionSpecs.map(\.key))
        actions = Self.actionSpecs.compactMap { spec in
            (handler[spec.key] as? Bool).map { Action(spec: spec, isOn: $0) }
        } + handler.keys.sorted().compactMap { key in
            guard !knownKeys.contains(key), key.hasSuffix("Enable"), let value = handler[key] as? Bool else { return nil }
            return Action(spec: Spec(key: key, title: key, detail: String(localized: "Opção do equipamento sem descrição conhecida."), group: .legacy), isOn: value)
        }
        delays = Self.delaySpecs.compactMap { spec in
            ConfigValue.int(handler[spec.key]).map { Delay(spec: spec, seconds: $0) }
        }
        ptzLink = Self.readPTZLink(handler, index: 0)
        if let sections = handler["TimeSection"] as? [[String]] {
            hasPeriod = true
            sectionsPerDay = sections.first?.count ?? 6
            period = ScheduleCodec.decode(sections: sections, masks: nil)
        }
    }

    /// Vozes (Ability.VoiceTipType, nome do VMS Pro), o tipo e o intervalo escolhidos no EventHandler do
    /// movimento e os horários da voz (Detect.AlarmVoicePeriod). Só com as funções que a câmera informa.
    private func readVoice(_ client: DVRIPClient) async {
        let handler = ConfigValue.object(in: motionRaw)?["EventHandler"] as? [String: Any] ?? [:]
        voices = []
        voiceType = nil
        voiceInterval = nil
        if profile.functions == nil || profile.has("OtherFunction.SupportAlarmVoiceTipsType"),
           let value = try? await optional(client, "Ability.VoiceTipType"),
           let list = (value as? [String: Any])?["VoiceTip"] as? [[String: Any]] {
            voices = list.compactMap { item in
                guard let id = ConfigValue.int(item["VoiceEnum"]) else { return nil }
                let text = item["VoiceText"] as? String ?? "\(id)"
                return (id, Self.voiceNames[text] ?? text)
            }
            if !voices.isEmpty { voiceType = ConfigValue.int(handler["VoiceType"]) }
        }
        if profile.functions == nil || profile.has("OtherFunction.SupportAlarmVoiceTipInterval") {
            voiceInterval = ConfigValue.int(handler["VoiceTipInterval"])
        }
        hasVoicePeriod = false
        if profile.has("OtherFunction.SupportControlAlarmVoicePeriod"),
           let value = try? await optional(client, voicePeriodName), let sections = value as? [[String]] {
            voicePeriodRaw = sections
            voicePeriod = ScheduleCodec.decode(sections: sections, masks: nil)
            hasVoicePeriod = true
        }
    }

    private func readHuman() {
        guard let human = ConfigValue.object(in: humanRaw) else {
            hasHuman = false
            return
        }
        hasHuman = true
        humanEnabled = Self.bool(human["Enable"])
        if let value = ConfigValue.int(human["Sensitivity"]) {
            hasHumanSensitivity = true
            humanSensitivity = value
        }
        if let value = ConfigValue.int(human["ShowTrack"]) {
            hasShowTrack = true
            showTrack = value != 0
        }
        if let value = human["ShowRule"] as? Bool {
            hasShowRule = true
            showRule = value
        }
        if let rules = human["PedRule"] as? [[String: Any]] {
            let active = rules.filter { Self.bool($0["Enable"]) }
            let areas = active.filter { ConfigValue.int($0["RuleType"]) == 1 }.count
            let lines = active.count - areas
            var parts: [String] = []
            if areas > 0 { parts.append(String(localized: "\(areas) área(s)")) }
            if lines > 0 { parts.append(String(localized: "\(lines) linha(s)")) }
            switch parts.count {
            case 0: ruleSummary = String(localized: "Nenhuma — detecta na imagem toda")
            case 1: ruleSummary = parts[0]
            default: ruleSummary = String(localized: "\(parts[0]) e \(parts[1])")
            }
        }
    }

    // MARK: - Área / linha de aviso

    /// Começa a editar a primeira regra ativa (ou a primeira da lista).
    func beginRuleEditing() {
        guard let rules = ConfigValue.object(in: humanRaw)?["PedRule"] as? [[String: Any]], !rules.isEmpty else { return }
        let index = rules.firstIndex { Self.bool($0["Enable"]) } ?? 0
        let rule = rules[index]
        let region = rule["RuleRegion"] as? [String: Any] ?? [:]
        let count = ConfigValue.int(region["PtsNum"]) ?? 0
        let area = (region["Pts"] as? [[String: Any]] ?? []).prefix(count > 0 ? count : 8).map {
            RuleDraft.point(x: $0["X"], y: $0["Y"])
        }
        let linePts = (rule["RuleLine"] as? [String: Any])?["Pts"] as? [String: Any] ?? [:]
        let line = [RuleDraft.point(x: linePts["StartX"], y: linePts["StartY"]),
                    RuleDraft.point(x: linePts["StopX"], y: linePts["StopY"])]
        let kind = RuleDraft.Kind(rawValue: ConfigValue.int(rule["RuleType"]) ?? 1) ?? .area
        let directionSource = kind == .area ? region : (rule["RuleLine"] as? [String: Any] ?? [:])
        let draft = RuleDraft(index: index, kind: kind,
                              area: area.count >= 3 ? Array(area) : [],
                              line: line, direction: ConfigValue.int(directionSource["AlarmDirect"]) ?? 2)
        if draft.area.count < 3 { draft.coverWholeImage() }
        editingRule = draft
    }

    /// Grava a área/linha na câmera; devolve uma mensagem de erro ou nil.
    /// `written`: chamado depois de pedir a gravação, com sucesso ou não.
    func saveRule(_ draft: RuleDraft, written: () -> Void = {}) async -> String? {
        guard let raw = humanRaw, var human = ConfigValue.object(in: raw),
              var rules = human["PedRule"] as? [[String: Any]], rules.indices.contains(draft.index) else {
            return String(localized: "Regra não encontrada no equipamento.")
        }
        var rule = rules[draft.index]
        rule["Enable"] = true
        rule["RuleType"] = draft.kind.rawValue
        if draft.kind == .area {
            var region = rule["RuleRegion"] as? [String: Any] ?? [:]
            region["Pts"] = draft.area.map { ["X": RuleDraft.device($0.x), "Y": RuleDraft.device($0.y)] }
            region["PtsNum"] = draft.area.count
            rule["RuleRegion"] = region
        } else {
            var line = rule["RuleLine"] as? [String: Any] ?? [:]
            line["Pts"] = [
                "StartX": RuleDraft.device(draft.line[0].x), "StartY": RuleDraft.device(draft.line[0].y),
                "StopX": RuleDraft.device(draft.line[1].x), "StopY": RuleDraft.device(draft.line[1].y),
            ]
            line["AlarmDirect"] = draft.direction
            rule["RuleLine"] = line
        }
        rules[draft.index] = rule
        human["PedRule"] = rules
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            let updated = ConfigValue.replacingObject(in: raw, with: human)
            defer { written() }
            try await client.setConfig(humanName, updated)
            humanRaw = try await client.getConfig(humanName)
            let saved = (ConfigValue.object(in: humanRaw)?["PedRule"] as? [[String: Any]])?[draft.index]
            if ConfigValue.int(saved?["RuleType"]) != draft.kind.rawValue {
                return String(localized: "O equipamento aceitou o comando mas manteve o tipo anterior.")
            }
            readHuman()
            markHumanSaved()
            notice = String(localized: "Área de aviso salva na câmera.")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private static func bool(_ value: Any?) -> Bool {
        (value as? Bool) ?? (ConfigValue.int(value) == 1)
    }

    private func optional(_ client: DVRIPClient, _ name: String) async throws -> Any? {
        do {
            return try await client.getConfig(name)
        } catch DVRIPError.device, DVRIPError.invalidResponse {
            return nil
        }
    }
}

struct SmartAlertView: View {
    @StateObject private var model: SmartAlertModel

    @EnvironmentObject private var unsaved: UnsavedChanges

    init(camera: Camera) {
        _model = StateObject(wrappedValue: SmartAlertModel(camera: camera))
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.loading {
                ProgressView("Lendo da câmera…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Form {
                    if model.hasHuman { humanSection }
                    if model.hasMotion { motionSection }
                    // Com movimento e pessoas desligados, as ações ficam apagadas (como no VMS antigo).
                    let off = !model.motionEnabled && !model.humanEnabled
                    ForEach([SmartAlertModel.ActionGroup.record, .notify, .external], id: \.self) { group in
                        actionSection(group).disabled(off)
                    }
                    if model.hasPeriod { periodSection.disabled(off) }
                    if model.hasVoicePeriod { voicePeriodSection.disabled(off || !model.voiceEnabled) }
                    legacySection
                    if let message = model.error {
                        Section {
                            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                        }
                    }
                }
                .pageForm()
            }

            Divider()
            SettingsFooter(model)
        }
        .task { await model.load() }
        .sheet(item: $model.editingRule) { draft in
            RuleEditorView(draft: draft, camera: model.camera) { draft in
                await model.saveRule(draft) {
                    unsaved.changed(endpoint: DeviceMonitor.endpoint(of: model.camera), configs: [model.humanConfigName])
                }
            }
            .sheetControls()
        }
    }

    private enum HumanItem: Hashable { case enabled, sensitivity, track, rule }

    private var humanItems: [HumanItem] {
        [.enabled] + (model.hasHumanSensitivity ? [.sensitivity] : []) + (model.hasShowTrack ? [.track] : [])
            + (model.hasShowRule ? [.rule] : [])
    }

    private var humanSection: some View {
        Section("Detecção de pessoas") {
            FieldPairs(humanItems) { item in
                switch item {
                case .enabled:
                    CompactToggle(String(localized: "Detectar pessoas"), isOn: $model.humanEnabled,
                                  detail: String(localized: "Só dispara quando reconhece o formato de uma pessoa. Gera bem menos alarmes falsos que a detecção de movimento."))
                case .sensitivity:
                    CompactPicker(String(localized: "Sensibilidade"), selection: $model.humanSensitivity,
                                  detail: String(localized: "Mais alta reconhece pessoas mais longe ou parcialmente escondidas, mas erra mais.")) {
                        ForEach(model.humanSensitivityOptions, id: \.self) { value in
                            Text([1: String(localized: "Baixa"), 2: String(localized: "Média"), 3: String(localized: "Alta")][value] ?? String(localized: "Nível \(value)")).tag(value)
                        }
                    }
                case .track:
                    CompactToggle(String(localized: "Mostrar rastro"), isOn: $model.showTrack,
                                  detail: String(localized: "Desenha uma moldura e o caminho da pessoa no vídeo ao vivo."))
                case .rule:
                    CompactToggle(String(localized: "Mostrar área/linha no vídeo"), isOn: $model.showRule,
                                  detail: String(localized: "Exibe a área ou linha de aviso desenhada sobre a imagem."))
                }
            }
            if let summary = model.ruleSummary {
                LabeledContent {
                    HStack {
                        Text(summary).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Desenhar…") { model.beginRuleEditing() }
                    }
                } label: {
                    FieldLabel(String(localized: "Área ou linha de aviso"), original: "Rule",
                               detail: String(localized: "Limita o alerta a uma região da imagem ou a quem cruzar uma linha."))
                }
            }
        }
    }

    private var motionSection: some View {
        Section("Detecção de movimento") {
            FieldPair {
                CompactToggle(String(localized: "Detectar movimento"), isOn: $model.motionEnabled,
                              detail: String(localized: "Dispara com qualquer mudança na imagem (pessoas, carros, animais, sombras, chuva). Precisa estar ligado para as ações abaixo funcionarem."))
            } second: {
                CompactPicker(String(localized: "Sensibilidade"), selection: $model.motionLevel,
                              detail: String(localized: "Mais alta dispara com movimentos menores, mas aumenta os alarmes falsos.")) {
                    ForEach(model.levelOptions, id: \.self) { Text(SmartAlertModel.levelNames[$0] ?? String(localized: "Nível \($0)")).tag($0) }
                }
            }
        }
    }

    @ViewBuilder
    private func actionSection(_ group: SmartAlertModel.ActionGroup) -> some View {
        let actions = model.actions(in: group)
        let delays = model.delays(in: group)
        if !actions.isEmpty || !delays.isEmpty {
            Section("Ao detectar · \(group.title.lowercased())") {
                AlertRows(actions: actions, delays: delays)
                // Sempre à vista (apagadas com o aviso sonoro desligado), para a escolha da voz ser fácil de achar.
                if group == .notify { voiceRows }
                if group == .external, let link = model.ptzLink,
                   model.actions.contains(where: { $0.spec.key == "PtzEnable" && $0.isOn }) {
                    PTZLinkRow(link: Binding(get: { link }, set: { model.ptzLink = $0 }))
                }
            }
        }
    }

    private enum VoiceItem: Hashable { case type, interval }

    /// Qual voz a câmera toca e de quanto em quanto tempo (apagadas com "Aviso sonoro na câmera" desligado).
    private var voiceRows: some View {
        let hasType = model.voiceType != nil && !model.voices.isEmpty
        let items: [VoiceItem] = (hasType ? [.type] : []) + (model.voiceInterval != nil ? [.interval] : [])
        // O nome de uma voz é comprido: em par só na janela larga, para não aparecer cortado.
        return FieldPairs(items, twoFrom: CompactLayout.longPair) { item in
            switch item {
            case .type:
                let type = model.voiceType ?? 0
                CompactPicker(String(localized: "Voz do aviso"),
                              selection: Binding(get: { type }, set: { model.voiceType = $0 }),
                              detail: model.voiceEnabled ? String(localized: "O som que a câmera toca pelo alto-falante quando detecta.")
                                  : String(localized: "Ligue \"Aviso sonoro na câmera\" acima para escolher a voz."),
                              pinned: !model.voiceEnabled) {
                    ForEach(model.voices, id: \.id) { Text($0.name).tag($0.id) }
                    if !model.voices.contains(where: { $0.id == type }) { Text(String(localized: "Outra (\(type))")).tag(type) }
                }
                .disabled(!model.voiceEnabled)
            case .interval:
                NumberBox(String(localized: "Repetir a voz a cada"),
                          value: Binding(get: { model.voiceInterval ?? 0 }, set: { model.voiceInterval = $0 }), in: 0 ... 600,
                          unit: "s",
                          detail: String(localized: "Enquanto o alarme continuar, a câmera repete a voz nesse intervalo. 0 = toca uma vez."))
                    .disabled(!model.voiceEnabled)
            }
        }
    }

    private var voicePeriodSection: some View {
        Section {
            ScheduleGrid(slots: $model.voicePeriod, rows: ScheduleRow.period)
        } header: {
            SectionTitle("Horários em que a câmera pode tocar a voz de alarme",
                         info: String(localized: "Fora dos horários marcados a câmera continua detectando e avisando, mas fica em silêncio. Útil para não tocar de dia, com gente em casa."))
        }
    }

    private var periodSection: some View {
        Section {
            ScheduleGrid(slots: $model.period, rows: ScheduleRow.period)
        } header: {
            SectionTitle("Horários em que o alarme fica ativo", original: "Período",
                         info: String(localized: "Fora dos horários marcados, as detecções não disparam alarme. Clique e arraste para marcar ou desmarcar meia hora; botão direito no dia para copiar ou limpar."))
        }
    }

    @ViewBuilder
    private var legacySection: some View {
        let actions = model.actions(in: .legacy)
        let delays = model.delays(in: .legacy)
        if !actions.isEmpty || !delays.isEmpty {
            Section {
                DisclosureGroup("Opções avançadas") {
                    AlertRows(actions: actions, delays: delays)
                }
            }
        }
    }
}

/// Uma linha de ação ou de tempo do alarme. O tipo entra na identidade: uma ação e um tempo nunca se confundem
/// ("Tirar foto" já apareceu duas vezes no lugar de "Continuar gravando por").
enum AlertItem: Hashable {
    case action(String)
    case delay(String)

    static func list(actions: [String], delays: [String]) -> [AlertItem] {
        actions.map(AlertItem.action) + delays.map(AlertItem.delay)
    }
}

/// Ações do alarme e depois os tempos, em duas colunas.
struct AlertRows: View {
    let actions: [Binding<SmartAlertModel.Action>]
    let delays: [Binding<SmartAlertModel.Delay>]

    var body: some View {
        FieldPairs(AlertItem.list(actions: actions.map(\.wrappedValue.id), delays: delays.map(\.wrappedValue.id))) { item in
            switch item {
            case let .action(id):
                if let action = actions.first(where: { $0.wrappedValue.id == id }) {
                    let spec = action.wrappedValue.spec
                    CompactToggle(spec.title, isOn: action.isOn, detail: spec.detail)
                }
            case let .delay(id):
                if let delay = delays.first(where: { $0.wrappedValue.id == id }) {
                    let spec = delay.wrappedValue.spec
                    NumberBox(spec.title, value: delay.seconds, in: spec.range, unit: "s", detail: spec.detail)
                }
            }
        }
    }
}

/// "Ativação de PTZ": o que a câmera PTZ faz quando o alarme dispara (ir a um preset, ronda ou padrão).
struct PTZLinkRow: View {
    @Binding var link: SmartAlertModel.PTZLink

    var body: some View {
        FieldPair {
            CompactPicker(String(localized: "Ação da PTZ"), selection: $link.type,
                          detail: String(localized: "O que a câmera PTZ faz quando o alarme dispara.")) {
                ForEach(SmartAlertModel.ptzLinkTypes, id: \.value) { Text($0.label).tag($0.value) }
                if !SmartAlertModel.ptzLinkTypes.contains(where: { $0.value == link.type }) {
                    Text(link.type).tag(link.type)
                }
            }
        } second: {
            if link.type != "None" {
                NumberBox(link.type == "Preset" ? String(localized: "Número do preset") : String(localized: "Número"),
                          value: $link.number, in: 0 ... 255)
            }
        }
    }
}
