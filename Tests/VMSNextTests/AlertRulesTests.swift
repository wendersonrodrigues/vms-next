import Foundation
import Testing
@testable import VMSNext

private let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

private func date(_ day: Int, _ hour: Int = 12, _ minute: Int = 0, _ second: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute, second: second))!
}

private func alert(_ camera: Camera.ID? = nil, at when: Date = date(10), event: String = "VideoMotion",
                   isStart: Bool = true, note: String? = nil, severity: AlarmSeverity? = nil) -> AlarmEvent {
    AlarmEvent(date: when, deviceTime: nil, cameraName: "Câmera", cameraID: camera, channel: 1,
               event: event, isStart: isStart, note: note, severityOverride: severity)
}

private func camera(_ name: String, group: String? = nil, sameAs: Camera.ID? = nil) -> Camera {
    var camera = Camera(name: name, host: "192.0.2.10", group: group)
    camera.sameAs = sameAs
    return camera
}

@Suite struct AlertFilterTests {
    @Test func linkedChannelCountsAsCamera() {
        let a = camera("A")
        let c1 = camera("c1", group: "NVR", sameAs: a.id)
        let other = camera("B")
        let all = [a, c1, other]
        #expect(AlertFilter.cameras(for: .camera(a.id), in: all) == [a.id, c1.id])
        #expect(AlertFilter.cameras(for: .camera(c1.id), in: all) == [a.id, c1.id])
    }

    @Test func recorderIncludesLinkedCameras() {
        let a = camera("A")
        let c1 = camera("c1", group: "NVR", sameAs: a.id)
        let c2 = camera("c2", group: "NVR")
        let all = [a, c1, c2, camera("B")]
        #expect(AlertFilter.cameras(for: .group("NVR"), in: all) == [c1.id, c2.id, a.id])
        #expect(AlertFilter.cameras(for: .group("Outro"), in: all) == [])
    }

    @Test func lensShowsWholeCamera() {
        let a = camera("A")
        let c1 = camera("c1", group: "NVR", sameAs: a.id)
        #expect(AlertFilter.cameras(for: .part(a.id, .top), in: [a, c1]) == [a.id, c1.id])
    }

    @Test func allAndNothingSelectedMeanEveryCamera() {
        #expect(AlertFilter.cameras(for: .all, in: [camera("A")]) == nil)
        #expect(AlertFilter.cameras(for: nil, in: [camera("A")]) == nil)
    }

    @Test func linkToRemovedCameraIsIgnored() {
        let gone = UUID()
        let c1 = camera("c1", group: "NVR", sameAs: gone)
        #expect(AlertFilter.cameras(for: .camera(c1.id), in: [c1]) == [c1.id])
        #expect(AlertFilter.cameras(for: .group("NVR"), in: [c1]) == [c1.id])
        #expect(AlertFilter.cameras(for: .camera(gone), in: [c1]) == [gone])
        #expect(AlertFilter.cameras(for: .part(gone, .bottom), in: [c1]) == [gone])
    }

    @Test func removedCameraOnlyInAll() {
        let a = camera("A")
        let events = [alert(UUID()), alert(nil)]
        #expect(AlertFilter().apply(to: events).count == 2)
        let onlyA = AlertFilter(cameras: AlertFilter.cameras(for: .camera(a.id), in: [a]))
        #expect(onlyA.apply(to: events).isEmpty)
    }

    @Test func filtersCombine() {
        let both = alert(note: "ver", severity: .high)
        let events = [alert(severity: .high), both, alert(note: "ver", severity: .low)]
        #expect(AlertFilter(severity: .high, withNotes: true).apply(to: events).map(\.id) == [both.id])
    }

    @Test func probablyFalseCanBeHidden() {
        var empty = alert()
        empty.analysis = AlarmAnalysis()
        let real = alert()
        #expect(empty.probablyFalse)
        #expect(AlertFilter(hideFalse: true).apply(to: [empty, real]).map(\.id) == [real.id])
        #expect(AlertFilter().apply(to: [empty, real]).count == 2)
    }

    @Test func endedAlertsAreNotRows() {
        let start = alert()
        #expect(AlertFilter().apply(to: [alert(isStart: false), start]).map(\.id) == [start.id])
    }
}

@Suite struct AlertRulesTests {
    private let now = date(10, 23, 30)

    @Test func todaySplitsByPeriod() {
        let events = [alert(at: date(10, 18)), alert(at: date(10, 17, 59, 59)), alert(at: date(10, 12)),
                      alert(at: date(10, 11, 59, 59)), alert(at: date(10, 6)), alert(at: date(10, 5, 59, 59)),
                      alert(at: date(10, 0))]
        let groups = AlertRules.groups(events, now: now, calendar: calendar)
        #expect(groups.map(\.title) == [String(localized: "Hoje à noite"), String(localized: "Hoje à tarde"),
                                         String(localized: "Hoje de manhã"), String(localized: "Hoje de madrugada")])
        #expect(groups.map(\.events.count) == [1, 2, 2, 2])
        #expect(groups.map(\.id) == [date(10, 18), date(10, 12), date(10, 6), date(10, 0)])
    }

    @Test func olderDaysAreOneGroup() {
        let events = [alert(at: date(9, 23, 59, 59)), alert(at: date(9, 0)), alert(at: date(8, 20)),
                      alert(at: date(8, 3)), alert(at: date(5))]
        let groups = AlertRules.groups(events, now: now, calendar: calendar)
        #expect(groups.map(\.id) == [date(9, 0), date(8, 0), date(5, 0)])
        #expect(groups.map(\.events.count) == [2, 2, 1])
        #expect(groups[0].title == String(localized: "Ontem"))
        // O texto da data depende do idioma do Mac: só o número do dia é certo.
        #expect(groups[1].title.contains("8"))
        #expect(groups[2].title.contains("5"))
    }

    @Test func dayNameFollowsTheGivenCalendar() {
        var far = calendar
        far.timeZone = TimeZone(secondsFromGMT: 14 * 3600)!
        // 09/03 às 11:00 UTC já é 10/03 à 01:00 em UTC+14.
        let events = [alert(at: date(9, 11))]
        #expect(AlertRules.groups(events, now: date(9, 12), calendar: far).map(\.title) == [String(localized: "Hoje de madrugada")])
    }

    @Test func outOfOrderAlertsDoNotRepeatGroups() {
        let events = [alert(at: date(10, 13)), alert(at: date(10, 9)), alert(at: date(10, 14))]
        let groups = AlertRules.groups(events, now: now, calendar: calendar)
        #expect(groups.map(\.id) == [date(10, 12), date(10, 6)])
        #expect(groups[0].events.map(\.id) == [events[0].id, events[2].id])
    }

    @Test func newAlertKeepsSelection() {
        let old = [alert(), alert()]
        let visible = [alert()] + old
        #expect(AlertRules.selection(current: old[1].id, in: visible) == old[1].id)
    }

    @Test func goneSelectionGoesToFirst() {
        let visible = [alert(), alert()]
        #expect(AlertRules.selection(current: UUID(), in: visible) == visible[0].id)
        #expect(AlertRules.selection(current: nil, in: visible) == visible[0].id)
        #expect(AlertRules.selection(current: UUID(), in: []) == nil)
    }

    @Test func stepStopsAtEnds() {
        let visible = [alert(), alert(), alert()]
        #expect(AlertRules.step(1, from: visible[0].id, in: visible) == visible[1].id)
        #expect(AlertRules.step(-1, from: visible[0].id, in: visible) == visible[0].id)
        #expect(AlertRules.step(1, from: visible[2].id, in: visible) == visible[2].id)
        #expect(AlertRules.step(1, from: nil, in: visible) == visible[0].id)
        #expect(AlertRules.step(1, from: nil, in: []) == nil)
    }

    @Test func requestedAlertClearsFilter() {
        let a = UUID(), b = UUID()
        let events = [alert(a), alert(b)]
        let filter = AlertFilter(cameras: [a])
        #expect(AlertRules.hides(events[1].id, events: events, filter: filter))
        #expect(!AlertRules.hides(events[0].id, events: events, filter: filter))
        #expect(!AlertRules.hides(events[1].id, events: events, filter: AlertFilter()))
        #expect(!AlertRules.hides(UUID(), events: events, filter: filter))
    }

    @Test func narrowWindowStacks() {
        #expect(AlertRules.isStacked(width: 619))
        #expect(!AlertRules.isStacked(width: 620))
    }

    @Test func splitKeepsListMinimum() {
        let narrow = AlertRules.splitWidths(620)
        #expect(narrow.list == 300)
        #expect(narrow.detail == 319)
        let wide = AlertRules.splitWidths(1076)
        #expect(wide.list == 500)
        #expect(wide.detail == 575)
    }

    @Test func flowWrapsAndCentersRows() {
        let sizes = [CGSize(width: 40, height: 10), CGSize(width: 40, height: 20), CGSize(width: 40, height: 10)]
        let result = AlertRules.flow(sizes, width: 90, spacing: 10)
        #expect(result.origins == [CGPoint(x: 0, y: 5), CGPoint(x: 50, y: 0), CGPoint(x: 0, y: 30)])
        #expect(result.size == CGSize(width: 90, height: 40))
        #expect(AlertRules.flow([], width: 90, spacing: 10).size == .zero)
    }
}

@Suite struct LogFilterTests {
    private let a = Camera(name: "A", host: "192.0.2.10")

    private func channel(_ name: String, sameAs: Camera.ID? = nil) -> Camera {
        var channel = Camera(name: name, host: "192.0.2.20", group: "NVR")
        channel.sameAs = sameAs
        return channel
    }

    @Test func logUsesNames() {
        let c1 = channel("c1", sameAs: a.id), c2 = channel("c2")
        let all = [a, c1, c2, Camera(name: "B", host: "192.0.2.11")]
        func devices(_ item: SidebarItem?) -> Set<String>? {
            AlertRules.logDevices(AlertFilter.cameras(for: item, in: all), in: all)
        }
        #expect(devices(.camera(a.id)) == [a.displayName, a.host, c1.displayName])
        // O NVR inteiro leva também o nome e o endereço dele.
        #expect(devices(.group("NVR")) == [c1.displayName, c2.displayName, "NVR", c1.host, a.displayName, a.host])
        #expect(devices(nil) == nil)
        #expect(devices(.camera(UUID())) == [])
    }

    @Test func logDeviceFollowsSelection() {
        let c1 = channel("c1", sameAs: a.id), c2 = channel("c2")
        let all = [a, c1, c2]
        func device(_ item: SidebarItem?) -> Camera.ID? { AlertRules.logDevice(for: item, in: all) }
        #expect(device(.camera(a.id)) == a.id)
        #expect(device(.part(a.id, .top)) == a.id)
        #expect(device(.camera(c2.id)) == c1.id)
        #expect(device(.group("NVR")) == c1.id)
        #expect(device(.all) == nil)
        #expect(device(nil) == nil)
        #expect(device(.camera(UUID())) == nil)
        #expect(device(.group("Outro")) == nil)
    }
}

@MainActor
@Suite struct DeviceLogModelTests {
    private let device = Camera(name: "A", host: "192.0.2.10")
    private let page: [[String: Any]] = [["Time": "2026-03-10 12:00:00", "User": "u", "Type": "Reboot", "Data": "nota"]]

    @Test func noteComesFromDataField() async {
        let model = DeviceLogModel()
        model.choose(device.id)
        await model.search(camera: device) { _ in ["OPLogQuery": page] }
        #expect(model.rows.map(\.note) == ["nota"])
        #expect(!model.loading)
    }

    @Test func otherDeviceClearsResult() async {
        let model = DeviceLogModel()
        model.choose(device.id)
        await model.search(camera: device) { _ in [:] }
        #expect(model.message != nil)
        model.choose(device.id)
        #expect(model.message != nil)
        let other = UUID()
        model.choose(other)
        #expect(model.deviceID == other)
        #expect(model.message == nil)
        #expect(model.rows.isEmpty)
    }

    /// Resultado de outro equipamento, escolhido à mão no seletor, também sai quando a lista o troca.
    @Test func manualPickDoesNotKeepOldRows() async {
        let model = DeviceLogModel()
        model.choose(device.id)
        await model.search(camera: device) { _ in ["OPLogQuery": page] }
        let other = UUID()
        model.deviceID = other
        model.choose(other)
        #expect(model.rows.isEmpty)
    }

    @Test func lateSearchDoesNotFillScreen() async {
        let model = DeviceLogModel()
        model.choose(device.id)
        await model.search(camera: device) { _ in
            model.choose(UUID())
            return ["OPLogQuery": page]
        }
        #expect(model.rows.isEmpty)
        #expect(model.message == nil)
        #expect(!model.loading)
    }

    @Test func lateErrorDoesNotShow() async {
        let model = DeviceLogModel()
        model.choose(device.id)
        await model.search(camera: device) { _ in
            model.choose(UUID())
            throw CancellationError()
        }
        #expect(model.message == nil)
    }
}
