import Foundation
import MuzzleService

/// The user's choice for future sessions. The service saves who decides for the active one.
enum ApproverPreference: String, CaseIterable, Identifiable {
    case poke
    case muse

    static let key = "MuzzleApprover"
    static var current: ApproverPreference {
        UserDefaults.standard.string(forKey: key).flatMap(ApproverPreference.init) ?? .poke
    }

    var id: Self { self }
    var title: String { self == .poke ? "Poke" : "Muse" }

    /// Whether an untimed session could later be ended through this choice.
    func isReady(isMuseLinked: Bool, isPokeConfigured: Bool) -> Bool {
        self == .muse ? isMuseLinked : isPokeConfigured
    }

    /// Timed sessions need no approver, so they still start before Muse is linked.
    func sessionApprover(isMuseLinked: Bool) -> Approver {
        self == .muse && isMuseLinked ? .muse : .poke
    }
}
