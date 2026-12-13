import Foundation

struct GitHubClient: Sendable {
    enum APIError: LocalizedError {
        case unauthorized
        case notFound
        case forbidden
        case pullRequestAccess
        case rateLimited(reset: Date?)
        case status(Int)

        var errorDescription: String? {
            switch self {
            case .unauthorized: "GitHub rejected the token."
            case .notFound: "Repository not found, or the token can't see it."
            case .forbidden: "The token lacks permission for this action."
            case .pullRequestAccess: "My work needs read access to pull requests. Grant access or turn off My work."
            case .rateLimited(let reset):
                if let reset { "Rate limited until \(reset.formatted(date: .omitted, time: .shortened))." } else { "Rate limited." }
            case .status(let code): "GitHub returned HTTP \(code)."
            }
        }
    }

    let token: String
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    private let transport: Transport

    init(token: String, transport: Transport? = nil) {
        self.token = token
        self.transport = transport ?? { request in
            let (data, response) = try await Self.session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (data, http)
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    func currentLogin() async throws -> String {
        try await get("/user", as: WorkflowRun.Actor.self).login
    }

    func get<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
        let (data, response) = try await send(request(path))
        try check(response)
        return try Self.decoder().decode(type, from: data)
    }

    func repositoryFullName(_ slug: String) async throws -> String {
        try await get("/repos/\(slug)", as: Repository.self).fullName
    }

    func rerunFailedJobs(repo: String, runID: Int) async throws {
        let (_, response) = try await send(request("/repos/\(repo)/actions/runs/\(runID)/rerun-failed-jobs", method: "POST"))
        try check(response)
    }

    func cancel(repo: String, runID: Int) async throws {
        let (_, response) = try await send(request("/repos/\(repo)/actions/runs/\(runID)/cancel", method: "POST"))
        try check(response)
    }

    func request(_ path: String, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.github.com\(path)")!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        return request
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await transport(request)
    }

    func check(_ response: HTTPURLResponse, now: Date = .now) throws {
        switch response.statusCode {
        case 200..<300: return
        case 401: throw APIError.unauthorized
        case 404: throw APIError.notFound
        case 403, 429:
            if let delay = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) {
                throw APIError.rateLimited(reset: now.addingTimeInterval(delay))
            }
            guard response.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0" || response.statusCode == 429 else {
                throw APIError.forbidden
            }
            let reset = response.value(forHTTPHeaderField: "x-ratelimit-reset")
                .flatMap(TimeInterval.init)
                .map(Date.init(timeIntervalSince1970:))
            throw APIError.rateLimited(reset: reset)
        default: throw APIError.status(response.statusCode)
        }
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
