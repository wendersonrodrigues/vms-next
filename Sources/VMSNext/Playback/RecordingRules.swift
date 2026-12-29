import Foundation

/// Regras puras da tela de Gravações (com teste): o que aparece, para onde vão anterior e próximo,
/// qual trecho um clique toca e o horário digitado.
struct RecordingFilter: Equatable {
    /// Tipo que anterior e próximo seguem; nil = o do vídeo tocando.
    var kind: Recording.Kind?
    /// Só o que já está no Mac.
    var onlyDownloaded = false

    /// Faixas e lista: o tipo não esconde nada. `downloaded` são nomes de arquivo.
    func visible(_ list: [Recording], downloaded: Set<String>) -> [Recording] {
        onlyDownloaded ? list.filter { downloaded.contains($0.fileName) } : list
    }

    /// Por onde anterior e próximo andam: o tipo escolhido ou o que está tocando (sem nenhum, todos).
    /// Fotos entram de todos os tipos.
    func playable(_ list: [Recording], playing: Recording.Kind?, downloaded: Set<String>) -> [Recording] {
        let shown = visible(list, downloaded: downloaded)
        guard let type = kind ?? playing else { return shown }
        return shown.filter { $0.isPhoto || $0.kind == type }
    }
}

/// O que acontece quando um trecho chega ao fim.
enum Following: Equatable {
    /// Segue sozinho, a partir do momento.
    case play(Recording, from: Date)
    /// Há um vão: só oferece o próximo.
    case offer(Recording)
    case none
}

/// De onde o vídeo sai.
enum PlaybackSource: Equatable {
    case file(URL), cache, device

    /// O MP4 salvo só serve inteiro: pelo menos 90% do esperado ou faltando até 15 s.
    /// `savedSeconds` nil = não abriu.
    static func choose(saved: URL?, isPartial: Bool, savedSeconds: TimeInterval?, expected: TimeInterval,
                       cached: Bool) -> PlaybackSource {
        if let saved, !isPartial, let seconds = savedSeconds, seconds > 0,
           seconds >= expected * 0.9 || seconds >= expected - 15 {
            return .file(saved)
        }
        return cached ? .cache : .device
    }
}

enum RecordingSequence {
    /// Trecho ao lado, na ordem de início (no empate, pelo nome: há fotos no mesmo segundo).
    /// Se o atual não está na lista, vale o início dele; sem atual, o horário; sem os dois, a ponta da lista.
    /// O início do trecho manda, não o relógio: logo depois de um salto o relógio ainda está vazio ou atrasado.
    static func neighbor(of current: Recording?, at time: Date?, in list: [Recording], forward: Bool) -> Recording? {
        let sorted = list.sorted { ($0.begin, $0.fileName) < ($1.begin, $1.fileName) }
        if let current, let index = sorted.firstIndex(where: { $0.id == current.id }) {
            let next = forward ? index + 1 : index - 1
            return sorted.indices.contains(next) ? sorted[next] : nil
        }
        guard let reference = current?.begin ?? time else { return forward ? sorted.first : sorted.last }
        return forward ? sorted.first { $0.begin > reference } : sorted.last { $0.begin < reference }
    }

    /// O que vem quando o trecho atual acaba. `kind`: tipo ligado no nome da faixa (nil = nenhum).
    /// `list` já vem filtrada por "só baixados". O atual nunca é comparado pelo nome, que muda enquanto
    /// a gravação cresce.
    static func following(_ current: Recording, in list: [Recording], only kind: Recording.Kind?) -> Following {
        let videos = list.filter { !$0.isPhoto }
        // Sobra de até 2 s não vale a pena tocar.
        let limit = current.end.addingTimeInterval(2)
        // Ordem: início, mesmo tipo, prioridade do tipo e, no empate, o que termina mais tarde.
        let order: [Recording.Kind] = [.alarm, .motion, .manual, .regular, .other]
        func preference(_ item: Recording) -> (Int, Int) { (item.kind == current.kind ? 0 : 1, rank(item, order)) }
        func earlier(_ a: Recording, _ b: Recording) -> Bool {
            (second(a.begin), preference(a).0, preference(a).1, b.end) < (second(b.begin), preference(b).0, preference(b).1, a.end)
        }

        if let kind {
            let ofKind = videos.filter { $0.kind == kind }
            // O próprio trecho voltou maior da busca: termina de vê-lo antes de pular.
            if current.kind == kind,
               let grown = ofKind.filter({ second($0.begin) == second(current.begin) && $0.stream == current.stream && $0.end > limit })
                   .max(by: { $0.end < $1.end }) {
                return .play(grown, from: current.end)
            }
            guard let next = ofKind.filter({ second($0.begin) > second(current.begin) }).min(by: earlier) else {
                return Following.none
            }
            return .play(next, from: next.begin)
        }

        let covering = videos.filter { $0.begin <= limit && $0.end > limit }
        if let next = covering.min(by: {
            (preference($0).0, preference($0).1, second($0.begin), $1.end)
                < (preference($1).0, preference($1).1, second($1.begin), $0.end)
        }) {
            return .play(next, from: max(next.begin, current.end))
        }
        if let next = videos.filter({ $0.begin > limit }).min(by: earlier) { return .offer(next) }
        return Following.none
    }

    /// Lista do equipamento mais os do Mac que ele não tem, por ordem de início.
    /// Igual = mesmo início, stream e foto ou vídeo; vale o do equipamento.
    static func merged(_ device: [Recording], saved: [Recording]) -> [Recording] {
        func key(_ item: Recording) -> String { "\(second(item.begin))|\(item.stream)|\(item.isPhoto)" }
        var known = Set(device.map(key))
        let extra = saved.filter { known.insert(key($0)).inserted }
        return (device + extra).sorted { ($0.begin, $0.fileName) < ($1.begin, $1.fileName) }
    }

    /// Início em segundos inteiros, como a chave das tags.
    static func second(_ date: Date) -> Int { Int(date.timeIntervalSince1970.rounded()) }

    /// Trecho de um clique na linha do tempo. Numa faixa, o daquele tipo, com folga 3 vezes maior (~24 px) para
    /// acertar trechos curtos. Fora das faixas (ou na linha única do NVR), o que tem o momento; num vão, o próximo.
    static func recording(at date: Date, in list: [Recording], preferring kind: Recording.Kind?,
                          tolerance: TimeInterval) -> Recording? {
        if let kind {
            let ofKind = list.filter { $0.kind == kind }
            let slack = tolerance * 3
            let match = ofKind.first { $0.begin <= date && date <= $0.end }
                ?? ofKind.filter { $0.begin.addingTimeInterval(-slack) <= date && date <= $0.end.addingTimeInterval(slack) }
                    .min { distance($0, to: date) < distance($1, to: date) }
            if let match { return match }
        }
        // Na linha única, o evento (alarme, movimento) vem antes da contínua quando os dois cobrem o momento.
        let order: [Recording.Kind] = [.alarm, .motion, .manual, .regular, .other]
        let near = list.filter { $0.begin.addingTimeInterval(-tolerance) <= date && date <= $0.end.addingTimeInterval(tolerance) }
        return near.filter { $0.begin <= date && date <= $0.end }.min { rank($0, order) < rank($1, order) }
            ?? near.min { distance($0, to: date) < distance($1, to: date) }
            ?? list.filter { $0.begin > date }.min { $0.begin < $1.begin }
    }

    /// Onde o trecho clicado começa a tocar: no momento clicado. Com a folga, o clique pode cair depois do fim: aí
    /// toca o último minuto (um trecho curto, inteiro), e não o último segundo, que o equipamento nem envia.
    static func start(of recording: Recording, at date: Date) -> Date {
        let latest = recording.end.addingTimeInterval(date > recording.end ? -60 : -1)
        return max(min(date, latest), recording.begin)
    }

    /// Posição do tipo numa ordem de preferência.
    static func rank(_ recording: Recording, _ order: [Recording.Kind]) -> Int { order.firstIndex(of: recording.kind) ?? 9 }

    /// Segundos entre o momento e a ponta mais próxima de um trecho que não o contém.
    static func distance(_ recording: Recording, to date: Date) -> TimeInterval {
        date < recording.begin ? recording.begin.timeIntervalSince(date) : date.timeIntervalSince(recording.end)
    }
}

/// Horário digitado: "14:32", "14h32", "1432", "14:32:08"…
enum TimeEntry {
    /// Segundos desde a meia-noite, ou nil se não der para entender.
    static func parse(_ text: String) -> TimeInterval? {
        var parts = [""]
        var separators: [Character] = []
        for character in text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            if character.isASCII && character.isNumber {
                parts[parts.count - 1].append(character)
            } else if ":hms. ".contains(character), parts.last?.isEmpty == false {
                separators.append(character)
                parts.append("")
            } else {
                return nil
            }
        }
        if parts.last?.isEmpty == true {
            // No fim só vale a unidade da última parte: "14h", "14h32m", "14h32m08s".
            parts.removeLast()
            let units: [Character] = ["h", "m", "s"]
            guard (1 ... units.count).contains(parts.count), separators.last == units[parts.count - 1] else { return nil }
        }
        if separators.isEmpty {
            // Só números: 1 ou 2 = hora; 3 ou 4 = hora e minuto; 5 ou 6 = com segundos.
            let digits = parts[0]
            guard (1 ... 6).contains(digits.count) else { return nil }
            let hourDigits = digits.count % 2 == 0 ? 2 : 1
            parts = [String(digits.prefix(hourDigits))]
            var rest = digits.dropFirst(hourDigits)
            while !rest.isEmpty {
                parts.append(String(rest.prefix(2)))
                rest = rest.dropFirst(2)
            }
        }
        guard parts.count <= 3, parts.allSatisfy({ (1 ... 2).contains($0.count) }) else { return nil }
        let values = parts.compactMap { Int($0) }
        guard values.count == parts.count, values[0] <= 23, values.dropFirst().allSatisfy({ $0 <= 59 }) else { return nil }
        return zip(values, [3600, 60, 1]).reduce(0) { $0 + TimeInterval($1.0 * $1.1) }
    }
}
