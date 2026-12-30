import Foundation
import Testing
@testable import VMSNext

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
    return calendar
}()

private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
}

private func alert(_ date: Date, _ event: String = "VideoMotion", start: Bool = true) -> AlarmEvent {
    AlarmEvent(date: date, deviceTime: nil, cameraName: "Câmera", cameraID: nil, channel: 1, event: event, isStart: start)
}

struct HomeRulesTests {
    /// Os mesmos quadros da lista de câmeras: a dividida entra com os dois, na ordem escolhida.
    @Test func splitCameraGetsTwoTiles() {
        let single = Camera(name: "Sala", host: "192.0.2.1")
        var double = Camera(name: "Dupla", host: "192.0.2.2")
        double.split = CameraSplit(topName: "Cima", bottomName: "Baixo")
        #expect(HomeRules.tiles([single, double]).map { $0.camera.title(for: $0.part) } == ["Sala", "Cima", "Baixo"])
        double.split?.bottomFirst = true
        #expect(HomeRules.tiles([double]).map(\.part) == [.bottom, .top])
        #expect(HomeRules.tiles([]).isEmpty)
    }

    @Test func thumbnailIsNotStretched() {
        let box = CGSize(width: 160, height: 90)
        #expect(ThumbnailImage.size(of: CGSize(width: 1600, height: 900), part: .full, in: box) == box)
        // Duas lentes empilhadas: cada metade é uma imagem de 16:9.
        #expect(ThumbnailImage.size(of: CGSize(width: 1600, height: 1800), part: .top, in: box) == box)
        #expect(ThumbnailImage.size(of: CGSize(width: 1600, height: 1800), part: .full, in: box) == CGSize(width: 80, height: 90))
        #expect(ThumbnailImage.size(of: .zero, part: .full, in: box) == box)
    }

    @Test func sideColumnWidths() {
        #expect(HomeRules.sideWidth(for: 816) == nil)
        #expect(HomeRules.sideWidth(for: 939) == nil)
        #expect(HomeRules.sideWidth(for: 940) == 300)
        #expect(HomeRules.sideWidth(for: 1112) == 300)
        #expect(HomeRules.sideWidth(for: 1166) == 320)
        #expect(HomeRules.sideWidth(for: 1400) == 320)
    }

    @Test func greetingByHour() {
        #expect(HomeRules.greeting(hour: 4) == "Boa noite")
        #expect(HomeRules.greeting(hour: 5) == "Bom dia")
        #expect(HomeRules.greeting(hour: 11) == "Bom dia")
        #expect(HomeRules.greeting(hour: 12) == "Boa tarde")
        #expect(HomeRules.greeting(hour: 17) == "Boa tarde")
        #expect(HomeRules.greeting(hour: 18) == "Boa noite")
    }

    @Test func todayCountsOnlyStarts() {
        let newest = alert(at(10, 16, 48), "HumanDetect")
        // Fora de ordem: o último é o mais novo, não o primeiro da lista.
        let events = [alert(at(10, 9), "VideoLoss"), newest, alert(at(10, 16, 50), start: false),
                      alert(at(10, 8)), alert(at(10, 0)), alert(at(9, 23, 59)), alert(at(11, 0))]
        let today = HomeRules.today(events, now: at(10, 17), calendar: calendar)
        #expect(today.total == 4)
        #expect(today.last?.id == newest.id)
        #expect(today.byKind.map(\.0) == [.person, .motion, .videoLoss])
        #expect(today.byKind.map(\.1) == [1, 2, 1])

        let empty = HomeRules.today([alert(at(9, 12))], now: at(10, 17), calendar: calendar)
        #expect(empty.total == 0)
        #expect(empty.last == nil)
        #expect(empty.byKind.isEmpty)
    }

    @Test func recentTakesFive() {
        let starts = (0 ..< 7).map { alert(at(10, 16 - $0)) }
        let events = [alert(at(10, 17), start: false)] + starts
        #expect(HomeRules.recent(events).map(\.id) == starts.prefix(5).map(\.id))
        #expect(HomeRules.recent([]).isEmpty)
    }

    @Test func countsCamerasAndRecorders() {
        #expect(HomeRules.counts(cameras: 6, recorders: 1) == "6 câmeras e 1 NVR")
        #expect(HomeRules.counts(cameras: 1, recorders: 2) == "1 câmera e 2 NVRs")
        #expect(HomeRules.counts(cameras: 1, recorders: 0) == "1 câmera")
        #expect(HomeRules.counts(cameras: 0, recorders: 1) == "1 NVR")
    }

    @Test func connectionSummary() {
        func summary(_ online: Int, _ total: Int, checking: Bool = false) -> [String] {
            let value = HomeRules.connection(online: online, total: total, checking: checking)
            return [value.title, value.detail]
        }
        #expect(summary(7, 7) == ["Tudo conectado", "7 de 7 equipamentos respondendo"])
        #expect(summary(1, 1) == ["Tudo conectado", "1 de 1 equipamento respondendo"])
        #expect(summary(5, 7) == ["5 de 7 equipamentos respondendo", "Alguns sem conexão"])
        #expect(summary(0, 1) == ["0 de 1 equipamento respondendo", "Alguns sem conexão"])
        #expect(summary(7, 7, checking: true) == ["Verificando…", "Consultando os equipamentos"])
        #expect(summary(0, 0) == ["Nenhum equipamento", ""])
    }

    @Test func deviceSituation() {
        #expect(HomeRules.deviceStatus(online: true, totalMB: 2048, freeMB: 1024, error: nil) == "Conectado · 1 GB livres")
        #expect(HomeRules.deviceStatus(online: true, totalMB: 0, freeMB: 0, error: nil) == "Conectado")
        #expect(HomeRules.deviceStatus(online: false, totalMB: 0, freeMB: 0, error: "Motivo") == "Motivo")
        #expect(HomeRules.deviceStatus(online: false, totalMB: 0, freeMB: 0, error: nil) == "Sem conexão")
        #expect(HomeRules.deviceStatus(online: nil, totalMB: 0, freeMB: 0, error: nil) == "Verificando…")
        #expect(HomeRules.size(512) == "512 MB")
        #expect(HomeRules.size(30 * 1024) == "30 GB")
    }

    @Test func diskWarnings() {
        #expect(!HomeRules.diskWarns(overwrite: true, used: 1))
        #expect(HomeRules.diskWarns(overwrite: false, used: 0.1))
        #expect(HomeRules.diskWarns(overwrite: false, used: 1))
        #expect(!HomeRules.diskWarns(overwrite: nil, used: 0.5))
        #expect(HomeRules.diskWarns(overwrite: nil, used: 0.98))
    }

    @Test func dateOnlyOutsideToday() {
        let time = HomeRules.when(at(10, 16, 48), now: at(10, 17), calendar: calendar)
        let yesterday = HomeRules.when(at(9, 16, 48), now: at(10, 17), calendar: calendar)
        #expect(time.contains("48"))
        #expect(yesterday.contains(time))
        #expect(yesterday != time)
    }

    @Test func imageNote() {
        let now = at(10, 17)
        let taken = at(10, 16, 48)
        func note(_ date: Date?, _ problem: Thumbnail.Problem? = nil) -> String? {
            HomeRules.imageNote(date: date, problem: problem, now: now, calendar: calendar)
        }
        let expected = "Imagem das \(HomeRules.when(taken, now: now, calendar: calendar))"
        #expect(note(taken) == expected)
        #expect(note(taken, .noAnswer) == expected)
        #expect(note(now.addingTimeInterval(-120)) == nil)
        #expect(note(now.addingTimeInterval(-121)) != nil)
        #expect(note(now.addingTimeInterval(-10), .refused) != nil)
        #expect(note(nil, .noAnswer) == nil)
    }
}

@MainActor
struct HomeActivityTests {
    /// Só pede miniaturas com o Início na tela e a janela visível.
    @Test func needsScreenAndWindow() {
        var calls: [Bool] = []
        let activity = HomeActivity(start: { calls.append(true) }, stop: { calls.append(false) })
        activity.window(true)
        activity.screen(true)
        activity.window(false)
        activity.window(true)
        activity.screen(false)
        // A janela avisa depois de o Início sair: nada volta a começar.
        activity.window(false)
        activity.window(true)
        #expect(calls == [false, true, false, true, false, false, false])
    }
}
