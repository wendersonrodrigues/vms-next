import Foundation

/// Um trecho contínuo de um vídeo, guardado num arquivo com os bytes como chegaram do equipamento.
/// Escrito na fila da rede e lido na principal; a trava interna cuida das duas.
final class CachedSegment: @unchecked Sendable {
    enum State: Equatable { case receiving, stopped, ended, noSpace }

    /// A cada quanto escrito o cache confere os limites.
    private static let noticeEvery = 8 * 1_048_576

    let url: URL
    /// Arquivo do usuário: nada daqui escreve nele nem o apaga.
    let isOriginal: Bool
    private let lock = NSLock()
    private let onGrow: @Sendable (CachedSegment) -> Void
    private let onFinish: @Sendable (CachedSegment) -> Void

    // Tudo abaixo só com a trava.
    private var index = CacheIndex()
    private var current = State.receiving
    private var end: Date?
    private var discarded = false
    /// Uma transmissão está escrevendo aqui (há mais de uma janela).
    private var claimed = false
    /// Aberto só enquanto recebe (ou depois de apagado): o app tem poucas centenas de descritores. -1 = fechado.
    private var file: Int32 = -1
    private var unnoticed = 0
    /// Emenda em andamento: o que chegou da nova transmissão e ainda pode ser usado.
    private var splice: (index: CacheIndex, data: Data, start: Int)?

    /// nil se o arquivo não pôde ser criado.
    init?(url: URL, onGrow: @escaping @Sendable (CachedSegment) -> Void,
          onFinish: @escaping @Sendable (CachedSegment) -> Void)
    {
        let created = open(url.path, O_RDWR | O_CREAT | O_EXCL, 0o600)
        guard created >= 0 else { return nil }
        file = created
        isOriginal = false
        self.url = url
        self.onGrow = onGrow
        self.onFinish = onFinish
    }

    /// Um vídeo original já baixado, inteiro e só para leitura. Lê o arquivo todo: fora da principal.
    /// nil = não abriu ou não tem nenhum quadro-chave. Fica aberto enquanto existir.
    init?(original url: URL, recordingEnd: Date) {
        let opened = open(url.path, O_RDONLY)
        guard opened >= 0 else { return nil }
        guard let found = OriginalFile.index(of: opened) else {
            close(opened)
            return nil
        }
        file = opened
        index = found
        current = .ended
        end = recordingEnd
        isOriginal = true
        self.url = url
        onGrow = { _ in }
        onFinish = { _ in }
    }

    deinit { if file >= 0 { close(file) } }

    var state: State { lock.withLock { current } }
    var size: Int { lock.withLock { index.bytes } }
    /// Primeiro e último quadro-chave.
    var firstTime: Date? { lock.withLock { index.keys.first?.time } }
    var lastTime: Date? { lock.withLock { index.keys.last?.time } }
    var hasAudio: Bool { lock.withLock { index.hasAudio } }
    /// Fim da gravação quando o trecho terminou de chegar.
    var recordingEnd: Date? { lock.withLock { current == .ended ? end : nil } }

    func offset(at time: Date) -> Int? { lock.withLock { index.offset(at: time) } }

    /// Os bytes do quadro-chave anterior ao momento (ou do primeiro), com o cabeçalho.
    func keyframe(at time: Date) -> Data? {
        let found = lock.withLock { index.keys.last { $0.time <= time } ?? index.keys.first }
        guard let found else { return nil }
        let data = read(at: found.offset, count: 16 + found.length)
        return data.count == 16 + found.length ? data : nil
    }

    func read(at offset: Int, count: Int) -> Data {
        lock.withLock {
            let n = min(count, index.bytes - offset)
            guard offset >= 0, n > 0, openFile() else { return Data() }
            defer { closeIfIdle() }
            var data = Data(count: n)
            let got = data.withUnsafeMutableBytes { pread(file, $0.baseAddress, n, off_t(offset)) }
            return got == n ? data : data.prefix(max(got, 0))
        }
    }

    /// Reserva o trecho para uma transmissão; false = outra já escreve nele. `finish` solta.
    func claim() -> Bool {
        lock.withLock {
            guard !claimed, !isOriginal else { return false }
            claimed = true
            return true
        }
    }

    func append(_ data: Data) {
        let grew = lock.withLock { current == .receiving && write(data) }
        if grew { onGrow(self) }
    }

    func finish(_ state: State, recordingEnd: Date) {
        let changed = lock.withLock {
            // Uma emenda que não chegou ao fim recomeça do zero na próxima.
            splice = nil
            claimed = false
            guard current == .receiving, state != .receiving else { return false }
            current = state
            end = recordingEnd
            closeIfIdle()
            return true
        }
        if changed { onFinish(self) }
    }

    /// Continua do último quadro-chave: acha-o pela data e pelo tamanho e joga fora o que vier antes.
    /// true = já emendou ou ainda procura; false = passou dele sem achar.
    func resume(with data: Data) -> Bool {
        var grew = false
        let found: Bool = lock.withLock {
            guard !isOriginal, !discarded, current != .noSpace else { return false }
            if current == .receiving {
                grew = write(data)
                return true
            }
            guard let target = index.keys.last else { return false }
            var search = splice ?? (CacheIndex(), Data(), 0)
            splice = nil
            let known = search.index.keys.count
            search.index.scan(data)
            search.data.append(data)
            for key in search.index.keys.dropFirst(known) {
                if key.time == target.time, key.length == target.length {
                    guard openFile() else { return false }
                    ftruncate(file, off_t(target.offset))
                    index.truncate(at: target.offset)
                    current = .receiving
                    end = nil
                    grew = write(Data(search.data.dropFirst(key.offset - search.start)))
                    return true
                }
                if key.time > target.time {
                    current = .stopped
                    return false
                }
            }
            // Só fica o que ainda pode ser um quadro-chave: a transmissão pode vir desde o começo do arquivo.
            let done = search.index.frontier - search.start
            if done > 0 {
                search.data = Data(search.data.dropFirst(done))
                search.start += done
            }
            splice = search
            return true
        }
        if grew { onGrow(self) }
        return found
    }

    /// Faltou espaço: para de guardar, e o que já chegou continua legível.
    func stopForSpace() {
        lock.withLock {
            if current == .receiving { current = .noSpace }
            closeIfIdle()
        }
    }

    /// Um download pedido outra vez depois de faltar espaço: volta a aceitar a continuação.
    func reopen() {
        lock.withLock { if current == .noSpace, !discarded { current = .stopped } }
    }

    /// Apaga o arquivo do disco. Quem já está com o trecho aberto continua lendo.
    func discard() {
        guard !isOriginal else { return }
        lock.withLock {
            // Sem o nome, só o descritor aberto ainda alcança os bytes.
            _ = openFile()
            discarded = true
            splice = nil
            // Escrever num arquivo apagado gastaria disco sem ninguém contar.
            if current == .receiving { current = .noSpace }
            unlink(url.path)
        }
    }

    /// Com a trava.
    private func openFile() -> Bool {
        if file < 0 { file = open(url.path, O_RDWR) }
        return file >= 0
    }

    /// Com a trava.
    private func closeIfIdle() {
        guard file >= 0, current != .receiving, !discarded, !isOriginal else { return }
        close(file)
        file = -1
    }

    /// Com a trava. true = já dá para avisar o cache.
    private func write(_ data: Data) -> Bool {
        let base = index.bytes
        let complete = openFile() && data.withUnsafeBytes { raw in
            var done = 0
            while done < raw.count {
                let n = pwrite(file, raw.baseAddress! + done, raw.count - done, off_t(base + done))
                if n < 0, errno == EINTR { continue }
                if n <= 0 { return false }
                done += n
            }
            return true
        }
        guard complete else {
            ftruncate(file, off_t(base))
            current = .noSpace
            closeIfIdle()
            return false
        }
        index.scan(data)
        unnoticed += data.count
        guard unnoticed >= Self.noticeEvery else { return false }
        unnoticed = 0
        return true
    }
}

/// Os vídeos assistidos, guardados até a próxima abertura do app, para não buscar de novo no equipamento.
/// Um vídeo pode ter vários trechos separados.
@MainActor
final class PlaybackCache: ObservableObject {
    static let shared = PlaybackCache(
        folder: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VMSNext/sessao", isDirectory: true),
        limitMB: { AppPreferences.shared.playbackCacheGB * 1024 },
        // URL nova a cada leitura: a mesma guarda o valor lido antes.
        freeMB: {
            DiskSpace.freeMB(at: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0])
        },
        reserveMB: { AppPreferences.shared.recordReserveMB })

    private struct Video {
        var segments: [CachedSegment] = []
        /// Ordem do último uso.
        var used = 0
    }

    @Published private(set) var usedMB = 0

    private let folder: URL
    private let limitMB: () -> Int
    private let freeMB: () -> Int
    private let reserveMB: () -> Int
    private var videos: [String: Video] = [:]
    private var pinned: String?
    private var uses = 0

    init(folder: URL, limitMB: @escaping () -> Int, freeMB: @escaping () -> Int, reserveMB: @escaping () -> Int) {
        self.folder = folder
        self.limitMB = limitMB
        self.freeMB = freeMB
        self.reserveMB = reserveMB
    }

    /// A mesma dos baixados: câmera, início e stream.
    static func key(_ recording: Recording, _ camera: Camera) -> String {
        DownloadedRecordings.key(camera.id, recording.begin, stream: recording.stream, photo: recording.isPhoto)
    }

    /// Trecho que tem o momento pedido; se mais de um serve, o que vai mais longe.
    func segment(_ key: String, covering time: Date) -> CachedSegment? {
        touch(key)
        return peek(key, covering: time)
    }

    /// O mesmo que `segment`, sem contar como uso (o mouse passando não muda a ordem de descarte).
    func peek(_ key: String, covering time: Date) -> CachedSegment? {
        videos[key]?.segments.filter { segment in
            // O arquivo começa um pouco depois do horário do nome.
            guard let first = segment.firstTime, let reach = reach(segment) else { return false }
            return time >= first.addingTimeInterval(-2) && time <= reach
        }.max { reach($0)! < reach($1)! }
    }

    /// Um só trecho, do início ao fim da gravação como ela está agora.
    func complete(_ key: String, recording: Recording) -> CachedSegment? {
        touch(key)
        return videos[key]?.segments.first { segment in
            guard let first = segment.firstTime, let end = segment.recordingEnd else { return false }
            return first <= recording.begin.addingTimeInterval(15) && recording.end.timeIntervalSince(end) <= 2
        }
    }

    /// Trecho novo, para receber do equipamento; nil = sem espaço.
    func begin(_ key: String) -> CachedSegment? {
        guard makeRoom(keeping: key) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(UUID().uuidString).xm")
        guard let segment = CachedSegment(
            url: url,
            onGrow: { [weak self] segment in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.grew(segment, of: key) } }
            },
            onFinish: { [weak self] _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.finished(key) } }
            })
        else { return nil }
        videos[key, default: Video()].segments.append(segment)
        touch(key)
        return segment
    }

    /// O vídeo que está tocando nunca é apagado.
    func pin(_ key: String?) {
        pinned = key
        if let key { touch(key) }
    }

    /// Apaga o que sobrou da abertura anterior. A pasta muda de nome antes, para não disputar com o primeiro vídeo.
    func clearOnLaunch() {
        for key in Array(videos.keys) { drop(key) }
        let files = FileManager.default
        let parent = folder.deletingLastPathComponent()
        let prefix = folder.lastPathComponent + "-"
        try? files.moveItem(at: folder, to: parent.appendingPathComponent(prefix + UUID().uuidString))
        let old = ((try? files.contentsOfDirectory(atPath: parent.path)) ?? [])
            .filter { $0.hasPrefix(prefix) }
            .map { parent.appendingPathComponent($0) }
        DispatchQueue.global(qos: .utility).async {
            for url in old { try? FileManager.default.removeItem(at: url) }
        }
        refresh()
    }

    /// Apaga tudo, menos o que está tocando.
    func clearNow() {
        for key in Array(videos.keys) where key != pinned { drop(key) }
        refresh()
    }

    /// Volta para dentro do limite (quando ele diminui nas Preferências).
    func trim() {
        _ = makeRoom(keeping: nil)
        refresh()
    }

    /// Atualiza o "em uso" com o que chegou desde o último aviso.
    func refresh() {
        let megabytes = (totalBytes + 1_048_575) / 1_048_576
        if megabytes != usedMB { usedMB = megabytes }
    }

    private var totalBytes: Int {
        videos.values.reduce(0) { $0 + $1.segments.reduce(0) { $0 + $1.size } }
    }

    private var isShort: Bool {
        if totalBytes > limitMB() * 1_048_576 { return true }
        // Zero quer dizer que não deu para ler o disco; se ele encheu mesmo, a escrita falha.
        let free = freeMB()
        return free > 0 && free < reserveMB()
    }

    /// Apaga os vídeos usados há mais tempo até caber. false = não há mais o que apagar.
    private func makeRoom(keeping key: String?) -> Bool {
        while isShort {
            let oldest = videos.filter { $0.key != pinned && $0.key != key }.min { $0.value.used < $1.value.used }
            guard let oldest else { return false }
            drop(oldest.key)
        }
        return true
    }

    private func grew(_ segment: CachedSegment, of key: String) {
        guard videos[key]?.segments.contains(where: { $0 === segment }) == true else { return }
        dropContained(key)
        if !makeRoom(keeping: key) { segment.stopForSpace() }
        refresh()
    }

    private func finished(_ key: String) {
        dropContained(key)
        refresh()
    }

    /// Quando um trecho passa a conter outro inteiro, o menor é apagado. Os que ficaram vazios também.
    private func dropContained(_ key: String) {
        guard var list = videos[key]?.segments else { return }
        while let i = list.firstIndex(where: { segment in
            segment.state != .receiving
                && (segment.firstTime == nil || list.contains { $0 !== segment && contains($0, segment) })
        }) {
            list.remove(at: i).discard()
        }
        videos[key]?.segments = list
        if list.isEmpty { videos[key] = nil }
    }

    private func contains(_ outer: CachedSegment, _ inner: CachedSegment) -> Bool {
        guard let a = outer.firstTime, let b = inner.firstTime, let x = reach(outer), let y = reach(inner) else { return false }
        return a <= b && x >= y
    }

    /// Até que momento o trecho vai: o último quadro-chave, ou o fim da gravação se ele terminou.
    private func reach(_ segment: CachedSegment) -> Date? {
        guard let last = segment.lastTime else { return nil }
        return max(last, segment.recordingEnd ?? last)
    }

    private func touch(_ key: String) {
        uses += 1
        videos[key]?.used = uses
    }

    private func drop(_ key: String) {
        videos.removeValue(forKey: key)?.segments.forEach { $0.discard() }
    }
}
