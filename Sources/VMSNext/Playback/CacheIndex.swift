import Foundation

/// Onde começam os quadros-chave dentro dos bytes de um vídeo guardado. Segue os mesmos cabeçalhos do
/// `XMMediaParser`, sem guardar os dados: só o cabeçalho incompleto e quantos bytes faltam pular.
struct CacheIndex {
    /// Bloco FC: posição, data do cabeçalho e tamanho do quadro.
    struct Key: Equatable {
        let offset: Int
        let time: Date
        let length: Int
    }

    private(set) var keys: [Key] = []
    private(set) var bytes = 0
    /// Passou algum bloco de áudio.
    private(set) var hasAudio = false
    private var head: [UInt8] = []
    private var skip = 0
    /// Quadro-chave que ainda não chegou inteiro: só vira chave quando chegar.
    private var pending: Key?

    /// Posição a partir da qual um quadro-chave ainda pode aparecer (o que vem antes já foi decidido).
    var frontier: Int { pending?.offset ?? bytes - head.count }

    mutating func scan(_ data: Data) {
        var i = data.startIndex
        while i < data.endIndex {
            if skip > 0 {
                let n = min(skip, data.endIndex - i)
                i += n
                bytes += n
                skip -= n
                if skip == 0 { commit() }
            } else {
                head.append(data[i])
                i += 1
                bytes += 1
                readHeader()
            }
        }
    }

    /// Último quadro-chave até o momento pedido; nil antes do primeiro.
    func offset(at time: Date) -> Int? {
        keys.last { $0.time <= time }?.offset
    }

    /// Esquece tudo a partir de `offset`, que tem de ser o começo de um bloco.
    mutating func truncate(at offset: Int) {
        keys.removeAll { $0.offset >= offset }
        bytes = offset
        head = []
        skip = 0
        pending = nil
    }

    private mutating func commit() {
        if let pending { keys.append(pending) }
        pending = nil
    }

    private mutating func readHeader() {
        guard head.count >= 8 else { return }
        guard head[0] == 0, head[1] == 0, head[2] == 1, head[3] & 0xF0 == 0xF0 else {
            head.removeFirst()
            return
        }
        switch head[3] {
        case 0xFC, 0xFE:
            guard head.count >= 16 else { return }
            let length = le32(12)
            if head[3] == 0xFC, length > 0, let time = XMMediaParser.decodeTime(UInt32(le32(8))) {
                pending = Key(offset: bytes - head.count, time: time, length: length)
            }
            skip = length
        case 0xFD:
            skip = le32(4)
        case 0xFA, 0xF9:
            skip = Int(head[6]) | Int(head[7]) << 8
            if head[3] == 0xFA, skip > 0 { hasAudio = true }
        default:
            head.removeFirst(4)
            return
        }
        head.removeAll(keepingCapacity: true)
        if skip == 0 { commit() }
    }

    private func le32(_ at: Int) -> Int {
        Int(head[at]) | Int(head[at + 1]) << 8 | Int(head[at + 2]) << 16 | Int(head[at + 3]) << 24
    }
}
