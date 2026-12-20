import Foundation
import Network

// Use a real loopback connection so URLSession's redirect policy is exercised.
struct LocalCleanupStub {
    let listener: NWListener
    let queue = DispatchQueue(label: "uttr.cleanup.fixture")

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() -> String {
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.signal()
            case .failed(let error): fatalError("Listener failed: \(error)")
            default: break
            }
        }
        listener.newConnectionHandler = { [queue, weak listener] connection in
            connection.start(queue: queue)
            Self.receive(connection, port: listener!.port!)
        }
        listener.start(queue: queue)
        precondition(ready.wait(timeout: .now() + 5) == .success)
        return "http://localhost:\(listener.port!)/v1"
    }

    private static func receive(_ connection: NWConnection, port: NWEndpoint.Port, buffer: Data = Data()) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { chunk, _, _, _ in
            guard let chunk, !chunk.isEmpty else { connection.cancel(); return }
            let data = buffer + chunk
            precondition(data.count <= 65536)
            let request = CFHTTPMessageCreateEmpty(nil, true).takeRetainedValue()
            let valid = data.withUnsafeBytes {
                CFHTTPMessageAppendBytes(request, $0.bindMemory(to: UInt8.self).baseAddress!, data.count)
            }
            precondition(valid)
            let length = CFHTTPMessageCopyHeaderFieldValue(request, "Content-Length" as CFString)?.takeRetainedValue()
            let body = CFHTTPMessageCopyBody(request)?.takeRetainedValue() as Data? ?? Data()
            guard CFHTTPMessageIsHeaderComplete(request), body.count >= Int(length as String? ?? "0")! else {
                receive(connection, port: port, buffer: data)
                return
            }
            let url = CFHTTPMessageCopyRequestURL(request)!.takeRetainedValue() as URL
            let method = CFHTTPMessageCopyRequestMethod(request)!.takeRetainedValue() as String
            let response = reply(method, url.path, body, port)
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private static func reply(_ method: String, _ path: String, _ body: Data, _ port: NWEndpoint.Port) -> String {
        precondition(path != "/sentinel", "Redirect was followed")
        let json: String
        if method == "GET" && path == "/v1/models" {
            json = #"{"data":[{"id":"chat-model"},{"id":"vectors","type":"embedding"}]}"#
        } else {
            precondition(method == "POST" && path == "/v1/chat/completions")
            let payload = try! JSONSerialization.jsonObject(with: body) as! [String: Any]
            let messages = payload["messages"] as! [[String: String]]
            precondition(messages[0]["content"]!.hasPrefix("edit\n\n"))
            precondition(messages[1] == ["role": "user", "content": "sample"])
            let model = payload["model"] as! String
            if model == "redirect" {
                return "HTTP/1.1 307 Temporary Redirect\r\nLocation: http://127.0.0.1:\(port)/sentinel\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            }
            let text = model == "blank" ? "" : "Sample."
            let reason = ["length", "content_filter", "tool_calls"].contains(model) ? model : "stop"
            json = #"{"choices":[{"message":{"content":"\#(text)"},"finish_reason":"\#(reason)"}]}"#
        }
        return "HTTP/1.1 200 OK\r\nContent-Length: \(json.utf8.count)\r\nConnection: close\r\n\r\n\(json)"
    }
}
