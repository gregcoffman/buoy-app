import Foundation

/// A delegated card's Description: one markdown text, stored in `tasks.notes` like a task's notes.
/// (Until 1.1 a card had separate notes and expectations; migration 12 folded the expectations
/// into the description as a trailing "## Expectations" section.)
public enum Brief {
    /// The sections a card you create in the app starts with, each with a prompt to write over.
    public static let sections: [(heading: String, prompt: String)] = [
        ("Goal", "Why this matters and what it should achieve."),
        ("What I want", "The deliverable: what you should hand back, and in what form."),
        ("Context", "Links, files, people, background, anything you'd otherwise have to ask me."),
        ("Done when", "How I'll know it's finished."),
        ("Constraints", "What not to do, deadlines, who must approve."),
    ]

    public static let template = sections.map { "## \($0.heading)\n\($0.prompt)" }.joined(separator: "\n\n")

    public static let expectationsHeading = "## Expectations"

    /// Takes the template's prompt lines out, so an agent never reads a prompt as part of the
    /// brief: a section left with nothing but its prompt goes entirely, and in a section you
    /// wrote under, only the prompt line goes. Everything you wrote is kept exactly as written.
    public static func removingUntouchedPrompts(_ text: String) -> String {
        let prompts = Dictionary(uniqueKeysWithValues: sections.map { ($0.heading, $0.prompt) })
        var kept: [String] = []
        var block: [String] = []
        var heading: String?
        func flush() {
            defer { block = [] }
            guard let heading, let prompt = prompts[heading], let title = block.first else {
                kept.append(contentsOf: block)
                return
            }
            let body = block.dropFirst().filter { $0.trimmingCharacters(in: .whitespaces) != prompt }
            guard !body.joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            kept.append(title)
            kept.append(contentsOf: body)
        }
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                flush()
                heading = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            }
            block.append(line)
        }
        flush()
        return trimmingTrailing(kept.joined(separator: "\n"))
    }

    /// The parts that have text, in order, separated by a blank line.
    public static func combined(_ parts: String...) -> String {
        parts.map(trimmingTrailing).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
    }

    /// Old-style expectations as a section of the description (empty stays empty).
    public static func expectationsSection(_ expectations: String) -> String {
        let text = trimmingTrailing(expectations)
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\(expectationsHeading)\n\(text)"
    }

    /// Splits a trailing "## Expectations" section off a description, if it ends with one.
    public static func splittingExpectations(_ description: String) -> (body: String, expectations: String?) {
        let lines = description.components(separatedBy: "\n")
        guard let last = lines.lastIndex(where: { $0.hasPrefix("## ") }),
              lines[last].trimmingCharacters(in: .whitespaces) == expectationsHeading else { return (description, nil) }
        return (trimmingTrailing(lines[..<last].joined(separator: "\n")),
                trimmingTrailing(lines[(last + 1)...].joined(separator: "\n")))
    }

    static func trimmingTrailing(_ text: String) -> String {
        var s = Substring(text)
        while let c = s.last, c.isWhitespace { s = s.dropLast() }
        return String(s)
    }
}
