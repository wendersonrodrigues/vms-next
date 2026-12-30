import AppKit
import Foundation

/// Fotos guardadas no cartão/HD (OPFileQuery com Type "jpg"): o arquivo vem pelo mesmo caminho do download
/// de vídeo (OPPlayBack DownloadStart, dados em 1426), na sessão do equipamento, que lembra a senha recusada.
enum RecordingPhoto {
    enum Failure: LocalizedError {
        case noPassword, empty

        var errorDescription: String? {
            switch self {
            case .noPassword: return String(localized: "Senha da câmera não definida.")
            case .empty: return String(localized: "O equipamento não mandou a foto.")
            }
        }
    }

    /// Bytes da foto (JPEG). Os dados podem vir com cabeçalho de mídia na frente: guarda do primeiro FFD8 ao último FFD9.
    /// Só volta com a conexão solta; cancelada, desiste e volta com erro.
    @MainActor
    static func fetch(_ recording: Recording, camera: Camera) async throws -> Data {
        let client: DVRIPClient
        do {
            client = try await DeviceSessions.shared.client(for: camera)
        } catch DVRIPError.noPassword {
            throw Failure.noPassword
        }
        try Task.checkCancellation()

        let media = DVRIPMediaConnection(host: camera.host, port: camera.dvripPort, kind: .playback)
        let collector = Collector()
        media.onData = { collector.append($0) }
        media.onEnd = { collector.finish(nil) }
        media.onFailure = { collector.finish($0) }
        let parameters: [String: Any] = [
            "Parameter": [
                "PlayMode": "ByName", "FileName": recording.fileName, "StreamType": recording.stream,
                "Value": 0, "TransMode": "TCP", "IntelligentPlayBack": 0,
            ] as [String: Any],
            "StartTime": DeviceTime.string(recording.begin),
            "EndTime": DeviceTime.string(recording.end),
        ]
        /// true = o envio foi pedido, e precisa do Stop.
        let request = Task { @MainActor () -> Bool in
            do {
                try await media.claim(session: client.sessionValue, sessionString: client.sessionString, parameters: parameters)
                try Task.checkCancellation()
            } catch {
                collector.finish(error)
                return false
            }
            var start = parameters
            start["Action"] = "DownloadStart"
            do {
                try await client.command(code: 1420, name: "OPPlayBack", payload: start)
                // Alguns equipamentos não mandam a mensagem de fim para fotos: 10 s bastam para um JPEG.
                try? await Task.sleep(for: .seconds(10))
                collector.finish(nil)
            } catch {
                collector.finish(error)
            }
            return true
        }
        let result = await withTaskCancellationHandler {
            await collector.result()
        } onCancel: {
            collector.finish(CancellationError())
        }
        request.cancel()
        media.abort {}
        // A sessão é a de todos: o Stop solta o envio sem fechá-la, e só depois do pedido, no máximo 2 s.
        await RecordingFetch.wait(upTo: .seconds(2)) {
            guard await request.value else { return }
            var stop = parameters
            stop["Action"] = "DownloadStop"
            _ = try? await client.command(code: 1420, name: "OPPlayBack", payload: stop)
        }
        try Task.checkCancellation()
        let data = try result.get()
        guard let jpeg = Self.jpeg(in: data) else { throw Failure.empty }
        return jpeg
    }

    static func jpeg(in data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard let start = bytes.indices.dropLast().first(where: { bytes[$0] == 0xFF && bytes[$0 + 1] == 0xD8 }) else { return nil }
        let end = bytes.indices.dropLast().last(where: { bytes[$0] == 0xFF && bytes[$0 + 1] == 0xD9 }).map { $0 + 2 } ?? bytes.count
        guard end > start else { return nil }
        return Data(bytes[start ..< end])
    }

    /// Junta os bytes e devolve uma vez só (fim da transmissão, falha, tempo esgotado ou desistência).
    private final class Collector: @unchecked Sendable {
        private var continuation: CheckedContinuation<Result<Data, Error>, Never>?
        private var data = Data()
        /// Pode terminar antes de alguém esperar.
        private var ended: Result<Data, Error>?
        private let lock = NSLock()

        func append(_ chunk: Data) { lock.withLock { data.append(chunk) } }

        func finish(_ error: Error?) {
            let waiting: CheckedContinuation<Result<Data, Error>, Never>? = lock.withLock {
                guard ended == nil else { return nil }
                // O que chegou antes de uma falha ainda pode ser a foto inteira.
                ended = if let error, data.isEmpty { .failure(error) } else { .success(data) }
                defer { continuation = nil }
                return continuation
            }
            if let ended { waiting?.resume(returning: ended) }
        }

        func result() async -> Result<Data, Error> {
            await withCheckedContinuation { waiting in
                let ready: Result<Data, Error>? = lock.withLock {
                    if ended == nil { continuation = waiting }
                    return ended
                }
                if let ready { waiting.resume(returning: ready) }
            }
        }
    }
}
