import XCTest
import MuzzleService
@testable import Muzzle

final class ApproverPreferenceTests: XCTestCase {
    func testUntimedSessionsNeedTheChosenAssistant() {
        XCTAssertFalse(ApproverPreference.muse.isReady(isMuseLinked: false, isPokeConfigured: true))
        XCTAssertTrue(ApproverPreference.muse.isReady(isMuseLinked: true, isPokeConfigured: false))
        XCTAssertFalse(ApproverPreference.poke.isReady(isMuseLinked: true, isPokeConfigured: false))
    }

    func testMuseDecidesOnlyWhenChosenAndLinked() {
        XCTAssertEqual(ApproverPreference.muse.sessionApprover(isMuseLinked: true), .muse)
        XCTAssertEqual(ApproverPreference.muse.sessionApprover(isMuseLinked: false), .poke)
        XCTAssertEqual(ApproverPreference.poke.sessionApprover(isMuseLinked: true), .poke)
    }

    func testMenuOffersOnlyTheActiveApprover() {
        func menu(_ approver: Approver, canQuit: Bool = false, debug: Bool = false) -> StatusMenuPresentation {
            StatusMenuPresentation(usesPrivilegedService: !debug, serviceConnected: true, canQuit: canQuit,
                                   approver: approver, isDebugMode: debug)
        }
        XCTAssertTrue(menu(.muse).showsMuseHelp)
        XCTAssertFalse(menu(.muse).showsPokeCodes)
        XCTAssertTrue(menu(.poke).showsPokeCodes)
        XCTAssertFalse(menu(.poke).showsMuseHelp)
        XCTAssertFalse(menu(.muse, canQuit: true).showsMuseHelp)
        XCTAssertFalse(menu(.poke, debug: true).showsPokeCodes)
    }

    @MainActor
    func testControllerReflectsTheSavedApproverAndLink() {
        let blocker = BlockerController(serviceRequest: { _ in ServiceResponse() })
        var snapshot = ServiceSnapshot()
        snapshot.domains = ["example.com"]
        snapshot.approver = .muse
        snapshot.isMuseLinked = true
        snapshot.museError = "offline"
        blocker.acceptServiceResponse(ServiceResponse(snapshot: snapshot))
        XCTAssertEqual(blocker.sessionApprover, .muse)
        XCTAssertTrue(blocker.isMuseLinked)
        XCTAssertEqual(blocker.museError, "offline")
        XCTAssertNil(blocker.lastErrorMessage)
    }
}
