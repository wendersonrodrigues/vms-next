import CoreImage
import Foundation
import Testing
@testable import VMSNext

private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

/// Passa uma cor lisa de 32×32 pelos filtros, em sRGB linear (como na camada), e lê o pixel do meio (0…255).
private func render(_ adjustment: ImageAdjustment, _ red: Int, _ green: Int, _ blue: Int) -> [Int] {
    let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!])
    let color = CIColor(red: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, colorSpace: sRGB)!
    let bounds = CGRect(x: 0, y: 0, width: 32, height: 32)
    var image = CIImage(color: color).cropped(to: bounds)
    for filter in adjustment.makeFilters() ?? [] {
        filter.setValue(image, forKey: kCIInputImageKey)
        image = filter.outputImage!
    }
    var pixel = [UInt8](repeating: 0, count: 4)
    context.render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 16, y: 16, width: 1, height: 1),
                   format: .RGBA8, colorSpace: sRGB)
    return pixel.prefix(3).map(Int.init)
}

/// Cinza: os três canais a até 3 do esperado.
private func expectGray(_ adjustment: ImageAdjustment, _ input: Int, _ expected: Int,
                        sourceLocation: SourceLocation = #_sourceLocation) {
    let out = render(adjustment, input, input, input)
    #expect(out.allSatisfy { abs($0 - expected) <= 3 }, "\(input) → \(out), esperado \(expected)",
            sourceLocation: sourceLocation)
}

@Test func neutralHasNoFilters() {
    #expect(ImageAdjustment().isNeutral)
    #expect(ImageAdjustment().makeFilters() == nil)
    #expect(!ImageAdjustment(sharpness: 1).isNeutral)
}

@Test func brightnessLiftsShadows() {
    let up = ImageAdjustment(brightness: 100)
    expectGray(up, 50, 113)
    expectGray(up, 90, 151)
    expectGray(up, 200, 226)
    expectGray(ImageAdjustment(brightness: -100), 90, 32)
}

@Test func contrastKeepsDetail() {
    let up = ImageAdjustment(contrast: 60)
    expectGray(up, 50, 27)
    expectGray(up, 90, 79)
    expectGray(up, 200, 222)
    let down = ImageAdjustment(contrast: -100)
    expectGray(down, 50, 89)
    expectGray(down, 200, 164)
}

@Test func saturationZeroIsGray() {
    let out = render(ImageAdjustment(saturation: -100), 200, 100, 50)
    #expect(out.allSatisfy { abs($0 - 118) <= 3 }, "\(out)")
}

@Test func filterOrderAndSharpness() throws {
    let filters = try #require(ImageAdjustment(sharpness: 100).makeFilters())
    #expect(filters.map(\.name) == ["CILinearToSRGBToneCurve", "CIGammaAdjust", "CIColorControls",
                                    "CISRGBToneCurveToLinear", "CIUnsharpMask"])
    #expect((filters[4].value(forKey: kCIInputIntensityKey) as? Double) == 2)
    #expect((filters[4].value(forKey: kCIInputRadiusKey) as? Double) == 2.5)
}

@MainActor
@Test func storedUntilReset() throws {
    let suite = "VMSNextTests.imageAdjustment.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let key = "playback.imageAdjustment"
    let value = ImageAdjustment(brightness: 40, contrast: -20, sharpness: 30, saturation: 10)

    let store = ImageAdjustmentStore(defaults: defaults)
    #expect(store.value.isNeutral)
    store.value = value
    #expect(ImageAdjustmentStore(defaults: defaults).value == value)

    store.reset()
    #expect(store.value.isNeutral)
    #expect(ImageAdjustmentStore(defaults: defaults).value.isNeutral)

    defaults.set(Data(#"{"brightness":999,"contrast":-999,"sharpness":-5,"saturation":0}"#.utf8), forKey: key)
    #expect(ImageAdjustmentStore(defaults: defaults).value
        == ImageAdjustment(brightness: 100, contrast: -100, sharpness: 0, saturation: 0))

    defaults.set(Data("estragado".utf8), forKey: key)
    #expect(ImageAdjustmentStore(defaults: defaults).value.isNeutral)
}
