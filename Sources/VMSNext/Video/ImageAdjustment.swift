import CoreImage
import Foundation

/// Ajuste da imagem só na tela: o vídeo, o download, a foto e a câmera não mudam.
struct ImageAdjustment: Codable, Equatable {
    /// −100…100; a nitidez vai de 0 a 100.
    var brightness = 0, contrast = 0, sharpness = 0, saturation = 0

    var isNeutral: Bool { self == ImageAdjustment() }

    func clamped() -> ImageAdjustment {
        func limit(_ value: Int, from low: Int = -100) -> Int { min(max(value, low), 100) }
        return ImageAdjustment(brightness: limit(brightness), contrast: limit(contrast),
                               sharpness: limit(sharpness, from: 0), saturation: limit(saturation))
    }

    /// Filtros para a camada do vídeo, na ordem; nil se não há o que mudar.
    /// A camada trabalha em sRGB linear: sem as duas conversões, o contraste leva os tons escuros a preto.
    func makeFilters() -> [CIFilter]? {
        guard !isNeutral else { return nil }
        let filters: [CIFilter?] = [
            CIFilter(name: "CILinearToSRGBToneCurve"),
            // Brilho por gama: clareia as partes escuras sem lavar o preto.
            CIFilter(name: "CIGammaAdjust", parameters: ["inputPower": pow(2, -Double(brightness) / 100)]),
            CIFilter(name: "CIColorControls", parameters: [kCIInputContrastKey: 1 + Double(contrast) / 200,
                                                           kCIInputSaturationKey: 1 + Double(saturation) / 100]),
            CIFilter(name: "CISRGBToneCurveToLinear"),
            CIFilter(name: "CIUnsharpMask", parameters: [kCIInputRadiusKey: 2.5,
                                                         kCIInputIntensityKey: Double(sharpness) / 50]),
        ]
        return filters.compactMap { $0 }
    }
}

/// O ajuste escolhido: vale para todos os vídeos e continua ao reabrir o app, até Resetar.
@MainActor
final class ImageAdjustmentStore: ObservableObject {
    private static let key = "playback.imageAdjustment"
    private let defaults: UserDefaults

    @Published var value: ImageAdjustment {
        didSet { defaults.set(try? JSONEncoder().encode(value), forKey: Self.key) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(ImageAdjustment.self, from: $0) }
        value = saved?.clamped() ?? ImageAdjustment()
    }

    func reset() { value = ImageAdjustment() }
}
