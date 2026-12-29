import AVFoundation
import Testing
@testable import VMSNext

/// Câmera dividida: duas lentes 16:9, uma em cima da outra.
private let dual = CGSize(width: 2304, height: 2592)
private let single = CGSize(width: 1920, height: 1080)
/// Quadros mais largo, mais alto e na proporção exata da imagem: faixas pretas nos lados, em cima e embaixo, e nenhuma.
private let views = [CGSize(width: 1000, height: 400), CGSize(width: 400, height: 500), CGSize(width: 800, height: 450)]

/// O que a tela mostra, em pixels da imagem (origem embaixo), lido das camadas montadas pelo quadro de verdade.
@MainActor
private func onScreen(view: CGSize, video: CGSize, crop: SplitPart, zoom: DigitalZoom) throws -> CGRect {
    let host = LayerHostView(frame: CGRect(origin: .zero, size: view))
    let layer = AVSampleBufferDisplayLayer()
    host.crop = crop
    host.videoSize = video
    host.zoom = zoom.scale
    host.pan = zoom.pan
    host.host(layer)
    host.layout()
    let clip = try #require(host.layer?.sublayers?.first)
    // A imagem cabe inteira na camada do vídeo (resizeAspect).
    let image = AVMakeRect(aspectRatio: video, insideRect: layer.frame)
    let visible = image.intersection(clip.bounds)
    guard !visible.isEmpty else { return .null }
    let pixels = video.width / image.width
    return CGRect(x: (visible.minX - image.minX) * pixels, y: (visible.minY - image.minY) * pixels,
                  width: visible.width * pixels, height: visible.height * pixels)
}

/// A foto arredonda para pixels inteiros. Só faixa preta na tela: não há foto.
private func close(_ a: CGRect, _ b: CGRect) -> Bool {
    if b.isEmpty { return a.isEmpty }
    return abs(a.minX - b.minX) <= 1.01 && abs(a.minY - b.minY) <= 1.01 && abs(a.maxX - b.maxX) <= 1.01 && abs(a.maxY - b.maxY) <= 1.01
}

@MainActor
private func zoom(_ factor: CGFloat, drag: CGSize = .zero, in view: CGSize) -> DigitalZoom {
    let zoom = DigitalZoom()
    zoom.viewSize = view
    zoom.magnify(by: factor)
    zoom.commit()
    zoom.drag(by: drag)
    return zoom
}

/// Sem zoom, com zoom no meio, com a imagem arrastada e arrastada além da borda.
@MainActor @Test(arguments: [SplitPart.full, .top, .bottom], views)
func photoMatchesScreen(crop: SplitPart, view: CGSize) throws {
    let video = crop == .full ? single : dual
    let steps: [(CGFloat, CGSize)] = [(1, .zero), (1.2, .zero), (3, .zero), (3, CGSize(width: 90, height: -60)),
                                      (2, CGSize(width: -5000, height: 5000)), (8, CGSize(width: 5000, height: 0))]
    for (factor, drag) in steps {
        let zoom = zoom(factor, drag: drag, in: view)
        let photo = FrameSnapshot.region(of: CGRect(origin: .zero, size: video), zoom: zoom, crop: crop)
        let screen = try onScreen(view: view, video: video, crop: crop, zoom: zoom)
        #expect(close(photo, screen), "zoom \(factor), arrasto \(drag): foto \(photo), tela \(screen)")
    }
}

@MainActor @Test func photoWithZoomIsSmaller() {
    let view = CGSize(width: 800, height: 450)
    let full = CGRect(origin: .zero, size: single)
    #expect(FrameSnapshot.region(of: full, zoom: zoom(2, in: view), crop: .full) == CGRect(x: 480, y: 270, width: 960, height: 540))
    #expect(FrameSnapshot.region(of: full, zoom: nil, crop: .full) == full)
}

/// Quadro largo com câmera dividida: a foto fica dentro da metade e na proporção dela, sem contar as faixas pretas.
@MainActor @Test func photoOfHalfIgnoresBlackBars() {
    let view = CGSize(width: 1000, height: 400)
    let full = CGRect(origin: .zero, size: dual)
    #expect(FrameSnapshot.region(of: full, zoom: zoom(2, in: view), crop: .top) == CGRect(x: 576, y: 1620, width: 1152, height: 648))
    #expect(FrameSnapshot.region(of: full, zoom: zoom(2, in: view), crop: .bottom) == CGRect(x: 576, y: 324, width: 1152, height: 648))
}
