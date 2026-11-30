import XCTest
@testable import HazeKit

final class HTTPRequestTests: XCTestCase {
    private func data(_ s: String) -> Data { Data(s.utf8) }

    func testParsesGetWithHeadersAndQuery() throws {
        let req = try HTTPRequest.parse(data("GET /thumb/abc?x=1 HTTP/1.1\r\nAuthorization: Bearer t\r\n\r\n"))
        XCTAssertEqual(req?.method, "GET")
        XCTAssertEqual(req?.path, ["thumb", "abc"])
        XCTAssertEqual(req?.headers["authorization"], "Bearer t")
        XCTAssertEqual(req?.body, Data())
    }

    func testWaitsForFullBody() throws {
        let partial = "POST /speed HTTP/1.1\r\nContent-Length: 13\r\n\r\n{\"value\":"
        XCTAssertNil(try HTTPRequest.parse(data(partial)))
        let req = try HTTPRequest.parse(data(partial + "0.5}"))
        XCTAssertEqual(req.map { String(decoding: $0.body, as: UTF8.self) }, "{\"value\":0.5}")
    }

    func testWaitsForHead() throws {
        XCTAssertNil(try HTTPRequest.parse(data("GET /state HTTP/1.1\r\n")))
    }

    func testRejectsOversizedAndMalformed() {
        XCTAssertThrowsError(try HTTPRequest.parse(Data(repeating: 65, count: HTTPRequest.maxHeadSize + 1)))
        XCTAssertThrowsError(try HTTPRequest.parse(data("POST / HTTP/1.1\r\nContent-Length: 999999\r\n\r\n")))
        XCTAssertThrowsError(try HTTPRequest.parse(data("garbage\r\n\r\n")))
    }

    func testRemoteStateRoundTrips() throws {
        let item = ContentItem.gradient(GradientPresets.all[0].config, name: "A")
        let state = RemoteState(macName: "Mac", items: [item], currentID: item.id,
                                paused: false, speed: 0.4, favoriteIDs: [])
        let decoded = try JSONDecoder().decode(RemoteState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded, state)
        XCTAssertEqual(decoded.current?.name, "A")
    }
}
