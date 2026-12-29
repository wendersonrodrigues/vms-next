import SwiftUI

/// Um trecho atrás do outro: decide o que acontece quando o vídeo chega ao fim e abre o dia seguinte.
@MainActor
final class SequenceController: ObservableObject {
    /// O que este objeto lê e faz na tela.
    struct Screen {
        let browser: RecordingBrowser
        let player: RecordingPlayer
        /// Equipamento onde a tela busca.
        let camera: () -> Camera?
        /// A lista pelo filtro "só baixados".
        let shown: () -> [Recording]
        /// A chave da busca automática.
        let searchKey: () -> String
        /// Busca o dia à vista; false = outra busca passou na frente.
        let search: () async -> Bool
        /// Toca o trecho a partir do momento.
        let play: (Recording, Date) -> Void
    }

    /// De onde o trecho oferecido começa.
    private(set) var offerStart: Date?
    /// Identifica o fim: outro fim, ou qualquer mudança na tela, abandona o anterior.
    private var ending = 0
    /// Vídeos abertos pela tela: abrir um abandona o dia seguinte que ainda carrega.
    private var videos = 0
    /// Chave do dia seguinte que este objeto está abrindo: a busca automática não repete a dele.
    private var openingKey: String?

    /// A tela ainda mostra a câmera, o dia e o stream do vídeo, sem fotos.
    nonisolated static func sameWorld(_ recording: Recording, playing: Camera.ID?, shown: Camera.ID?, day: Date, stream: Int,
                          photos: Bool, photoOpen: Bool, calendar: Calendar = .current) -> Bool {
        let start = calendar.startOfDay(for: day)
        guard let playing, playing == shown, !photos, !photoOpen, recording.stream == stream,
              let end = calendar.date(byAdding: .day, value: 1, to: start) else { return false }
        return recording.begin < end && recording.end > start
    }

    /// O que tocar ao abrir o dia seguinte: o primeiro vídeo que passa do fim do que acabou (o que atravessa a
    /// meia-noite está nos dois dias), do tipo ligado se houver.
    nonisolated static func opening(in list: [Recording], kind: Recording.Kind?,
                                    after ended: Recording?) -> (recording: Recording, from: Date)? {
        let videos = list.filter { item in
            // Sobra de até 2 s não vale a pena tocar (como em `RecordingSequence.following`).
            !item.isPhoto && ended.map { item.end > $0.end.addingTimeInterval(2) } != false
        }
        .sorted { ($0.begin, $0.fileName) < ($1.begin, $1.fileName) }
        guard let first = videos.first(where: { $0.kind == kind }) ?? videos.first else { return nil }
        return (first, ended.map { ContinueOffer.start(of: first, after: $0) } ?? first.begin)
    }

    /// Tira a oferta e abandona o que ainda esperava pelo fim.
    func cancel(_ browser: RecordingBrowser) {
        ending += 1
        offerStart = nil
        if browser.offer != nil { browser.offer = nil }
    }

    /// A tela vai abrir um vídeo.
    func videoStarted(_ browser: RecordingBrowser) {
        videos += 1
        cancel(browser)
    }

    /// O vídeo chegou ao fim ou falhou: segue sozinho ou oferece o que vem depois.
    func ended(_ screen: Screen) {
        cancel(screen.browser)
        let token = ending
        let status = screen.player.status
        let failed = if case .failed = status { true } else { false }
        guard failed || status == .finished, let current = screen.player.recording else { return }

        @MainActor func stillThere() -> Bool {
            guard token == ending, screen.player.status == status, screen.player.recording?.id == current.id else { return false }
            let browser = screen.browser
            return Self.sameWorld(current, playing: screen.player.camera?.id, shown: screen.camera()?.id, day: browser.day,
                                  stream: browser.stream, photos: browser.photos, photoOpen: browser.photoRecording != nil)
        }
        guard stillThere() else { return }

        Task {
            let browser = screen.browser
            // Com o dia ainda carregando, a lista só tem os do Mac.
            while browser.searching {
                try? await Task.sleep(for: .milliseconds(100))
                guard stillThere() else { return }
            }
            @MainActor func next() -> Following {
                RecordingSequence.following(current, in: screen.shown(), only: browser.filter.kind)
            }
            var following = next()
            var autoplay = false
            if case .play = following { autoplay = true }
            // Hoje pode haver gravação nova: procura uma vez.
            if !failed, !autoplay, !browser.filter.onlyDownloaded, Calendar.current.isDateInToday(browser.day),
               let camera = screen.camera() {
                await browser.searchQuietly(camera: camera)
                guard stillThere() else { return }
                following = next()
            }
            if case let .play(recording, from) = following {
                if failed {
                    offer(.recording(recording, gap: recording.begin.timeIntervalSince(current.end)), from: from,
                          failure: status, browser: browser)
                } else {
                    screen.play(recording, from)
                }
                return
            }
            guard let found = ContinueOffer.after(current, following: following, day: browser.day, now: Date()) else { return }
            var from: Date?
            if case let .recording(recording, _) = found { from = ContinueOffer.start(of: recording, after: current) }
            // Depois de uma falha, só há aviso se der para continuar em outro trecho.
            if failed, from == nil { return }
            offer(found, from: from, failure: failed ? status : nil, browser: browser)
        }
    }

    private func offer(_ offer: ContinueOffer, from: Date?, failure: PlaybackSession.Status?, browser: RecordingBrowser) {
        offerStart = from
        browser.offer = offer
        var spoken = [offer.title]
        if case let .failed(message) = failure { spoken = [message] }
        if let button = offer.buttonText(start: from) { spoken.append(button) }
        if case let .recording(_, gap) = offer,
           let text = ContinueOffer.gapText(gap, onlyDownloaded: browser.filter.onlyDownloaded) { spoken.append(text) }
        AccessibilityNotification.Announcement(spoken.joined(separator: ". ")).post()
    }

    // MARK: - Dia seguinte

    /// Troca o dia, busca e toca o primeiro trecho depois do que acabou, do tipo escolhido se houver.
    func openDay(_ date: Date, screen: Screen) {
        let browser = screen.browser
        let kind = browser.filter.kind
        // Antes de trocar o dia: é o que não pode tocar de novo.
        let ended = screen.player.recording
        videoStarted(browser)
        let videos = videos
        browser.openingRequest = true
        browser.closePhoto()
        browser.alarmMarker = nil
        browser.day = date
        let key = screen.searchKey()
        openingKey = key
        Task {
            let current = await screen.search()
            guard openingKey == key else { return }
            browser.openingRequest = false
            // Outra busca, outro vídeo ou uma foto no meio do caminho: nada toca sozinho.
            guard current, !browser.searching, screen.searchKey() == key, videos == self.videos,
                  browser.photoRecording == nil else { return }
            let list = screen.shown().filter { !$0.isPhoto }
            let found = Self.opening(in: list, kind: kind, after: ended)
            browser.filter.kind = found?.recording.kind == kind ? kind : nil
            if let found {
                screen.play(found.recording, found.from)
            } else if !list.isEmpty {
                // Só há o que acabou de tocar.
                offer(.endOfDay, from: nil, failure: nil, browser: browser)
            } else if browser.filter.onlyDownloaded, browser.message == nil {
                browser.notify(RecordingBrowser.noDownloadsNotice(photos: false))
            }
        }
    }

    /// Outra abertura (alerta ou tag) assume a tela: a do dia seguinte é esquecida.
    func abandonOpening() {
        openingKey = nil
    }

    /// A busca automática desta chave já é a do dia seguinte. Outra chave no meio do caminho volta ao normal.
    func keepsSearch(_ key: String, browser: RecordingBrowser) -> Bool {
        guard let openingKey else { return false }
        if key == openingKey { return true }
        self.openingKey = nil
        browser.openingRequest = false
        return false
    }
}
