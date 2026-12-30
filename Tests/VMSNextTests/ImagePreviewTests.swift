import CoreGraphics
import Testing
@testable import VMSNext

private func settings(brightness: Int = 50, contrast: Int = 50, saturation: Int = 50, hue: Int = 50,
                      mirror: Bool = false, flip: Bool = false) -> ImageSettings {
    ImageSettings(brightness: brightness, contrast: contrast, saturation: saturation, hue: hue, mirror: mirror, flip: flip)
}

// Sempre as mesmas: cada `Camera(...)` nasce com outro id.
private let cameraA = Camera(name: "Câmera A", host: "192.0.2.1")
private let cameraB = Camera(name: "Câmera B", host: "192.0.2.2")

private func picture(width: Int) -> CGImage {
    CGContext(data: nil, width: width, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
}

/// Pedidos de foto que só terminam quando o teste responde, e atrasos que terminam na hora.
@MainActor private final class Fake {
    private(set) var cameras: [Camera] = []
    private(set) var delays: [Duration] = []
    private var pending: [CheckedContinuation<ThumbnailResult, Never>?] = []

    func model() -> ImagePreviewModel {
        ImagePreviewModel(grab: { camera in
            self.cameras.append(camera)
            return await withCheckedContinuation { self.pending.append($0) }
        }, sleep: { self.delays.append($0) })
    }

    func asked(_ count: Int) async {
        for _ in 0 ..< 1000 where pending.count < count { await Task.yield() }
        #expect(pending.count == count)
    }

    func answer(_ index: Int, _ result: ThumbnailResult) {
        pending[index]?.resume(returning: result)
        pending[index] = nil
    }

    /// Um pedido inteiro, respondido com `result`.
    func load(_ model: ImagePreviewModel, _ camera: Camera, _ values: ImageSettings = settings(), saves: Int = 0,
              answering result: ThumbnailResult) async {
        let count = pending.count
        let task = Task { await model.load(camera, values: values, saves: saves) }
        await asked(count + 1)
        answer(count, result)
        await task.value
    }
}

struct PreviewEffectTests {
    @Test func sameValuesHaveNoEffect() {
        #expect(PreviewEffect.from(photo: settings(), edited: settings()) == .none)
        let mirrored = settings(saturation: 0, mirror: true, flip: true)
        #expect(PreviewEffect.from(photo: mirrored, edited: mirrored) == .none)
    }

    @Test func orientationOnlyWhenDifferentFromPhoto() {
        let effect = PreviewEffect.from(photo: settings(mirror: true), edited: settings(flip: true))
        #expect(effect.mirror)
        #expect(effect.flip)
    }

    @Test func colorsAreRelativeToPhoto() {
        let effect = PreviewEffect.from(photo: settings(brightness: 60, contrast: 40, saturation: 40),
                                        edited: settings(brightness: 72, contrast: 60, saturation: 60, hue: 60))
        #expect(abs(effect.brightness - 0.1) < 0.0001)
        #expect(abs(effect.contrast - (0.4 + 60.0 / 83) / (0.4 + 40.0 / 83)) < 0.0001)
        #expect(abs(effect.saturation - 1.5) < 0.0001)
        #expect(abs(effect.hueDegrees - 36) < 0.0001)
    }

    @Test func grayPhotoDoesNotDivideByZero() {
        #expect(PreviewEffect.from(photo: settings(saturation: 0), edited: settings(saturation: 80)).saturation == 4)
    }
}

@MainActor struct ImagePreviewModelTests {
    @Test func photoKeepsTheValuesOfWhenItWasTaken() async {
        let fake = Fake()
        let model = fake.model()
        await fake.load(model, cameraA, settings(brightness: 60), answering: .image(picture(width: 2)))
        #expect(model.photo?.settings == settings(brightness: 60))
        #expect(!model.loading)
        #expect(fake.delays.isEmpty)
    }

    @Test func lateAnswerFromPreviousCameraIsIgnored() async {
        let fake = Fake()
        let model = fake.model()
        await fake.load(model, cameraA, answering: .image(picture(width: 1)))
        let first = Task { await model.load(cameraA, values: settings()) }
        await fake.asked(2)
        let second = Task { await model.load(cameraB, values: settings()) }
        await fake.asked(3)
        // A foto da câmera 1 some já no pedido da 2.
        #expect(model.photo == nil)
        fake.answer(2, .image(picture(width: 3)))
        await second.value
        fake.answer(1, .image(picture(width: 4)))
        await first.value
        #expect(model.photo?.image.width == 3)
        #expect(!model.loading)
    }

    @Test func valuesChangingDiscardsThePhotoOnItsWay() async {
        let fake = Fake()
        let model = fake.model()
        await fake.load(model, cameraA, answering: .image(picture(width: 1)))
        let old = Task { await model.load(cameraA, values: settings()) }
        await fake.asked(2)
        let new = Task { await model.load(cameraA, values: settings(mirror: true), saves: 1) }
        await fake.asked(3)
        fake.answer(1, .image(picture(width: 2)))
        await old.value
        // A foto antiga continua, com os valores dela, até a nova chegar.
        #expect(model.photo?.image.width == 1)
        #expect(model.photo?.settings == settings())
        #expect(model.loading)
        fake.answer(2, .image(picture(width: 3)))
        await new.value
        #expect(model.photo?.image.width == 3)
        #expect(model.photo?.settings == settings(mirror: true))
    }

    @Test func leavingTheScreenDiscardsTheAnswer() async {
        let fake = Fake()
        let model = fake.model()
        let task = Task { await model.load(cameraA, values: settings()) }
        await fake.asked(1)
        task.cancel()
        fake.answer(0, .noAnswer)
        await task.value
        #expect(model.problem == nil)
        #expect(!model.loading)
    }

    @Test func savingAsksAgainAfterTwoSeconds() async {
        let fake = Fake()
        let model = fake.model()
        await fake.load(model, cameraA, answering: .image(picture(width: 1)))
        await fake.load(model, cameraA, saves: 1, answering: .image(picture(width: 2)))
        #expect(fake.delays == [.seconds(2)])
        #expect(model.photo?.image.width == 2)
    }

    @Test(arguments: [false, true]) func refusedPasswordOnlyRetriesByButton(noPassword: Bool) async {
        let fake = Fake()
        let model = fake.model()
        await fake.load(model, cameraA, answering: noPassword ? .noPassword : .refused)
        await model.load(cameraA, values: settings())
        await model.load(cameraA, values: settings(brightness: 70), saves: 1)
        #expect(fake.cameras.count == 1)
        #expect(model.problem == (noPassword ? .noPassword : .refused))
        model.retry()
        #expect(model.attempt == 1)
        await fake.load(model, cameraA, saves: 1, answering: .image(picture(width: 2)))
        #expect(model.problem == nil)
    }

    @Test func noAnswerWaitsForTheButtonOrASave() async {
        let fake = Fake()
        let model = fake.model()
        await fake.load(model, cameraA, answering: .noAnswer)
        await model.load(cameraA, values: settings())
        #expect(fake.cameras.count == 1)
        #expect(model.problem == .noAnswer)
        await fake.load(model, cameraA, saves: 1, answering: .image(picture(width: 2)))
        #expect(model.problem == nil)
    }

    @Test func editingDoesNotChangeWhatTheEquipmentHas() {
        let params = CameraParamsModel(camera: cameraA)
        #expect(params.deviceImage == nil)
        params.markLoaded()
        #expect(params.deviceImage == settings())
        params.mirror = true
        params.brightness = 70
        #expect(params.deviceImage == settings())
        #expect(params.editedImage == settings(brightness: 70, mirror: true))
    }
}

@MainActor struct ImagePreviewTests {
    /// Larguras do conteúdo da tela; a linha do formulário é `formMargins` mais estreita.
    @Test(arguments: [(900.0, true), (640, true), (514, false), (480, false)])
    func photoFitsBesideOrAbove(content: Double, beside: Bool) {
        let place = PhotoLayout.photo(in: CGFloat(content) - CompactLayout.formMargins)
        #expect(place.beside == beside)
        if beside {
            #expect(place.width == 300)
        } else {
            #expect(place.width <= 300)
        }
    }

    /// Linhas do formulário. 682 é a da tela de 900 pt (o formulário agrupado limita a largura); 580, a de 640.
    @Test(arguments: [(682.0, true), (580, false), (454, true), (420, true)])
    func colorsSitInPairs(row: Double, two: Bool) {
        #expect((PhotoLayout.rest(in: CGFloat(row)) >= PhotoLayout.colorPair) == two)
    }

    @Test func narrowRowShrinksThePhoto() {
        #expect(PhotoLayout.photo(in: 240) == PhotoLayout.Place(width: 240, beside: false))
    }
}
