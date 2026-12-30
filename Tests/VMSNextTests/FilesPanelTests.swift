import Foundation
import Testing
@testable import VMSNext

@Suite struct FilesPanelTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func recording(_ name: String, at offset: TimeInterval = 0, sizeKB: Int = 1024) -> Recording {
        Recording(fileName: name, begin: base + offset, end: base + offset + 60, sizeKB: sizeKB, channel: 0)
    }

    @Test func squeezeLimits() {
        #expect(FilesLayout.squeezesList(windowWidth: 1230, open: true))
        #expect(!FilesLayout.squeezesList(windowWidth: 1231, open: true))
        #expect(!FilesLayout.squeezesList(windowWidth: 800, open: false))
        #expect(FilesLayout.overlaysVideo(windowWidth: 980))
        #expect(!FilesLayout.overlaysVideo(windowWidth: 981))
    }

    @Test func summary() {
        #expect(FilesSummary.text([], photos: false) == "")
        #expect(FilesSummary.text([recording("a.h264", sizeKB: 1536)], photos: false) == "1 vídeo, 1.5 MB")
        let many = (0 ..< 12).map { recording("\($0).h264", sizeKB: $0 == 0 ? 340 * 1024 - 11 * 1024 : 1024) }
        #expect(FilesSummary.text(many, photos: false) == "12 vídeos, 340 MB")
        #expect(FilesSummary.text([recording("a.jpg", sizeKB: 512)], photos: true) == "1 foto, 0.5 MB")
        #expect(FilesSummary.text([recording("a.jpg"), recording("b.jpg")], photos: true) == "2 fotos, 2.0 MB")
        #expect(FilesSummary.size(sizeKB: 2 * 1024 * 1024) == "2.0 GB")
    }

    @Test func duration() {
        #expect(FilesSummary.duration(65) == "1:05")
        #expect(FilesSummary.duration(3725) == "1:02:05")
        #expect(FilesSummary.duration(-3) == "0:00")
    }

    @Test func arrowsMoveInTheList() {
        let list = [recording("a.h264"), recording("b.h264"), recording("c.h264")]
        #expect(FilesList.moved(from: "a.h264", in: list, forward: true)?.fileName == "b.h264")
        #expect(FilesList.moved(from: "a.h264", in: list, forward: false) == nil)
        #expect(FilesList.moved(from: "c.h264", in: list, forward: true) == nil)
        #expect(FilesList.moved(from: nil, in: list, forward: true)?.fileName == "a.h264")
        #expect(FilesList.moved(from: "sumiu", in: list, forward: false)?.fileName == "c.h264")
    }

    @Test func kindOnlyIfPresent() {
        let list = [recording("x[M].h264"), recording("y[R].h264")]
        #expect(FilesList.kinds(in: list) == [.motion, .regular])
        #expect(FilesList.visible(list, kind: .motion).map(\.fileName) == ["x[M].h264"])
        #expect(FilesList.visible(list, kind: .alarm).count == 2)
        #expect(FilesList.visible(list, kind: nil).count == 2)
    }

    @Test func downloadsOnlyWhatIsMissing() {
        let list = [recording("a.h264"), recording("b.h264"), recording("c.h264"), recording("d.h264")]
        let picked: Set<Recording.ID> = ["a.h264", "b.h264", "c.h264", "escondido"]
        let missing = FilesList.downloadable(list, picked: picked,
                                             isWhole: { $0.fileName == "a.h264" }, isQueued: { $0.fileName == "b.h264" })
        #expect(missing.map(\.fileName) == ["c.h264"])
    }

    @Test func downloadLine() {
        #expect(DownloadLine.text([]) == nil)
        #expect(DownloadLine.text([.finished, .running, .waiting, .waiting, .waiting]) == "Baixando 1 de 5")
        #expect(DownloadLine.text([.running, .running, .waiting, .waiting, .waiting]) == "Baixando 2 de 5")
        // Cancelados e falhos não contam no total.
        #expect(DownloadLine.text([.running, .cancelled, .failed(.cut)]) == "Baixando 1 de 1")
        #expect(DownloadLine.text([.finished, .finished]) == "Downloads concluídos")
        #expect(DownloadLine.text([.finished, .failed(.cut)]) == "1 download falhou")
        #expect(DownloadLine.text([.failed(.cut), .failed(.stalled)]) == "2 downloads falharam")
        #expect(DownloadLine.text([.cancelled]) == "Downloads cancelados")
    }

    @Test func samePhotoIsNotDownloadedTwice() {
        var photos = PhotosInFlight()
        let (first, second) = (UUID(), UUID())
        let list = [recording("a.jpg"), recording("b.jpg")]
        #expect(photos.reserve(list, camera: first).map(\.fileName) == ["a.jpg", "b.jpg"])
        #expect(photos.reserve(list, camera: first).isEmpty)
        #expect(photos.reserve([list[0]], camera: second).count == 1)
        photos.finish(list[0], camera: first)
        #expect(photos.reserve(list, camera: first).map(\.fileName) == ["a.jpg"])
    }
}
