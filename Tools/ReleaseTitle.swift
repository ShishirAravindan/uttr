import Foundation

// GitHub can put the PR title in the subject or below a generic merge line.
func changeTitle(subject: String, body: String) -> String {
    let subject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
    if subject.hasPrefix("Merge pull request ") {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(text.prefix { !$0.isNewline })
    }
    return subject.replacingOccurrences(of: #" \(#\d+\)$"#, with: "", options: .regularExpression)
}

func displayTitle(_ title: String) -> String {
    let text = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        .replacingOccurrences(of: #"^[a-z]+(\([^)]*\))?!?:\s*"#, with: "", options: .regularExpression)
    return text.prefix(1).uppercased() + text.dropFirst()
}
