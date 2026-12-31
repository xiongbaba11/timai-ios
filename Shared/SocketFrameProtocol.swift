import Foundation

/// Clean binary length-prefixed framing for 127.0.0.1 TCP IPC between
/// ReplayKit / Intents extensions and the main app's PiP coordinator.
///
/// Header (8 bytes, big-endian):
///   bytes 0..3: Magic ASCII "TM01"
///   byte  4:    FrameType (0x01 = JPEG frame, 0x02 = quick result JSON, 0x03 = status event)
///   bytes 5..7: Reserved (0x00)
///   bytes 8..11: UInt32 payload length (big-endian)
/// Total header = 12 bytes.
public enum SocketFrameType: UInt8 {
    case jpegFrame = 0x01
    case quickResultJSON = 0x02
    case statusEvent = 0x03
}

public struct SocketFrame: Equatable {
    public let type: SocketFrameType
    public let payload: Data

    public init(type: SocketFrameType, payload: Data) {
        self.type = type
        self.payload = payload
    }
}

public enum SocketFrameProtocol {
    public static let magic: [UInt8] = [0x54, 0x4D, 0x30, 0x31] // "TM01"
    public static let headerSize = 12
    public static let maxPayloadSize = 12 * 1024 * 1024 // 12 MB safety bound

    public static func encode(type: SocketFrameType, payload: Data) -> Data {
        var data = Data(capacity: headerSize + payload.count)
        data.append(contentsOf: magic)
        data.append(type.rawValue)
        data.append(contentsOf: [0, 0, 0])
        var lengthBE = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &lengthBE) { data.append(contentsOf: $0) }
        data.append(payload)
        return data
    }

    public static func decodeStream(_ buffer: inout Data) -> [SocketFrame] {
        var frames: [SocketFrame] = []
        while buffer.count >= headerSize {
            // Find magic sync sequence in case stream is misaligned
            let bytes = [UInt8](buffer.prefix(buffer.count))
            var magicIndex: Int?
            if bytes.count >= 4 {
                for i in 0...(bytes.count - 4) {
                    if bytes[i] == magic[0] && bytes[i + 1] == magic[1] &&
                        bytes[i + 2] == magic[2] && bytes[i + 3] == magic[3] {
                        magicIndex = i
                        break
                    }
                }
            }

            guard let start = magicIndex else {
                // Keep trailing up to 3 bytes that could start the next magic
                if buffer.count > 3 {
                    buffer.removeFirst(buffer.count - 3)
                }
                break
            }

            if start > 0 {
                buffer.removeFirst(start)
            }
            if buffer.count < headerSize {
                break
            }

            let rawType = buffer[buffer.startIndex + 4]
            let lenStart = buffer.startIndex + 8
            let len = (UInt32(buffer[lenStart]) << 24)
                | (UInt32(buffer[lenStart + 1]) << 16)
                | (UInt32(buffer[lenStart + 2]) << 8)
                | UInt32(buffer[lenStart + 3])

            if len > UInt32(maxPayloadSize) {
                // Corrupt header, skip magic and resync
                buffer.removeFirst(4)
                continue
            }

            let totalSize = headerSize + Int(len)
            if buffer.count < totalSize {
                break
            }

            let payloadStart = buffer.startIndex + headerSize
            let payloadEnd = payloadStart + Int(len)
            let payload = Data(buffer[payloadStart..<payloadEnd])
            buffer.removeFirst(totalSize)

            if let type = SocketFrameType(rawValue: rawType) {
                frames.append(SocketFrame(type: type, payload: payload))
            }
        }
        return frames
    }
}
