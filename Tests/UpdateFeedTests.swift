import Foundation

@main
struct UpdateFeedTests {
    static func main() throws {
        let log = ["Merge pull request #8 from owner/topic", "feat(app): add updates\n\nWhy",
                   "docs: release process", "", "fix: keep grants (#7)", "", "fix: keep grants", ""]
        precondition(changes(log.joined(separator: "\0")) == ["Add updates", "Keep grants"])
        let merges = ["fix(ci): release labeled merges from main (#46)", "",
                      "feat: install updates from inside uttr (#44)", "",
                      "Merge pull request #42 from owner/topic", "fix: preserve settings\n\nDetails"]
        let history = merges.joined(separator: "\0")
        precondition(changes(history) == ["Install updates from inside uttr", "Preserve settings"])
        precondition(changes(history, override: "Custom summary") == ["Custom summary"])
        precondition(changes("Merge pull request #9 from owner/empty\0") == ["Maintenance improvements."])
        precondition(changes("", override: "First\n\nSecond") == ["First", "Second"])
        precondition(changes("") == ["Maintenance improvements."])
        let notes = html(["A & B", "<img src='remote'>"])
        precondition(notes.contains("<li>A &amp; B</li>") && !notes.contains("<img"))
        let xml = """
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
        <channel><item><sparkle:version>11</sparkle:version>
        <sparkle:shortVersionString>1.2.3</sparkle:shortVersionString>
        <description><![CDATA[\(notes)]]></description>
        <enclosure sparkle:edSignature="fixture" length="7" url="https://github.com/ShishirAravindan/uttr/releases/download/v1.2.3/uttr.zip"/>
        </item></channel></rss>
        """
        func signature(_ text: String, previous: Int = 10) throws -> String {
            try Feed(Data(text.utf8)).signature(version: "1.2.3", build: 11, previous: previous, size: 7, expected: notes)
        }
        let valid = try signature(xml)
        precondition(valid == "fixture")
        precondition((try? signature(xml, previous: 11)) == nil)
        for value in ["length", "1.2.3/uttr.zip", ">11<", "remote", "shortVersionString"] {
            let bad = xml.replacingOccurrences(of: value, with: "wrong")
            precondition((try? signature(bad)) == nil)
        }
        precondition((try? signature(xml.replacingOccurrences(of: "fixture", with: ""))) == nil)
    }
}
