import Foundation
import MuzzleService

/// Outgoing requests to the fixed relay address. Nothing connects to this Mac.
enum MuseRelay {
    private struct Pairing: Decodable { let token: String }
    private struct Sync: Decodable { let approvals: [MuseApproval] }
    private struct Failure: Decodable { let error: String }

    /// A response from the relay itself, as opposed to no response at all.
    struct Rejected: LocalizedError {
        let status: Int
        let message: String
        var errorDescription: String? { message }
        /// The link expired or was removed, so only pairing again helps.
        var isUnknownLink: Bool { status == 401 }
    }

    static func pair(code: String, completion: @escaping @Sendable (Result<String, Error>) -> Void) {
        do {
            let body = try JSONEncoder().encode(["code": code])
            send("pair", token: nil, body: body) { data, status, error in
                completion(Result { (try decode(data: data, status: status, error: error) as Pairing).token })
            }
        } catch { completion(.failure(error)) }
    }

    static func sync(token: String, report: MuseReport, completion: @escaping @Sendable (Result<[MuseApproval], Error>) -> Void) {
        do {
            let body = try report.encoded()
            send("sync", token: token, body: body) { data, status, error in
                completion(Result { (try decode(data: data, status: status, error: error) as Sync).approvals })
            }
        } catch { completion(.failure(error)) }
    }

    private static func send(_ action: String, token: String?, body: Data,
                             completion: @escaping @Sendable (Data?, Int?, Error?) -> Void) {
        var request = URLRequest(url: URL(string: MuseLink.api + action)!, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        URLSession.shared.dataTask(with: request) { data, response, error in
            completion(data, (response as? HTTPURLResponse)?.statusCode, error)
        }.resume()
    }

    static func decode<T: Decodable>(data: Data?, status: Int?, error: Error?) throws -> T {
        guard error == nil, let data, let status, data.count <= SocketTransport.maxBytes else {
            throw ServiceFailure("Could not reach the Muse relay. Check the connection.")
        }
        guard status == 200 else {
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            throw Rejected(status: status, message: message.map { String($0.prefix(200)) } ?? "The Muse relay is unavailable.")
        }
        guard let value = try? JSONDecoder().decode(T.self, from: data) else {
            throw ServiceFailure("The Muse relay returned an invalid response.")
        }
        return value
    }
}
