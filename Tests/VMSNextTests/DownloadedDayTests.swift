import Foundation
import Testing
@testable import VMSNext

/// Os baixados de um dia, montados a partir do que está guardado (regra pura, sem disco).
struct DownloadedDayTests {
    private let camera = Camera(name: "Teste", host: "192.0.2.10", channel: 3)
    private let other = Camera(name: "Outra", host: "192.0.2.11")
    private let day = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12))!

    private func item(_ name: String, at offset: TimeInterval = 0, camera: Camera? = nil,
                      stream: Int? = nil, photo: Bool? = nil) -> DownloadedRecordings.Item {
        let begin = day.addingTimeInterval(offset)
        return DownloadedRecordings.Item(cameraID: (camera ?? self.camera).id, fileName: name, begin: begin,
                                         end: begin.addingTimeInterval(60), path: "/nao-existe/\(name)",
                                         stream: stream, photo: photo)
    }

    private func select(_ items: [DownloadedRecordings.Item], stream: Int = 0, photos: Bool = false,
                        sizeKB: (DownloadedRecordings.Item) -> Int? = { _ in 10 }) -> [Recording] {
        DownloadedRecordings.recordings(from: items, camera: camera, day: day, stream: stream, photos: photos, sizeKB: sizeKB)
    }

    @Test func daySelectsOnlyMatching() {
        let items = [
            item("antigo[R].h264", at: 100),
            item("novo[R].h264", stream: 0, photo: false),
            item("ontem[R].h264", at: -86_400),
            item("outra[R].h264", camera: other),
            item("extra[R].h264", stream: 1),
            item("foto[M].jpg", photo: true),
        ]
        let found = select(items)
        #expect(found.map(\.fileName) == ["novo[R].h264", "antigo[R].h264"])
        #expect(found.allSatisfy { $0.channel == 2 && $0.sizeKB == 10 && $0.stream == 0 })
        #expect(select(items, stream: 1).map(\.fileName) == ["extra[R].h264"])
        #expect(select(items, photos: true).map(\.fileName) == ["foto[M].jpg"])
    }

    @Test func missingFileIsSkipped() {
        let items = [item("fica[R].h264"), item("sumiu[R].h264", at: 100)]
        let found = select(items) { $0.fileName.hasPrefix("fica") ? 5 : nil }
        #expect(found.map(\.fileName) == ["fica[R].h264"])
    }

    @Test func savedKeepsKind() {
        let found = select([item("a[M].h264"), item("b[A].h264", at: 100)])
        #expect(found.map(\.kind) == [.motion, .alarm])
    }
}
