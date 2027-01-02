import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Fotos sendo baixadas (câmera + foto): pedir de novo não baixa em dobro.
struct PhotosInFlight {
    private var keys: Set<String> = []

    /// Reserva e devolve só as que ainda não estavam sendo baixadas.
    mutating func reserve(_ recordings: [Recording], camera: Camera.ID) -> [Recording] {
        recordings.filter { keys.insert("\(camera)|\($0.id)").inserted }
    }

    mutating func finish(_ recording: Recording, camera: Camera.ID) {
        keys.remove("\(camera)|\(recording.id)")
    }
}

/// Estado da tela de gravações: equipamento/canal, dia e resultado da busca.
@MainActor
final class RecordingBrowser: ObservableObject {
    @Published var day = Date()
    @Published private(set) var recordings: [Recording] = []
    @Published private(set) var searching = false
    @Published var message: String?
    /// Aviso sobre o horário pedido: some no próximo vídeo que tocar, sem levar junto os outros avisos.
    private var notice: String?
    @Published var selected: Recording.ID?
    /// De qual câmera é o trecho escolhido (quem marca é todo pedido de vídeo).
    var selectedOn: Camera.ID?
    /// Vídeos pedidos pela tela, para `openLatest`.
    var videoRequests = 0
    /// Filtro de anterior e próximo.
    @Published var filter = RecordingFilter()
    /// Horário do alerta aberto pelo ▶ (marca vermelha na linha do tempo).
    @Published var alarmMarker: Date?
    @Published var diagnosticText: String?
    /// Aviso de foto ("Foto salva: …" ou o erro): some sozinho depois de 4 s; um aviso novo recomeça a contagem.
    @Published var photoMessage: String? {
        didSet {
            guard let photoMessage else { return }
            noticeTimer?.cancel()
            AccessibilityNotification.Announcement(photoMessage).post()
            noticeTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled { self?.photoMessage = nil }
            }
        }
    }
    private var noticeTimer: Task<Void, Never>?
    /// Aviso no fim do trecho (quem decide é o `SequenceController`).
    @Published var offer: ContinueOffer?
    /// Por que a foto aberta não carregou: fica na tela dela.
    @Published private(set) var photoError: String?
    /// Stream buscado: 0 = principal (Main), 1 = extra (Extra), como no VMS antigo.
    @Published var stream = 0
    /// Buscar fotos (Type "jpg") em vez de vídeos.
    @Published var photos = false
    /// Foto aberta no lugar do vídeo.
    @Published private(set) var photo: NSImage?
    @Published private(set) var photoRecording: Recording?
    @Published private(set) var photoLoading = false
    private var photoData: Data?
    /// De quem é a foto aberta: duas câmeras podem ter arquivos com o mesmo nome.
    private var photoCamera: Camera.ID?
    private var savingPhotos = PhotosInFlight()
    /// NVR inteiro: gravações do dia de cada canal e o canal escolhido (o que toca, lista e baixa).
    @Published private(set) var channelRecordings: [Camera.ID: [Recording]] = [:]
    @Published private(set) var groupChannel: Camera.ID?
    /// O que foi pedido numa busca: a resposta atrasada de outro dia, câmera, stream ou tipo é descartada.
    struct Query: Equatable {
        /// Câmera, ou "nvr" com os canais.
        let target: String
        let day: Date
        let stream: Int
        let photos: Bool
    }
    /// Última busca pedida e a contagem delas.
    private var query: Query?
    private var generation = 0
    /// Abrindo um alerta de Eventos: a busca automática espera.
    var openingRequest = false
    /// Marca a gravação na lista sem disparar a reprodução do início (ela já toca no momento do alerta).
    /// Guarda qual foi marcada: com a lista fechada, a marca não pode valer para o próximo clique em outra.
    private var suppressedPlayID: Recording.ID?

    func notify(_ text: String) {
        message = text
        notice = text
        AccessibilityNotification.Announcement(text).post()
    }

    func dismissNotice() {
        if message == notice, notice != nil { message = nil }
        notice = nil
    }

    func selectWithoutPlaying(_ id: Recording.ID) {
        suppressedPlayID = id
        selected = id
    }

    /// A seleção que acabou de mudar é a que foi marcada sem tocar?
    func consumeSuppressedPlay() -> Bool {
        defer { suppressedPlayID = nil }
        return suppressedPlayID != nil && suppressedPlayID == selected
    }

    /// Põe a gravação na fila de downloads (ou baixa a foto em JPEG) para a pasta de downloads das Preferências, com a câmera,
    /// o dia, o horário e o tipo no nome. Já baixada por inteiro, mostra o arquivo no Finder; `again` baixa outra cópia.
    /// Uma gravação baixada enquanto ainda gravava (o arquivo cresceu depois) é baixada de novo sem perguntar.
    /// `format` nil = o escolhido nas Gravações.
    func download(_ recording: Recording, camera: Camera, again: Bool = false, format: DownloadFormat? = nil) {
        let saved = DownloadedRecordings.shared
        if !again, !saved.isPartial(recording, camera: camera), let existing = saved.file(of: recording, camera: camera) {
            NSWorkspace.shared.activateFileViewerSelecting([existing])
            return
        }
        if recording.isPhoto {
            downloadPhotos([recording], camera: camera)
            return
        }
        DownloadQueue.shared.add([recording], camera: camera, format: format ?? AppPreferences.shared.recordingFormat, again: again)
    }

    // MARK: - Fotos

    /// Várias fotos, cada uma na vez dela na fila do equipamento, junto com os vídeos.
    func downloadPhotos(_ recordings: [Recording], camera: Camera) {
        // Reserva tudo já no pedido: as que esperam a vez também não entram de novo.
        let new = savingPhotos.reserve(recordings, camera: camera.id)
        var waiting: [Bool] = []
        for recording in new {
            // A que já está aberta na tela não precisa do equipamento.
            if let data = openData(recording, camera: camera) {
                savePhoto(recording, camera: camera, .success(data))
                waiting.append(false)
                continue
            }
            let waits = DownloadQueue.shared.addPhoto(camera: camera, fetch: { [self] in
                if let data = openData(recording, camera: camera) { return data }
                return try await RecordingPhoto.fetch(recording, camera: camera)
            }, done: { [self] in savePhoto(recording, camera: camera, $0) })
            waiting.append(waits)
        }
        // Nenhuma começou: sem aviso, o clique pareceria perdido.
        if !waiting.isEmpty, waiting.allSatisfy({ $0 }) {
            photoMessage = String(localized: "A foto está na fila deste equipamento")
        }
    }

    private func openData(_ recording: Recording, camera: Camera) -> Data? {
        photoRecording?.id == recording.id && photoCamera == camera.id ? photoData : nil
    }

    /// Abre a foto no lugar do vídeo: a do Mac, se existir e abrir; senão a do equipamento.
    func showPhoto(_ recording: Recording, camera: Camera) async {
        photoRecording = recording
        photoCamera = camera.id
        photo = nil
        photoData = nil
        photoError = nil
        if let url = DownloadedRecordings.shared.file(of: recording, camera: camera),
           let data = try? Data(contentsOf: url), let image = NSImage(data: data)
        {
            photoData = data
            photo = image
            photoLoading = false
            return
        }
        photoLoading = true
        defer { photoLoading = false }
        do {
            // Enquanto chega, o download do mesmo equipamento espera.
            let data = try await DownloadQueue.shared.openPhoto(camera: camera) {
                try await RecordingPhoto.fetch(recording, camera: camera)
            }
            guard photoRecording?.id == recording.id else { return }
            photoData = data
            photo = NSImage(data: data)
            if photo == nil { photoError = String(localized: "A foto veio num formato que o Mac não abre.") }
        } catch {
            if photoRecording?.id == recording.id { photoError = error.localizedDescription }
        }
    }

    func closePhoto() {
        photoRecording = nil
        photo = nil
        photoData = nil
    }

    private func savePhoto(_ recording: Recording, camera: Camera, _ result: Result<Data, Error>) {
        savingPhotos.finish(recording, camera: camera.id)
        do {
            let data = try result.get()
            let prefs = AppPreferences.shared
            guard let url = prefs.destination(named: "\(camera.displayName) \(AppPreferences.stamp(recording.begin)) \(recording.kind.label)",
                                              in: prefs.downloadFolder, type: .jpeg, ask: false) else { return }
            try data.write(to: url, options: .atomic)
            DownloadedRecordings.shared.mark(recording, camera: camera, url: url)
            AppLog.shared.add(.file, String(localized: "Download de foto: \(url.lastPathComponent)"), device: camera.displayName)
            photoMessage = String(localized: "Foto salva: \(url.lastPathComponent)")
        } catch {
            photoMessage = error.localizedDescription
        }
    }

    // MARK: - NVR inteiro

    /// Busca o dia de todos os canais do NVR, um depois do outro na mesma sessão. Canais sem gravação ou que
    /// recusam a busca ficam só com os baixados.
    func searchGroup(channels: [Camera]) async {
        let asked = Query(target: "nvr:" + channels.map(\.id.uuidString).joined(separator: ","),
                          day: Calendar.current.startOfDay(for: day), stream: stream, photos: photos)
        let token = start(asked)
        defer { if token == generation { searching = false } }
        // Os do Mac aparecem já, antes de o equipamento responder.
        let saved = Dictionary(channels.map { ($0.id, savedRecordings($0, asked)) }, uniquingKeysWith: { first, _ in first })
        let hasSaved = saved.values.contains { !$0.isEmpty }
        channelRecordings = saved
        recordings = groupChannel.flatMap { saved[$0] } ?? []
        guard let first = channels.first else { return }
        do {
            let client = try await DeviceSessions.shared.client(for: first)
            for channel in channels {
                let found = try await find(client, camera: channel, asked).found ?? []
                guard token == generation else { return }
                // Lidos de novo: um download pode ter terminado durante a busca.
                let list = RecordingSequence.merged(found, saved: savedRecordings(channel, asked))
                channelRecordings[channel.id] = list
                if groupChannel == channel.id { recordings = list }
            }
        } catch {
            guard token == generation else { return }
            message = hasSaved ? Self.offlineNotice : error.localizedDescription
        }
        guard token == generation else { return }
        if groupChannel == nil || !channels.contains(where: { $0.id == groupChannel }) {
            groupChannel = channels.first { !(channelRecordings[$0.id] ?? []).isEmpty }?.id ?? first.id
        }
        recordings = groupChannel.flatMap { channelRecordings[$0] } ?? []
        if channelRecordings.values.allSatisfy(\.isEmpty), message == nil {
            message = asked.photos ? String(localized: "Nenhuma foto neste dia.") : String(localized: "Nenhuma gravação neste dia.")
        }
    }

    /// Escolhe o canal do NVR cuja linha foi clicada: a lista, as setas e o download passam a ser dele.
    func selectChannel(_ id: Camera.ID) {
        guard groupChannel != id else { return }
        groupChannel = id
        recordings = channelRecordings[id] ?? []
        selected = nil
        suppressedPlayID = nil
    }

    func leaveGroup() {
        channelRecordings = [:]
        groupChannel = nil
    }

    /// Testa variações da busca no dia escolhido e lê os discos do equipamento,
    /// mostrando o código de resposta de cada tentativa. Só leitura.
    func diagnose(camera: Camera) async -> String {
        let start = Calendar.current.startOfDay(for: day)
        let end = start.addingTimeInterval(86_399)
        var output = String(localized: "Busca de gravações: \(camera.displayName) · canal \(camera.channel) · \(DeviceTime.string(start).prefix(10))\n")
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            let anyRet = Set(0 ..< 1000)

            output += "\n== StorageInfo\n"
            if let storage = try? await client.command(code: 1020, name: "StorageInfo", payload: nil, accepted: anyRet) {
                let value = storage["StorageInfo"] ?? storage
                let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])
                output += data.map { String(decoding: $0, as: UTF8.self) } ?? String(localized: "(ilegível)")
                output += "\n"
            } else {
                output += String(localized: "(sem resposta)\n")
            }

            output += String(localized: "\n== OPFileQuery (tipo · stream · máscara → código, arquivos)\n")
            for type in ["h264", "h265"] {
                for stream in ["0x00000000", "0x00000001"] {
                    for mask in ["0x0000FFFF", "0xFFFFFFFF"] {
                        let line = "\(type) · \(stream) · \(mask)"
                        do {
                            let r = try await client.command(code: 1440, name: "OPFileQuery", payload: [
                                "BeginTime": DeviceTime.string(start), "EndTime": DeviceTime.string(end),
                                "Channel": camera.channel - 1, "DriverTypeMask": mask, "Event": "*",
                                "Type": type, "StreamType": stream,
                            ], accepted: anyRet)
                            let count = (r["OPFileQuery"] as? [Any])?.count ?? 0
                            output += "\(line) → \(r["Ret"] ?? "?"), \(count)\n"
                        } catch {
                            output += "\(line) → erro: \(error.localizedDescription)\n"
                            if case DVRIPError.timeout = error { return output }
                        }
                    }
                }
            }
        } catch {
            output += String(localized: "\nFalha ao conectar: \(error.localizedDescription)\n")
        }
        return output
    }

    /// false = outra busca (outro dia, câmera, stream ou tipo) passou na frente desta.
    @discardableResult
    func search(camera: Camera) async -> Bool {
        let asked = Query(target: camera.id.uuidString, day: Calendar.current.startOfDay(for: day),
                          stream: stream, photos: photos)
        let token = start(asked)
        defer { if token == generation { searching = false } }
        // Os do Mac aparecem já, antes de o equipamento responder.
        recordings = savedRecordings(camera, asked)
        guard !camera.isOnvif else {
            message = String(localized: "As gravações do cartão de câmeras ONVIF (outras marcas) ainda não aparecem aqui. Para guardar o vídeo dela, use Gravar no ao vivo (gravação no Mac).")
            return true
        }
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            let (found, refusals) = try await find(client, camera: camera, asked)
            guard token == generation else { return query == asked }
            // Lidos de novo: um download pode ter terminado durante a busca.
            recordings = RecordingSequence.merged(found ?? [], saved: savedRecordings(camera, asked))
            if !refusals.isEmpty {
                message = String(localized: "O equipamento recusou a busca no canal \(camera.channel) (códigos — \(refusals.joined(separator: ", "))).")
            } else if recordings.isEmpty {
                message = asked.photos ? String(localized: "Nenhuma foto neste dia.") : String(localized: "Nenhuma gravação neste dia.")
            }
        } catch {
            guard token == generation else { return query == asked }
            message = recordings.isEmpty ? error.localizedDescription : Self.offlineNotice
        }
        return true
    }

    /// Busca de novo o dia à vista sem limpar a lista nem os avisos; se falhar ou vier vazia, nada muda.
    func searchQuietly(camera: Camera) async {
        guard !searching, !camera.isOnvif, let asked = query, isShowing(asked) else { return }
        // No NVR inteiro, a última busca é a dos canais; senão, tem de ser a desta câmera.
        let group = asked.target.hasPrefix("nvr:")
        guard group ? channelRecordings[camera.id] != nil : asked.target == camera.id.uuidString else { return }
        let token = generation
        guard let client = try? await DeviceSessions.shared.client(for: camera),
              let found = try? await find(client, camera: camera, asked).found, !found.isEmpty,
              token == generation, isShowing(asked) else { return }
        let list = RecordingSequence.merged(found, saved: savedRecordings(camera, asked))
        if group {
            channelRecordings[camera.id] = list
            if groupChannel == camera.id { recordings = list }
        } else {
            recordings = list
        }
    }

    /// `recordings` é desta câmera, dia, stream e tipo (no NVR inteiro, do canal escolhido). Ao trocar de câmera, a
    /// lista ainda é a da anterior até a busca nova começar.
    func holds(_ camera: Camera) -> Bool {
        Self.holds(query, camera: camera.id, day: day, stream: stream, photos: photos, groupChannel: groupChannel)
    }

    nonisolated static func holds(_ query: Query?, camera: Camera.ID, day: Date, stream: Int, photos: Bool,
                                  groupChannel: Camera.ID?) -> Bool
    {
        guard let query, query.day == Calendar.current.startOfDay(for: day), query.stream == stream,
              query.photos == photos else { return false }
        return query.target.hasPrefix("nvr:") ? groupChannel == camera : query.target == camera.uuidString
    }

    private func start(_ asked: Query) -> Int {
        query = asked
        generation += 1
        searching = true
        message = nil
        return generation
    }

    /// A tela ainda está no dia, stream e tipo pedidos.
    private func isShowing(_ asked: Query) -> Bool {
        asked.day == Calendar.current.startOfDay(for: day) && asked.stream == stream && asked.photos == photos
    }

    private func savedRecordings(_ camera: Camera, _ asked: Query) -> [Recording] {
        DownloadedRecordings.shared.recordings(camera: camera, day: asked.day, stream: asked.stream, photos: asked.photos)
    }

    /// Gravações do equipamento no dia. `found` nil = todas as variantes recusadas; `refusals` = os códigos.
    private func find(_ client: DVRIPClient, camera: Camera,
                      _ asked: Query) async throws -> (found: [Recording]?, refusals: [String])
    {
        let end = asked.day.addingTimeInterval(86_399)
        // Alguns NVRs recusam o tipo "h264" para canais H.265: tenta as variantes.
        var refusals: [String] = []
        for type in asked.photos ? ["jpg"] : ["h264", "h265", "*"] {
            do {
                let found = try await client.findRecordings(channel: camera.channel - 1, from: asked.day, to: end,
                                                            type: type, stream: asked.stream)
                return (found, [])
            } catch let DVRIPError.device(code) {
                // "Nenhum arquivo" não é recusa, mas as outras variantes ainda podem ter.
                if code != DVRIPClient.noFilesCode { refusals.append("\(type): \(code)") }
            }
        }
        return (nil, refusals)
    }

    // MARK: - Só os baixados

    /// A lista pelo filtro "só baixados" (`downloaded` são nomes de arquivo).
    func shown(downloaded: Set<String>) -> [Recording] {
        filter.visible(recordings, downloaded: downloaded)
    }

    static func noDownloadsNotice(photos: Bool) -> String {
        photos ? String(localized: "Nenhuma foto baixada neste dia") : String(localized: "Nenhum vídeo baixado neste dia")
    }

    private static var offlineNotice: String {
        String(localized: "Equipamento sem resposta. Mostrando só o que está no Mac.")
    }
}
