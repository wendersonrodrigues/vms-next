import Foundation

/// Situação dos equipamentos (câmeras avulsas e NVRs), compartilhada entre as telas: conexão, disco
/// e o que o ao vivo diz de cada câmera.
@MainActor
final class DeviceMonitor: ObservableObject {
    struct Device: Identifiable {
        /// Endpoint ("host:porta"): um equipamento físico.
        let id: String
        let name: String
        let address: String
        let isRecorder: Bool
        let channels: Int
        let camera: Camera
        var online: Bool?
        var error: String?
        var totalMB = 0
        var freeMB = 0
        /// General.General.OverWrite: true = gravação cíclica (apaga as mais antigas), false = para de gravar.
        var overwrite: Bool?
        /// O equipamento respondeu sobre o disco ou cartão; sem isso, `totalMB` zero não quer dizer "sem disco".
        var storageRead = false

        /// Copia o resultado de uma verificação.
        fileprivate mutating func copyResult(from other: Device) {
            online = other.online
            error = other.error
            totalMB = other.totalMB
            freeMB = other.freeMB
            overwrite = other.overwrite
            storageRead = other.storageRead
        }
    }

    enum CameraState: Equatable { case connected, offline, unknown }

    static let shared = DeviceMonitor()

    @Published private(set) var devices: [Device] = []
    @Published private(set) var checking = false
    /// O que o ao vivo disse de cada câmera: true = tocando, false = falhou.
    @Published private var live: [Camera.ID: Bool] = [:]

    /// Câmera → endpoint, da última lista recebida.
    private var links: [Camera.ID: String] = [:]
    private var running: (endpoints: Set<String>, task: Task<Void, Never>)?
    private var requested: Set<String>?
    private var checkedOnce = false
    private let check: @MainActor (Device) async -> Device

    init(check: @escaping @MainActor (Device) async -> Device = DeviceMonitor.check) {
        self.check = check
    }

    var onlineCount: Int { devices.filter { $0.online == true }.count }
    var totalMB: Int { devices.reduce(0) { $0 + $1.totalMB } }
    var freeMB: Int { devices.reduce(0) { $0 + $1.freeMB } }

    var summary: String {
        if devices.isEmpty { return String(localized: "Nenhum equipamento") }
        if checking && !checkedOnce { return String(localized: "Verificando…") }
        return String(localized: "\(onlineCount) de \(devices.count) conectados")
    }

    private var endpoints: Set<String> { Set(devices.map(\.id)) }

    static func endpoint(of camera: Camera) -> String { "\(camera.host):\(camera.dvripPort)" }

    /// Um item por equipamento físico, na ordem da lista.
    static func devices(from cameras: [Camera]) -> [Device] {
        var groups = Set<String>()
        var seen = Set<String>()
        return cameras.compactMap { camera in
            if let group = camera.group, !groups.insert(group).inserted { return nil }
            let endpoint = endpoint(of: camera)
            guard seen.insert(endpoint).inserted else { return nil }
            return Device(id: endpoint, name: camera.group ?? camera.name,
                          address: camera.isOnvif ? "\(camera.host) · ONVIF" : endpoint,
                          isRecorder: camera.group != nil,
                          channels: camera.group.map { group in cameras.filter { $0.group == group }.count } ?? 1,
                          camera: camera)
        }
    }

    // MARK: - Verificação

    func refresh(cameras: [Camera]) async {
        update(cameras)
        await checkAll()
    }

    /// Só verifica se o conjunto de equipamentos mudou; o resto (nome, canais) só atualiza a lista.
    func refreshIfNeeded(cameras: [Camera]) async {
        update(cameras)
        guard endpoints != requested else { return }
        await checkAll()
    }

    private func update(_ cameras: [Camera]) {
        links = Dictionary(cameras.map { ($0.id, Self.endpoint(of: $0)) }, uniquingKeysWith: { first, _ in first })
        let previous = Dictionary(devices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        devices = Self.devices(from: cameras).map { device in
            var device = device
            if let old = previous[device.id] { device.copyResult(from: old) }
            if isPlaying(device.id) {
                device.online = true
                device.error = nil
            }
            return device
        }
    }

    /// Roda numa tarefa própria: a tela que pediu pode sumir sem cancelar a verificação.
    private func checkAll() async {
        requested = endpoints
        while let running {
            let same = running.endpoints == endpoints
            await running.task.value
            if same { return }
        }
        guard !devices.isEmpty else { return }
        // A verificação parte do zero; a tela continua com a situação anterior até o resultado.
        let list = devices.map {
            Device(id: $0.id, name: $0.name, address: $0.address, isRecorder: $0.isRecorder,
                   channels: $0.channels, camera: $0.camera)
        }
        checking = true
        let check = check
        let task = Task { @MainActor in
            await withTaskGroup(of: Device.self) { group in
                for device in list {
                    group.addTask { @MainActor in await check(device) }
                }
                for await result in group { apply(result) }
            }
            running = nil
            checkedOnce = true
            checking = false
        }
        running = (endpoints, task)
        await task.value
    }

    /// Grava pelo id; equipamento que saiu da lista é descartado.
    private func apply(_ result: Device) {
        guard let index = devices.firstIndex(where: { $0.id == result.id }) else { return }
        // Tocando ao vivo vale mais que uma verificação com falha (e mantém o disco já lido).
        if result.online != true && isPlaying(result.id) {
            devices[index].online = true
            devices[index].error = nil
        } else {
            devices[index].copyResult(from: result)
        }
    }

    private static func check(_ device: Device) async -> Device {
        var device = device
        guard let password = Vault.shared.password(for: device.camera.keychainAccount) else {
            device.online = false
            device.error = String(localized: "Senha não definida")
            return device
        }
        if device.camera.isOnvif {
            // Outra marca: conectada se responder pelo ONVIF com o usuário e a senha salvos (não tem disco para ler).
            guard var client = OnvifClient(camera: device.camera, password: password) else { return device }
            await client.syncClock()
            do {
                _ = try await client.deviceInformation()
                device.online = true
            } catch {
                device.online = false
                device.error = error.localizedDescription
            }
            return device
        }
        do {
            let client = try await DeviceSessions.shared.client(for: device.camera)
            device.online = true
            if let response = try? await client.command(code: 1020, name: "StorageInfo", payload: nil) {
                let partitions = DiskModel.parse(response["StorageInfo"])
                device.totalMB = partitions.reduce(0) { $0 + $1.totalMB }
                device.freeMB = partitions.reduce(0) { $0 + $1.freeMB }
                device.storageRead = true
            }
            if let general = ConfigValue.object(in: try? await client.getConfig("General.General")),
               let mode = general["OverWrite"] as? String {
                device.overwrite = mode == "OverWrite"
            }
        } catch {
            device.online = false
            device.error = error.localizedDescription
        }
        return device
    }

    // MARK: - Ao vivo

    private func isPlaying(_ endpoint: String) -> Bool {
        live.contains { $0.value && links[$0.key] == endpoint }
    }

    func noteLive(_ cameraID: Camera.ID, _ status: LiveStream.Status) {
        let playing: Bool?
        switch status {
        case .playing: playing = true
        case .failed: playing = false
        case .idle: playing = nil
        case .needsPassword, .connecting: return
        }
        if live[cameraID] != playing { live[cameraID] = playing }
        // Tocando: o equipamento também está conectado. Antes de a lista chegar, fica só guardado.
        guard playing == true, let index = devices.firstIndex(where: { $0.id == links[cameraID] }),
              devices[index].online != true || devices[index].error != nil else { return }
        devices[index].online = true
        devices[index].error = nil
    }

    func state(of camera: Camera) -> CameraState {
        if let playing = live[camera.id] { return playing ? .connected : .offline }
        switch devices.first(where: { $0.id == Self.endpoint(of: camera) })?.online {
        case .some(true): return .connected
        case .some(false): return .offline
        case .none: return .unknown
        }
    }
}
