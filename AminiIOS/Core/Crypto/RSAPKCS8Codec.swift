import Foundation

enum RSAPKCS8Codec {
    static func wrap(_ pkcs1: Data) -> Data {
        var value = RSASPkiCodec.tlv(tag: 0x02, value: Data([0]))
        value.append(RSASPkiCodec.tlv(tag: 0x30, value: RSASPkiCodec.rsaOIDAndNull))
        value.append(RSASPkiCodec.tlv(tag: 0x04, value: pkcs1))
        return RSASPkiCodec.tlv(tag: 0x30, value: value)
    }

    static func unwrap(_ input: Data) throws -> Data {
        var offset = input.startIndex
        let sequence = try RSASPkiCodec.readTLV(input, offset: &offset)
        guard sequence.tag == 0x30, offset == input.endIndex else { throw RSASPkiCodecError.invalidDER }
        var inner = sequence.value.startIndex
        let version = try RSASPkiCodec.readTLV(sequence.value, offset: &inner)
        let algorithm = try RSASPkiCodec.readTLV(sequence.value, offset: &inner)
        let key = try RSASPkiCodec.readTLV(sequence.value, offset: &inner)
        guard version.tag == 0x02, version.value == Data([0]),
              algorithm.tag == 0x30, algorithm.value == RSASPkiCodec.rsaOIDAndNull,
              key.tag == 0x04, inner == sequence.value.endIndex else { throw RSASPkiCodecError.unsupportedKeyFormat }
        return key.value
    }
}
