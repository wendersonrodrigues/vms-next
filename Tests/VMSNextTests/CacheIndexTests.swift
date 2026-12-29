import Foundation
import Testing
@testable import VMSNext

struct CacheIndexTests {
    private func index(_ pieces: [Data]) -> CacheIndex {
        var index = CacheIndex()
        for piece in pieces { index.scan(piece) }
        return index
    }

    @Test func sameKeysForAnySplit() {
        let stream = FakeStream.gops(0, 5)
        let whole = index([stream])
        #expect(whole.keys.count == 6)
        #expect(whole.bytes == stream.count)
        for n in [1, 7] {
            let parts = index(FakeStream.split(stream, every: n))
            #expect(parts.keys == whole.keys)
            #expect(parts.bytes == stream.count)
        }
    }

    @Test func matchesParser() {
        let stream = FakeStream.noise + FakeStream.gops(0, 3)
        func keyframes(_ data: Data) -> [Date] {
            let parser = XMMediaParser()
            var times: [Date] = []
            parser.onFrame = { if $0.isKeyframe { times.append($0.timestamp!) } }
            parser.push(data)
            return times
        }
        let built = index([stream])
        #expect(built.keys.map(\.time) == keyframes(stream))
        for key in built.keys {
            #expect(keyframes(stream.subdata(in: key.offset ..< stream.count)).first == key.time)
            #expect(stream[key.offset + 3] == 0xFC)
        }
    }

    @Test func lookup() {
        let built = index([FakeStream.gops(0, 3)])
        #expect(built.offset(at: FakeStream.time(-1)) == nil)
        #expect(built.offset(at: FakeStream.time(0)) == 0)
        #expect(built.offset(at: FakeStream.time(2).addingTimeInterval(0.5)) == built.keys[2].offset)
        #expect(built.offset(at: FakeStream.time(60)) == built.keys[3].offset)
    }

    @Test func keyOnlyWhenFrameIsWhole() {
        let frame = FakeStream.key(FakeStream.time(0))
        var built = index([frame.dropLast()])
        #expect(built.keys.isEmpty)
        built.scan(frame.suffix(1))
        #expect(built.keys == [CacheIndex.Key(offset: 0, time: FakeStream.time(0), length: 40)])
    }

    @Test func invalidDateIsNotKey() {
        var frame = FakeStream.key(FakeStream.time(0))
        frame.replaceSubrange(8 ..< 12, with: [0, 0, 0, 0])
        let built = index([frame + FakeStream.gops(1, 1)])
        #expect(built.keys.map(\.time) == [FakeStream.time(1)])
    }
}
