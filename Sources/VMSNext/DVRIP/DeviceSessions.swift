import Foundation

/// Uma sessão DVRIP por equipamento (usuário@host:porta), compartilhada entre os canais de um NVR.
@MainActor
final class DeviceSessions {
    static let shared = DeviceSessions()

    typealias Login = @MainActor (Camera, _ password: String) async throws -> DVRIPClient

    private let password: @MainActor (String) -> String?
    private let login: Login
    /// A senha desta conta (usuário@host) mudou.
    var onAccept: ((String) -> Void)?

    /// Cofre e login só mudam nos testes.
    init(password: @escaping @MainActor (String) -> String? = { Vault.shared.password(for: $0) },
         login: @escaping Login = DeviceSessions.logIn)
    {
        self.password = password
        self.login = login
    }

    private static func logIn(_ camera: Camera, password: String) async throws -> DVRIPClient {
        let client = DVRIPClient(host: camera.host, port: camera.dvripPort)
        try await client.connect()
        try await client.login(username: camera.username, password: password)
        return client
    }

    private var sessions: [String: Task<DVRIPClient, Error>] = [:]
    /// Equipamentos que recusaram a senha: não tentamos de novo até a senha mudar,
    /// para a câmera não bloquear o usuário por tentativas repetidas.
    private var rejected: Set<String> = []
    /// Quantas vezes a senha de cada conta mudou: a recusa de um login antigo não vale para a senha nova.
    private var changes: [String: Int] = [:]

    private static func key(_ camera: Camera) -> String { "\(camera.keychainAccount):\(camera.dvripPort)" }

    /// A senha atual desta conta já foi recusada: pedir a sessão só devolve o erro, sem outro login.
    func isRejected(_ camera: Camera) -> Bool { rejected.contains(Self.key(camera)) }

    func client(for camera: Camera) async throws -> DVRIPClient {
        // Câmeras de outras marcas (ONVIF) não falam o protocolo da Xiongmai: as funções que dependem dele
        // (configurações, gravações do cartão, alertas, PTZ Xiongmai) ficam indisponíveis sem tentar conectar.
        guard !camera.isOnvif else { throw DVRIPError.unsupported }
        let account = camera.keychainAccount
        let key = Self.key(camera)
        let change = changes[account]
        guard !rejected.contains(key) else { throw DVRIPError.authFailed }
        if let existing = sessions[key] {
            let result = await existing.result
            if case let .success(client) = result, !client.isClosed { return client }
            // A senha mudou durante a espera: começa de novo, com a nova.
            guard change == changes[account] else { return try await client(for: camera) }
            // Quem esperava um login recusado não faz outro.
            if case .failure(DVRIPError.authFailed) = result { rejected.insert(key) }
            guard !rejected.contains(key) else { throw DVRIPError.authFailed }
            sessions[key] = nil
        }
        guard let password = self.password(account) else {
            throw DVRIPError.noPassword
        }
        let task = Task { [login] in try await login(camera, password) }
        sessions[key] = task
        do {
            return try await task.value
        } catch {
            if sessions[key] == task { sessions[key] = nil }
            if case DVRIPError.authFailed = error, change == changes[account] { rejected.insert(key) }
            throw error
        }
    }

    /// Fecha as sessões de um usuário@host (por exemplo, quando a senha muda).
    func invalidate(account: String) {
        rejected = rejected.filter { !$0.hasPrefix(account + ":") }
        changes[account, default: 0] += 1
        for (key, task) in sessions where key.hasPrefix(account + ":") {
            sessions[key] = nil
            Task { try? await task.value.close() }
        }
        onAccept?(account)
    }
}
