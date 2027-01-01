import DuoCore
import Foundation
import PyroWave

/// Makes a PyroWave frame on this device, for the speed check: soft shapes, fine grain and hard edges.
enum PyroSample {
    /// In one piece, as DuoShine sends it.
    static func encode(size: Size, fullColour: Bool, bytes: Int) -> Data? {
        let pieces = encode(size: size, fullColour: fullColour, bytes: bytes, piece: bytes + 65536)
        return pieces?.count == 1 ? pieces?.first : nil
    }

    /// In pieces of about this size, of which some can go missing.
    static func encode(size: Size, fullColour: Bool, bytes: Int, piece: Int) -> [Data]? {
        var made = pyrowave_device_create_info(mtl_device: Unmanaged.passUnretained(GPU.device).toOpaque(), message_callback: nil, message_userdata: nil)
        var device: pyrowave_device?, encoder: pyrowave_encoder?
        guard pyrowave_device_create(&made, &device) == PYROWAVE_SUCCESS, let device else { return nil }
        defer { pyrowave_device_destroy(device) }
        var info = pyrowave_encoder_create_info(device: device, width: Int32(size.width), height: Int32(size.height), chroma: fullColour ? PYROWAVE_CHROMA_SUBSAMPLING_444 : PYROWAVE_CHROMA_SUBSAMPLING_420)
        guard pyrowave_encoder_create(&info, &encoder) == PYROWAVE_SUCCESS, let encoder else { return nil }
        defer { pyrowave_encoder_destroy(encoder) }

        let half = fullColour ? 1 : 2
        var planes: [[UInt8]] = []
        for plane in 0..<3 {
            let w = plane == 0 ? size.width : size.width / half, h = plane == 0 ? size.height : size.height / half
            var data = [UInt8](repeating: 0, count: w * h), noise: UInt32 = 12345 + UInt32(plane)
            for y in 0..<h { for x in 0..<w {
                noise = noise &* 1664525 &+ 1013904223
                let edge = ((x / 97) ^ (y / 61)) & 7 == 0 ? 50 : 0
                data[y * w + x] = UInt8(clamping: 90 + (x * 40 / w) + (y * 30 / h) + edge + Int(noise >> 28))
            } }
            planes.append(data)
        }
        var out = [UInt8](repeating: 0, count: bytes + 65536), packets: [pyrowave_packet] = [], count = 0
        var luma = planes[0], blue = planes[1], red = planes[2]
        let ok = luma.withUnsafeMutableBytes { y in blue.withUnsafeMutableBytes { cb in red.withUnsafeMutableBytes { cr -> Bool in
            var input = pyrowave_cpu_buffer()
            input.data = (y.baseAddress, cb.baseAddress, cr.baseAddress)
            input.row_stride_in_bytes = (size.width, size.width / half, size.width / half)
            input.plane_size_in_bytes = (y.count, cb.count, cr.count)
            input.width = Int32(size.width); input.height = Int32(size.height)
            input.format = fullColour ? PYROWAVE_CPU_BUFFER_FORMAT_YUV444P : PYROWAVE_CPU_BUFFER_FORMAT_YUV420P
            var rate = pyrowave_rate_control(maximum_bitstream_size: bytes)
            guard pyrowave_encoder_encode_cpu(encoder, &input, &rate) == PYROWAVE_SUCCESS,
                  pyrowave_encoder_compute_num_packets(encoder, piece, &count) == PYROWAVE_SUCCESS, count > 0 else { return false }
            packets = [pyrowave_packet](repeating: pyrowave_packet(), count: count)
            return pyrowave_encoder_packetize(encoder, &packets, piece, &count, &out, out.count) == PYROWAVE_SUCCESS
        } } }
        guard ok else { return nil }
        return packets.prefix(count).map { Data(out[$0.offset..<$0.offset + $0.size]) }
    }
}
