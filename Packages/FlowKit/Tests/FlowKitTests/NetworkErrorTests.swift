import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import FlowKit

final class NetworkErrorTests: XCTestCase {
    func testConnectionErrorsReadPlainly() {
        XCTAssertEqual(FlowError.from(URLError(.notConnectedToInternet)).localizedDescription,
                       "You're offline. Check your connection and try again.")
        let host = URLError(.cannotFindHost, userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "https://api.themoviedb.org/3/x")!])
        XCTAssertEqual(FlowError.from(host).localizedDescription,
                       "Couldn't reach api.themoviedb.org. Check your connection, or try again in a moment.")
        XCTAssertFalse(FlowError.from(URLError(.secureConnectionFailed)).localizedDescription.contains("NSURL"))
    }

    func testOfflineTransportCanComeBack() async throws {
        struct Online: HTTPTransport {
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                (Data("ok".utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }
        let request = URLRequest(url: URL(string: "https://example.com")!)
        do {
            _ = try await OfflineTransport.until(Date().addingTimeInterval(60), then: Online()).send(request)
            XCTFail("Still offline")
        } catch { XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet) }
        let (data, _) = try await OfflineTransport.until(Date().addingTimeInterval(-1), then: Online()).send(request)
        XCTAssertEqual(data, Data("ok".utf8))
    }

    func testOfflineTransportFailsLikeNoConnection() async {
        let client = HTTPClient(transport: OfflineTransport())
        do {
            _ = try await client.data(HTTPRequest(.get, "https://example.com"))
            XCTFail("should fail")
        } catch {
            XCTAssertEqual(error.localizedDescription, "You're offline. Check your connection and try again.")
        }
    }
}
