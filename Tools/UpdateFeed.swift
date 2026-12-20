import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

enum FeedError: Error { case invalidFeed, invalidArguments }

func changes(_ log: String, override: String = "") -> [String] {
    let lines = override.components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    if !lines.isEmpty { return lines }
    let fields = log.components(separatedBy: "\0")
    var items = [String]()
    for index in stride(from: 0, to: fields.count - 1, by: 2) {
        var title = fields[index].trimmingCharacters(in: .whitespacesAndNewlines)
        let body = fields[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
        if title.hasPrefix("Merge pull request "), let first = body.split(separator: "\n").first {
            title = String(first)
        }
        let internalChange = #"^(test|docs|ci|chore|build|refactor|style)(\([^)]*\))?!?:"#
        if title.range(of: internalChange, options: .regularExpression) != nil { continue }
        title = title.replacingOccurrences(of: #"^\w+(\([^)]*\))?!?:\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #" \(#\d+\)$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        title = title.prefix(1).uppercased() + title.dropFirst()
        if !title.isEmpty && !items.contains(title) { items.append(title) }
    }
    return items.isEmpty ? ["Maintenance improvements."] : items
}

func html(_ items: [String]) -> String {
    let rows = items.map { item in
        let text = item.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        return "<li>\(text)</li>"
    }
    return "<h3>What’s new</h3><ul>\(rows.joined())</ul>"
}

struct Feed {
    let document: XMLDocument
    let item: XMLElement
    let notes: String

    init(_ xml: Data) throws {
        document = try XMLDocument(data: xml, options: .nodeLoadExternalEntitiesNever)
        let items = try document.nodes(forXPath: "/rss/channel/item")
        guard items.count == 1, let item = items.first as? XMLElement,
              let text = item.elements(forName: "description").first?.stringValue else { throw FeedError.invalidFeed }
        self.item = item
        notes = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func signature(version: String, build: Int, previous: Int, size: Int, expected: String) throws -> String {
        let url = "https://github.com/ShishirAravindan/uttr/releases/download/v\(version)/uttr.zip"
        let files = item.elements(forName: "enclosure")
        guard build > previous, notes == expected, !notes.isEmpty,
              item.elements(forName: "sparkle:shortVersionString").first?.stringValue == version,
              item.elements(forName: "sparkle:version").first?.stringValue == String(build),
              files.count == 1, let file = files.first,
              file.attribute(forName: "url")?.stringValue == url,
              file.attribute(forName: "length")?.stringValue == String(size),
              let signature = file.attribute(forName: "sparkle:edSignature")?.stringValue, !signature.isEmpty
        else { throw FeedError.invalidFeed }
        return signature
    }
}

#if !TESTING
@main
struct UpdateFeed {
    static func main() {
        do {
            let args = CommandLine.arguments
            let input = FileHandle.standardInput.readDataToEndOfFile()
            switch args.dropFirst().first {
            case "notes":
                let override = ProcessInfo.processInfo.environment["UPDATE_NOTES"] ?? ""
                print(html(changes(String(decoding: input, as: UTF8.self), override: override)))
            case "extract":
                print(try Feed(input).notes)
            case "verify":
                guard args.count == 7, let build = Int(args[3]), let previous = Int(args[4]),
                      let size = Int(args[5]) else { throw FeedError.invalidArguments }
                let notes = try String(contentsOfFile: args[6], encoding: .utf8)
                print(try Feed(input).signature(version: args[2], build: build, previous: previous,
                    size: size, expected: notes.trimmingCharacters(in: .whitespacesAndNewlines)))
            default: throw FeedError.invalidArguments
            }
        } catch {
            fputs("\(error)\n", stderr)
            exit(1)
        }
    }
}
#endif
