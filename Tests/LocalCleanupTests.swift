import Foundation

@main
struct LocalCleanupTests {
    @MainActor static func main() async throws {
        for url in ["http://example.com/v1", "http://127.0.0.2/v1", "file://localhost/tmp", "http://localhost@evil.test/v1", "http://localhost/v1?x=1",
                    "http://user@localhost/v1", "http://user:secret@127.0.0.1/v1", "http://localhost/v1#models",
                    "http://localhost.evil.test/v1", "localhost:1234/v1", "http://::1/v1", "http://", "", " ", "not a url"] {
            do { _ = try LocalCleanupClient(baseURL: url); fatalError("Accepted invalid URL: \(url)") }
            catch is LocalCleanupError { }
        }
        do { _ = try LocalCleanupClient(baseURL: nil); fatalError("Accepted a missing URL") }
        catch is LocalCleanupError { }
        for url in ["http://localhost", "http://localhost:11434/v1", "https://localhost/v1/", "HTTP://LOCALHOST:1234/v1",
                    "http://127.0.0.1", "http://127.0.0.1:1234/v1", "http://[::1]", "http://[::1]:8080/api/v1"] {
            do { _ = try LocalCleanupClient(baseURL: url) }
            catch { fatalError("Rejected local URL: \(url)") }
        }
        let server = try LocalCleanupStub()
        defer { server.listener.cancel() }
        let base = server.start()
        let client = try LocalCleanupClient(baseURL: base)
        let models = try await client.models()
        precondition(models == ["chat-model"], "Only chat-capable model IDs are listed")
        let output = try await client.generate(model: "chat-model", text: "sample", instructions: "edit")
        precondition(output == "Sample.")
        for model in ["length", "content_filter", "tool_calls", "blank", "redirect"] {
            do {
                _ = try await client.generate(model: model, text: "sample", instructions: "edit")
                fatalError("Accepted invalid response: \(model)")
            } catch { }
        }
        print("Local cleanup tests passed")
    }
}
