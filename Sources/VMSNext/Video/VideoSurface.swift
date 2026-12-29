import AVFoundation

/// As camadas de vídeo da tela de Gravações e o envio dos quadros. Uma superfície só, usada pela reprodução do
/// equipamento (`PlaybackSession`) e pela do Mac (`LocalPlayback`): foto, zoom, lentes e ajuste valem nas duas.
@MainActor
final class VideoSurface: ObservableObject {
    let layer = VideoSurface.makeLayer()
    /// Segunda camada com o mesmo vídeo (câmera dividida). Só existe quando pedida, para não decodificar em dobro.
    @Published private(set) var mirrorLayer: AVSampleBufferDisplayLayer?
    let fanout = RendererFanout()

    init() {
        fanout.add(layer.sampleBufferRenderer)
    }

    private static func makeLayer() -> AVSampleBufferDisplayLayer {
        let layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspect
        return layer
    }

    /// Só cria ou descarta a segunda camada; quem toca é que manda imagem para ela.
    func setMirrored(_ on: Bool) {
        guard on != (mirrorLayer != nil) else { return }
        if on {
            let layer = Self.makeLayer()
            fanout.add(layer.sampleBufferRenderer)
            mirrorLayer = layer
        } else if let layer = mirrorLayer {
            fanout.remove(layer.sampleBufferRenderer)
            mirrorLayer = nil
        }
    }
}
