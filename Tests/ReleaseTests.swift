import Foundation

@main
struct ReleaseTests {
    static let sha = String(repeating: "a", count: 40)

    static func event(_ action: String, _ name: String) -> IssueEvent {
        IssueEvent(event: action, label: Label(name: name), commit_id: nil)
    }

    static func rejects(_ run: () throws -> Void) throws {
        do { try run(); fatalError("Expected release request to fail") }
        catch is ReleaseError {}
    }

    static func main() throws {
        let merge = IssueEvent(event: "merged", label: nil, commit_id: sha)
        let minor = event("labeled", "release:minor")
        let remove = event("unlabeled", "release:minor")
        for events in [[merge], [event("labeled", "bug"), merge], [minor, remove, merge], [merge, minor]] {
            let result = try IssueEvent.bump(at: sha, events: events)
            precondition(result == nil)
        }
        for (bump, expected) in [(Bump.patch, "v1.2.4"), (.minor, "v1.3.0"), (.major, "v2.0.0")] {
            let label = event("labeled", "release:" + bump.rawValue)
            let result = try IssueEvent.bump(at: sha, events: [minor, remove, label, merge, remove])
            precondition(result == bump)
            let tag = try nextTag("v1.2.3", bump)
            precondition(tag == expected)
        }
        for labels in [["release:typo"], ["release:minor", "release:major"], ["Release:minor"]] {
            try rejects { _ = try releaseBump(labels) }
            try rejects { _ = try IssueEvent.bump(at: sha, events: labels.map { event("labeled", $0) } + [merge]) }
        }
        try rejects { _ = try IssueEvent.bump(at: sha, events: [minor]) }
        try rejects { _ = try IssueEvent.bump(at: "wrong", events: [minor, merge]) }
        let pr = MergedPR(number: 10, base: .init(ref: "main"), merged_at: "today", merge_commit_sha: sha, title: "Update")
        let open = MergedPR(number: 11, base: pr.base, merged_at: nil, merge_commit_sha: sha, title: "Other")
        let match = try MergedPR.match([open, pr], branch: "main", sha: sha)
        precondition(match.number == 10)
        for pulls in [[], [open], [pr, pr]] {
            try rejects { _ = try MergedPR.match(pulls, branch: "main", sha: sha) }
        }
        try rejects { _ = try MergedPR.match([pr], branch: "other", sha: sha) }
        try rejects { _ = try MergedPR.match([pr], branch: "main", sha: "stale") }
        let manual = try JSONDecoder().decode(Event.self, from: Data(#"{"inputs":{"bump":"minor"}}"#.utf8))
        precondition(manual.inputs?.bump == .minor)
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
        // A pre-push hook in a linked worktree exports GIT_DIR. Never let
        // fixture setup reinitialize or tag the checkout that invoked us.
        for key in ProcessInfo.processInfo.environment.keys where key.hasPrefix("GIT_") {
            unsetenv(key)
        }
        let files = FileManager.default
        let original = files.currentDirectoryPath
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            files.changeCurrentDirectoryPath(original)
            try? files.removeItem(at: directory)
        }
        precondition(files.changeCurrentDirectoryPath(directory.path))
        try git("init", "-q", directory.path)
        let root = try git("rev-parse", "--show-toplevel")
        precondition(URL(fileURLWithPath: root).resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath().path)
        func commit(_ title: String) throws -> String {
            try git("-c", "user.name=Fixture", "-c", "user.email=test@example.com", "-c", "commit.gpgSign=false",
                    "commit", "--allow-empty", "-qm", title)
            return try git("rev-parse", "HEAD")
        }
        let start = try commit("start")
        let branch = try git("branch", "--show-current")
        func merge(_ topic: String, _ message: String) throws -> String {
            try git("checkout", "-qb", topic)
            _ = try commit("implementation detail")
            try git("checkout", "-q", branch)
            try git("-c", "user.name=Fixture", "-c", "user.email=test@example.com", "-c", "commit.gpgSign=false",
                    "merge", "--no-ff", "-qm", message, topic)
            return try git("rev-parse", "HEAD")
        }
        let first = try merge("first", "Merge pull request #1 from owner/first\n\nfeat: add updates\n\nDetails")
        let second = try merge("second", "fix(ui): preserve preferences (#2)")
        let titles = try [start, first, second].map { try latestMergeTitle(at: $0) }
        precondition(titles == ["", "feat: add updates", "fix(ui): preserve preferences"])
        precondition(releaseName("v0.8.1", titles[2]) == "uttr v0.8.1: Preserve preferences")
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
