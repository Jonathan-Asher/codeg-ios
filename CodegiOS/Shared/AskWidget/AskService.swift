import Foundation

/// The calls the widget makes.
protocol AskService: Sendable {
    /// `list_pending_items`, oldest first.
    func waiting() async throws -> [AskItem]
    /// `acp_answer_question`. Returns once the server took it; the server says
    /// the same when the question was already closed, so the caller looks at
    /// the list before and after.
    func answer(_ item: AskItem, with option: AskOption) async throws
    /// `get_work_status`. A server that predates it throws ``AskFailure/tooOld``.
    func workStatus() async throws -> AskStatusAnswer
}

/// Why a call failed, as far as the widget tells it apart.
enum AskFailure: Error, Equatable, Sendable {
    /// No answer came: offline, asleep, a timeout. A sent answer may have arrived.
    case unreachable
    /// The server doesn't accept the token, or there is none.
    case signedOut
    /// The server is too old to have a waiting list.
    case tooOld
    /// The server answered with an error.
    case refused
}

/// ``AskService`` over HTTP. Not ``CodegClient``: that brings most of the app
/// with it, and an intent has to end within seconds.
struct AskHTTPService: AskService {
    let baseURL: URL
    let token: String
    var session: URLSession = AskHTTPService.defaultSession

    /// iOS gives an intent about 30 seconds: a list, an answer and a list
    /// have to fit.
    static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 9
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    /// Nil when the server has no usable address or no token.
    init?(server: ServerProfile, token: String?) {
        guard let baseURL = server.baseURL, let token, !token.isEmpty else { return nil }
        self.baseURL = baseURL
        self.token = token
    }

    init(baseURL: URL, token: String, session: URLSession) {
        self.baseURL = baseURL
        self.token = token
        self.session = session
    }

    func waiting() async throws -> [AskItem] {
        let data = try await post("list_pending_items", body: Data("{}".utf8))
        guard let snapshot = try? CodegJSON.decoder.decode(PendingSnapshot.self, from: data) else {
            throw AskFailure.refused
        }
        return snapshot.items.map(AskItem.init)
    }

    func workStatus() async throws -> AskStatusAnswer {
        let data = try await post("get_work_status", body: Data("{}".utf8))
        guard let answer = try? CodegJSON.decoder.decode(AskStatusAnswer.self, from: data) else {
            throw AskFailure.refused
        }
        return answer
    }

    private struct AnswerBody: Encodable {
        let connectionId: String
        let questionId: String
        let answer: QuestionAnswer
    }

    func answer(_ item: AskItem, with option: AskOption) async throws {
        guard let questionID = item.questionID else { throw AskFailure.refused }
        let answer = QuestionAnswer(
            answers: [QuestionAnswerItem(questionId: questionID, labels: [option.id])], declined: false)
        let body = AnswerBody(connectionId: item.connectionID, questionId: item.requestID, answer: answer)
        guard let data = try? CodegJSON.encoder.encode(body) else { throw AskFailure.refused }
        _ = try await post("acp_answer_question", body: data)
    }

    private func post(_ path: String, body: Data) async throws -> Data {
        var request = URLRequest(url: baseURL.appendingPathComponent("api").appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AskFailure.unreachable
        }
        switch (response as? HTTPURLResponse)?.statusCode {
        case .some(200..<300): return data
        case 401, 403: throw AskFailure.signedOut
        // 501 is codeg's own answer to a call it doesn't know.
        case 404, 405, 501: throw AskFailure.tooOld
        // A tunnel or proxy in front of a server that doesn't answer.
        case 502, 503, 504, .some(520..<530): throw AskFailure.unreachable
        default: throw AskFailure.refused
        }
    }
}
