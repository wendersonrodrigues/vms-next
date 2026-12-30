import Foundation
import Testing
@testable import VMSNext

/// Calendário fixo: os testes não dependem do fuso nem do dia do Mac.
private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}()

private func at(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2025, month: 1, day: 15, hour: hour, minute: minute, second: second))!
}

private func recording(_ name: String, _ begin: Date, _ end: Date) -> Recording {
    Recording(fileName: name, begin: begin, end: end, sizeKB: 1, channel: 0)
}

private let r0800 = recording("0800[R].h264", at(8, 0), at(8, 15))
private let m0805 = recording("0805[M].h264", at(8, 5), at(8, 6))
private let r0815 = recording("0815[R].h264", at(8, 15), at(8, 30))
private let m0900 = recording("0900[M].h264", at(9, 0), at(9, 1))
private let a0900 = recording("0900[A].h264", at(9, 0), at(9, 2))
private let r1000 = recording("1000[R].h264", at(10, 0), at(10, 15))
private let day = [r0800, m0805, r0815, m0900, a0900, r1000]
private let motions = [m0805, m0900]
private let regulars = [r0800, r0815, r1000]

private func next(_ current: Recording?, _ list: [Recording], at time: Date? = nil) -> Recording? {
    RecordingSequence.neighbor(of: current, at: time, in: list, forward: true)
}

private func previous(_ current: Recording?, _ list: [Recording], at time: Date? = nil) -> Recording? {
    RecordingSequence.neighbor(of: current, at: time, in: list, forward: false)
}

private func following(_ current: Recording, _ list: [Recording], only kind: Recording.Kind? = nil) -> Following {
    RecordingSequence.following(current, in: list, only: kind)
}

private func offer(_ current: Recording, _ following: Following, day: Date, now: Date) -> ContinueOffer? {
    ContinueOffer.after(current, following: following, day: day, now: now, calendar: calendar)
}

private func pick(_ date: Date, _ kind: Recording.Kind?) -> Recording? {
    RecordingSequence.recording(at: date, in: day, preferring: kind, tolerance: 0)
}

@Suite struct RecordingRulesTests {
    @Test func visibleKeepsEveryKind() {
        let filter = RecordingFilter(kind: .motion)
        #expect(filter.visible(day, downloaded: []) == day)
        #expect(filter.playable(day, playing: .regular, downloaded: []) == motions)
        // Sem tipo escolhido, segue o que toca; sem nenhum dos dois, todos.
        #expect(RecordingFilter().playable(day, playing: .regular, downloaded: []) == regulars)
        #expect(RecordingFilter().playable(day, playing: nil, downloaded: []) == day)
        // Fotos: todos os tipos.
        let photos = [recording("a[M].jpg", at(8, 0), at(8, 0)), recording("b[R].jpg", at(8, 1), at(8, 1))]
        #expect(filter.playable(photos, playing: .regular, downloaded: []) == photos)
    }

    @Test func onlyDownloadedLimitsBoth() {
        let filter = RecordingFilter(onlyDownloaded: true)
        let files: Set<String> = [r0815.fileName]
        #expect(filter.visible(day, downloaded: files) == [r0815])
        #expect(filter.playable(day, playing: .regular, downloaded: files) == [r0815])
    }

    @Test func nextFollowsKind() {
        #expect(next(r0800, regulars) == r0815)
    }

    @Test func neighborFromAnotherKind() {
        #expect(next(r0800, motions) == m0805)
        #expect(previous(r0815, motions) == m0805)
        // Sem trecho atual, vale o horário; com trecho atual, o relógio não conta.
        #expect(next(nil, motions, at: at(8, 30)) == m0900)
        #expect(previous(nil, motions, at: at(8, 30)) == m0805)
        #expect(next(r0800, motions, at: at(9, 30)) == m0805)
    }

    @Test func neighborJumpsGap() {
        #expect(next(r0815, regulars) == r1000)
    }

    @Test func dayEdgesHaveNoNeighbor() {
        #expect(previous(r0800, day) == nil)
        #expect(next(r1000, day) == nil)
        // Sem referência: o primeiro à frente, o último para trás.
        #expect(next(nil, day) == r0800)
        #expect(previous(nil, day) == r1000)
    }

    @Test func photosInTheSameSecond() {
        let a = recording("a.jpg", at(8, 0), at(8, 0))
        let b = recording("b.jpg", at(8, 0), at(8, 0))
        let list = [b, a]
        #expect(next(a, list) == b)
        #expect(previous(b, list) == a)
        #expect(next(b, list) == nil)
        #expect(previous(a, list) == nil)
        // Fora da lista, o desempate é pelo nome.
        #expect(next(nil, list) == a)
        #expect(previous(nil, list) == b)
        let earlier = recording("z.jpg", at(7, 0), at(7, 0))
        let later = recording("c.jpg", at(9, 0), at(9, 0))
        #expect(next(earlier, list) == a)
        #expect(previous(later, list) == b)
    }

    @Test func laneClickPrefersItsKind() {
        #expect(pick(at(8, 5, 30), .motion) == m0805)
        #expect(pick(at(8, 5, 30), nil) == m0805)
        #expect(pick(at(8, 5, 30), .regular) == r0800)
        // Na faixa do tipo a folga é 3 vezes maior.
        #expect(RecordingSequence.recording(at: at(8, 6, 20), in: day, preferring: .motion, tolerance: 10) == m0805)
    }

    /// Um clique com folga depois do fim não pode cair no último segundo, que o equipamento não envia.
    @Test func clickStart() {
        #expect(RecordingSequence.start(of: r0800, at: at(8, 7)) == at(8, 7))
        #expect(RecordingSequence.start(of: r0800, at: at(8, 15)) == at(8, 14, 59))
        #expect(RecordingSequence.start(of: m0805, at: at(8, 4, 50)) == m0805.begin)
        #expect(RecordingSequence.start(of: m0805, at: at(8, 6, 20)) == m0805.begin)
        #expect(RecordingSequence.start(of: r0800, at: at(8, 20)) == at(8, 14))
    }

    @Test func gapGoesToTheNextOne() {
        let match = pick(at(8, 45), .regular)
        #expect(match == m0900 || match == a0900)
    }

    @Test func nothingAfterTheLast() {
        #expect(pick(at(11, 0), nil) == nil)
        #expect(pick(at(11, 0), .regular) == nil)
    }

    @Test func followsSameKindFirst() {
        let current = recording("1000[R].h264", at(10, 0), at(10, 15))
        let same = recording("1015[R].h264", at(10, 15), at(10, 30))
        let motion = recording("1014[M].h264", at(10, 14), at(10, 20))
        #expect(following(current, [current, motion, same]) == .play(same, from: at(10, 15)))
    }

    @Test func followsCoveringOtherKind() {
        let current = recording("1005[M].h264", at(10, 5), at(10, 6))
        let regular = recording("1000[R].h264", at(10, 0), at(10, 15))
        #expect(following(current, [regular, current]) == .play(regular, from: at(10, 6)))
    }

    /// Dois do mesmo tipo com o mesmo início: segue o que termina mais tarde. Depois, alarme antes de contínua.
    @Test func followsByPriority() {
        let current = recording("1000[H].h264", at(10, 0), at(10, 10))
        let short = recording("a[H].h264", at(10, 9), at(10, 12))
        let long = recording("b[H].h264", at(10, 9), at(10, 14))
        let regular = recording("c[R].h264", at(10, 0), at(10, 30))
        let alarm = recording("d[A].h264", at(10, 10, 2), at(10, 11))
        #expect(following(current, [current, regular, alarm, short, long]) == .play(long, from: at(10, 10)))
        #expect(following(current, [current, regular, alarm]) == .play(alarm, from: at(10, 10, 2)))
    }

    @Test func offersAfterGap() {
        let current = recording("1000[R].h264", at(10, 0), at(10, 15))
        let later = recording("1100[M].h264", at(11, 0), at(11, 1))
        let photo = recording("1020.jpg", at(10, 20), at(10, 20))
        #expect(following(current, [current, photo, later]) == .offer(later))
        #expect(following(current, [r0800, current]) == .none)
        // Sobra de até 2 s não conta como continuação.
        let tail = recording("tail[M].h264", at(10, 14), at(10, 15, 2))
        #expect(following(current, [current, tail]) == .none)
    }

    @Test func kindJumpsGaps() {
        let current = recording("1000[M].h264", at(10, 0), at(10, 1))
        let regular = recording("1000[R].h264", at(10, 0), at(14, 0))
        let motion = recording("1301[M].h264", at(13, 1), at(13, 2))
        #expect(following(current, [regular, current, motion], only: .motion) == .play(motion, from: at(13, 1)))
        #expect(following(motion, [regular, current, motion], only: .motion) == .none)
    }

    @Test func followsGrownRecording() {
        let current = recording("1000-1005[R].h264", at(10, 0), at(10, 5))
        let grown = recording("1000-1012[R].h264", at(10, 0), at(10, 12))
        #expect(following(current, [grown]) == .play(grown, from: at(10, 5)))
    }

    @Test func grownRecordingWithKind() {
        let current = recording("1000-1005[M].h264", at(10, 0), at(10, 5))
        let grown = recording("1000-1012[M].h264", at(10, 0), at(10, 12))
        let later = recording("1100[M].h264", at(11, 0), at(11, 1))
        #expect(following(current, [grown, later], only: .motion) == .play(grown, from: at(10, 5)))
        // Tocando outro tipo, o crescimento não conta: vai ao próximo do tipo ligado.
        #expect(following(current, [grown, later], only: .alarm) == .none)
        let regular = recording("1000-1005[R].h264", at(10, 0), at(10, 5))
        let grownRegular = recording("1000-1012[R].h264", at(10, 0), at(10, 12))
        #expect(following(regular, [grownRegular, later], only: .motion) == .play(later, from: at(11, 0)))
    }

    @Test func mergedKeepsDeviceCopy() {
        let onDevice = recording("device[R].h264", at(8, 0), at(8, 15))
        let sameSaved = recording("saved[R].h264", at(8, 0).addingTimeInterval(0.2), at(8, 14))
        let onlyMac = recording("mac[M].h264", at(7, 0), at(7, 1))
        let twice = recording("mac2[M].h264", at(7, 0), at(7, 1))
        #expect(RecordingSequence.merged([onDevice, r0815], saved: [sameSaved, twice, onlyMac])
            == [twice, onDevice, r0815])
        // Stream e foto/vídeo diferentes não são o mesmo.
        var extra = onDevice
        extra.stream = 1
        let photo = recording("foto.jpg", at(8, 0), at(8, 0))
        #expect(RecordingSequence.merged([onDevice], saved: [extra, photo]).count == 3)
    }

    @Test func choosesSource() {
        let file = URL(fileURLWithPath: "/tmp/video.mp4")
        func choose(_ saved: URL?, partial: Bool = false, seconds: TimeInterval?, cached: Bool) -> PlaybackSource {
            PlaybackSource.choose(saved: saved, isPartial: partial, savedSeconds: seconds, expected: 300, cached: cached)
        }
        #expect(choose(file, seconds: 300, cached: true) == .file(file))
        #expect(choose(file, seconds: 290, cached: false) == .file(file))
        #expect(choose(file, seconds: 285, cached: false) == .file(file))
        for cached in [true, false] {
            let other: PlaybackSource = cached ? .cache : .device
            #expect(choose(nil, seconds: nil, cached: cached) == other)
            #expect(choose(file, partial: true, seconds: 300, cached: cached) == other)
            #expect(choose(file, seconds: nil, cached: cached) == other)
            #expect(choose(file, seconds: 60, cached: cached) == other)
        }
        // Esperado curto: vale a folga de 15 s, mas duração zero não serve.
        #expect(PlaybackSource.choose(saved: file, isPartial: false, savedSeconds: 1, expected: 10, cached: false) == .file(file))
        #expect(PlaybackSource.choose(saved: file, isPartial: false, savedSeconds: 0, expected: 10, cached: false) == .device)
    }

    @Test func offersGap() {
        let current = recording("1000[R].h264", at(10, 0), at(10, 15))
        let later = recording("1100[R].h264", at(11, 0), at(11, 1))
        #expect(offer(current, .offer(later), day: at(0, 0), now: at(12, 0)) == .recording(later, gap: 2700))
    }

    @Test func offersNextDay() {
        let today = calendar.date(from: DateComponents(year: 2025, month: 1, day: 16))!
        #expect(offer(r1000, .none, day: at(10, 0), now: today.addingTimeInterval(3600)) == .nextDay(today))
    }

    @Test func endOfToday() {
        #expect(offer(r1000, .none, day: at(0, 0), now: at(23, 0)) == .endOfDay)
    }

    @Test func noOfferWhenPlaying() {
        #expect(offer(r0800, .play(r0815, from: at(8, 15)), day: at(0, 0), now: at(12, 0)) == nil)
    }

    /// No botão: de onde o trecho oferecido começa.
    @Test func offerStart() {
        #expect(ContinueOffer.start(of: r1000, after: r0815) == r1000.begin)
        #expect(ContinueOffer.start(of: r0800, after: m0805) == m0805.end)
        #expect(ContinueOffer.start(of: m0805, after: r0815) == m0805.begin)
    }

    @Test func gapText() {
        #expect(ContinueOffer.gapText(59, onlyDownloaded: false) == nil)
        #expect(ContinueOffer.gapText(-10, onlyDownloaded: false) == nil)
        #expect(ContinueOffer.gapText(2700, onlyDownloaded: false) == "Intervalo de 45 min sem gravação")
        #expect(ContinueOffer.gapText(7800, onlyDownloaded: false) == "Intervalo de 2 h 10 min sem gravação")
        #expect(ContinueOffer.gapText(3600, onlyDownloaded: true) == "Intervalo de 1 h sem vídeo baixado")
    }

    /// A sequência só age se a tela ainda mostra a câmera, o dia e o stream do vídeo, sem fotos.
    @Test func sequenceNeedsTheSameWorld() {
        let camera = UUID()
        func same(playing: UUID? = camera, shown: UUID? = camera, day: Date = at(12, 0), stream: Int = 0,
                  photos: Bool = false, photoOpen: Bool = false) -> Bool {
            SequenceController.sameWorld(r0800, playing: playing, shown: shown, day: day, stream: stream,
                                         photos: photos, photoOpen: photoOpen, calendar: calendar)
        }
        #expect(same())
        #expect(!same(playing: UUID()))
        #expect(!same(playing: nil, shown: nil))
        #expect(!same(day: at(12, 0).addingTimeInterval(86_400)))
        #expect(!same(day: at(12, 0).addingTimeInterval(-86_400)))
        #expect(!same(stream: 1))
        #expect(!same(photos: true))
        #expect(!same(photoOpen: true))
    }

    // MARK: - Dia seguinte

    /// Arquivo que atravessa a meia-noite: aparece nos dois dias.
    private var crossing: Recording { recording("2330[R].h264", at(23, 30).addingTimeInterval(-86_400), at(0, 0, 3)) }
    private var afterMidnight: Recording { recording("0000[R].h264", at(0, 0, 3), at(0, 30)) }

    private func opening(_ list: [Recording], kind: Recording.Kind? = nil, after ended: Recording?) -> [String] {
        guard let found = SequenceController.opening(in: list, kind: kind, after: ended) else { return [] }
        return [found.recording.fileName, "\(Int(found.from.timeIntervalSince(at(0, 0))))"]
    }

    @Test func nextDaySkipsTheVideoThatJustEnded() {
        #expect(opening([afterMidnight, crossing], after: crossing) == ["0000[R].h264", "3"])
        // Sobra de até 2 s não conta.
        let leftover = recording("sobra[R].h264", at(0, 0), at(0, 0, 5))
        #expect(opening([crossing, leftover, afterMidnight], after: crossing) == ["0000[R].h264", "3"])
        // O que cobre o fim do anterior começa dali.
        let covering = recording("cobre[R].h264", at(0, 0), at(0, 10))
        #expect(opening([crossing, covering], after: crossing) == ["cobre[R].h264", "3"])
    }

    @Test func nextDayKeepsTheChosenKind() {
        let early = recording("0001[R].h264", at(0, 1), at(0, 2))
        let motion = recording("0010[M].h264", at(0, 10), at(0, 11))
        let oldMotion = recording("2359[M].h264", at(23, 59).addingTimeInterval(-86_400), at(0, 0, 2))
        let list = [motion, early, oldMotion, crossing]
        #expect(opening(list, kind: .motion, after: crossing) == ["0010[M].h264", "600"])
        #expect(opening(list, kind: .alarm, after: crossing) == ["0001[R].h264", "60"])
    }

    @Test func nextDayWithNothingAfter() {
        #expect(opening([crossing], after: crossing) == [])
        #expect(opening([], after: nil) == [])
    }

    @Test func nextDayWithoutPreviousVideo() {
        #expect(opening([afterMidnight, crossing], after: nil) == ["2330[R].h264", "-1800"])
    }

    @Test func acceptedTimes() {
        for text in ["14:32", "1432", "14h32", "14.32", "14 32", "14h32m", "14H32", "  14:32  "] {
            #expect(TimeEntry.parse(text) == 52320, "\(text)")
        }
        for text in ["14:32:08", "143208", "14h32m08s", "14H32M08S"] {
            #expect(TimeEntry.parse(text) == 52328, "\(text)")
        }
        #expect(TimeEntry.parse("14h") == 50400)
        #expect(TimeEntry.parse("9") == 32400)
        #expect(TimeEntry.parse("930") == 34200)
        #expect(TimeEntry.parse("0") == 0)
        #expect(TimeEntry.parse("23:59:59") == 86399)
    }

    @Test func rejectedTimes() {
        for text in ["", "   ", "25:00", "24", "14:75", "14:32:60", "abc", "1234567", "2:30 pm", "14:", "14.",
                     "14::32", "14h 32", ":14", "14:032", "1:2:3:4", "14s", "1432h", "-1", "١٤"] {
            #expect(TimeEntry.parse(text) == nil, "\(text)")
        }
    }

    /// O tipo e "é foto" são lidos do nome uma vez, ao criar a gravação.
    @Test func kindIsReadOnce() {
        let names: [(String, Recording.Kind, Bool)] = [
            ("/a/00.00.00-00.15.00[R][@a1b][0].h264", .regular, false),
            ("[M].h264", .motion, false),
            ("[A].h264", .alarm, false),
            ("[H].h264", .manual, false),
            ("sem-colchetes.h264", .other, false),
            ("/a/foto[M].JPG", .motion, true),
        ]
        for (name, kind, photo) in names {
            let item = recording(name, at(8, 0), at(8, 1))
            #expect(item.kind == kind, "\(name)")
            #expect(item.isPhoto == photo, "\(name)")
        }
    }

    @Test func summaryKeepsText() {
        func mixed(_ counts: [(String, Int)]) -> [Recording] {
            counts.flatMap { tag, count in (0 ..< count).map { recording("\($0)\(tag).h264", at(8, 0), at(8, 1)) } }
        }
        func text(_ list: [Recording], photos: Bool = false) -> String {
            TimelinePanel.DaySummary(list, photos: photos).text
        }
        #expect(text([]) == "")
        #expect(text([], photos: true) == "")
        #expect(text(mixed([("[R]", 1)])) == "1 contínua")
        #expect(text(mixed([("[M]", 1)])) == "1 movimento")
        #expect(text(mixed([("[A]", 1)])) == "1 alarme")
        #expect(text(mixed([("[H]", 1)])) == "1 manual")
        #expect(text(mixed([("", 1)])) == "1 gravação")
        #expect(text(mixed([("[R]", 1)]), photos: true) == "1 foto")
        let week = mixed([("[R]", 96), ("", 2), ("[H]", 3), ("[M]", 60), ("[A]", 7)])
        #expect(week.count == 168)
        #expect(text(week) == "7 alarmes, 60 movimentos, 3 manuais, 96 contínuas, 2 gravações")
        #expect(text(week, photos: true) == "168 fotos")
    }
}
