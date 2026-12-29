import Foundation
import Network

/// Uma conexão que fecha no meio parece um fim: só a mensagem de fim, ou o vídeo quase no final, garante que veio tudo.
enum StreamEnd {
    static func isWhole(clean: Bool, lastKey: Date?, recordingEnd: Date) -> Bool {
        clean || lastKey.map { recordingEnd.timeIntervalSince($0) <= 15 } == true
    }
}

/// O equipamento às vezes começa a transmissão nova com o resto do vídeo anterior: o começo de um quadro-chave cujo
/// cabeçalho promete um tamanho que engole os quadros certos. Joga fora tudo até o primeiro quadro-chave com hora
/// desta gravação; dali em diante, passa sem tocar.
struct StreamHead {
    /// Depois disso desiste: datas estranhas não podem impedir de assistir.
    private static let giveUp = 4 * 1_048_576
    private static let header = 16

    private let window: ClosedRange<Date>
    /// Fim do que já veio, onde pode estar um cabeçalho partido.
    private var pending: [UInt8] = []
    private var dropped = 0
    private var passing = false

    init(_ recording: Recording) {
        window = recording.begin.addingTimeInterval(-15) ... max(recording.end, recording.begin).addingTimeInterval(15)
    }

    /// O que sobra do pedaço; vazio enquanto procura.
    mutating func filter(_ data: Data) -> Data {
        guard !passing else { return data }
        var bytes = pending
        bytes.append(contentsOf: data)
        // Byte a byte: o tamanho de um quadro errado não serve para pular.
        var i = 0
        while i + Self.header <= bytes.count {
            if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1, bytes[i + 3] == 0xFC {
                let packed = (0 ..< 4).reduce(UInt32(0)) { $0 | UInt32(bytes[i + 8 + $1]) << (8 * $1) }
                if let time = XMMediaParser.decodeTime(packed), window.contains(time) {
                    passing = true
                    pending = []
                    return Data(bytes[i...])
                }
            }
            i += 1
        }
        let kept = bytes.suffix(Self.header - 1)
        dropped += bytes.count - kept.count
        if dropped >= Self.giveUp {
            passing = true
            pending = []
            return Data(kept)
        }
        pending = Array(kept)
        return Data()
    }
}

/// Segunda conexão TCP que recebe vídeo: é "reivindicada" (Claim) com o SessionID da sessão principal,
/// e o vídeo chega em mensagens de dados. Uma mensagem vazia marca o fim (reprodução).
final class DVRIPMediaConnection: @unchecked Sendable {
    /// Códigos de cada tipo de transmissão.
    struct Kind {
        let name: String
        let claimCode: UInt16
        let dataCode: UInt16

        /// Ao vivo: Claim 1413 (resposta 1414), dados 1412.
        static let monitor = Kind(name: "OPMonitor", claimCode: 1413, dataCode: 1412)
        /// Reprodução/download: Claim 1424 (resposta 1425), dados 1426.
        static let playback = Kind(name: "OPPlayBack", claimCode: 1424, dataCode: 1426)
        /// Conversa: Claim 1434 (resposta 1435); o áudio da câmera chega em 1433 e o do Mac vai em 1432
        /// (TALK_CU_PU_DATA, o mesmo código do H264_DVR_VoiceComSendData do SDK).
        static let talk = Kind(name: "OPTalk", claimCode: 1434, dataCode: 1433)
    }

    var onData: ((Data) -> Void)?
    var onEnd: (() -> Void)?
    var onFailure: ((DVRIPError) -> Void)?

    private let host: String
    private let port: UInt16
    private let kind: Kind
    private let queue = DispatchQueue(label: "vmsnext.dvrip.media")
    private var connection: NWConnection?
    private var buffer: [UInt8] = []
    private var claimContinuation: CheckedContinuation<Void, Error>?
    private var paused = false
    private var receiving = false
    private var finished = false
    private var aborted = false
    /// Chegou a mensagem vazia de fim, e não só a conexão fechada. Lido em `onEnd`.
    private(set) var endedCleanly = false
    private(set) var bytesReceived = 0
    private var session: UInt32 = 0
    private var sequence: UInt32 = 1

    init(host: String, port: Int, kind: Kind = .playback) {
        self.host = host
        self.port = UInt16(clamping: port)
        self.kind = kind
    }

    /// Conecta e envia o Claim; retorna quando o equipamento aceitar.
    func claim(session: UInt32, sessionString: String, parameters: [String: Any]) async throws {
        var payload = parameters
        payload["Action"] = "Claim"
        let body = try JSONSerialization.data(withJSONObject: [
            "Name": kind.name, "SessionID": sessionString, kind.name: payload,
        ])
        let claimCode = kind.claimCode
        queue.sync { self.session = session }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                guard !aborted else { return continuation.resume(throwing: DVRIPError.closed) }
                claimContinuation = continuation
                let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 34567, using: .tcp)
                connection = conn
                conn.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        let frame = DVRIPClient.makeFrame(session: session, sequence: 0, code: claimCode, body: body)
                        conn.send(content: frame, completion: .contentProcessed { _ in })
                        receive()
                    case let .waiting(error), let .failed(error):
                        fail(.connection(error.localizedDescription))
                    default:
                        break
                    }
                }
                conn.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 8) { [weak self] in
                    guard let self, claimContinuation != nil else { return }
                    fail(.timeout)
                }
            }
        }
    }

    /// Envia uma mensagem nesta conexão (o áudio do Mac na conversa).
    func send(code: UInt16, body: Data) {
        queue.async { [self] in
            guard !finished, let connection else { return }
            let frame = DVRIPClient.makeFrame(session: session, sequence: sequence, code: code, body: body)
            sequence &+= 1
            connection.send(content: frame, completion: .contentProcessed { _ in })
        }
    }

    /// Pausa a leitura do socket (o TCP segura o envio do equipamento) até `resume()`.
    func pause() { queue.async { [self] in paused = true } }

    func resume() {
        queue.async { [self] in
            paused = false
            if !receiving { receive() }
        }
    }

    func close() {
        queue.async { [self] in
            finished = true
            connection?.stateUpdateHandler = nil
            connection?.cancel()
            connection = nil
        }
    }

    /// Como `close()`, mas solta quem espera o Claim e roda `completion` na fila da conexão, depois do último dado.
    func abort(_ completion: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            aborted = true
            finished = true
            connection?.stateUpdateHandler = nil
            connection?.cancel()
            connection = nil
            claimContinuation?.resume(throwing: DVRIPError.closed)
            claimContinuation = nil
            completion()
        }
    }

    private func receive() {
        guard !finished, !paused, let connection else { return }
        receiving = true
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, !finished else { return }
            receiving = false
            if let data, !data.isEmpty {
                buffer.append(contentsOf: data)
                parse()
            }
            if let error { return fail(.connection(error.localizedDescription)) }
            if isComplete { return end() }
            receive()
        }
    }

    private func parse() {
        while buffer.count >= 20, !finished {
            guard buffer[0] == 0xFF else {
                buffer.removeFirst()
                continue
            }
            let code = UInt16(buffer[14]) | UInt16(buffer[15]) << 8
            let length = Int(buffer[16]) | Int(buffer[17]) << 8 | Int(buffer[18]) << 16 | Int(buffer[19]) << 24
            guard buffer.count >= 20 + length else { return }
            let body = Data(buffer[20 ..< 20 + length])
            buffer.removeFirst(20 + length)

            switch code {
            case kind.claimCode + 1: // resposta do Claim
                var json = [UInt8](body)
                while let last = json.last, last == 0 || last == 0x0A { json.removeLast() }
                let ret = (try? JSONSerialization.jsonObject(with: Data(json)) as? [String: Any])?["Ret"] as? Int ?? 0
                if ret == 100 {
                    claimContinuation?.resume()
                    claimContinuation = nil
                } else {
                    fail(.device(ret))
                }
            case kind.dataCode:
                if length == 0 {
                    endedCleanly = true
                    return end()
                }
                bytesReceived += length
                onData?(body)
            default:
                break
            }
        }
    }

    private func end() {
        guard !finished else { return }
        finished = true
        connection?.cancel()
        onEnd?()
    }

    private func fail(_ error: DVRIPError) {
        guard !finished else { return }
        finished = true
        connection?.cancel()
        if let continuation = claimContinuation {
            claimContinuation = nil
            continuation.resume(throwing: error)
        } else {
            onFailure?(error)
        }
    }
}
