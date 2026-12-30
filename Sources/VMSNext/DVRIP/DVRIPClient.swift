import CryptoKit
import Foundation
import Network

enum DVRIPError: LocalizedError {
    case connection(String)
    case closed
    case timeout
    case authFailed
    case device(Int)
    case invalidResponse
    /// Nada foi tentado: separados de `.connection` para não serem repetidos à toa.
    case noPassword
    case unsupported

    var errorDescription: String? {
        switch self {
        case let .connection(message): return String(localized: "Falha de conexão: \(message)")
        case .closed: return String(localized: "A câmera encerrou a sessão")
        case .timeout: return String(localized: "A câmera não respondeu")
        case .authFailed: return String(localized: "Usuário ou senha incorretos")
        case let .device(code): return String(localized: "A câmera recusou o comando (código \(code))")
        case .invalidResponse: return String(localized: "Resposta inválida da câmera")
        case .noPassword: return Self.connection(String(localized: "defina a senha da câmera primeiro")).errorDescription
        case .unsupported:
            return Self.connection(String(localized: "câmera ONVIF: função só das câmeras Xiongmai")).errorDescription
        }
    }

    /// A conexão caiu ou a câmera parou de responder (ex.: depois de trocar de IP).
    var isDisconnect: Bool {
        switch self {
        case .closed, .timeout, .connection: return true
        default: return false
        }
    }
}

/// Sessão no protocolo DVRIP ("Sofia") da Xiongmai, porta 34567.
///
/// Cada mensagem tem um cabeçalho de 20 bytes (little-endian) seguido de JSON terminado em "\n\0":
/// 0xFF, versão, 2 reservados, SessionID (u32), sequência (u32), 2 reservados, código (u16), tamanho (u32).
/// A resposta de um comando vem com o código + 1.
/// Todo o estado mutável é acessado apenas na fila serial `queue`.
final class DVRIPClient: @unchecked Sendable {
    private let host: String
    private let port: UInt16
    private let queue = DispatchQueue(label: "vmsnext.dvrip")

    private var connection: NWConnection?
    /// Motivo da última espera ao conectar, para a mensagem se o tempo acabar.
    private var waitingError: String?
    private var connectContinuation: CheckedContinuation<Void, Error>?
    private var buffer: [UInt8] = []
    private var sessionID: UInt32 = 0
    private var sequence: UInt32 = 0
    private var waiters: [(id: Int, code: UInt16, continuation: CheckedContinuation<[String: Any], Error>)] = []
    private var nextWaiterID = 0
    /// Respostas em binário (foto do OPSNAP): o corpo vem cru, sem JSON.
    private var rawWaiters: [(id: Int, code: UInt16, continuation: CheckedContinuation<Data, Error>)] = []
    private var keepAlive: DispatchSourceTimer?
    private var closed = false

    /// Mensagens enviadas pelo equipamento sem pedido (ex.: alarmes, código 1504). Chamado na fila interna.
    var onPush: ((_ code: UInt16, _ json: [String: Any]) -> Void)?

    init(host: String, port: Int) {
        self.host = host
        self.port = UInt16(clamping: port)
    }

    var isClosed: Bool { queue.sync { closed } }

    // MARK: - Conexão e login

    func connect() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                connectContinuation = continuation
                let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 34567, using: .tcp)
                connection = conn
                conn.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        connectContinuation?.resume()
                        connectContinuation = nil
                        receive()
                    case let .waiting(error) where connectContinuation != nil:
                        // "Aguardando" é passageiro (ex.: logo ao abrir o app, enquanto o macOS libera a rede
                        // local): a conexão tenta de novo sozinha. Só desiste no tempo limite abaixo.
                        waitingError = error.localizedDescription
                    case let .waiting(error), let .failed(error):
                        shutdown(.connection(error.localizedDescription))
                    default:
                        break
                    }
                }
                conn.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 8) { [weak self] in
                    guard let self, connectContinuation != nil else { return }
                    shutdown(waitingError.map { .connection($0) } ?? .timeout)
                }
            }
        }
    }

    func login(username: String, password: String) async throws {
        let response = try await send(code: 1000, json: [
            "EncryptType": "MD5",
            "LoginType": "DVRIP-Web",
            "UserName": username,
            "PassWord": Self.sofiaHash(password),
        ])
        let ret = response["Ret"] as? Int ?? 0
        guard ret == 100 else {
            close()
            throw (ret == 203 || ret == 205) ? DVRIPError.authFailed : DVRIPError.device(ret)
        }
        let alive = response["AliveInterval"] as? Int ?? 20
        if let text = response["SessionID"] as? String {
            let hex = text.hasPrefix("0x") ? String(text.dropFirst(2)) : text
            let id = UInt32(hex, radix: 16) ?? 0
            queue.async { [self] in
                sessionID = id
                startKeepAlive(every: max(5, alive))
            }
        }
    }

    // MARK: - Comandos

    /// Envia um comando no formato {"Name": nome, "SessionID": ..., nome: payload}.
    @discardableResult
    func command(code: UInt16, name: String, payload: Any?, accepted: Set<Int> = [100],
                 timeout: Double = 8) async throws -> [String: Any] {
        var json: [String: Any] = ["Name": name, "SessionID": sessionString]
        if let payload { json[name] = payload }
        let response = try await send(code: code, json: json, timeout: timeout)
        let ret = response["Ret"] as? Int ?? 0
        guard accepted.contains(ret) else {
            throw DVRIPError.device(ret)
        }
        if code == 1450 {
            let action = (payload as? [String: Any])?["Action"] as? String
            AppLog.record(.device, name == "OPTimeSetting" ? String(localized: "Relógio acertado") : action == "Reboot" ? String(localized: "Reinício pedido") : "\(name) \(action ?? "")",
                          device: host)
        }
        return response
    }

    /// Pede ao equipamento para enviar os alarmes nesta sessão (GUARD, código 1500).
    /// Depois disso, cada alarme chega como mensagem 1504 com "AlarmInfo".
    func subscribeAlarms() async throws {
        try await command(code: 1500, name: "", payload: nil)
    }

    /// Comando com campos soltos no topo da mensagem (ex.: ModifyPassword), em vez de {Name: payload}.
    @discardableResult
    func request(code: UInt16, fields: [String: Any], accepted: Set<Int> = [100]) async throws -> [String: Any] {
        var json = fields
        json["SessionID"] = sessionString
        let response = try await send(code: code, json: json)
        let ret = response["Ret"] as? Int ?? 0
        guard accepted.contains(ret) else { throw DVRIPError.device(ret) }
        return response
    }

    /// Lê uma configuração (CONFIG_GET, código 1042), ex.: "Camera.Param.[0]".
    func getConfig(_ name: String) async throws -> Any {
        let response = try await command(code: 1042, name: name, payload: nil)
        guard let value = response[name] else { throw DVRIPError.invalidResponse }
        return value
    }

    /// Grava uma configuração (CONFIG_SET, código 1040). 603 = salvo, efetivo após reiniciar.
    @discardableResult
    func setConfig(_ name: String, _ value: Any) async throws -> Int {
        let response = try await command(code: 1040, name: name, payload: value, accepted: [100, 603])
        AppLog.record(.config, String(localized: "Configuração alterada: \(name)"), device: host)
        return response["Ret"] as? Int ?? 100
    }

    func close() {
        queue.async { [self] in shutdown(.closed) }
    }

    /// Foto da câmera agora (OPSNAP, código 1560, como o H264_DVR_CatchPic do SDK): a resposta 1561 traz o
    /// JPEG cru. `channel` em base 0. Se o equipamento não responder, só esta espera falha; a sessão continua.
    func snapshot(channel: Int, timeout: Double = 6) async throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: [
            "Name": "OPSNAP", "SessionID": sessionString, "OPSNAP": ["Channel": channel],
        ])
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard !closed, let connection else {
                    continuation.resume(throwing: DVRIPError.closed)
                    return
                }
                nextWaiterID += 1
                let id = nextWaiterID
                rawWaiters.append((id, 1561, continuation))
                connection.send(content: frame(code: 1560, body: body), completion: .contentProcessed { _ in })
                queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                    guard let self, let index = rawWaiters.firstIndex(where: { $0.id == id }) else { return }
                    rawWaiters.remove(at: index).continuation.resume(throwing: DVRIPError.timeout)
                }
            }
        }
        // Começa com FF D8 (JPEG); se vier JSON, é um código de erro.
        guard data.count > 2, data[data.startIndex] == 0xFF, data[data.startIndex + 1] == 0xD8 else {
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let ret = json["Ret"] as? Int {
                throw DVRIPError.device(ret)
            }
            throw DVRIPError.invalidResponse
        }
        return data
    }

    // MARK: - Envio e recepção

    /// SessionID do login, usado também pela conexão de mídia da reprodução (Claim).
    var sessionValue: UInt32 { queue.sync { sessionID } }

    var sessionString: String { String(format: "0x%08X", sessionValue) }

    /// `timeout` maior só para comandos lentos, como a busca de câmeras pelo NVR.
    private func send(code: UInt16, json: [String: Any], timeout: Double = 8) async throws -> [String: Any] {
        let body = try JSONSerialization.data(withJSONObject: json)
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard !closed, let connection else {
                    continuation.resume(throwing: DVRIPError.closed)
                    return
                }
                nextWaiterID += 1
                let id = nextWaiterID
                waiters.append((id, code + 1, continuation))
                connection.send(content: frame(code: code, body: body), completion: .contentProcessed { _ in })
                queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                    guard let self, waiters.contains(where: { $0.id == id }) else { return }
                    shutdown(.timeout)
                }
            }
        }
    }

    private func frame(code: UInt16, body: Data) -> Data {
        let data = Self.makeFrame(session: sessionID, sequence: sequence, code: code, body: body)
        sequence &+= 1
        return data
    }

    static func makeFrame(session: UInt32, sequence: UInt32, code: UInt16, body: Data) -> Data {
        var data = Data([0xFF, 0x00, 0x00, 0x00])
        appendLE(&data, session)
        appendLE(&data, sequence)
        data.append(contentsOf: [0x00, 0x00])
        appendLE(&data, code)
        appendLE(&data, UInt32(body.count + 2))
        data.append(body)
        data.append(contentsOf: [0x0A, 0x00])
        return data
    }

    private static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, !closed else { return }
            if let data, !data.isEmpty {
                buffer.append(contentsOf: data)
                parseBuffer()
            }
            if let error { return shutdown(.connection(error.localizedDescription)) }
            if isComplete { return shutdown(.closed) }
            receive()
        }
    }

    private func parseBuffer() {
        while buffer.count >= 20 {
            guard buffer[0] == 0xFF else {
                buffer.removeFirst()
                continue
            }
            let code = UInt16(buffer[14]) | UInt16(buffer[15]) << 8
            let length = Int(buffer[16]) | Int(buffer[17]) << 8 | Int(buffer[18]) << 16 | Int(buffer[19]) << 24
            guard buffer.count >= 20 + length else { return }
            var body = Array(buffer[20 ..< 20 + length])
            buffer.removeFirst(20 + length)

            if let index = rawWaiters.firstIndex(where: { $0.code == code }) {
                rawWaiters.remove(at: index).continuation.resume(returning: Data(body))
                continue
            }

            while let last = body.last, last == 0x00 || last == 0x0A { body.removeLast() }
            guard let index = waiters.firstIndex(where: { $0.code == code }) else {
                if let json = Self.decodeJSON(body) {
                    onPush?(code, json)
                }
                continue
            }
            let waiter = waiters.remove(at: index)
            if let json = Self.decodeJSON(body) {
                waiter.continuation.resume(returning: json)
            } else {
                waiter.continuation.resume(throwing: DVRIPError.invalidResponse)
            }
        }
    }

    /// JSON das respostas, tolerante: nomes de redes Wi-Fi e títulos às vezes vêm com bytes que não são
    /// UTF-8 válido (Latin-1, GBK) ou com caracteres de controle soltos, e o JSONSerialization recusa a
    /// resposta inteira. Tenta como veio, depois com os bytes inválidos trocados e os controles removidos.
    static func decodeJSON(_ body: [UInt8]) -> [String: Any]? {
        if let json = try? JSONSerialization.jsonObject(with: Data(body)) as? [String: Any] { return json }
        let cleaned = body.map { $0 < 0x20 ? 0x20 : $0 }
        let lossy = String(decoding: cleaned, as: UTF8.self)
        if let data = lossy.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return json }
        if let latin = String(bytes: cleaned, encoding: .isoLatin1), let data = latin.data(using: .utf8) {
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        return nil
    }

    private func startKeepAlive(every seconds: Int) {
        keepAlive?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .seconds(seconds), repeating: .seconds(seconds))
        timer.setEventHandler { [weak self] in
            guard let self, !closed else { return }
            let session = String(format: "0x%08X", sessionID)
            Task { _ = try? await self.send(code: 1006, json: ["Name": "KeepAlive", "SessionID": session]) }
        }
        timer.resume()
        keepAlive = timer
    }

    private func shutdown(_ error: DVRIPError) {
        guard !closed else { return }
        closed = true
        keepAlive?.cancel()
        keepAlive = nil
        connectContinuation?.resume(throwing: error)
        connectContinuation = nil
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.continuation.resume(throwing: error) }
        let raw = rawWaiters
        rawWaiters.removeAll()
        raw.forEach { $0.continuation.resume(throwing: error) }
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
    }

    // MARK: - Hash de senha

    /// Hash de 8 caracteres usado no login DVRIP: MD5 da senha, bytes somados aos pares, mapeados em [0-9A-Za-z].
    static func sofiaHash(_ password: String) -> String {
        let digest = Array(Insecure.MD5.hash(data: Data(password.utf8)))
        let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
        return String((0 ..< 8).map { i in alphabet[(Int(digest[2 * i]) + Int(digest[2 * i + 1])) % 62] })
    }
}
