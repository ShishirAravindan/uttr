import Foundation

/// OpenAI-compatible transport restricted to a numeric loopback destination.
final class LocalCleanupClient: NSObject, URLSessionTaskDelegate {
    private let base: URL
    private let hostHeader: String?

    init(baseURL: String?) throws {
        guard let baseURL else {
            throw LocalCleanupError(message: "Set the local server address in Settings → Advanced.")
        }
        guard var parts = URLComponents(string: baseURL),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(), ["127.0.0.1", "::1", "[::1]", "localhost"].contains(host),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            throw LocalCleanupError(message: "Use an http or https server address on this Mac (localhost, 127.0.0.1 or [::1]), without a username, password, query or fragment.")
        }
        // Connecting to the numeric address prevents DNS rebinding. TLS continues to
        // verify the numeric host; localhost certificates must include that address.
        hostHeader = host == "localhost" ? "localhost\(parts.port.map { ":\($0)" } ?? "")" : nil
        if host == "localhost" { parts.host = "127.0.0.1" }
        guard let url = parts.url else { throw LocalCleanupError(message: "Invalid cleanup server URL") }
        base = url
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }

    private func request(_ path: String, body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: base.appendingPathComponent(path))
        if let hostHeader { request.setValue(hostHeader, forHTTPHeaderField: "Host") }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = body == nil ? 15 : .greatestFiniteMagnitude
        config.timeoutIntervalForResource = body == nil ? 30 : .greatestFiniteMagnitude
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw LocalCleanupError(message: "Cleanup server returned an invalid response")
        }
        guard (200..<300).contains(response.statusCode) else {
            throw LocalCleanupError(message: "Cleanup server returned HTTP \(response.statusCode)")
        }
        return data
    }

    func models() async throws -> [String] {
        struct List: Decodable {
            struct Model: Decodable { let id: String; let type: String?; let architecture: String? }
            let data: [Model]
        }
        let list = try JSONDecoder().decode(List.self, from: await request("models"))
        return Array(Set(list.data.filter { model in
            let kinds = [model.type, model.architecture].compactMap { $0?.lowercased() }
            return !kinds.contains { $0.contains("embed") || $0.contains("rerank") || $0.contains("audio") || $0.contains("image") }
        }.map(\.id).filter { !$0.isEmpty })).sorted()
    }

    func generate(model: String, text: String, instructions: String) async throws -> String {
        struct Message: Encodable { let role: String; let content: String }
        struct Body: Encodable { let model: String; let messages: [Message] }
        struct Response: Decodable {
            struct Choice: Decodable { struct Message: Decodable { let content: String }; let message: Message; let finish_reason: String? }
            let choices: [Choice]
        }
        let body = try JSONEncoder().encode(Body(model: model, messages: [
            Message(role: "system", content: "\(instructions)\n\n\(CleanupPrompt.framing)"),
            Message(role: "user", content: text)
        ]))
        let response = try JSONDecoder().decode(Response.self, from: await request("chat/completions", body: body))
        guard let choice = response.choices.first, choice.finish_reason == nil || choice.finish_reason == "stop" else {
            throw LocalCleanupError(message: "Cleanup server did not finish the edit")
        }
        let text = choice.message.content
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LocalCleanupError(message: "Cleanup server returned an empty response")
        }
        return text
    }
}

@MainActor
final class LocalCleanupBackend: CleanupGenerating {
    private let baseURL: String?
    private let model: String
    private let logger = Logger(componentName: "LocalCleanup")
    init(baseURL: String?, model: String) { self.baseURL = baseURL; self.model = model }
    var isAvailable: Bool { true }
    func generate(_ text: String, instructions: String) async throws -> String {
        let started = Date()
        do {
            let result = try await LocalCleanupClient(baseURL: baseURL).generate(model: model, text: text, instructions: instructions)
            logger.log("Local cleanup completed in \(Date().timeIntervalSince(started))s", level: .info)
            return result
        } catch {
            let reason = (error as? LocalCleanupError)?.message ?? (error is DecodingError ? "invalid response" : "network or request error")
            logger.log("Local cleanup failed after \(Date().timeIntervalSince(started))s: \(reason)", level: .error)
            if error is CancellationError { throw error }
            if let local = error as? LocalCleanupError { throw local }
            throw LocalCleanupError(message: "Could not reach or read the cleanup server")
        }
    }
}
