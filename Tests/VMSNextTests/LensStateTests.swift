import Foundation
import Testing
@testable import VMSNext

/// Preferências só do teste, apagadas no fim.
@MainActor
private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let name = "LensStateTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    try body(defaults)
}

private func splitCamera() -> Camera {
    var camera = Camera(name: "Dupla", host: "192.0.2.10")
    camera.split = CameraSplit(topName: "Cima", bottomName: "Baixo")
    return camera
}

@MainActor
@Test func modesAreSeparate() throws {
    try withDefaults { defaults in
        LensState(key: "live.lensMode", defaults: defaults).layout = .corner
        #expect(defaults.string(forKey: "playback.lensMode") == nil)
        #expect(LensState(defaults: defaults).layout == nil)
        #expect(LensState(key: "live.lensMode", defaults: defaults).layout == .corner)
    }
}

@MainActor
@Test func wholeCameraStartsOriginal() throws {
    try withDefaults { defaults in
        let lens = LensState(defaults: defaults)
        lens.videoOpened(splitCamera())
        #expect(lens.isWholeSplit)
        #expect(lens.parts.isEmpty)
    }
}

@MainActor
@Test func listLensAloneFillsStage() throws {
    try withDefaults { defaults in
        let lens = LensState(defaults: defaults)
        let camera = splitCamera()
        lens.listChanged(cameraID: camera.id, part: .bottom)
        lens.videoOpened(camera)
        #expect(lens.parts == [.bottom])
    }
}

@MainActor
@Test func photoUsesZoomedLens() throws {
    try withDefaults { defaults in
        let lens = LensState(defaults: defaults)
        lens.layout = .side
        lens.videoOpened(splitCamera())
        #expect(lens.photoPart { $0 == .bottom } == .bottom)
        #expect(lens.photoPart { _ in false } == nil)
    }
}
