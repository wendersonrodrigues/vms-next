import CoreGraphics
import Foundation
import Testing
@testable import VMSNext

/// SPS de H.264 (perfil baseline) com o tamanho pedido, em múltiplos de 16.
private func sps(width: Int, height: Int) -> Data {
    var bits = ""
    func ue(_ value: Int) {
        let code = String(value + 1, radix: 2)
        bits += String(repeating: "0", count: code.count - 1) + code
    }
    ue(0) // seq_parameter_set_id
    ue(0) // log2_max_frame_num
    ue(2) // pic_order_cnt_type
    ue(1) // num_ref_frames
    bits += "0" // gaps_in_frame_num
    ue(width / 16 - 1)
    ue(height / 16 - 1)
    bits += "1100" // frame_mbs_only, direct_8x8, sem corte, sem VUI
    bits += "1"
    while bits.count % 8 != 0 { bits += "0" }
    var data = Data([0x67, 66, 0, 51])
    var rest = Substring(bits)
    while !rest.isEmpty {
        data.append(UInt8(rest.prefix(8), radix: 2)!)
        rest = rest.dropFirst(8)
    }
    return data
}

private func size(width: Int, height: Int) throws -> CGSize? {
    let builder = SampleBufferBuilder(track: SDPVideoTrack(codec: .h264, payloadType: 0, control: "", parameterSets: []))
    let nalus = [sps(width: width, height: height), Data([0x68, 0xCE, 0x3C, 0x80]), Data([0x65, 0x88, 0x80])]
    return try #require(builder.makeSampleBuffer(nalus: nalus, corrupted: false)).videoSize
}

/// A câmera dupla passa de 2040 px por lado: o cabeçalho da gravação daria 256×544 e o corte das lentes sairia errado.
@Test func sizeComesFromTheVideo() throws {
    #expect(try size(width: 2304, height: 2592) == CGSize(width: 2304, height: 2592))
    #expect(try size(width: 640, height: 480) == CGSize(width: 640, height: 480))
}
