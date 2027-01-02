import AVFoundation
import Foundation
@testable import VMSNext

/// Fluxo sintético da Xiongmai para os testes do cache: blocos FC, FD, FA, F9, um Fx desconhecido e lixo.
enum FakeStream {
    static let start = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 10))!

    static func time(_ seconds: Int) -> Date { start.addingTimeInterval(TimeInterval(seconds)) }

    private static func le32(_ v: Int) -> [UInt8] {
        [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24 & 0xFF)]
    }

    /// O contrário de `XMMediaParser.decodeTime`.
    private static func pack(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return c.second! | c.minute! << 6 | c.hour! << 12 | c.day! << 17 | c.month! << 22 | (c.year! - 2000) << 26
    }

    static func key(_ date: Date, size: Int = 40, fill: UInt8 = 0xAA) -> Data {
        let body: [UInt8] = [0, 0, 0, 1, 0x67] + Array(repeating: fill, count: size - 5)
        return Data([0, 0, 1, 0xFC, 2, 8, 80, 45] + le32(pack(date)) + le32(body.count) + body)
    }

    static func delta(size: Int = 20, fill: UInt8 = 0xBB) -> Data {
        let body: [UInt8] = [0, 0, 0, 1, 0x41] + Array(repeating: fill, count: size - 5)
        return Data([0, 0, 1, 0xFD] + le32(body.count) + body)
    }

    /// Áudio, informações, um Fx desconhecido e lixo: nada disso é quadro-chave.
    static let noise = Data([0, 0, 1, 0xFA, 0x0E, 2, 4, 0, 9, 9, 9, 9,
                             0, 0, 1, 0xF9, 0, 0, 2, 0, 7, 7,
                             0, 0, 1, 0xF1,
                             1, 2, 3, 4, 5])

    /// Um GOP por segundo, de `from` até `to` (inclusive). O recheio muda a cada segundo.
    static func gops(_ from: Int, _ to: Int, size: Int = 40) -> Data {
        var data = Data()
        for s in from ... to {
            data += key(time(s), size: size + s, fill: UInt8(0x10 + s % 100))
            data += noise
            data += delta(fill: UInt8(0x80 + s % 100))
            data += delta()
        }
        return data
    }

    static func split(_ data: Data, every n: Int) -> [Data] {
        stride(from: 0, to: data.count, by: n).map { data.subdata(in: $0 ..< min($0 + n, data.count)) }
    }
}

extension Data {
    /// Troca o primeiro byte de cada quadro-chave (o tipo do NAL).
    func replacing(_ old: UInt8, with new: UInt8) -> Data {
        var bytes = [UInt8](self)
        for i in 4 ..< Swift.max(bytes.count, 4) where bytes[i] == old && bytes[i - 4 ..< i] == [0, 0, 0, 1] { bytes[i] = new }
        return Data(bytes)
    }
}

extension FakeStream {
    /// O mesmo fluxo com cara de H.265 (VPS no lugar do SPS).
    static func h265(_ data: Data) -> Data { data.replacing(0x67, with: 0x40) }
}

/// Erro de uma busca falsa, com o texto que o teste quer ver.
struct FetchFailure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

extension FakeStream {
    /// Fluxo com H.264 de verdade (320×240, 15 quadros por segundo, um quadro-chave por segundo).
    @MainActor
    static func video(in folder: URL, from: Int = 0, seconds: Int, width: Int = 320, height: Int = 240,
                      profile: String = AVVideoProfileLevelH264HighAutoLevel) async throws -> Data {
        let fps = 15
        let url = folder.appendingPathComponent("fonte-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: fps, AVVideoAllowFrameReorderingKey: false,
                                              AVVideoProfileLevelKey: profile],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for index in 0 ..< fps * seconds {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &made)
            guard let buffer = made else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer)!, Int32(index), CVPixelBufferGetBytesPerRow(buffer) * height)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            _ = adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return try await annexB(of: url, from: from)
    }

    /// Os quadros do MP4 nos blocos da Xiongmai (Annex-B, com SPS e PPS em cada quadro-chave).
    @MainActor
    private static func annexB(of url: URL, from: Int) async throws -> Data {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadUnknown) }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        let startCode: [UInt8] = [0, 0, 0, 1]
        var data = Data()
        var keys = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample), let format = CMSampleBufferGetFormatDescription(sample) else { continue }
            var bytes = [UInt8](repeating: 0, count: CMBlockBufferGetDataLength(block))
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: &bytes)
            var nalus: [[UInt8]] = []
            var i = 0
            while i + 4 <= bytes.count {
                let length = bytes[i ..< i + 4].reduce(0) { $0 << 8 | Int($1) }
                nalus.append(Array(bytes[i + 4 ..< i + 4 + length]))
                i += 4 + length
            }
            let isKey = nalus.contains { $0[0] & 0x1F == 5 }
            var body: [UInt8] = []
            if isKey {
                for index in 0 ..< 2 {
                    var pointer: UnsafePointer<UInt8>?
                    var size = 0
                    CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                        format, parameterSetIndex: index, parameterSetPointerOut: &pointer,
                        parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
                    body += startCode + Array(UnsafeBufferPointer(start: pointer, count: size))
                }
            }
            for nal in nalus { body += startCode + nal }
            let length = [0, 8, 16, 24].map { UInt8(body.count >> $0 & 0xFF) }
            if isKey {
                // Data e tamanho no cabeçalho de 16 bytes.
                var header = [UInt8](key(time(from + keys)).prefix(12))
                header[5] = 15
                data += Data(header + length + body)
                keys += 1
            } else {
                data += Data([0, 0, 1, 0xFD] + length + body)
            }
        }
        return data
    }
}

extension FakeStream {
    /// Põe som (um zumbido alto, em lei A) em cada quadro-chave de um fluxo de um quadro-chave por segundo.
    static func withSound(_ stream: Data) -> Data {
        var index = CacheIndex()
        index.scan(stream)
        let tone = Data((0 ..< 1600).map { $0 / 8 % 2 == 0 ? 0x2A : 0xAA })
        let block = Data([0, 0, 1, 0xFA, 0x0E, 2, UInt8(tone.count & 0xFF), UInt8(tone.count >> 8)]) + tone
        var data = Data()
        var from = 0
        for key in index.keys {
            let end = key.offset + 16 + key.length
            data += stream[from ..< end]
            for _ in 0 ..< 5 { data += block }
            from = end
        }
        return data + stream[from...]
    }
}
