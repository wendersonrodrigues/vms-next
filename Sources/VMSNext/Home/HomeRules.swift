import Foundation

/// Contas e textos da tela Início, sem interface.
enum HomeRules {
    /// Largura da coluna da direita; nil = tela estreita, numa coluna só.
    static func sideWidth(for width: CGFloat) -> CGFloat? {
        width < 940 ? nil : (width < 1166 ? 300 : 320)
    }

    static func greeting(hour: Int) -> String {
        switch hour {
        case 5 ... 11: return String(localized: "Bom dia")
        case 12 ... 17: return String(localized: "Boa tarde")
        default: return String(localized: "Boa noite")
        }
    }

    // MARK: - Alertas

    /// Alertas de hoje: quantos começaram, o mais novo e quantos de cada tipo (só os que aconteceram).
    static func today(_ events: [AlarmEvent], now: Date, calendar: Calendar)
        -> (total: Int, last: AlarmEvent?, byKind: [(AlarmKind, Int)]) {
        guard let day = calendar.dateInterval(of: .day, for: now) else { return (0, nil, []) }
        var total = 0
        var last: AlarmEvent?
        var counts: [AlarmKind: Int] = [:]
        for event in events where event.isStart && event.date >= day.start && event.date < day.end {
            total += 1
            counts[event.kind, default: 0] += 1
            if last.map({ event.date > $0.date }) ?? true { last = event }
        }
        return (total, last, AlarmKind.allCases.compactMap { kind in counts[kind].map { (kind, $0) } })
    }

    /// Os cinco mais novos (a lista já vem do mais novo para o mais antigo).
    static func recent(_ events: [AlarmEvent]) -> [AlarmEvent] {
        Array(events.lazy.filter(\.isStart).prefix(5))
    }

    /// Hora; fora de hoje, também a data.
    static func when(_ date: Date, now: Date, calendar: Calendar) -> String {
        date.formatted(Date.FormatStyle(date: calendar.isDate(date, inSameDayAs: now) ? .omitted : .numeric,
                                        time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
    }

    // MARK: - Câmeras

    /// Os quadros do Início: a câmera dividida entra com os dois dela, na ordem da lista.
    static func tiles(_ cameras: [Camera]) -> [GridTile] {
        cameras.flatMap { camera in (camera.split?.parts ?? [.full]).map { GridTile(camera: camera, part: $0) } }
    }

    /// "6 câmeras e 1 NVR"; a parte que for zero não aparece.
    static func counts(cameras: Int, recorders: Int) -> String {
        let first = cameras == 0 ? nil : (cameras == 1 ? String(localized: "1 câmera") : String(localized: "\(cameras) câmeras"))
        let second = recorders == 0 ? nil : (recorders == 1 ? String(localized: "1 NVR") : String(localized: "\(recorders) NVRs"))
        if let first, let second { return String(localized: "\(first) e \(second)") }
        return first ?? second ?? ""
    }

    static func problemText(_ problem: Thumbnail.Problem) -> String {
        switch problem {
        case .noAnswer: return String(localized: "Sem resposta")
        case .refused: return String(localized: "Senha recusada")
        case .noPassword: return String(localized: "Senha não definida")
        }
    }

    /// "Imagem das 16:48" quando a imagem não é de agora: câmera com problema ou mais de 2 minutos.
    static func imageNote(date: Date?, problem: Thumbnail.Problem?, now: Date, calendar: Calendar) -> String? {
        guard let date, problem != nil || now.timeIntervalSince(date) > 120 else { return nil }
        return String(localized: "Imagem das \(when(date, now: now, calendar: calendar))")
    }

    // MARK: - Equipamentos

    /// Resumo da faixa. `checking`: verificando agora ou ainda sem resultado.
    static func connection(online: Int, total: Int, checking: Bool) -> (title: String, detail: String) {
        if total == 0 { return (String(localized: "Nenhum equipamento"), "") }
        if checking { return (String(localized: "Verificando…"), String(localized: "Consultando os equipamentos")) }
        let count = total == 1 ? String(localized: "\(online) de 1 equipamento respondendo")
            : String(localized: "\(online) de \(total) equipamentos respondendo")
        return online == total ? (String(localized: "Tudo conectado"), count) : (count, String(localized: "Alguns sem conexão"))
    }

    static func deviceStatus(online: Bool?, totalMB: Int, freeMB: Int, error: String?) -> String {
        switch online {
        case .some(true):
            return totalMB > 0 ? String(localized: "Conectado · \(size(freeMB)) livres") : String(localized: "Conectado")
        case .some(false): return error ?? String(localized: "Sem conexão")
        case .none: return String(localized: "Verificando…")
        }
    }

    // MARK: - Armazenamento

    static func size(_ megabytes: Int) -> String {
        megabytes >= 1024 * 1024 ? String(format: "%.1f TB", Double(megabytes) / 1_048_576)
            : megabytes >= 1024 ? String(format: "%.0f GB", Double(megabytes) / 1024) : "\(megabytes) MB"
    }

    private static let full = 0.97

    /// Aviso laranja: o disco vai parar de gravar quando encher (ou já parou), ou está cheio sem se saber o modo.
    static func diskWarns(overwrite: Bool?, used: Double) -> Bool {
        overwrite == false || (overwrite == nil && used > full)
    }

    /// O que acontece quando o disco enche.
    static func diskNote(overwrite: Bool?, used: Double, freeMB: Int) -> String {
        switch overwrite {
        case .some(true):
            return used > full ? String(localized: "Cheio, mas normal: gravação cíclica apaga as gravações mais antigas e continua gravando.")
                : String(localized: "Gravação cíclica: quando encher, apaga as gravações mais antigas.")
        case .some(false):
            return used > full ? String(localized: "Cheio e a gravação PAROU: o equipamento está configurado para parar quando enche.")
                : String(localized: "Para de gravar quando encher (não apaga as antigas).")
        case .none:
            return String(localized: "\(size(freeMB)) livres")
        }
    }
}
