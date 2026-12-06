import Foundation

/// Messages travel as a 4-byte big-endian length followed by that many bytes of JSON.
public enum LinkFraming {
    /// Anything larger is a broken stream, not a message.
    public static let largestMessage = 1 << 22

    public static func frame(_ body: Data) -> Data {
        var length = UInt32(body.count).bigEndian
        return Data(bytes: &length, count: 4) + body
    }

    /// Collects stream bytes and hands back whole messages.
    public struct Reader: Sendable {
        private var buffer = Data()

        public init() {}

        public enum Failure: Error, Equatable {
            case tooLarge(Int)
        }

        public mutating func add(_ bytes: Data) throws -> [Data] {
            buffer.append(bytes)
            var messages: [Data] = []
            while buffer.count >= 4 {
                let length = buffer.prefix(4).reduce(0) { $0 << 8 | Int($1) }
                guard length <= LinkFraming.largestMessage else { throw Failure.tooLarge(length) }
                guard buffer.count >= 4 + length else { break }
                messages.append(Data(buffer.dropFirst(4).prefix(length)))
                buffer = Data(buffer.dropFirst(4 + length))
            }
            return messages
        }
    }
}
