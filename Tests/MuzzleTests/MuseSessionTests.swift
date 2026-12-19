import XCTest
@testable import MuzzleService

final class MuseSessionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)
    private var saved = ProtectedState()

    private func makeService(minutes: Int? = nil, allowance: Int = 0) throws -> SessionEngine {
        let service = SessionEngine(persist: { self.saved = $0 }, apply: { _ in }, makeCode: { "123456" })
        try service.linkMuse(token: "private-token", now: now)
        _ = try service.handle(.add(domain: "example.com", minutes: minutes, allowance: allowance, approver: .muse), now: now)
        return service
    }

    private func approval(_ action: String, _ service: SessionEngine, id: String = "one") throws -> MuseApproval {
        MuseApproval(id: id, action: action, sessionID: try XCTUnwrap(service.snapshot().sessionID).uuidString.lowercased())
    }

    func testMuseEndsAnUntimedSessionWithoutAnyKey() throws {
        let service = try makeService()
        XCTAssertThrowsError(try service.handle(.end(code: "123456"), now: now))
        XCTAssertThrowsError(try service.handle(.deliverKey(token: "poke", context: nil), now: now))
        XCTAssertThrowsError(try service.handle(.requestExtra(token: "poke"), now: now))
        try service.applyMuseApprovals([try approval("end_session", service)], now: now)
        XCTAssertTrue(service.snapshot().domains.isEmpty)
        XCTAssertNil(service.museReport()?.report.session)
    }

    func testTimedSessionIgnoresEndApproval() throws {
        let service = try makeService(minutes: 10)
        try service.applyMuseApprovals([try approval("end_session", service)], now: now)
        XCTAssertEqual(service.snapshot().domains, ["example.com"])
        XCTAssertEqual(service.museReport()?.report.applied, ["one"])
    }

    func testRepeatedApprovalGrantsOneBypassAcrossRestart() throws {
        let service = try makeService()
        let extra = try approval("extra_bypass", service)
        try service.applyMuseApprovals([extra, extra], now: now)
        XCTAssertEqual(service.snapshot().remaining, 1)
        let restarted = SessionEngine(state: saved, persist: { _ in }, apply: { _ in })
        try restarted.applyMuseApprovals([extra], now: now)
        XCTAssertEqual(restarted.snapshot().remaining, 1)
    }

    func testApprovalForAnotherSessionOrPokeIsIgnored() throws {
        let service = try makeService()
        try service.applyMuseApprovals([MuseApproval(id: "old", action: "end_session", sessionID: UUID().uuidString)], now: now)
        XCTAssertEqual(service.snapshot().domains, ["example.com"])

        let poke = SessionEngine(persist: { _ in }, apply: { _ in })
        try poke.linkMuse(token: "private-token", now: now)
        _ = try poke.handle(.add(domain: "example.com", minutes: nil, allowance: 0), now: now)
        XCTAssertNil(poke.museReport())
        try poke.applyMuseApprovals([try approval("end_session", poke)], now: now)
        XCTAssertEqual(poke.snapshot().domains, ["example.com"])
    }

    func testLinkIsRequiredAndCannotChangeDuringASession() throws {
        let unlinked = SessionEngine(persist: { _ in }, apply: { _ in })
        XCTAssertThrowsError(try unlinked.handle(.add(domain: "example.com", minutes: nil, allowance: 0, approver: .muse), now: now))

        let service = try makeService()
        XCTAssertThrowsError(try service.linkMuse(token: "other", now: now))
        XCTAssertThrowsError(try service.handle(.pairMuse(code: "ABCDEFGH"), now: now))
        XCTAssertThrowsError(try service.handle(.unlinkMuse, now: now))
        XCTAssertTrue(service.snapshot().isMuseLinked)
    }

    func testEndedSessionIsClearedEvenAfterAPokeSessionStarts() throws {
        let service = try makeService(minutes: 1)
        service.tick(now: now.addingTimeInterval(61))
        _ = try service.handle(.add(domain: "example.com", minutes: nil, allowance: 0), now: now.addingTimeInterval(62))
        let owed = try XCTUnwrap(service.museReport())
        XCTAssertEqual(owed.token, "private-token")
        XCTAssertNil(owed.report.session)
        try service.museReported(token: "private-token", now: now)
        XCTAssertNil(service.museReport(), "Poke decides, so nothing more goes to the relay")
    }

    func testEndedSessionIsClearedWithItsOwnLinkAfterRepairing() throws {
        let service = try makeService()
        try service.applyMuseApprovals([try approval("end_session", service)], now: now)
        _ = try service.handle(.unlinkMuse, now: now)
        try service.linkMuse(token: "new-token", now: now)
        _ = try service.handle(.add(domain: "example.com", minutes: nil, allowance: 0, approver: .muse), now: now)
        XCTAssertEqual(service.museReport()?.token, "private-token")
        XCTAssertNil(service.museReport()?.report.session)
        let restarted = SessionEngine(state: saved, persist: { _ in }, apply: { _ in })
        XCTAssertEqual(restarted.museReport()?.token, "private-token", "The debt survives a restart")
        try service.museReported(token: "private-token", now: now)
        XCTAssertEqual(service.museReport()?.token, "new-token")
        XCTAssertNotNil(service.museReport()?.report.session)
    }

    func testIdleLinkReportsNothingOnceCleared() throws {
        let service = try makeService()
        try service.applyMuseApprovals([try approval("end_session", service)], now: now)
        try service.museReported(token: "other-token", now: now)
        XCTAssertNotNil(service.museReport(), "Only the owed link's report clears the debt")
        try service.museReported(token: "private-token", now: now)
        XCTAssertNil(service.museReport())
    }

    func testExpiredLinkIsForgottenOnlyWhileIdle() throws {
        let service = try makeService()
        try service.forgetMuseLink(token: "private-token", now: now)
        XCTAssertTrue(service.snapshot().isMuseLinked)
        try service.applyMuseApprovals([try approval("end_session", service)], now: now)
        try service.forgetMuseLink(token: "private-token", now: now)
        XCTAssertFalse(service.snapshot().isMuseLinked)
    }

    func testWorkNoteForAnEndedSessionIsNotSavedToTheNextOne() throws {
        let service = try makeService()
        let first = try XCTUnwrap(service.snapshot().sessionID)
        try service.applyMuseApprovals([try approval("end_session", service)], now: now)
        _ = try service.handle(.add(domain: "example.com", minutes: nil, allowance: 0, approver: .muse), now: now)
        XCTAssertThrowsError(try service.handle(.setWorkContext("Old note", session: first), now: now))
        XCTAssertNil(service.museReport()?.report.session?.workingOn)
    }

    func testReportCarriesHistoryAndContextButNoWebsitesOrSecrets() throws {
        let service = try makeService(allowance: 1)
        _ = try service.handle(.setWorkContext("Essay", session: try XCTUnwrap(service.snapshot().sessionID)), now: now)
        _ = try service.handle(.bypass(minutes: 1), now: now)
        let report = try XCTUnwrap(service.museReport())
        let json = String(decoding: try report.report.encoded(), as: UTF8.self)
        XCTAssertTrue(json.contains("\"working_on\":\"Essay\""))
        XCTAssertTrue(json.contains("\"bypass_history\":[\"2023-11-14T22:13:20Z\"]"))
        for secret in ["example.com", "123456", "private-token"] { XCTAssertFalse(json.contains(secret)) }
        let response = String(decoding: try JSONEncoder().encode(service.snapshot()), as: UTF8.self)
        XCTAssertFalse(response.contains("private-token"))
    }

    func testSessionSavedByAnEarlierVersionStillUsesPoke() throws {
        _ = try makeService()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        var session = try XCTUnwrap(json["session"] as? [String: Any])
        session["approver"] = nil
        json["session"] = session
        json["museToken"] = nil
        let state = try JSONDecoder().decode(ProtectedState.self, from: JSONSerialization.data(withJSONObject: json))
        let service = SessionEngine(state: state, persist: { _ in }, apply: { _ in })
        XCTAssertEqual(service.snapshot().approver, .poke)
        _ = try service.handle(.end(code: "123456"), now: now)
        XCTAssertTrue(service.snapshot().domains.isEmpty)
    }

    func testPairingCodeAcceptsSeparatorsAndRejectsOtherLengths() throws {
        XCTAssertEqual(try MuseLink.pairingCode(" abcd-2345 "), "ABCD2345")
        XCTAssertThrowsError(try MuseLink.pairingCode("ABC"))
    }
}
