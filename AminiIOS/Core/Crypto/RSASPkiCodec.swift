import Foundation

enum RSASPkiCodecError: Error, Sendable {
    case invalidDER
    case unsupportedKeyFormat
}

enum RSASPkiCodec {
    private static let rsaOIDAndNull = Data([
        0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01,
        0x05, 0x00
    ])

    static func wrapPKCS1PublicKey(_ pkcs1: Data) -> Data {
        let algorithm = tlv(tag: 0x30, value: rsaOIDAndNull)
        var bitStringValue = Data([0x00])
        bitStringValue.append(pkcs1)
        let bitString = tlv(tag: 0x03, value: bitStringValue)
        var content = Data()
        content.append(algorithm)
        content.append(bitString)
        return tlv(tag: 0x30, value: content)
    }

    static func unwrapPKCS1PublicKey(_ input: Data) throws -> Data {
        var outerOffset = input.startIndex
        let outer = try readTLV(input, offset: &outerOffset)
        guard outer.tag == 0x30, outerOffset == input.endIndex else {
            throw RSASPkiCodecError.invalidDER
        }

        var innerOffset = outer.value.startIndex
        guard let first = try? readTLV(outer.value, offset: &innerOffset) else {
            throw RSASPkiCodecError.invalidDER
        }

        if first.tag == 0x02 {
            return input
        }

        guard first.tag == 0x30, first.value == rsaOIDAndNull else {
            throw RSASPkiCodecError.unsupportedKeyFormat
        }
        let second = try readTLV(outer.value, offset: &innerOffset)
        guard second.tag == 0x03, innerOffset == outer.value.endIndex else {
            throw RSASPkiCodecError.invalidDER
        }
        guard let unusedBits = second.value.first, unusedBits == 0, second.value.count > 1 else {
            throw RSASPkiCodecError.invalidDER
        }
        return second.value.dropFirst()
    }

    private static func tlv(tag: UInt8, value: Data) -> Data {
        var result = Data([tag])
        result.append(encodedLength(value.count))
        result.append(value)
        return result
    }

    private static func encodedLength(_ length: Int) -> Data {
        if length < 128 {
            return Data([UInt8(length)])
        }
        var bytes: [UInt8] = []
        var value = length
        while value > 0 {
            bytes.insert(UInt8(value & 0xff), at: 0)
            value >>= 8
        }
        return Data([UInt8(0x80 | bytes.count)] + bytes)
    }

    private static func readTLV(_ data: Data, offset: inout Data.Index) throws -> (tag: UInt8, value: Data) {
        guard offset < data.endIndex else { throw RSASPkiCodecError.invalidDER }
        let tag = data[offset]
        offset = data.index(after: offset)
        guard offset < data.endIndex else { throw RSASPkiCodecError.invalidDER }

        let firstLengthByte = data[offset]
        offset = data.index(after: offset)
        let length: Int
        if firstLengthByte & 0x80 == 0 {
            length = Int(firstLengthByte)
        } else {
            let count = Int(firstLengthByte & 0x7f)
            guard count > 0, count <= 4, data.distance(from: offset, to: data.endIndex) >= count else {
                throw RSASPkiCodecError.invalidDER
            }
            var parsed = 0
            for _ in 0..<count {
                parsed = (parsed << 8) | Int(data[offset])
                offset = data.index(after: offset)
            }
            length = parsed
        }

        guard length >= 0, data.distance(from: offset, to: data.endIndex) >= length else {
            throw RSASPkiCodecError.invalidDER
        }
        let end = data.index(offset, offsetBy: length)
        let value = data[offset..<end]
        offset = end
        return (tag, Data(value))
    }
}
