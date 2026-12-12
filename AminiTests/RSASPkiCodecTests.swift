import Foundation
import XCTest
@testable import Amini

final class RSASPkiCodecTests: XCTestCase {
    func testSPKIWrapAndUnwrapRoundTrip() throws {
        let modulus = Data([0x02, 0x01, 0x01])
        let exponent = Data([0x02, 0x01, 0x03])
        let pkcs1 = Data([0x30, 0x06]) + modulus + exponent

        let spki = RSASPkiCodec.wrapPKCS1PublicKey(pkcs1)
        let unwrapped = try RSASPkiCodec.unwrapPKCS1PublicKey(spki)

        XCTAssertEqual(unwrapped, pkcs1)
    }

    func testUnwrapAcceptsPKCS1Input() throws {
        let pkcs1 = Data([0x30, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0x03])
        XCTAssertEqual(try RSASPkiCodec.unwrapPKCS1PublicKey(pkcs1), pkcs1)
    }
}
