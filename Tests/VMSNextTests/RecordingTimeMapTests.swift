import Foundation
import Testing
@testable import VMSNext

/// A hora real de cada ponto do MP4, com pedaços que o equipamento não gravou.
@Suite struct RecordingTimeMapTests {
    private let begin = Date(timeIntervalSince1970: 1_736_928_000)

    /// Trechos de um quadro cada: (hora do quadro-chave, duração no arquivo).
    private func map(_ gops: [(TimeInterval, TimeInterval)]) -> RecordingTimeMap {
        var map = RecordingTimeMap()
        for (real, duration) in gops { map.add(keyTime: begin.addingTimeInterval(real), duration: duration, begin: begin) }
        return map
    }

    @Test func withoutGapsTimeIsTheSame() {
        // A hora do quadro-chave só tem segundos inteiros: a diferença de até 1 s não é um buraco.
        let map = map([(0, 2.9), (2, 2.9), (5, 2.9), (8, 2.9)])
        #expect(map.points.count == 1)
        #expect(map.real(at: 7) == 7)
        #expect(map.file(at: 7) == 7)
    }

    /// Entre 3 s e 33 s nada foi gravado: no arquivo, o segundo 3 já é o 33 da gravação.
    @Test func gapJumpsForward() {
        let map = map([(0, 3), (33, 3), (36, 3)])
        #expect(map.real(at: 2) == 2)
        #expect(map.real(at: 3) == 33)
        #expect(map.real(at: 8) == 38)
        #expect(map.file(at: 34) == 4)
        // Um ponto dentro do buraco cai no primeiro quadro depois dele.
        #expect(map.file(at: 20) == 3)
    }

    /// Mais som que tempo, ou o relógio da câmera acertado para trás: a hora espera, nunca volta.
    @Test func timeNeverGoesBack() {
        let map = map([(0, 5), (1, 5), (2, 3), (5, 3)])
        let shown = stride(from: 0.0, through: 16, by: 0.25).map { map.real(at: $0) }
        #expect(shown == shown.sorted())
        #expect(map.real(at: 4) == 1)
        #expect(map.real(at: 14) == 6)
    }

    @Test func survivesSaving() throws {
        let map = map([(0, 3), (33, 3)])
        let copy = try JSONDecoder().decode(RecordingTimeMap.self, from: JSONEncoder().encode(map))
        #expect(copy == map)
    }
}
