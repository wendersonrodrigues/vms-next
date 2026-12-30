import Foundation
import Network

/// Por que um download parou, e se vale tentar de novo sozinho.
enum DownloadFailure: Equatable {
    case connection(String), stalled, cut
    case password, noPassword, refused(String), disk(String)

    init(_ error: Error) {
        let text = error.localizedDescription
        switch error {
        case let failure as DVRIPError:
            switch failure {
            case .connection, .timeout: self = .connection(text)
            case .closed: self = .cut
            case .authFailed: self = .password
            case .noPassword: self = .noPassword
            case .unsupported, .device, .invalidResponse: self = .refused(text)
            }
        case is NWError:
            self = .connection(text)
        // Só os códigos de rede: disco cheio e falta de permissão também chegam como erro POSIX.
        case let failure as NSError where failure.domain == NSPOSIXErrorDomain
            && Self.networkCodes.contains(Int32(failure.code)):
            self = .connection(text)
        default:
            self = .disk(text)
        }
    }

    private static let networkCodes: Set<Int32> = [EPIPE, EADDRNOTAVAIL, ENETDOWN, ENETUNREACH, ENETRESET, ECONNABORTED,
                                                   ECONNRESET, ENOBUFS, ENOTCONN, ETIMEDOUT, ECONNREFUSED,
                                                   EHOSTDOWN, EHOSTUNREACH]

    /// Só queda ou recusa de conexão: senha recusada nunca é repetida sozinha.
    var retries: Bool {
        switch self {
        case .connection, .stalled, .cut: return true
        case .password, .noPassword, .refused, .disk: return false
        }
    }

    var text: String {
        switch self {
        case let .connection(text), let .refused(text), let .disk(text): return text
        case .stalled: return String(localized: "O equipamento parou de enviar.")
        case .cut: return String(localized: "A conexão caiu antes do fim.")
        case .password: return String(localized: "Usuário ou senha incorretos")
        case .noPassword: return String(localized: "Senha da câmera não definida.")
        }
    }
}

/// Esperas entre as tentativas de um download.
struct DownloadRetry {
    static let waits: [TimeInterval] = [5, 15, 30, 60, 120]
    private(set) var attempt = 0

    /// Espera antes da próxima tentativa; nil = desiste.
    mutating func next() -> TimeInterval? {
        guard attempt < Self.waits.count else { return nil }
        defer { attempt += 1 }
        return Self.waits[attempt]
    }

    /// Chegou vídeo novo: a conta recomeça.
    mutating func advanced() {
        attempt = 0
    }
}

/// Velocidade do download, pela média dos últimos segundos. O relógio vem de quem chama.
struct DownloadSpeed {
    private static let window: TimeInterval = 3
    private static let minimum: TimeInterval = 1

    private var start: TimeInterval?
    private var samples: [(time: TimeInterval, bytes: Int)] = []

    mutating func add(bytes: Int, at time: TimeInterval) {
        // O primeiro pedaço só marca o começo: não se sabe quanto tempo ele levou.
        if start == nil { start = time }
        samples.removeAll { $0.time <= time - Self.window }
        samples.append((time, bytes))
    }

    /// Bytes por segundo; nil antes de 1 s.
    func perSecond(at time: TimeInterval) -> Double? {
        guard let start, time - start >= Self.minimum else { return nil }
        let from = max(start, time - Self.window)
        let bytes = samples.reduce(0) { $1.time > from ? $0 + $1.bytes : $0 }
        return Double(bytes) / (time - from)
    }
}

/// Textos da linha de um download.
enum DownloadText {
    /// "43% · 3,2 MB/s · falta 25 s"; só "43%" enquanto não há velocidade.
    static func running(progress: Double, speed: Double?, remainingBytes: Int, locale: Locale = .current) -> String {
        var parts = ["\(percent(progress))%"]
        if let speed {
            parts.append(self.speed(speed, locale: locale))
            if speed > 0, remainingBytes > 0 {
                let left = time(Double(remainingBytes) / speed)
                parts.append(String(localized: "falta \(left)"))
            }
        }
        return parts.joined(separator: " · ")
    }

    static func retrying(progress: Double, seconds: Int, attempt: Int) -> String {
        let total = DownloadRetry.waits.count
        return String(localized: "Caiu em \(percent(progress))%. Tenta de novo em \(seconds) s (\(attempt) de \(total))")
    }

    /// De 10 em 10, para baixo: o VoiceOver não fica repetindo a porcentagem.
    static func step(_ progress: Double) -> Int {
        percent(progress) / 10 * 10
    }

    /// Nunca mostra 100% antes de o arquivo estar pronto. A folga evita que 0,29 vire 28%.
    static func percent(_ progress: Double) -> Int {
        min(max(Int(progress * 100 + 1e-9), 0), 99)
    }

    /// Mesma base dos tamanhos da lista de arquivos (1024).
    static func speed(_ bytes: Double, locale: Locale) -> String {
        let mb = bytes / 1_048_576
        guard mb >= 1 else { return String(format: "%.0f KB/s", locale: locale, bytes / 1024) }
        return String(format: mb >= 10 ? "%.0f MB/s" : "%.1f MB/s", locale: locale, mb)
    }

    /// "25 s", "3 min", "1 h 5 min"; arredonda para cima, para não prometer menos.
    private static func time(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.up))
        if total < 60 { return "\(total) s" }
        let minutes = (total + 59) / 60
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}
