import Foundation
import Testing
@testable import VMSNext

struct DownloadFormatTests {
    @Test func againNamesEachFormat() {
        #expect(DownloadFormat.allCases.map(\.againTitle) == ["Baixar de novo em MP4", "Baixar de novo em H.264/H.265"])
    }

    @Test func extensionFollowsCodec() {
        #expect(DownloadFormat.mp4.fileExtension(codec: .h264) == "mp4")
        #expect(DownloadFormat.mp4.fileExtension(codec: nil) == "mp4")
        #expect(DownloadFormat.original.fileExtension(codec: .h264) == "h264")
        #expect(DownloadFormat.original.fileExtension(codec: .h265) == "h265")
        #expect(DownloadFormat.original.fileExtension(codec: nil) == nil)
    }

    /// O registro de quem já usava o app não tem o campo.
    @Test func oldRecordsAreMP4() throws {
        let old = """
        {"cameraID":"00000000-0000-0000-0000-000000000001","fileName":"/a[R].h264","begin":0,"end":60,"path":"/tmp/a.mp4","stream":0,"photo":false}
        """
        let item = try JSONDecoder().decode(DownloadedRecordings.Item.self, from: Data(old.utf8))
        #expect(item.format == nil)
        #expect(item.format == nil)
    }

    /// A lista diz o formato do último arquivo baixado, com o codec do original.
    @MainActor
    @Test func listNamesTheSavedFormat() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let saved = DownloadedRecordings(fileURL: folder.appendingPathComponent("baixados.json"))
        let camera = Camera(name: "Teste", host: "192.0.2.10")
        let video = Recording(fileName: "/a[R].h264", begin: FakeStream.time(0), end: FakeStream.time(60), sizeKB: 1, channel: 0)
        #expect(saved.formatName(of: video, camera: camera) == nil)
        // O nome no equipamento termina em .h264 mesmo com o vídeo em H.265: vale o arquivo do Mac.
        for (file, name) in [("a.mp4", "MP4"), ("a.h264", "H.264"), ("a.h265", "H.265")] {
            saved.mark(video, camera: camera, url: folder.appendingPathComponent(file))
            #expect(saved.formatName(of: video, camera: camera) == name)
        }
        let photo = Recording(fileName: "/a[M].jpg", begin: FakeStream.time(0), end: FakeStream.time(0), sizeKB: 1, channel: 0)
        #expect(saved.formatName(of: photo, camera: camera) == nil)
        saved.mark(photo, camera: camera, url: folder.appendingPathComponent("a.jpg"))
        #expect(saved.formatName(of: photo, camera: camera) == "JPG")
    }

    @MainActor
    @Test func recordKeepsTheFormat() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = folder.appendingPathComponent("a.h265")
        try Data([1]).write(to: video)
        let list = folder.appendingPathComponent("baixados.json")
        let camera = Camera(name: "A", host: "192.0.2.1")
        let recording = Recording(fileName: "/a[R].h264", begin: FakeStream.time(0), end: FakeStream.time(40), sizeKB: 4, channel: 0)
        DownloadedRecordings(fileURL: list).mark(recording, camera: camera, url: video, format: .original)
        let item = try #require(DownloadedRecordings(fileURL: list).items.values.first)
        #expect(item.format == .original)
    }
}
