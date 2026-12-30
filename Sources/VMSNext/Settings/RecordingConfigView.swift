import SwiftUI

/// "Config. de gravação": Record.[canal] com modo, duração dos arquivos, pré-gravação e agenda semanal.
/// A agenda tem uma máscara por período (bit 0 normal, bit 1 detecção, bit 2 alarme) e é editada no ScheduleGrid.
/// Gravação (Record) e foto (Storage.Snapshot) usam o mesmo formato de agenda; mudam o nome e os campos.
struct ScheduleKind {
    let title: String
    /// Nomes tentados em ordem para o canal (base 0).
    let configNames: (Int) -> [String]
    let modeKey: String
    let modes: [(value: String, label: String)]
    let scheduledMode: String
    let packetKey: String?
    let preKey: String
    let preLabel: String
    let preUnit: String

    static let recording = ScheduleKind(
        title: String(localized: "gravação"),
        configNames: { ["Record.[\($0)]"] },
        modeKey: "RecordMode",
        modes: [("ConfigRecord", String(localized: "Por agenda")), ("ManualRecord", String(localized: "Sempre gravando")), ("ClosedRecord", String(localized: "Desligado"))],
        scheduledMode: "ConfigRecord",
        packetKey: "PacketLength",
        preKey: "PreRecord",
        preLabel: String(localized: "Pré-gravação"),
        preUnit: "s"
    )

    static let snapshot = ScheduleKind(
        title: "foto",
        configNames: { ["Storage.Snapshot.[\($0)]", "Snapshot.[\($0)]"] },
        modeKey: "SnapMode",
        modes: [("ConfigSnap", String(localized: "Por agenda")), ("ManualSnap", String(localized: "Sempre")), ("ClosedSnap", String(localized: "Desligado"))],
        scheduledMode: "ConfigSnap",
        packetKey: nil,
        preKey: "PreSnap",
        preLabel: String(localized: "Pré-captura"),
        preUnit: String(localized: "fotos")
    )
}

@MainActor
final class RecordingConfigModel: SettingsDraft {

    @Published private(set) var loading = false
    @Published private(set) var saving = false
    @Published private(set) var error: String?
    @Published private(set) var notice: String?
    @Published private(set) var loaded = false
    @Published var diagnosticText: String?

    @Published var mode = ""
    @Published private(set) var hasPacket = false
    @Published var packetMinutes = 60
    @Published var preRecordSeconds = 5
    @Published private(set) var hasRedundancy = false
    @Published var redundancy = false
    /// slots[dia][bloco] = máscara (1 normal, 2 detecção, 4 alarme)
    @Published var slots: [[Int]] = ScheduleCodec.emptyWeek()

    let camera: Camera
    let kind: ScheduleKind
    private var raw: Any?
    private var sectionsPerDay = 6
    private var name: String

    private var tracker = ChangeTracker()

    /// O que o Salvar grava, na forma gravada.
    var values: [String: AnyHashable] {
        guard let record = ConfigValue.object(in: raw) else { return [:] }
        var result: [String: AnyHashable] = ["mode": mode, "slots": slots]
        if let key = kind.packetKey, record[key] != nil { result["packet"] = packetMinutes }
        if record[kind.preKey] != nil { result["preRecord"] = preRecordSeconds }
        if hasRedundancy { result["redundancy"] = redundancy }
        return result
    }
    var configNames: Set<String> { [name] }
    var busy: Bool { loading || saving }
    var hasChanges: Bool { tracker.differs(values) }
    var canSave: Bool { loaded && hasChanges }
    var blockReason: String? { validationError }

    /// Estado de uma leitura feita, para os testes (sem falar com o equipamento).
    func markLoaded(redundancy: Bool? = nil) {
        var record: [String: Any] = [
            kind.modeKey: kind.scheduledMode, "PacketLength": 60, kind.preKey: 5,
            "TimeSection": Array(repeating: Array(repeating: "0 00:00:00-24:00:00", count: 6), count: 7),
            "Mask": Array(repeating: Array(repeating: "0x00000000", count: 6), count: 7),
        ]
        if let redundancy { record["Redundancy"] = redundancy }
        raw = record
        read(record)
        tracker.mark(values)
    }

    init(camera: Camera, kind: ScheduleKind = .recording) {
        self.camera = camera
        self.kind = kind
        name = kind.configNames(camera.channel - 1)[0]
        mode = kind.scheduledMode
    }

    var isScheduled: Bool { mode == kind.scheduledMode }

    var modeOptions: [(value: String, label: String)] {
        var options = kind.modes
        if !options.contains(where: { $0.value == mode }) { options.append((mode, String(localized: "Modo do equipamento (\(mode))"))) }
        return options
    }

    /// Cada dia precisa caber nos períodos que o equipamento aceita.
    var validationError: String? {
        guard isScheduled else { return nil }
        return ScheduleCodec.validate(slots, maxSections: sectionsPerDay)
    }

    func load() async {
        loading = true
        error = nil
        notice = nil
        tracker.clear()
        defer { loading = false }
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            raw = nil
            for candidate in kind.configNames(camera.channel - 1) {
                do {
                    raw = try await client.getConfig(candidate)
                    name = candidate
                    break
                } catch DVRIPError.device(607) {
                    continue
                }
            }
            guard let record = ConfigValue.object(in: raw) else {
                error = String(localized: "Este equipamento não tem configuração de \(kind.title) para o canal \(camera.channel).")
                return
            }
            read(record)
            tracker.mark(values)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func read(_ record: [String: Any]) {
        mode = record[kind.modeKey] as? String ?? kind.scheduledMode
        if let key = kind.packetKey, let value = ConfigValue.int(record[key]) {
            hasPacket = true
            packetMinutes = value
        }
        preRecordSeconds = ConfigValue.int(record[kind.preKey]) ?? 0
        if let value = record["Redundancy"] as? Bool {
            hasRedundancy = true
            redundancy = value
        }
        let sections = record["TimeSection"] as? [[String]] ?? []
        let masks = record["Mask"] as? [[Any]] ?? []
        sectionsPerDay = sections.first?.count ?? 6
        slots = ScheduleCodec.decode(sections: sections, masks: masks)
        loaded = true
    }

    func save() async {
        if let validationError {
            error = validationError
            return
        }
        guard let raw, var record = ConfigValue.object(in: raw) else { return }
        let sent = values
        saving = true
        error = nil
        notice = nil
        defer { saving = false }

        record[kind.modeKey] = mode
        if let key = kind.packetKey { ConfigValue.set(&record, key, packetMinutes) }
        ConfigValue.set(&record, kind.preKey, preRecordSeconds)
        if hasRedundancy { record["Redundancy"] = redundancy }

        var sections = record["TimeSection"] as? [[String]] ?? []
        var masks: [[Any]]? = record["Mask"] as? [[Any]] ?? []
        ScheduleCodec.encode(slots, sections: &sections, masks: &masks)
        record["TimeSection"] = sections
        record["Mask"] = masks

        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            let updated = ConfigValue.replacingObject(in: raw, with: record)
            try await client.setConfig(name, updated)
            self.raw = updated
            let check = ConfigValue.object(in: try await client.getConfig(name))
            if let applied = check?[kind.modeKey] as? String, applied != mode {
                error = String(localized: "O equipamento aceitou o comando mas manteve o modo \(applied).")
                return
            }
            tracker.mark(sent)
            notice = String(localized: "Configuração de \(kind.title) aplicada.")
        } catch {
            self.error = error.localizedDescription
        }
    }

    func diagnostic() async -> String {
        let ch = camera.channel - 1
        var names = kind.configNames(ch)
        if kind.modeKey == ScheduleKind.snapshot.modeKey {
            // Tela de foto do VMS antigo (intervalo / horários fixos com e-mail, FTP e disco).
            names += ["Snap.SnapConfig", "Snap.SnapConfig.[\(ch)]", "Snap.Breviary", "Snap.Breviary.[\(ch)]"]
        }
        return await ConfigDiagnostics.dump(camera: camera, requests: names.map { (1042, $0) })
    }
}

struct RecordingConfigView: View {
    @StateObject private var model: RecordingConfigModel

    init(camera: Camera, kind: ScheduleKind = .recording) {
        _model = StateObject(wrappedValue: RecordingConfigModel(camera: camera, kind: kind))
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.loading {
                ProgressView("Lendo da câmera…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                RecordingForm(model: model)
            }

            Divider()
            SettingsFooter(model)
        }
        .task { await model.load() }
    }
}

struct RecordingForm: View {
    @ObservedObject var model: RecordingConfigModel

    var body: some View {
        Form {
            if model.loaded {
                Section(model.kind.title.capitalized) {
                    LabeledContent {
                        Segments(String(localized: "Modo"), selection: $model.mode,
                                 model.modeOptions.map { Segment($0.value, $0.label) })
                    } label: {
                        FieldLabel(String(localized: "Modo"), detail: String(localized: "Por agenda segue o quadro abaixo; Sempre ignora o quadro; Desligado não faz nada."))
                    }
                    if model.hasPacket {
                        FieldPair {
                            NumberBox(String(localized: "Tamanho de cada arquivo"), value: $model.packetMinutes, in: 1 ... 120, unit: "min",
                                      detail: String(localized: "A gravação contínua é dividida em arquivos desta duração."))
                        } second: {
                            preRecord
                        }
                        if model.hasRedundancy {
                            FieldPair { redundancy } second: {}
                        }
                    } else {
                        FieldPair {
                            preRecord
                        } second: {
                            if model.hasRedundancy { redundancy }
                        }
                    }
                }
                if model.isScheduled {
                    Section {
                        ScheduleGrid(slots: $model.slots, rows: ScheduleRow.recording,
                                     presets: [(String(localized: "Dia inteiro: só detecção + alarme"), 6)])
                    } header: {
                        HStack {
                            SectionTitle("Agenda semanal", info: String(localized: "Clique e arraste nas faixas para marcar ou desmarcar meia hora. Botão direito no nome do dia para copiar, preencher ou limpar."))
                            Spacer()
                            ScheduleLegend(rows: ScheduleRow.recording)
                        }
                    }
                }
            }
            if let message = model.error {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                }
            }
        }
        .pageForm()
    }

    private var preRecord: some View {
        NumberBox(model.kind.preLabel, value: $model.preRecordSeconds, in: 0 ... 30, unit: model.kind.preUnit,
                  detail: String(localized: "Guarda também o que aconteceu logo antes do alarme."))
    }

    private var redundancy: some View {
        CompactToggle(String(localized: "Cópia de segurança"), isOn: $model.redundancy,
                      detail: String(localized: "Grava em dois discos ao mesmo tempo. Só funciona com um disco extra reservado para isso."))
    }
}
