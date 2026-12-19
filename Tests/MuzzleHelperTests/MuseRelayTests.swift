import XCTest
import MuzzleService
@testable import MuzzleHelper

final class MuseRelayTests: XCTestCase {
    private struct Approvals: Decodable { let approvals: [MuseApproval] }

    private func decode(_ json: String, status: Int = 200) throws -> Approvals {
        try MuseRelay.decode(data: Data(json.utf8), status: status, error: nil)
    }

    func testDecodesRelayApprovals() throws {
        let result = try decode(#"{"approvals":[{"id":"a","action":"end_session","session_id":"s"}]}"#)
        XCTAssertEqual(result.approvals.first?.action, "end_session")
        XCTAssertEqual(result.approvals.first?.sessionID, "s")
    }

    func testReportsRelayErrorsAndRejectsUnexpectedResponses() {
        XCTAssertThrowsError(try decode(#"{"error":"That code expired."}"#, status: 404)) {
            XCTAssertEqual($0.localizedDescription, "That code expired.")
        }
        XCTAssertThrowsError(try decode("<html>", status: 502))
        XCTAssertThrowsError(try decode("<html>"))
        XCTAssertThrowsError(try decode(#"{"error":"not an approval list"}"#))
        let offline = Result<Approvals, Error> { try MuseRelay.decode(data: nil, status: nil, error: URLError(.notConnectedToInternet)) }
        XCTAssertThrowsError(try offline.get())
    }

    func testRelayAddressIsHTTPS() {
        XCTAssertTrue(MuseLink.api.hasPrefix("https://"))
    }
}
