import AppKit
import Foundation
import UserNotifications

/// Um alarme recebido de uma câmera ou NVR.
struct AlarmEvent: Identifiable, Codable {
    var id = UUID()
    let date: Date
    let deviceTime: String?
    let cameraName: String
    let cameraID: Camera.ID?
    let channel: Int
    /// Nome do evento como o equipamento envia (ex.: "VideoMotion", "HumanDetect").
    let event: String
    let isStart: Bool
    /// O que a IA do Mac achou na foto do alerta (nil = não analisado).
    var analysis: AlarmAnalysis?
    /// Foto guardada em alert-photos/<id>.jpg.
    var hasPhoto: Bool?
    /// Analisando agora (não é guardado de verdade: na próxima abertura volta a nil).
    var analyzing: Bool?
    /// Quando o alarme terminou (o aviso de fim do equipamento).
    var endDate: Date?
    var note: String?
    /// Gravidade escolhida à mão; sem ela, vale a calculada.
    var severityOverride: AlarmSeverity?

    var kind: AlarmKind { AlarmKind(event: event) }

    /// Título: o que a IA achou ou, sem análise, o tipo que o equipamento mandou.
    var title: String {
        if let found = analysis?.title { return found }
        return kind == .other ? event : kind.label
    }

    var severity: AlarmSeverity {
        if let severityOverride { return severityOverride }
        switch kind {
        case .videoLoss, .blind, .storage: return .high
        default: break
        }
        if let analysis, !analysis.failed {
            if analysis.people > 0 { return .high }
            if !analysis.vehicles.isEmpty { return .medium }
            // A detecção de pessoa da própria câmera vale mais que uma foto sem ninguém (a pessoa pode já ter
            // saído, ou estar pequena demais): fica média em vez de baixa.
            return kind == .person ? .medium : .low
        }
        switch kind {
        case .person: return .high
        case .motion: return .low
        default: return .medium
        }
    }

    /// Movimento em que a IA olhou a foto e não achou pessoa, veículo nem animal: provável falso alarme.
    /// Alerta de pessoa da própria câmera nunca é marcado assim.
    var probablyFalse: Bool {
        guard let analysis, !analysis.failed else { return false }
        return !analysis.foundSomething && kind == .motion
    }
}

/// Tipos de alarme agrupados para as preferências de notificação.
enum AlarmKind: String, CaseIterable, Identifiable {
    case person, motion, videoLoss, blind, storage, other

    var id: String { rawValue }

    init(event: String) {
        let name = event.lowercased()
        if name.contains("human") || name.contains("humanoid") || name.contains("person") || name.contains("people") || name.contains("pedestrian") || name.contains("face") {
            self = .person
        } else if name.contains("motion") || name.contains("pir") {
            self = .motion
        } else if name.contains("loss") {
            self = .videoLoss
        } else if name.contains("blind") || name.contains("cover") {
            self = .blind
        } else if name.contains("storage") || name.contains("disk") || name.contains("hdd") {
            self = .storage
        } else {
            self = .other
        }
    }

    var label: String {
        switch self {
        case .person: return String(localized: "Pessoa detectada")
        case .motion: return String(localized: "Movimento")
        case .videoLoss: return String(localized: "Perda de vídeo")
        case .blind: return String(localized: "Câmera bloqueada")
        case .storage: return String(localized: "Problema no disco")
        case .other: return String(localized: "Outros alarmes")
        }
    }

    var icon: String {
        switch self {
        case .person: return "figure.walk"
        case .motion: return "wave.3.right"
        case .videoLoss: return "video.slash"
        case .blind: return "eye.slash"
        case .storage: return "internaldrive"
        case .other: return "bell"
        }
    }
}

/// Pedido de fora para abrir Eventos.
enum EventsRequest: Equatable {
    case list
    case alert(AlarmEvent.ID)
}

/// Recebe os alarmes de todos os equipamentos, guarda o histórico e envia notificações do macOS.
@MainActor
final class AlarmCenter: ObservableObject {
    static let shared = AlarmCenter()

    /// Histórico de alertas, guardado no Mac (events.json) para continuar depois de fechar o app.
    @Published private(set) var events: [AlarmEvent] = [] {
        didSet { scheduleSave() }
    }
    private var saveWork: DispatchWorkItem?
    private static let historyURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VMSNext", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("events.json")
    }()

    private func scheduleSave() {
        saveWork?.cancel()
        let snapshot = events
        let work = DispatchWorkItem {
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: Self.historyURL, options: .atomic) }
        }
        saveWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2, execute: work)
    }
    /// Estado da inscrição por equipamento (usuário@host:porta) para exibir na tela.
    @Published private(set) var deviceStatus: [String: String] = [:]
    @Published var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: "alarms.enabled")
            if enabled { refresh() } else { stopAll() }
        }
    }
    @Published var notifyKinds: Set<AlarmKind> {
        didSet { defaults.set(notifyKinds.map(\.rawValue), forKey: "alarms.notify") }
    }
    /// Alertas ainda não vistos: aparecem no sino da coluna de telas e no ícone do Dock.
    @Published private(set) var unread = 0 {
        didSet { NSApp.dockTile.badgeLabel = unread > 0 ? "\(unread)" : nil }
    }
    /// Situação da permissão de notificações do macOS, para mostrar na tela de Eventos.
    @Published private(set) var notificationsAllowed: Bool?
    /// Pedido para abrir a tela de Eventos (notificação ou barra de menus).
    @Published var eventsRequest: EventsRequest?
    /// Junta o alerta que chega pela câmera e pelo NVR (mesma câmera física) em um só.
    @Published var mergeDuplicates: Bool {
        didSet { defaults.set(mergeDuplicates, forKey: "alarms.merge") }
    }
    /// Analisar a foto de cada alerta com a IA do Mac antes de avisar.
    @Published var analyzeWithAI: Bool {
        didSet { defaults.set(analyzeWithAI, forKey: "alarms.ai") }
    }
    /// Com a IA: só notificar quando ela achar pessoa, veículo ou animal.
    @Published var notifyOnlyWhenFound: Bool {
        didSet { defaults.set(notifyOnlyWhenFound, forKey: "alarms.aiOnlyFound") }
    }
    /// Câmeras que só mandam o vídeo: o próprio Mac procura movimento na imagem.
    @Published var macMotion: Bool {
        didSet {
            defaults.set(macMotion, forKey: "alarms.macMotion")
            if !macMotion { stopMotion() }
            onvifWatchers.values.forEach { $0.stop() }
            onvifWatchers.removeAll()
            refresh()
        }
    }
    @Published var macMotionSensitivity: MacMotionSensitivity {
        didSet {
            defaults.set(macMotionSensitivity.rawValue, forKey: "alarms.macMotionSensitivity")
            motionWatchers.values.forEach { $0.setSensitivity(macMotionSensitivity) }
        }
    }
    /// Sonecas: "câmera|tipo" (ou "câmera|*" para todos os tipos) → até quando ficam sem avisar.
    @Published private(set) var snoozes: [String: Date] = [:] {
        didSet { defaults.set(snoozes.mapValues(\.timeIntervalSince1970), forKey: "alarms.snoozes") }
    }

    /// Câmeras silenciadas: o alerta entra no histórico, mas sem notificação, som nem contagem de novos.
    @Published var mutedCameras: Set<Camera.ID> {
        didSet { defaults.set(mutedCameras.map(\.uuidString), forKey: "alarms.mutedCameras") }
    }

    func isMuted(_ camera: Camera) -> Bool { mutedCameras.contains(camera.id) }

    func setMuted(_ camera: Camera, _ muted: Bool) {
        if muted { mutedCameras.insert(camera.id) } else { mutedCameras.remove(camera.id) }
    }

    private let defaults = UserDefaults.standard
    private weak var store: CameraStore?
    private var subscribed: [String: DVRIPClient] = [:]
    /// Câmeras ONVIF (outras marcas): um assinante de eventos por câmera.
    private var onvifWatchers: [Camera.ID: OnvifEventWatcher] = [:]
    private var motionWatchers: [Camera.ID: MacMotionWatcher] = [:]
    private var timer: Timer?
    private var lastNotified: [String: Date] = [:]
    private var maxEvents: Int { AppPreferences.shared.maxEvents }
    private let notificationDelegate = NotificationDelegate()
    /// Último alerta por câmera física + tipo + início/fim, para juntar os repetidos.
    private var recent: [String: (date: Date, host: String)] = [:]

    private init() {
        enabled = defaults.object(forKey: "alarms.enabled") as? Bool ?? true
        let saved = defaults.stringArray(forKey: "alarms.notify")
        notifyKinds = Set((saved ?? [AlarmKind.person.rawValue, AlarmKind.videoLoss.rawValue, AlarmKind.storage.rawValue])
            .compactMap(AlarmKind.init(rawValue:)))
        mergeDuplicates = defaults.object(forKey: "alarms.merge") as? Bool ?? true
        mutedCameras = Set((defaults.stringArray(forKey: "alarms.mutedCameras") ?? []).compactMap(UUID.init(uuidString:)))
        analyzeWithAI = defaults.object(forKey: "alarms.ai") as? Bool ?? true
        notifyOnlyWhenFound = defaults.bool(forKey: "alarms.aiOnlyFound")
        macMotion = defaults.object(forKey: "alarms.macMotion") as? Bool ?? true
        macMotionSensitivity = (defaults.object(forKey: "alarms.macMotionSensitivity") as? Int)
            .flatMap(MacMotionSensitivity.init(rawValue:)) ?? .medium
        snoozes = ((defaults.dictionary(forKey: "alarms.snoozes") as? [String: Double]) ?? [:])
            .mapValues(Date.init(timeIntervalSince1970:)).filter { $0.value > Date() }
        loadSoundSettings()
        if let data = try? Data(contentsOf: Self.historyURL),
           let saved = try? JSONDecoder().decode([AlarmEvent].self, from: data) {
            events = saved.map { var event = $0; event.analyzing = nil; return event }
        }
    }

    func start(store: CameraStore) {
        self.store = store
        let center = UNUserNotificationCenter.current()
        center.delegate = notificationDelegate
        notificationDelegate.onOpen = { [weak self] identifier in
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                // O identificador da notificação é o id do alerta.
                self?.eventsRequest = UUID(uuidString: identifier).map(EventsRequest.alert) ?? .list
            }
        }
        center.requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, _ in
            DispatchQueue.main.async { self?.notificationsAllowed = granted }
        }
        refresh()
        timer?.invalidate()
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func clear() {
        AlarmPhotos.remove(events.map(\.id))
        events.removeAll()
        AppLog.shared.add(.alarm, String(localized: "Lista de alertas limpa"))
        unread = 0
    }

    func markAllRead() {
        unread = 0
    }

    /// Abre os ajustes de notificações do macOS (para liberar o VMS Next se estiver bloqueado).
    func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Inscreve-se nos alarmes de cada equipamento (um por IP) e refaz a inscrição se a sessão caiu.
    func refresh() {
        guard enabled, let store else { return }
        var devices: [String: Camera] = [:]
        for camera in store.cameras where !camera.isOnvif && devices[deviceKey(camera)] == nil {
            devices[deviceKey(camera)] = camera
        }
        for (key, camera) in devices {
            if let client = subscribed[key], !client.isClosed { continue }
            subscribed[key] = nil
            Task { await subscribe(key: key, camera: camera) }
        }
        // ONVIF: assina os eventos de cada câmera; câmeras removidas param de ser ouvidas.
        let onvif = store.cameras.filter(\.isOnvif)
        for (id, watcher) in onvifWatchers where !onvif.contains(where: { $0.id == id }) {
            watcher.stop()
            onvifWatchers[id] = nil
        }
        // Câmera removida ou editada (endereço, vídeo): para; a próxima resposta do ONVIF liga de novo com os dados novos.
        for (id, watcher) in motionWatchers where onvif.first(where: { $0.id == id }) != watcher.camera {
            stopMotion(id)
            onvifWatchers.removeValue(forKey: id)?.stop()
        }
        for camera in onvif where onvifWatchers[camera.id] == nil {
            let watcher = OnvifEventWatcher(camera: camera)
            let host = camera.host
            watcher.onStatus = { [weak self] status in self?.deviceStatus[host] = status }
            watcher.onEvent = { [weak self] event, isStart in
                self?.record(source: camera, host: host, channel: 1, event: event, isStart: isStart, deviceTime: nil)
            }
            watcher.onSupport = { [weak self] supported in
                guard let self else { return }
                if supported { self.stopMotion(camera.id) } else { self.startMotion(camera) }
            }
            onvifWatchers[camera.id] = watcher
            watcher.start()
        }
    }

    // MARK: - Mesma câmera pela câmera e pelo NVR

    /// Câmera avulsa que é a mesma câmera física de um canal de NVR, ligada em Eventos ou em Editar câmera.
    /// (O NVR registra o próprio IP nos canais, então não dá para descobrir sozinho.)
    func physicalCamera(for camera: Camera) -> Camera? {
        guard camera.group != nil, let manual = camera.sameAs else { return nil }
        return store?.cameras.first { $0.id == manual }
    }

    private func stopAll() {
        subscribed.values.forEach { $0.onPush = nil }
        subscribed.removeAll()
        onvifWatchers.values.forEach { $0.stop() }
        onvifWatchers.removeAll()
        stopMotion()
        deviceStatus.removeAll()
    }

    // MARK: - Movimento detectado no Mac

    /// Status mostrado em Eventos para quem está sendo vigiado pelo Mac.
    static var macMotionStatus: String { String(localized: "Detectando movimento no Mac") }

    private func startMotion(_ camera: Camera) {
        if motionWatchers[camera.id] != nil {
            deviceStatus[camera.host] = Self.macMotionStatus
            return
        }
        guard enabled, macMotion, let store,
              let current = store.cameras.first(where: { $0.id == camera.id }),
              let password = store.password(for: current) else { return }
        let watcher = MacMotionWatcher(camera: current)
        let host = current.host
        watcher.onMotion = { [weak self] active in
            guard let self, let source = self.store?.cameras.first(where: { $0.id == current.id }) else { return }
            self.record(source: source, host: host, channel: 1, event: "MacMotionDetect", isStart: active, deviceTime: nil)
        }
        motionWatchers[camera.id] = watcher
        watcher.start(password: password, source: store.resolvedLiveSource(for: current), sensitivity: macMotionSensitivity)
        deviceStatus[host] = Self.macMotionStatus
        AppLog.shared.add(.alarm, String(localized: "Detecção de movimento no Mac ligada"), device: current.displayName)
    }

    private func stopMotion(_ id: Camera.ID) {
        guard let watcher = motionWatchers.removeValue(forKey: id) else { return }
        watcher.stop()
        if deviceStatus[watcher.camera.host] == Self.macMotionStatus { deviceStatus[watcher.camera.host] = nil }
    }

    private func stopMotion() {
        for id in Array(motionWatchers.keys) { stopMotion(id) }
    }

    private func deviceKey(_ camera: Camera) -> String {
        "\(camera.keychainAccount):\(camera.dvripPort)"
    }

    private func subscribe(key: String, camera: Camera) async {
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            let host = camera.host
            client.onPush = { [weak self] code, json in
                guard code == 1504 else { return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.handle(json, host: host) }
                }
            }
            try await client.subscribeAlarms()
            subscribed[key] = client
            deviceStatus[camera.group ?? camera.host] = String(localized: "Recebendo alertas")
        } catch {
            deviceStatus[camera.group ?? camera.host] = error.localizedDescription
        }
    }

    private func handle(_ json: [String: Any], host: String) {
        guard let info = json["AlarmInfo"] as? [String: Any] else { return }
        let channel = (ConfigValue.int(info["Channel"]) ?? 0) + 1
        let event = info["Event"] as? String ?? String(localized: "Desconhecido")
        let isStart = (info["Status"] as? String ?? "Start").lowercased() != "stop"
        let source = store?.cameras.first { $0.host == host && $0.channel == channel }
            ?? store?.cameras.first { $0.host == host && $0.group == nil }
        record(source: source, host: host, channel: channel, event: event, isStart: isStart, deviceTime: info["StartTime"] as? String)
    }

    /// Um alerta que chegou (Xiongmai pelo 1504 ou ONVIF pelos eventos): junta repetidos, marca o fim,
    /// guarda, analisa com a IA e avisa.
    private func record(source: Camera?, host: String, channel: Int, event: String, isStart: Bool, deviceTime: String?) {
        // Com "juntar repetidos", o canal do NVR aparece como a câmera avulsa (ex.: "Sala") e o segundo aviso some.
        let physical = mergeDuplicates ? source.flatMap(physicalCamera(for:)) : nil
        let camera = physical ?? source
        if mergeDuplicates, let camera {
            let key = "\(camera.id)|\(AlarmKind(event: event).rawValue)|\(isStart)"
            if let last = recent[key], last.host != host, Date().timeIntervalSince(last.date) < 20 { return }
            recent[key] = (Date(), host)
        }
        // Fim do alarme: marca no alerta que começou, em vez de virar uma linha a mais.
        if !isStart {
            if let index = events.firstIndex(where: { $0.isStart && $0.endDate == nil && $0.cameraID == camera?.id && $0.event == event }) {
                events[index].endDate = Date()
            }
            return
        }
        let alarm = AlarmEvent(
            date: Date(),
            deviceTime: deviceTime,
            cameraName: camera?.displayName ?? String(localized: "\(host) · canal \(channel)"),
            cameraID: camera?.id,
            channel: channel,
            event: event,
            isStart: isStart
        )
        events.insert(alarm, at: 0)
        if events.count > maxEvents {
            AlarmPhotos.remove(events.suffix(events.count - maxEvents).map(\.id))
            events.removeLast(events.count - maxEvents)
        }
        // Silenciada a câmera (a física ou o canal do NVR por onde o alerta veio) ou em soneca: só fica no histórico.
        let muted = [camera?.id, source?.id].contains { $0.map(mutedCameras.contains) ?? false }
        let quiet = muted || camera.map { isSnoozed($0.id, alarm.kind) } ?? false
        let visual = [.person, .motion, .other].contains(alarm.kind)
        guard analyzeWithAI, visual, let camera else {
            if !quiet { unread += 1; notify(alarm) }
            return
        }
        // Foto e IA primeiro, para o aviso já dizer o que apareceu (no máximo ~8 s; depois avisa assim mesmo).
        update(alarm.id) { $0.analyzing = true }
        Task {
            let analyzed = await analyze(alarm, camera: camera)
            if !quiet, !(notifyOnlyWhenFound && analyzed.probablyFalse) {
                unread += 1
                notify(analyzed)
            }
        }
    }

    /// Pede a foto, guarda e roda o Vision. Alerta igual da mesma câmera há menos de 10 s reaproveita a análise.
    private func analyze(_ alarm: AlarmEvent, camera: Camera) async -> AlarmEvent {
        if let previous = events.first(where: { $0.id != alarm.id && $0.cameraID == alarm.cameraID && $0.analysis != nil
            && alarm.date.timeIntervalSince($0.date) < 10 }) {
            // Usa a mesma foto também, para o cartão não ficar sem imagem.
            let copied = previous.hasPhoto == true
                && (try? FileManager.default.copyItem(at: AlarmPhotos.url(for: previous.id), to: AlarmPhotos.url(for: alarm.id))) != nil
            update(alarm.id) { $0.analysis = previous.analysis; $0.hasPhoto = copied; $0.analyzing = nil }
            return events.first { $0.id == alarm.id } ?? alarm
        }
        let image = await withTaskGroup(of: CGImage?.self) { group in
            group.addTask { await AlarmPhotos.capture(camera: camera) }
            group.addTask { try? await Task.sleep(for: .seconds(7)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let image else {
            update(alarm.id) { $0.analyzing = nil }
            return events.first { $0.id == alarm.id } ?? alarm
        }
        let saved = AlarmPhotos.save(image, id: alarm.id) != nil
        let analysis = await AlarmVision.analyze(image)
        update(alarm.id) {
            $0.hasPhoto = saved
            $0.analysis = analysis
            $0.analyzing = nil
        }
        return events.first { $0.id == alarm.id } ?? alarm
    }

    // MARK: - Gerenciar alertas (notas, gravidade, soneca)

    func update(_ id: AlarmEvent.ID, _ change: (inout AlarmEvent) -> Void) {
        guard let index = events.firstIndex(where: { $0.id == id }) else { return }
        change(&events[index])
    }

    func setNote(_ note: String, for id: AlarmEvent.ID) {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        update(id) { $0.note = text.isEmpty ? nil : text }
    }

    func setSeverity(_ severity: AlarmSeverity?, for id: AlarmEvent.ID) {
        update(id) { $0.severityOverride = severity }
    }

    static func snoozeKey(_ cameraID: Camera.ID, _ kind: AlarmKind?) -> String {
        "\(cameraID.uuidString)|\(kind?.rawValue ?? "*")"
    }

    /// Soneca: a câmera (só este tipo ou todos) fica sem avisar até `until`. Os alertas continuam no histórico.
    func snooze(_ cameraID: Camera.ID, kind: AlarmKind?, until: Date) {
        snoozes[Self.snoozeKey(cameraID, kind)] = until
    }

    func cancelSnooze(_ key: String) {
        snoozes[key] = nil
    }

    func isSnoozed(_ cameraID: Camera.ID, _ kind: AlarmKind) -> Bool {
        let now = Date()
        return [Self.snoozeKey(cameraID, kind), Self.snoozeKey(cameraID, nil)].contains { (snoozes[$0] ?? .distantPast) > now }
    }

    /// Sonecas que ainda valem, com a câmera e o tipo, para mostrar e cancelar em Eventos.
    var activeSnoozes: [(key: String, cameraID: Camera.ID, kind: AlarmKind?, until: Date)] {
        let now = Date()
        return snoozes.filter { $0.value > now }.compactMap { key, until in
            let parts = key.split(separator: "|").map(String.init)
            guard parts.count == 2, let id = UUID(uuidString: parts[0]) else { return nil }
            return (key, id, AlarmKind(rawValue: parts[1]), until)
        }.sorted { $0.until < $1.until }
    }

    /// No máximo uma notificação por câmera e tipo a cada 60 s.
    // MARK: - Som no Mac

    /// Tipos que tocam um som no Mac quando chegam (como os sons de alarme do VMS antigo).
    @Published var soundKinds: Set<AlarmKind> = [] {
        didSet { defaults.set(soundKinds.map(\.rawValue), forKey: "alarms.soundKinds") }
    }
    /// Som de cada tipo: nome de um som do macOS ou caminho de um arquivo escolhido.
    @Published var sounds: [String: String] = [:] {
        didSet { defaults.set(sounds, forKey: "alarms.sounds") }
    }
    private var lastSound: [AlarmKind: Date] = [:]

    static let systemSounds = ["Glass", "Ping", "Sosumi", "Submarine", "Funk", "Hero", "Basso", "Blow", "Bottle", "Frog", "Morse", "Pop", "Purr", "Tink"]

    func sound(for kind: AlarmKind) -> String { sounds[kind.rawValue] ?? "Glass" }

    func playSound(for kind: AlarmKind) {
        let name = sound(for: kind)
        let sound = name.hasPrefix("/") ? NSSound(contentsOfFile: name, byReference: true) : NSSound(named: NSSound.Name(name))
        sound?.play()
    }

    private func loadSoundSettings() {
        soundKinds = Set((defaults.stringArray(forKey: "alarms.soundKinds") ?? []).compactMap(AlarmKind.init(rawValue:)))
        sounds = defaults.dictionary(forKey: "alarms.sounds") as? [String: String] ?? [:]
    }

    private func notify(_ alarm: AlarmEvent) {
        if soundKinds.contains(alarm.kind), Date().timeIntervalSince(lastSound[alarm.kind] ?? .distantPast) > 3 {
            lastSound[alarm.kind] = Date()
            playSound(for: alarm.kind)
        }
        guard notifyKinds.contains(alarm.kind) else { return }
        let throttleKey = "\(alarm.cameraName)|\(alarm.kind.rawValue)"
        if let last = lastNotified[throttleKey], Date().timeIntervalSince(last) < 60 { return }
        lastNotified[throttleKey] = Date()

        let content = UNMutableNotificationContent()
        content.title = alarm.title
        var body = "\(alarm.cameraName) · \(alarm.date.formatted(date: .omitted, time: .standard))"
        if let chips = alarm.analysis?.chips, !chips.isEmpty { body += "\n" + chips.joined(separator: " · ") }
        if alarm.probablyFalse { body += "\n" + String(localized: "A IA não achou pessoa, veículo nem animal.") }
        content.body = body
        content.sound = .default
        // A foto vai junto (o macOS move o arquivo anexado, então anexa uma cópia).
        if alarm.hasPhoto == true {
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(alarm.id.uuidString).jpg")
            try? FileManager.default.removeItem(at: copy)
            if (try? FileManager.default.copyItem(at: AlarmPhotos.url(for: alarm.id), to: copy)) != nil,
               let attachment = try? UNNotificationAttachment(identifier: "photo", url: copy) {
                content.attachments = [attachment]
            }
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: alarm.id.uuidString, content: content, trigger: nil))
    }
}

/// Mostra as notificações mesmo com o app em primeiro plano (o macOS esconde por padrão)
/// e abre a tela de Eventos ao clicar.
private final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    var onOpen: ((String) -> Void)?

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        onOpen?(response.notification.request.identifier)
        completionHandler()
    }
}
