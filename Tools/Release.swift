import Foundation

struct ReleaseError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

enum Bump: String, CaseIterable, Decodable { case major, minor, patch }

struct Event: Decodable {
    struct Inputs: Decodable {
        let bump: Bump?
        let version, title: String?
    }
    struct PullRequest: Decodable {
        struct Base: Decodable { let ref: String }
        struct Label: Decodable { let name: String }
        let base: Base
        let labels: [Label]
        let merged: Bool?
        let merge_commit_sha, title: String?
    }
    let action: String?
    let inputs: Inputs?
    let pull_request: PullRequest?

    func decision(sha: String) throws -> (Bump, String)? {
        guard let pr = pull_request else { return (inputs?.bump ?? .patch, sha) }
        let closed = action == "closed"
        guard pr.base.ref == "main", !closed || pr.merged == true else { return nil }
        let labels = pr.labels.map(\.name).filter { $0.lowercased().hasPrefix("release:") }
        if labels.isEmpty { return nil }
        guard labels.count == 1, let bump = Bump.allCases.first(where: { labels[0] == "release:" + $0.rawValue })
        else { throw ReleaseError("Choose one release label (release:patch, release:minor or release:major)") }
        guard closed else { return nil }
        guard let revision = pr.merge_commit_sha, revision.count == 40,
              revision.range(of: "^[a-f0-9]{40}$", options: .regularExpression) != nil
        else { throw ReleaseError("Merged commit missing. Review the merge and dispatch manually.") }
        return (bump, revision)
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
        if command == "decide" {
            if let (bump, revision) = try event.decision(sha: env["GITHUB_SHA"]!) {
                print("bump=\(bump.rawValue)\nrevision=\(revision)")
            }
            return
        }
        let previous = env["PREVIOUS"]!
        try checkHistory(previous, git("rev-parse", "HEAD"))
        if command == "verify" { return }
        guard command == "plan", let bump = Bump(rawValue: env["BUMP"] ?? "") else {
            throw ReleaseError("Invalid release request")
        }
        let tag = try nextTag(previous, bump, override: event.inputs?.version ?? "")
        var title = event.pull_request?.title ?? event.inputs?.title ?? ""
        if title.isEmpty {
            let body = try git("log", "--first-parent", "--merges", "--grep=^Merge pull request ",
                               "-1", "--format=%b", "HEAD")
            title = String(body.prefix { !$0.isNewline })
        }
        print("tag=\(tag)\nversion=\(tag.dropFirst())\nname=\(releaseName(tag, title))")
    }
}
#endif
