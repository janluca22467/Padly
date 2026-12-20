import Foundation

struct WebSocketFrame: Equatable, Sendable {
    enum Opcode: UInt8, Sendable {
        case continuation = 0, text = 1, binary = 2, close = 8, ping = 9, pong = 10
    }

    var opcode: Opcode
    var payload: Data

    enum ParseResult: Equatable {
        case incomplete
        case invalid
        case complete(WebSocketFrame, consumed: Int)
    }

    static let maximumPayload = 16_384

    static func parse(_ buffer: Data) -> ParseResult {
        let bytes = [UInt8](buffer.prefix(maximumPayload + 14))
        guard bytes.count >= 2 else { return .incomplete }
        guard bytes[0] & 0x80 != 0, bytes[0] & 0x70 == 0,
              let opcode = Opcode(rawValue: bytes[0] & 0x0f), opcode != .continuation,
              bytes[1] & 0x80 != 0 else { return .invalid }
        var length = Int(bytes[1] & 0x7f)
        var offset = 2
        if length == 126 {
            guard bytes.count >= 4 else { return .incomplete }
            length = Int(bytes[2]) << 8 | Int(bytes[3])
            offset = 4
        } else if length == 127 {
            return .invalid
        }
        guard length <= maximumPayload, opcode.rawValue < 8 || length <= 125 else { return .invalid }
        guard bytes.count >= offset + 4 + length else { return .incomplete }
        let mask = bytes[offset..<offset + 4]
        offset += 4
        var payload = [UInt8](repeating: 0, count: length)
        for index in 0..<length {
            payload[index] = bytes[offset + index] ^ mask[mask.startIndex + index % 4]
        }
        return .complete(WebSocketFrame(opcode: opcode, payload: Data(payload)), consumed: offset + length)
    }

    func serialized() -> Data {
        var data = Data([0x80 | opcode.rawValue])
        let count = payload.count
        if count < 126 {
            data.append(UInt8(count))
        } else if count <= 0xffff {
            data.append(126)
            data.append(contentsOf: [UInt8(count >> 8), UInt8(count & 0xff)])
        } else {
            data.append(127)
            data.append(contentsOf: (0..<8).reversed().map { UInt8((UInt64(count) >> ($0 * 8)) & 0xff) })
        }
        data.append(payload)
        return data
    }
}
