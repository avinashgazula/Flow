import XCTest
@testable import FlowKit

final class DecoderRedirectTests: XCTestCase {
    func testOnlyASecureAddressWithoutALoginIsHandedOver() {
        let link = URL(string: "https://server.example/play/1")!, file = URL(string: "https://cdn.example/film.m2ts?token=1")!
        XCTAssertEqual(DecoderRedirect.destination(from: link, to: file, headers: [:]), file)
        XCTAssertNil(DecoderRedirect.destination(from: link, to: file, headers: ["Authorization": "x"]))
        XCTAssertNil(DecoderRedirect.destination(from: link, to: URL(string: "http://cdn.example/film.m2ts"), headers: [:]))
        XCTAssertNil(DecoderRedirect.destination(from: link, to: URL(string: "https://me:secret@cdn.example/film.m2ts"), headers: [:]))
        XCTAssertNil(DecoderRedirect.destination(from: link, to: link, headers: [:]))
        XCTAssertNil(DecoderRedirect.destination(from: link, to: nil, headers: [:]))
    }
}
