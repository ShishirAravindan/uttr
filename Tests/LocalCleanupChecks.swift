import Foundation

@main
struct LocalCleanupChecks {
    @MainActor static func main() async throws {
        for url in ["http://example.com/v1", "http://127.0.0.2/v1", "file://localhost/tmp", "http://localhost@evil.test/v1", "http://localhost/v1?x=1"] {
            do { _ = try LocalCleanupClient(baseURL: url); fatalError("Accepted invalid URL: \(url)") }
            catch is LocalCleanupError { }
        }
        let base = ProcessInfo.processInfo.environment["UTTR_TEST_SERVER"]!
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
        print("Local cleanup checks passed")
    }
}
