import CoreGraphics
import Testing
@testable import VMSNext

/// Câmera dupla: cada lente é 16:9.
private let video = CGSize(width: 2304, height: 2592)
private let area = CGSize(width: 1000, height: 600)
private let parts: [SplitPart] = [.top, .bottom]

private func close(_ a: CGRect?, _ b: CGRect) -> Bool {
    guard let a else { return false }
    return abs(a.minX - b.minX) < 0.01 && abs(a.minY - b.minY) < 0.01
        && abs(a.width - b.width) < 0.01 && abs(a.height - b.height) < 0.01
}

@Test func sideBySide() {
    let frames = LensLayout.side.frames(parts: parts, swapped: false, video: video, in: area)
    let height: CGFloat = 499 * 9 / 16
    #expect(close(frames[.top], CGRect(x: 0, y: (600 - height) / 2, width: 499, height: height)))
    #expect(close(frames[.bottom], CGRect(x: 501, y: (600 - height) / 2, width: 499, height: height)))
}

@Test func stacked() {
    let frames = LensLayout.stacked.frames(parts: parts, swapped: false, video: video, in: area)
    let width: CGFloat = 299 * 16 / 9
    #expect(close(frames[.top], CGRect(x: (1000 - width) / 2, y: 0, width: width, height: 299)))
    #expect(close(frames[.bottom], CGRect(x: (1000 - width) / 2, y: 301, width: width, height: 299)))
}

@Test func corner() {
    let frames = LensLayout.corner.frames(parts: parts, swapped: false, video: video, in: area)
    #expect(close(frames[.top], CGRect(x: 0, y: 18.75, width: 1000, height: 562.5)))
    let small = frames[.bottom]!
    #expect(small.width == 250)
    #expect(abs(small.height - 140.625) < 0.01)
    #expect(small.maxX < 1000 && small.maxX > 980)
    #expect(small.maxY < 600 && small.maxY > 580)
}

@Test func swapAndOrder() {
    let swapped = LensLayout.side.frames(parts: parts, swapped: true, video: video, in: area)
    #expect(swapped[.bottom]?.minX == 0)
    #expect(swapped[.top]?.minX == 501)
    let bottomFirst = LensLayout.side.frames(parts: [.bottom, .top], swapped: false, video: video, in: area)
    #expect(bottomFirst[.bottom]?.minX == 0)
    let corner = LensLayout.corner.frames(parts: parts, swapped: true, video: video, in: area)
    #expect(corner[.bottom]?.width == 1000)
    #expect(corner[.top]?.width == 250)
    // Uma lente só ocupa a área, em qualquer modo.
    let single = LensLayout.corner.frames(parts: [.bottom], swapped: true, video: video, in: area)
    #expect(single.count == 1)
    #expect(close(single[.bottom], CGRect(x: 0, y: 18.75, width: 1000, height: 562.5)))
    // Tamanho do vídeo ainda desconhecido: lentes 16:9, sem divisão por zero.
    let unknown = LensLayout.side.frames(parts: parts, swapped: false, video: .zero, in: area)
    #expect(unknown[.top]?.width == 499)
    #expect(LensLayout.side.frames(parts: parts, swapped: false, video: video, in: .zero)[.top]?.width == 0)
}
