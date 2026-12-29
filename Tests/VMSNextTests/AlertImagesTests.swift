import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import VMSNext

private func writeJPEG(to url: URL) throws {
    let context = try #require(CGContext(data: nil, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let image = try #require(context.makeImage())
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
}

private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

@MainActor
private func finish(_ images: AlertImages, _ id: UUID) async throws {
    for _ in 0..<500 where images.isLoading(id) { try await Task.sleep(for: .milliseconds(10)) }
    #expect(!images.isLoading(id))
}

@MainActor
@Suite struct AlertImagesTests {
    @Test func thumbnailIsSmall() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("foto.jpg")
        try writeJPEG(to: url)
        let small = try #require(AlertImages.read(url, maxPixels: 320))
        #expect(small.width == 320)
        #expect(small.height == 180)
    }

    @Test func thumbnailArrivesLaterAndFullKeepsSize() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID()
        var asked = 0
        let images = AlertImages(url: { asked += 1; return folder.appendingPathComponent("\($0.uuidString).jpg") })
        try writeJPEG(to: folder.appendingPathComponent("\(id.uuidString).jpg"))
        #expect(images.thumbnail(id) == nil)
        #expect(images.thumbnail(id) == nil)
        #expect(asked == 1)
        try await finish(images, id)
        #expect(images.thumbnail(id)?.size.width == 320)
        #expect(asked == 1)
        #expect(await images.full(id)?.size.width == 1280)
    }

    @Test func missingPhotoIsNil() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID()
        let url = folder.appendingPathComponent("\(id.uuidString).jpg")
        var asked = 0
        let images = AlertImages(url: { _ in asked += 1; return url })
        #expect(images.thumbnail(id) == nil)
        try await finish(images, id)
        // A foto é gravada depois: sem esquecer a falta, o disco não é lido de novo.
        try writeJPEG(to: url)
        #expect(images.thumbnail(id) == nil)
        #expect(!images.isLoading(id))
        #expect(asked == 1)
        images.forget(id)
        #expect(images.thumbnail(id) == nil)
        try await finish(images, id)
        #expect(images.thumbnail(id) != nil)
    }

    @Test func forgetWhileLoadingDoesNotKeepTheMiss() async throws {
        let id = UUID()
        let images = AlertImages(url: { _ in URL(fileURLWithPath: "/nao-existe/foto.jpg") })
        _ = images.thumbnail(id)
        images.forget(id)      // a foto pode ter sido gravada depois que a leitura começou
        try await finish(images, id)
        _ = images.thumbnail(id)
        #expect(images.isLoading(id))
        try await finish(images, id)
    }
}
