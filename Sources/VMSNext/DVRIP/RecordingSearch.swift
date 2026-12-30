import Foundation

/// Um arquivo de gravação no NVR/cartão, retornado por OPFileQuery.
struct Recording: Identifiable, Hashable {
    enum Kind: String {
        case regular = "R", motion = "M", alarm = "A", manual = "H", other = ""

        var label: String {
            switch self {
            case .regular: return String(localized: "Contínua")
            case .motion: return String(localized: "Movimento")
            case .alarm: return String(localized: "Alarme")
            case .manual: return String(localized: "Manual")
            case .other: return String(localized: "Gravação")
            }
        }
    }

    /// O mesmo arquivo pode existir no stream principal e no extra: os dois entram no id.
    var id: String { stream == 0 ? fileName : "\(fileName)|\(stream)" }
    let fileName: String
    let begin: Date
    let end: Date
    let sizeKB: Int
    let channel: Int
    /// 0 = principal (Main), 1 = extra (Extra), como o "StreamType" do OPFileQuery.
    var stream: Int
    /// Foto (Type "jpg" no OPFileQuery) em vez de vídeo.
    let isPhoto: Bool
    let kind: Kind

    /// `kind` e `isPhoto` saem do nome uma vez só: a tela os consulta milhares de vezes por desenho.
    init(fileName: String, begin: Date, end: Date, sizeKB: Int, channel: Int, stream: Int = 0) {
        self.fileName = fileName
        self.begin = begin
        self.end = end
        self.sizeKB = sizeKB
        self.channel = channel
        self.stream = stream
        isPhoto = fileName.lowercased().hasSuffix(".jpg")
        kind = Self.kind(of: fileName)
    }

    /// O tipo vem entre colchetes no nome: ".../00.00.00-00.15.00[R][@a1b][0].h264".
    private static func kind(of fileName: String) -> Kind {
        guard let open = fileName.firstIndex(of: "["),
              let close = fileName[open...].firstIndex(of: "]") else { return .other }
        return Kind(rawValue: String(fileName[fileName.index(after: open) ..< close])) ?? .other
    }
}

enum DeviceTime {
    /// Formato de data/hora do protocolo, no fuso local do equipamento.
    static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func string(_ date: Date) -> String { formatter.string(from: date) }
    static func date(_ text: String) -> Date? { formatter.date(from: text) }
}

extension DVRIPClient {
    /// Resposta de alguns equipamentos quando não há nenhum arquivo no intervalo.
    static let noFilesCode = 119

    /// Lista as gravações de um canal (base 0) em um intervalo. O equipamento devolve no máximo
    /// 64 itens por consulta, então a busca continua a partir do fim do último arquivo.
    func findRecordings(channel: Int, from start: Date, to end: Date, type: String = "h264", stream: Int = 0) async throws -> [Recording] {
        var results: [Recording] = []
        var cursor = start
        for _ in 0 ..< 50 {
            // Na continuação, "nenhum arquivo" é o fim da lista.
            let accepted: Set<Int> = results.isEmpty ? [100, 101] : [100, 101, Self.noFilesCode]
            let response = try await command(code: 1440, name: "OPFileQuery", payload: [
                "BeginTime": DeviceTime.string(cursor),
                "EndTime": DeviceTime.string(end),
                "Channel": channel,
                "DriverTypeMask": "0x0000FFFF",
                "Event": "*",
                "Type": type,
                "StreamType": String(format: "0x%08X", stream),
            ], accepted: accepted) // 101 = nenhum arquivo no intervalo
            let items = response["OPFileQuery"] as? [[String: Any]] ?? []
            let page = items.compactMap { item -> Recording? in
                guard let name = item["FileName"] as? String,
                      let begin = (item["BeginTime"] as? String).flatMap(DeviceTime.date),
                      let finish = (item["EndTime"] as? String).flatMap(DeviceTime.date) else { return nil }
                return Recording(fileName: name, begin: begin, end: finish,
                                 sizeKB: ConfigValue.int(item["FileLength"]) ?? 0, channel: channel, stream: stream)
            }
            let known = Set(results.map(\.fileName))
            let fresh = page.filter { !known.contains($0.fileName) }
            results += fresh
            guard items.count >= 64, let last = page.map(\.end).max(), last > cursor, !fresh.isEmpty else { break }
            cursor = last.addingTimeInterval(1)
        }
        return results.sorted { $0.begin < $1.begin }
    }
}
