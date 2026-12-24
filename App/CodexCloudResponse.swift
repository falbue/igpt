import Foundation

enum CodexCloudResponse {
    enum InvalidResponse: Error { case malformed }

    static func titles(in data: Data) throws -> [String] {
        let bytes = Array(data)
        guard bytes.count >= 5, bytes.count <= 2 * 1024 * 1024, bytes[0] == 0 else {
            throw InvalidResponse.malformed
        }
        let length = bytes[1..<5].reduce(0) { ($0 << 8) | Int($1) }
        guard length == bytes.count - 5,
              let list = try fields(in: bytes[5...], tag: 1).first else {
            throw InvalidResponse.malformed
        }
        return try fields(in: list, tag: 1).map { thread in
            for tag in [UInt64(17), 21] {
                if let field = try fields(in: thread, tag: tag).first,
                   let text = String(bytes: field, encoding: .utf8), !text.isEmpty {
                    return String(text.prefix(160))
                }
            }
            return "Задача без названия"
        }
    }

    private static func fields(in bytes: ArraySlice<UInt8>, tag: UInt64) throws -> [ArraySlice<UInt8>] {
        var index = bytes.startIndex
        var results: [ArraySlice<UInt8>] = []

        func varint() throws -> UInt64 {
            var value: UInt64 = 0
            for shift in stride(from: 0, to: 70, by: 7) {
                guard index < bytes.endIndex else { throw InvalidResponse.malformed }
                let byte = bytes[index]
                index += 1
                guard shift < 63 || byte <= 1 else { throw InvalidResponse.malformed }
                value |= UInt64(byte & 0x7f) << shift
                if byte & 0x80 == 0 { return value }
            }
            throw InvalidResponse.malformed
        }

        func read(_ length: Int) throws -> ArraySlice<UInt8> {
            guard length <= bytes.endIndex - index else { throw InvalidResponse.malformed }
            let start = index
            index += length
            return bytes[start..<index]
        }

        while index < bytes.endIndex {
            let key = try varint()
            guard key >> 3 > 0 else { throw InvalidResponse.malformed }
            switch key & 7 {
            case 0: _ = try varint()
            case 1: _ = try read(8)
            case 2:
                let length = try varint()
                guard let count = Int(exactly: length) else { throw InvalidResponse.malformed }
                let field = try read(count)
                if key >> 3 == tag { results.append(field) }
            case 5: _ = try read(4)
            default: throw InvalidResponse.malformed
            }
        }
        return results
    }
}
