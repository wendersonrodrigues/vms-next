import SwiftUI
import UniformTypeIdentifiers

/// "Registro" do VMS antigo, com as duas abas: Cliente (o que aconteceu no VMS Next) e
/// Dispositivo (o registro guardado em cada câmera ou NVR, lido com OPLogQuery).
struct LogsView: View {
    /// Câmeras da lista de câmeras (ver `AlertFilter.cameras`); nil = todas.
    let cameras: Set<Camera.ID>?
    /// Nome do que filtra o registro do app; nil com todas as câmeras.
    let title: String?
    /// Equipamento a marcar no registro do dispositivo; nil não muda o seletor.
    let device: Camera.ID?
    let onShowAll: () -> Void
    @EnvironmentObject private var store: CameraStore
    @ObservedObject private var appLog = AppLog.shared
    @StateObject private var model = DeviceLogModel()

    var body: some View {
        VStack(spacing: 0) {
            FlowLayout(spacing: Space.m) {
                Segments(String(localized: "Registro"), selection: $model.tab,
                         [Segment(DeviceLogModel.Tab.client, String(localized: "Cliente (este app)")),
                          Segment(DeviceLogModel.Tab.device, String(localized: "Dispositivo"))])
                HStack(spacing: Space.m) {
                    DatePicker("De", selection: $model.from)
                    DatePicker(String(localized: "até"), selection: $model.to)
                }
                .datePickerStyle(.field)
                .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.m)
            HStack(alignment: .top, spacing: Space.m) {
                FlowLayout(spacing: Space.m) {
                    if model.tab == .device {
                        Picker("Equipamento", selection: $model.deviceID) {
                            ForEach(devices, id: \.id) { Text($0.displayName).tag(Optional($0.id)) }
                        }
                        .frame(maxWidth: 260)
                        Picker("Tipo", selection: $model.deviceType) {
                            ForEach(DeviceLogModel.types, id: \.value) { Text($0.label).tag($0.value) }
                        }
                        .frame(maxWidth: 220)
                        Button {
                            if let camera = devices.first(where: { $0.id == model.deviceID }) {
                                Task { await model.search(camera: camera) }
                            }
                        } label: {
                            Label("Procurar", systemImage: "magnifyingglass")
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.loading || model.deviceID == nil)
                        if model.loading { ProgressView().controlSize(.small) }
                    } else {
                        Picker("Tipo", selection: $model.clientCategory) {
                            Text("Todos").tag(AppLog.Category?.none)
                            ForEach(AppLog.Category.allCases) { Text($0.label).tag(Optional($0)) }
                        }
                        .frame(maxWidth: 260)
                        if let title {
                            FilterChip.only(title, showAll: onShowAll)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("Exportar…", action: export)
                    .disabled(rows.isEmpty)
                if model.tab == .client {
                    Button("Limpar") { appLog.clear() }
                        .disabled(appLog.entries.isEmpty)
                }
            }
            .padding(.horizontal, Space.m)
            .padding(.bottom, Space.m)
            Divider()
            if let message = model.message, model.tab == .device {
                Text(message).font(AppFont.body).foregroundStyle(.secondary).padding(Space.s)
            }
            Table(rows) {
                TableColumn(String(localized: "Horário")) { Text($0.time).monospacedDigit() }
                    .width(min: 140, ideal: 160)
                TableColumn(String(localized: "Usuário"), value: \.user).width(min: 80, ideal: 110)
                TableColumn(String(localized: "Tipo"), value: \.type).width(min: 110, ideal: 150)
                TableColumn(String(localized: "Equipamento"), value: \.device).width(min: 100, ideal: 150)
                TableColumn("Nota") { Text($0.note).textSelection(.enabled) }
            }
            Divider()
            HStack {
                Text("\(rows.count) registro(s)").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(Space.s)
        }
        // Os dois: outro canal do mesmo NVR muda as câmeras, mas não o equipamento.
        .onChange(of: device, initial: true) { followList() }
        .onChange(of: cameras) { followList() }
    }

    private func followList() {
        if let device {
            model.choose(device)
        } else if model.deviceID == nil {
            model.deviceID = devices.first?.id
        }
    }

    /// Um item por equipamento físico (câmeras avulsas e NVRs).
    private var devices: [Camera] {
        var seen = Set<String>()
        return store.topLevel.compactMap { item -> Camera? in
            switch item {
            case let .camera(id): return store.cameras.first { $0.id == id }
            case let .group(name): return store.channels(in: name).first.map { var c = $0; c.name = name; c.group = nil; return c }
            }
        }
        .filter { seen.insert("\($0.host):\($0.dvripPort)").inserted }
    }

    private var rows: [LogRow] {
        switch model.tab {
        case .device:
            return model.rows
        case .client:
            let names = AlertRules.logDevices(cameras, in: store.cameras)
            return appLog.entries
                .filter { entry in names.map { set in entry.device.map(set.contains) ?? false } ?? true }
                .filter { $0.date >= model.from && $0.date <= model.to }
                .filter { model.clientCategory == nil || $0.category == model.clientCategory }
                .map { LogRow(time: DeviceTime.string($0.date), user: Vault.shared.user, type: $0.category.label,
                              device: $0.device ?? "", note: $0.text) }
        }
    }

    private func export() {
        let prefs = AppPreferences.shared
        let title = model.tab == .client ? String(localized: "Registro cliente") : String(localized: "Registro dispositivo")
        let name = "\(title) \(AppPreferences.stamp(Date()))"
        guard let url = prefs.destination(named: name, in: prefs.downloadFolder, type: .commaSeparatedText) else { return }
        let escape: (String) -> String = { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let lines = [String(localized: "Horário,Usuário,Tipo,Equipamento,Nota")]
            + rows.map { [$0.time, $0.user, $0.type, $0.device, $0.note].map(escape).joined(separator: ",") }
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

struct LogRow: Identifiable {
    let id = UUID()
    let time: String
    let user: String
    let type: String
    let device: String
    let note: String
}

@MainActor
final class DeviceLogModel: ObservableObject {
    enum Tab { case client, device }

    static let types: [(value: String, label: String)] = [
        ("LogAll", String(localized: "Todos")), ("System", String(localized: "Sistema")), ("Config", String(localized: "Configuração")), ("Storage", String(localized: "Armazenamento")),
        ("Alarm", String(localized: "Alarmes")), ("Record", String(localized: "Gravação")), ("Account", String(localized: "Contas e acessos")), ("File", String(localized: "Arquivos")),
    ]

    @Published var tab: Tab = .client
    @Published var from = Calendar.current.startOfDay(for: Date())
    @Published var to = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86_399)
    @Published var deviceID: Camera.ID?
    @Published var deviceType = "LogAll"
    @Published var clientCategory: AppLog.Category?
    @Published private(set) var rows: [LogRow] = []
    @Published private(set) var loading = false
    @Published private(set) var message: String?
    /// Muda a cada busca ou troca de equipamento: resposta de busca antiga é descartada.
    private var generation = 0
    /// Equipamento das linhas ou da mensagem na tela.
    private var resultDevice: Camera.ID?

    /// Marca o equipamento escolhido na lista de câmeras; se for outro, o resultado anterior sai.
    func choose(_ id: Camera.ID) {
        guard id != deviceID || (resultDevice != nil && resultDevice != id) else { return }
        deviceID = id
        resultDevice = nil
        generation += 1
        rows = []
        message = nil
        loading = false
    }

    /// OPLogQuery (código 1442) devolve até 128 registros por vez; continua de onde parou.
    /// `fetch` troca o pedido ao equipamento nos testes.
    func search(camera: Camera, fetch: (([String: Any]) async throws -> [String: Any])? = nil) async {
        generation += 1
        let current = generation
        resultDevice = camera.id
        loading = true
        message = nil
        rows = []
        defer { if current == generation { loading = false } }
        do {
            let send: ([String: Any]) async throws -> [String: Any]
            if let fetch {
                send = fetch
            } else {
                let client = try await DeviceSessions.shared.client(for: camera)
                send = { try await client.command(code: 1442, name: "OPLogQuery", payload: $0) }
            }
            var position = 0
            var result: [LogRow] = []
            for _ in 0 ..< 40 {
                guard current == generation else { return }
                let response = try await send([
                    "BeginTime": DeviceTime.string(from), "EndTime": DeviceTime.string(to),
                    "LogPosition": position, "Type": deviceType,
                ])
                let page = response["OPLogQuery"] as? [[String: Any]] ?? []
                result += page.map { entry in
                    // "Data" é o nome do campo no protocolo: não é traduzido.
                    LogRow(time: entry["Time"] as? String ?? "", user: entry["User"] as? String ?? "",
                           type: Self.label(entry["Type"] as? String ?? ""), device: camera.name,
                           note: entry["Data"] as? String ?? "")
                }
                guard page.count >= 128, let last = ConfigValue.int(page.last?["Position"]) else { break }
                position = last + 1
            }
            guard current == generation else { return }
            rows = result
            if result.isEmpty { message = String(localized: "Nenhum registro neste período.") }
        } catch {
            guard current == generation else { return }
            message = error.localizedDescription
        }
    }

    /// Tipos que o equipamento envia, em português; os desconhecidos aparecem como vieram.
    static func label(_ type: String) -> String {
        let names: [String: String] = [
            "LogIn": String(localized: "Entrada"), "LogOut": String(localized: "Saída"), "SaveConfig": String(localized: "Configuração salva"), "SetTime": String(localized: "Hora alterada"),
            "Reboot": String(localized: "Reinício"), "ShutDown": String(localized: "Desligamento"), "Upgrade": String(localized: "Atualização"),
            "EventStart": String(localized: "Alarme (início)"), "EventStop": String(localized: "Alarme (fim)"), "StorageDeviceError": String(localized: "Erro no disco"),
            "DiskChanged": String(localized: "Disco trocado"), "RecordStart": String(localized: "Gravação iniciada"), "RecordStop": String(localized: "Gravação parada"),
            "FileAccess": String(localized: "Acesso a arquivo"), "ClearLog": String(localized: "Registro apagado"), "AddUser": String(localized: "Conta criada"),
            "DeleteUser": String(localized: "Conta apagada"), "ModifyPassword": String(localized: "Senha alterada"),
        ]
        return names[type] ?? type
    }
}
