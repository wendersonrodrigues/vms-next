import Foundation
import Testing
@testable import VMSNext

/// Tags com instante: só estruturas e JSON na memória; o arquivo de tags do Mac nunca é aberto.
private let cameraID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
private let begin = Date(timeIntervalSinceReferenceDate: 700_000_000)
private let video = Recording(fileName: "1400[M].h264", begin: begin, end: begin.addingTimeInterval(600), sizeKB: 1, channel: 0)

private func tagged(_ tags: [String] = []) -> TaggedRecording {
    TaggedRecording(cameraID: cameraID, fileName: video.fileName, begin: video.begin, end: video.end, tags: tags)
}

private func json(_ item: TaggedRecording) throws -> String {
    String(decoding: try JSONEncoder().encode([item]), as: UTF8.self)
}

/// A estrutura de antes desta mudança, sem `moments`.
private struct OldTaggedRecording: Codable {
    let cameraID: UUID
    let fileName: String
    let begin: Date
    let end: Date
    var tags: [String]
}

@Test func readsOldFile() throws {
    let old = OldTaggedRecording(cameraID: cameraID, fileName: video.fileName, begin: video.begin, end: video.end,
                                 tags: ["Entrega"])
    let data = try JSONEncoder().encode([old])
    let read = try JSONDecoder().decode([TaggedRecording].self, from: data)
    #expect(read == [tagged(["Entrega"])])
    #expect(read[0].moments == nil)
}

@Test func oldAppReadsNewFile() throws {
    var item = tagged()
    item.add("Entrega", at: 128)
    let data = try JSONEncoder().encode([item])
    let read = try JSONDecoder().decode([OldTaggedRecording].self, from: data)
    #expect(read.map(\.tags) == [["Entrega"]])
    #expect(read[0].begin == video.begin)
}

@Test func addsMomentOnce() {
    var item = tagged()
    item.add("Entrega", at: 128)
    item.add("Entrega", at: 128.9)
    #expect(item.moments == ["Entrega": [128]])
    item.add("Entrega", at: 40)
    #expect(item.moments == ["Entrega": [40, 128]])
    #expect(item.tags == ["Entrega"])
}

@Test func tagWithoutInstantAddsNoMoment() throws {
    var item = tagged()
    item.add("Entrega", at: nil)
    #expect(item.tags == ["Entrega"])
    #expect(item.moments == nil)
    #expect(try !json(item).contains("moments"))
}

@Test func removingTagRemovesMoments() throws {
    var item = tagged()
    item.add("Entrega", at: 128)
    item.add("Visita", at: 30)
    item.remove("Entrega")
    #expect(item.tags == ["Visita"])
    #expect(item.moments == ["Visita": [30]])
    item.remove("Visita")
    #expect(item.moments == nil)
    #expect(try !json(item).contains("moments"))
}

@Test func removingLastMomentKeepsTag() throws {
    var item = tagged()
    item.add("Entrega", at: 40)
    item.add("Entrega", at: 128)
    item.removeMoment("Entrega", at: 40)
    #expect(item.moments == ["Entrega": [128]])
    item.removeMoment("Entrega", at: 128)
    #expect(item.tags == ["Entrega"])
    #expect(item.moments == nil)
    #expect(try !json(item).contains("moments"))
}

@Test func instantIsTheWholeSecondInsideTheRecording() {
    #expect(TaggedRecording.instant(begin.addingTimeInterval(128.9), in: video) == 128)
    #expect(TaggedRecording.instant(begin.addingTimeInterval(-3), in: video) == 0)
    #expect(TaggedRecording.instant(begin.addingTimeInterval(900), in: video) == 600)
    #expect(TaggedRecording.instant(nil, in: video) == nil)
}

@Test func listsMomentsOfTheDayInOrder() {
    var item = tagged()
    item.add("Visita", at: 200)
    item.add("Entrega", at: 128)
    item.add("Sem marca", at: nil)
    let moments = TagMoment.list(in: [video], items: [item.id: item], cameraID: cameraID)
    #expect(moments.map(\.tag) == ["Entrega", "Visita"])
    #expect(moments.map(\.date) == [begin.addingTimeInterval(128), begin.addingTimeInterval(200)])
    #expect(moments.map(\.second) == [128, 200])
    #expect(TagMoment.list(in: [video], items: [item.id: item], cameraID: UUID()).isEmpty)
}

@Test func photoDoesNotRepeatTheMomentsOfTheVideo() {
    var item = tagged()
    item.add("Entrega", at: 128)
    let photo = Recording(fileName: "1400[M].jpg", begin: begin, end: begin, sizeKB: 1, channel: 0)
    #expect(TagMoment.list(in: [photo], items: [item.id: item], cameraID: cameraID).isEmpty)
}

@Test func taggedListHasOneEntryPerMomentOrOnePerVideo() {
    var marked = tagged()
    marked.add("Entrega", at: 40)
    marked.add("Entrega", at: 128)
    let whole = TaggedRecording(cameraID: cameraID, fileName: "1500[R].h264", begin: begin.addingTimeInterval(3600),
                                end: begin.addingTimeInterval(4200), tags: ["Entrega"])
    let entries = TagEntry.list("Entrega", in: [whole, marked])
    #expect(entries.map(\.second) == [nil, 128, 40])
    #expect(entries.map(\.item.fileName) == [whole.fileName, marked.fileName, marked.fileName])
    #expect(Set(entries.map(\.id)).count == 3)
}

@Test func clickPicksTheTopMarkAndMissesBesideIt() {
    // Faixa de 40 pt: a marca ocupa um quadrado em volta do ponto.
    let size = RecordingTimeline.markSize
    let y = RecordingTimeline.markCenterY(laneHeight: 40)
    #expect(RecordingTimeline.markIndex(at: CGPoint(x: 100, y: y), marks: [100, 300], laneHeight: 40) == 0)
    #expect(RecordingTimeline.markIndex(at: CGPoint(x: 103, y: y), marks: [100, 105], laneHeight: 40) == 1)
    #expect(RecordingTimeline.markIndex(at: CGPoint(x: 100 + size, y: y), marks: [100], laneHeight: 40) == nil)
    #expect(RecordingTimeline.markIndex(at: CGPoint(x: 100, y: 1), marks: [100], laneHeight: 40) == nil)
}
