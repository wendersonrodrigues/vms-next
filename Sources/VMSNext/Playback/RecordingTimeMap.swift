import Foundation

/// Que hora da gravação está em cada ponto do MP4 baixado.
///
/// Os dois só andam juntos numa gravação sem falhas. Quando a câmera perde a conexão, o equipamento grava alguns
/// quadros soltos e depois um buraco, e o MP4 sai mais curto: sem isto, o relógio ficava até um minuto atrás da
/// hora escrita na imagem.
struct RecordingTimeMap: Codable, Hashable {
    /// Daqui em diante os dois andam juntos, até o ponto seguinte. Segundos desde o começo de cada um.
    struct Point: Codable, Hashable {
        let file: TimeInterval
        let real: TimeInterval
    }

    /// A hora do quadro-chave só tem segundos inteiros: diferença menor que esta não é buraco.
    private static let slack: TimeInterval = 1.5

    private(set) var points: [Point] = []
    /// Duração do que já foi escrito no arquivo.
    private var written: TimeInterval = 0

    /// Um quadro escrito no arquivo. `keyTime`: a hora gravada nele, só nos quadros-chave.
    mutating func add(keyTime: Date?, duration: TimeInterval, begin: Date) {
        defer { written += duration }
        guard let keyTime else { return }
        let real = max(keyTime.timeIntervalSince(begin), 0)
        guard let last = points.last else {
            return points.append(Point(file: written, real: real < Self.slack ? written : real))
        }
        guard abs(real - (last.real + written - last.file)) >= Self.slack else { return }
        // O relógio da câmera pode ser acertado para trás: a hora mostrada espera.
        points.append(Point(file: written, real: max(real, last.real)))
    }

    /// Hora da gravação (segundos desde o início dela) num ponto do arquivo.
    func real(at file: TimeInterval) -> TimeInterval {
        guard let index = points.lastIndex(where: { $0.file <= file }) else { return points.first?.real ?? file }
        let time = points[index].real + file - points[index].file
        return index + 1 < points.count ? min(time, points[index + 1].real) : time
    }

    /// Ponto do arquivo com esta hora da gravação; dentro de um buraco, o primeiro quadro depois dele.
    func file(at real: TimeInterval) -> TimeInterval {
        guard let index = points.lastIndex(where: { $0.real <= real }) else { return points.first?.file ?? real }
        let time = points[index].file + real - points[index].real
        return index + 1 < points.count ? min(time, points[index + 1].file) : time
    }
}
