import Foundation

struct ReleaseError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

enum Bump: String, CaseIterable, Decodable { case major, minor, patch }

struct Label: Decodable { let name: String }

func releaseBump(_ names: [String]) throws -> Bump? {
    let labels = names.filter { $0.lowercased().hasPrefix("release:") }
    if labels.isEmpty { return nil }
    guard labels.count == 1, let bump = Bump.allCases.first(where: { labels[0] == "release:" + $0.rawValue })
    else { throw ReleaseError("Choose one release label (release:patch, release:minor or release:major)") }
    return bump
}

struct Event: Decodable {
    struct Inputs: Decodable {
        let bump: Bump?
        let version, title: String?
    }
    struct Review: Decodable { let labels: [Label] }
    let inputs: Inputs?
    let pull_request: Review?
}

struct MergedPR: Decodable {
    struct Base: Decodable { let ref: String }
    let number: Int
    let base: Base
    let merged_at, merge_commit_sha: String?
    let title: String

    static func match(_ pulls: [MergedPR], branch: String, sha: String) throws -> MergedPR {
        let matches = pulls.filter { $0.base.ref == branch && $0.merged_at != nil && $0.merge_commit_sha == sha }
        guard matches.count == 1, let pr = matches.first else {
            throw ReleaseError("Expected exactly one merged PR for \(sha) on \(branch). Check the merge before retrying.")
        }
        return pr
    }
}

struct IssueEvent: Decodable {
    let event: String
    let label: Label?
    let commit_id: String?

    // Replay in GitHub timeline order, even when two events share a timestamp.
    static func bump(at sha: String, events: [IssueEvent]) throws -> Bump? {
        var labels = Set<String>()
        for entry in events {
            switch entry.event {
            case "labeled", "unlabeled":
                guard let name = entry.label?.name else { throw ReleaseError("Missing label in PR history") }
                if entry.event == "labeled" { labels.insert(name) } else { labels.remove(name) }
            case "merged":
                guard entry.commit_id == sha else { throw ReleaseError("PR history does not match pushed commit") }
                return try releaseBump(Array(labels))
            default: continue
            }
        }
        throw ReleaseError("Missing merge event. Retry when GitHub has recorded the merge.")
    }
}

func version(_ tag: String) throws -> [Int] {
    let parts = tag.dropFirst().split(separator: ".", omittingEmptySubsequences: false).compactMap { Int($0) }
    guard tag.hasPrefix("v"), parts.count == 3, parts.allSatisfy({ $0 >= 0 }),
          tag == "v" + parts.map(String.init).joined(separator: ".")
    else { throw ReleaseError("Expected a vX.Y.Z release tag") }
    return parts
}

func nextTag(_ previous: String, _ bump: Bump, override: String = "") throws -> String {
    var parts = try version(previous)
    if !override.isEmpty {
        let tag = override.hasPrefix("v") ? override : "v" + override
        guard try parts.lexicographicallyPrecedes(version(tag)) else {
            throw ReleaseError("The exact version must be newer than the published release")
        }
        return tag
    }
    let index = Bump.allCases.firstIndex(of: bump)!
    guard parts[index] < Int.max else { throw ReleaseError("Version overflow") }
    parts[index] += 1
    for i in (index + 1)..<3 { parts[i] = 0 }
    return "v" + parts.map(String.init).joined(separator: ".")
}

func releaseName(_ tag: String, _ title: String) -> String {
    let text = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        .replacingOccurrences(of: #"^[a-z]+(\([^)]*\))?!?:\s*"#, with: "", options: .regularExpression)
    return "uttr \(tag)" + (text.isEmpty ? "" : ": " + text.prefix(1).uppercased() + text.dropFirst())
}

@discardableResult
func git(_ args: String...) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments = args
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw ReleaseError("git \(args[0]) failed") }
    return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

func checkHistory(_ previous: String, _ revision: String) throws {
    let tags = try git("tag", "--list", "v*").split(separator: "\n").compactMap { try? version(String($0)) }
    guard try tags.max(by: { $0.lexicographicallyPrecedes($1) }) == version(previous) else {
        throw ReleaseError("Tags and published release disagree. Recover the partial release before retrying.")
    }
    let base = try git("rev-parse", previous + "^{commit}")
    guard base != revision, (try? git("merge-base", "--is-ancestor", base, revision)) != nil else {
        throw ReleaseError("Duplicate or stale release. Check published versions before dispatching again.")
    }
}

#if !TESTING
@main
struct Release {
    static func main() {
        do { try run() } catch {
            fputs("\(error)\n", stderr)
            exit(1)
        }
    }

    static func run() throws {
        let env = ProcessInfo.processInfo.environment
        let command = CommandLine.arguments[1]
        let data = try Data(contentsOf: URL(fileURLWithPath: env["GITHUB_EVENT_PATH"]!))
        let event = try JSONDecoder().decode(Event.self, from: data)
        let sha = env["GITHUB_SHA"]!
        switch (command, env["GITHUB_EVENT_NAME"]) {
        case ("labels", "pull_request"):
            guard let review = event.pull_request else { throw ReleaseError("Missing PR") }
            _ = try releaseBump(review.labels.map(\.name))
            return
        case ("dispatch", "workflow_dispatch"):
            print("bump=\(event.inputs?.bump ?? .patch)\nrevision=\(sha)")
            return
        case ("lookup", "push"):
            let pages = try JSONDecoder().decode([[MergedPR]].self, from: FileHandle.standardInput.readDataToEndOfFile())
            let pr = try MergedPR.match(pages.flatMap { $0 }, branch: env["GITHUB_REF_NAME"]!, sha: sha)
            print("number=\(pr.number)")
            print("title=" + pr.title.split(whereSeparator: \.isWhitespace).joined(separator: " "))
            return
        case ("decide", "push"):
            let pages = try JSONDecoder().decode([[IssueEvent]].self, from: FileHandle.standardInput.readDataToEndOfFile())
            if let bump = try IssueEvent.bump(at: sha, events: pages.flatMap { $0 }) {
                print("bump=\(bump)\nrevision=\(sha)")
            } else {
                fputs("No release label at merge. Skipping publication.\n", stderr)
            }
            return
        case ("plan", _), ("verify", _): break
        default: throw ReleaseError("Unexpected release command or event")
        }
        let previous = env["PREVIOUS"]!
        try checkHistory(previous, git("rev-parse", "HEAD"))
        if command == "verify" { return }
        guard command == "plan", let bump = Bump(rawValue: env["BUMP"] ?? "") else {
            throw ReleaseError("Invalid release request")
        }
        let tag = try nextTag(previous, bump, override: event.inputs?.version ?? "")
        var title = event.inputs?.title ?? env["PR_TITLE"] ?? ""
        if title.isEmpty {
            let body = try git("log", "--first-parent", "--merges", "--grep=^Merge pull request ",
                               "-1", "--format=%b", "HEAD")
            title = String(body.prefix { !$0.isNewline })
        }
        print("tag=\(tag)\nversion=\(tag.dropFirst())\nname=\(releaseName(tag, title))")
    }
}
#endif
