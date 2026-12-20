import Foundation

@main
struct ReleaseTests {
    static let sha = String(repeating: "a", count: 40)

    static func event(_ labels: [String], action: String = "closed", merged: Bool = true, base: String = "main") -> Event {
        Event(action: action, inputs: nil, pull_request: .init(base: .init(ref: base),
            labels: labels.map { .init(name: $0) }, merged: merged, merge_commit_sha: sha, title: nil))
    }

    static func rejects(_ run: () throws -> Void) throws {
        do { try run(); fatalError("Expected release request to fail") }
        catch is ReleaseError {}
    }

    static func main() throws {
        for payload in [event([]), event(["bug"]), event(["release:minor"], merged: false),
                        event(["release:patch"], base: "other"), event(["release:major"], action: "labeled")] {
            let result = try payload.decision(sha: "base")
            precondition(result == nil)
        }
        for (bump, expected) in [(Bump.patch, "v1.2.4"), (.minor, "v1.3.0"), (.major, "v2.0.0")] {
            let result = try event(["bug", "release:" + bump.rawValue]).decision(sha: "base")
            precondition(result?.0 == bump && result?.1 == sha)
            let tag = try nextTag("v1.2.3", bump)
            precondition(tag == expected)
        }
        for action in ["labeled", "closed"] {
            for labels in [["release:typo"], ["release:minor", "release:major"]] {
                try rejects { _ = try event(labels, action: action).decision(sha: "base") }
            }
        }
        let manual = try JSONDecoder().decode(Event.self, from: Data(#"{"inputs":{"bump":"minor"}}"#.utf8))
        let request = try manual.decision(sha: "main")
        precondition(request?.0 == .minor && request?.1 == "main")
        let exact = try nextTag("v1.2.3", .minor, override: "3.0.0")
        precondition(exact == "v3.0.0")
        for bad in ["1.2.3", "v0.9.9", "v1.04.0", "v2"] {
            try rejects { _ = try nextTag("v1.2.3", .minor, override: bad) }
        }
        precondition(releaseName("v1.0.0", "fix(ui)!: keep grants") == "uttr v1.0.0: Keep grants")
        precondition(releaseName("v1.0.0", "fix:") == "uttr v1.0.0")
        precondition(releaseName("v1.0.0", "One\nTwo") == "uttr v1.0.0: One Two")
        try history()
    }

    static func history() throws {
        let files = FileManager.default
        let original = files.currentDirectoryPath
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            files.changeCurrentDirectoryPath(original)
            try? files.removeItem(at: directory)
        }
        precondition(files.changeCurrentDirectoryPath(directory.path))
        try git("init", "-q")
        func commit(_ title: String) throws -> String {
            try git("-c", "user.name=Fixture", "-c", "user.email=test@example.com", "-c", "commit.gpgSign=false",
                    "commit", "--allow-empty", "-qm", title)
            return try git("rev-parse", "HEAD")
        }
        let start = try commit("start")
        let first = try commit("first")
        let second = try commit("second")
        try git("tag", "v0.7.0", start)
        try checkHistory("v0.7.0", first)
        try git("tag", "v0.8.0", first)
        try rejects { try checkHistory("v0.7.0", second) }
        try checkHistory("v0.8.0", second)
        try git("tag", "v0.8.1", second)
        for stale in [first, second] {
            try rejects { try checkHistory("v0.8.1", stale) }
        }
    }
}
