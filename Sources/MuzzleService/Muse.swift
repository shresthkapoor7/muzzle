import Foundation

/// Who decides on extra bypasses and on ending an untimed session.
public enum Approver: String, Codable, Sendable {
    case poke
    case muse
}

public enum MuseLink {
    public static let site = "https://getmuzzle.vercel.app"
    public static let instructions = site + "/muse"
    public static let api = site + "/api/muse/"

    public static func pairingCode(_ value: String) throws -> String {
        let code = value.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        guard code.count == 8 else { throw ServiceFailure("Enter the eight-character pairing code from Muse.") }
        return code
    }
}

/// What the service tells the relay. It never contains websites, keys or tokens.
public struct MuseReport: Encodable, Sendable {
    /// Tells the relay there is no session, which also refreshes the link's expiry.
    public static let noSession = MuseReport(session: nil, applied: [])

    public struct Session: Encodable, Sendable {
        public let id: String
        public let kind: String
        public let startedAt: Date
        public let endsAt: Date?
        public let bypassEndsAt: Date?
        public let bypassesRemaining: Int
        public let bypassesPerDay: Int
        public let bypassesRenewAt: Date
        public let bypassHistory: [Date]
        public let workingOn: String?
    }

    public let session: Session?
    public let applied: [String]

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
}

public struct MuseApproval: Decodable, Sendable {
    public let id: String
    public let action: String
    public let sessionID: String

    public init(id: String, action: String, sessionID: String) {
        self.id = id
        self.action = action
        self.sessionID = sessionID
    }

    enum CodingKeys: String, CodingKey {
        case id, action
        case sessionID = "session_id"
    }
}
