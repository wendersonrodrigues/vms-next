import SwiftUI

/// "Dispositivos": equipamentos cadastrados, em tabela, e a busca na rede local.
struct DevicesView: View {
    let onEdit: (Camera) -> Void
    let onSettings: (Camera) -> Void

    @EnvironmentObject private var store: CameraStore
    @ObservedObject private var monitor = DeviceMonitor.shared
    @StateObject private var model = DevicesModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Meus equipamentos").font(AppFont.heading).accessibilityAddTraits(.isHeader)
                DevicesTable(items: items, layout: model.layout, onEdit: onEdit, onSettings: onSettings,
                             onSync: { model.syncingGroup = $0 })
                    .themedCard()
                FoundDevices(model: model, addedHosts: Set(store.cameras.map(\.host)), onAdd: onEdit)
                    .padding(.top, Space.s)
            }
            .frame(maxWidth: 1140)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.l)
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { model.measure(width: $0) }
        .navigationTitle("Dispositivos")
        .toolbar {
            BarItem {
                Menu {
                    Button("Câmera ou NVR Xiongmai (iCSee/XMEye)") {
                        onEdit(Camera(name: String(localized: "Nova câmera"), host: "192.168.0."))
                    }
                    Button("Câmera de outra marca (ONVIF)") {
                        var camera = Camera(name: String(localized: "Nova câmera"), host: "192.168.0.")
                        camera.onvif = OnvifInfo()
                        onEdit(camera)
                    }
                } label: {
                    MenuLabel(title: String(localized: "Adicionar"), icon: "plus")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Adicionar um equipamento digitando o endereço")
            }
            BarItem {
                Button {
                    Task { await model.search() }
                } label: {
                    Label(model.searching ? String(localized: "Procurando…") : String(localized: "Procurar na rede"),
                          systemImage: "magnifyingglass")
                        .labelStyle(.titleAndIcon)
                }
                .disabled(model.searching)
                .help("Procurar câmeras e NVRs na rede do Mac")
            }
        }
        .task { await monitor.refreshIfNeeded(cameras: store.cameras) }
        .sheet(isPresented: Binding(get: { model.syncingGroup != nil },
                                    set: { if !$0 { model.syncingGroup = nil } })) {
            if let group = model.syncingGroup { RecorderSyncSheet(group: group).sheetControls() }
        }
    }

    private var items: [DevicesTable.Item] {
        let devices = Dictionary(monitor.devices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return DevicesRules.rows(from: store.cameras).map { row in
            let device = devices[DeviceMonitor.endpoint(of: row.camera)]
            return DevicesTable.Item(
                row: row,
                status: DevicesRules.status(device, checking: monitor.checking),
                recordsIn: DevicesRules.recordsIn(isRecorder: row.isRecorder, device: device,
                                                  linkedToRecorder: !row.isRecorder && store.linkedChannel(for: row.camera) != nil))
        }
    }
}

/// A tabela dos equipamentos; recebe tudo pronto, sem ler o cadastro nem a rede.
struct DevicesTable: View {
    struct Item: Identifiable {
        let row: DeviceRow
        let status: DevicesRules.Status
        let recordsIn: String
        var id: String { row.id }
    }

    let items: [Item]
    let layout: DevicesRules.Layout
    let onEdit: (Camera) -> Void
    let onSettings: (Camera) -> Void
    let onSync: (String) -> Void

    var body: some View {
        if items.isEmpty {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Nenhum equipamento ainda")
                Text("Use Procurar na rede para achar câmeras e NVRs, ou Adicionar para digitar o endereço.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.l)
        } else {
            Grid(alignment: .leading, horizontalSpacing: Space.m, verticalSpacing: Space.s) {
                header
                ForEach(items) { item in
                    Divider()
                    line(item)
                }
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var full: Bool { layout == .full }

    private var header: some View {
        GridRow {
            Text("Nome")
            if full { Text("Tipo") }
            Text("Endereço IP")
            Text("Situação")
            if full { Text("Grava em") }
            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private func line(_ item: Item) -> some View {
        let row = item.row
        return GridRow {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(row.name).fontWeight(.semibold)
                detail(String(localized: "usuário \(row.camera.username)"))
                if !full { detail(row.kind) }
            }
            // A linha toda numa frase só; os outros textos ficam escondidos do VoiceOver.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(item))
            if full { Text(row.kind).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(row.camera.host).monospacedDigit()
                detail(port(row.camera))
                if let cloudID = row.camera.cloudID { detail("CloudID \(cloudID)") }
            }
            .textSelection(.enabled)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                status(item.status)
                if !full { detail(String(localized: "Grava em: \(item.recordsIn)")) }
            }
            .accessibilityHidden(true)
            if full { Text(item.recordsIn).accessibilityHidden(true) }
            actions(row)
                .gridColumnAlignment(.trailing)
        }
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }

    private func port(_ camera: Camera) -> String {
        String(localized: "porta \(String(camera.onvif?.port ?? camera.dvripPort))")
    }

    private func statusText(_ status: DevicesRules.Status) -> String {
        switch status {
        case .checking: return String(localized: "Verificando…")
        case .online: return String(localized: "Conectado")
        case .offline: return String(localized: "Sem conexão")
        case .unknown: return String(localized: "Não verificado")
        }
    }

    private func status(_ status: DevicesRules.Status) -> some View {
        let (icon, color): (String, Color) = switch status {
        case .checking: ("clock", .secondary)
        case .online: ("checkmark.circle.fill", Theme.success)
        case .offline: ("exclamationmark.triangle.fill", Theme.warning)
        case .unknown: ("questionmark.circle", .secondary)
        }
        var error = ""
        if case let .offline(message) = status { error = message ?? "" }
        return HStack(spacing: Space.xs) {
            Image(systemName: icon).foregroundStyle(color)
            Text(statusText(status))
        }
        .fixedSize()
        .help(error)
    }

    private func spoken(_ item: Item) -> String {
        let row = item.row
        var status = statusText(item.status)
        if case let .offline(error?) = item.status { status += ": \(error)" }
        var parts = [row.name, row.kind, String(localized: "usuário \(row.camera.username)"),
                     String(localized: "endereço \(row.camera.host)"), port(row.camera)]
        if let cloudID = row.camera.cloudID { parts.append("CloudID \(cloudID)") }
        parts.append(status)
        parts.append(String(localized: "Grava em: \(item.recordsIn)"))
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func actions(_ row: DeviceRow) -> some View {
        if full {
            // "Sincronizar canais…" numa linha própria, para a tabela caber sem cortar as outras colunas.
            VStack(alignment: .trailing, spacing: Space.xs) {
                syncButton(row)
                HStack(spacing: Space.s) { editButtons(row) }
            }
        } else {
            Menu {
                syncButton(row)
                editButtons(row)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(String(localized: "Ações de \(row.name)"))
            .accessibilityLabel(String(localized: "Ações de \(row.name)"))
        }
    }

    @ViewBuilder
    private func syncButton(_ row: DeviceRow) -> some View {
        if row.isRecorder {
            Button {
                onSync(row.name)
            } label: {
                Label("Sincronizar canais…", systemImage: "arrow.triangle.2.circlepath")
            }
            .fixedSize()
            .help("Traz para o app as câmeras que estão no NVR: adiciona, remove e renomeia os canais")
        }
    }

    @ViewBuilder
    private func editButtons(_ row: DeviceRow) -> some View {
        Button("Editar…") { onEdit(row.camera) }
            .fixedSize()
            .accessibilityLabel(String(localized: "Editar \(row.name)"))
        Button("Configurações") { onSettings(row.camera) }
            .fixedSize()
            .accessibilityLabel(String(localized: "Configurações de \(row.name)"))
    }
}

@MainActor
final class DevicesModel: ObservableObject {
    @Published private(set) var found: [DeviceDiscovery.Found] = []
    /// Câmeras ONVIF (outras marcas); as Xiongmai, que também respondem ao ONVIF, ficam só entre as Xiongmai.
    @Published private(set) var onvifFound: [OnvifDiscovery.Found] = []
    @Published private(set) var searching = false
    @Published private(set) var message: String?
    @Published private(set) var layout = DevicesRules.Layout.full
    /// NVR com a folha "Sincronizar canais" aberta.
    @Published var syncingGroup: String?

    func measure(width: CGFloat) {
        let next = DevicesRules.layout(width: width)
        if next != layout { layout = next }
    }

    func search() async {
        searching = true
        message = nil
        async let xiongmai = DeviceDiscovery.search()
        async let onvif = OnvifDiscovery.search()
        let (first, second) = await (xiongmai, onvif)
        // As duas listas mudam juntas, para o mesmo equipamento não aparecer nas duas.
        let known = Set(first.map(\.ip))
        found = first
        onvifFound = second.filter { !known.contains($0.ip) }
        searching = false
        if found.isEmpty && onvifFound.isEmpty {
            message = String(localized: "Nenhum equipamento respondeu. Confira se o Mac está na mesma rede e se o VMS Next tem permissão de Rede Local (Ajustes do Sistema → Privacidade e Segurança → Rede Local).")
        }
    }

    func camera(for device: OnvifDiscovery.Found) -> Camera {
        let label = device.name.isEmpty ? device.hardware : device.name
        var camera = Camera(name: label.isEmpty ? String(localized: "Câmera \(device.ip)") : label, host: device.ip)
        camera.onvif = OnvifInfo(port: device.port, path: device.path)
        return camera
    }

    func camera(for device: DeviceDiscovery.Found) -> Camera {
        var camera = Camera(name: device.name.isEmpty || device.name == "LocalHost" ? String(localized: "Câmera \(device.ip)") : device.name,
                            host: device.ip)
        camera.dvripPort = device.port
        camera.cloudID = device.serial.isEmpty ? nil : device.serial
        return camera
    }
}
