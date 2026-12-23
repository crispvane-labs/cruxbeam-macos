import Foundation

public struct HelpTopic: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let keywords: String
    public let paragraphs: [String]

    public init(id: String, title: String, keywords: String, paragraphs: [String]) {
        self.id = id
        self.title = title
        self.keywords = keywords
        self.paragraphs = paragraphs
    }
}

public enum HelpCatalog {
    /// macOS Help menu items sorted alphabetically below Search Help.
    /// Per macOS standards, "About Cruxbeam" lives under the Cruxbeam app menu (not Help),
    /// and Search Operator reference items are intentionally excluded.
    public static let topics: [HelpTopic] = [
        HelpTopic(
            id: "features-and-usage",
            title: "Features and Usage guide",
            keywords: "crosshair excel numbers app picker plus highlight light blue black white foreground single spreadsheet shortcut mapping",
            paragraphs: [
                "Use the '+' button in Cruxbeam Settings to pick one or more macOS spreadsheet apps (such as Microsoft Excel or Apple Numbers). Non-spreadsheet apps remain inactive even if added.",
                "Cruxbeam is strictly active in only one app at a time — the single active foreground spreadsheet app — and only inside its single active foreground spreadsheet document window.",
                "Choose System Light Blue (default), Black Highlight / White Text, or White Highlight / Black Text for the crosshair overlay.",
                "No keyboard shortcuts are assigned by default. Open Settings -> Shortcut Mapping in the menu bar to assign or clear custom shortcuts for any app function.",
                "Switch Light/Dark modes (Auto mode, Light mode, Dark mode) changes the appearance of the Cruxbeam settings window only."
            ]
        ),
        HelpTopic(
            id: "legal-and-licenses",
            title: "Legal & Licenses",
            keywords: "mit license trademark notice australian consumer law copyright",
            paragraphs: [
                "Cruxbeam source code is licensed under the MIT License (Cruxbeam Contributors).",
                "Brand assets, the Cruxbeam name, and icons are reserved under TRADEMARK_NOTICE.md.",
                "Nothing excludes, restricts, or modifies non-excludable consumer guarantees under applicable law, including the Australian Consumer Law."
            ]
        ),
        HelpTopic(
            id: "privacy-and-security",
            title: "Privacy & Security",
            keywords: "zero pii accessibility local preferences privacy policy app 1.7 1.8 adm",
            paragraphs: [
                "Zero-PII Local-First Architecture: Cruxbeam operates 100% locally on your Mac with zero accounts, zero analytics, and zero network transmission.",
                "Only your display preferences and chosen spreadsheet app identifiers are saved locally in UserDefaults.",
                "Australian Privacy Act (APP 1.7-1.9): Cruxbeam does not use personal information in automated decision-making.",
                "Privacy Policy: https://crispvanelabs.com/cruxbeam/privacy"
            ]
        ),
        HelpTopic(
            id: "report-a-concern",
            title: "Report a Concern",
            keywords: "bug issue support vulnerability security disclosure contact crispvanelabs",
            paragraphs: [
                "For bug reports, accessibility feedback, or support, visit https://crispvanelabs.com/cruxbeam/support.",
                "For security vulnerabilities, please follow coordinated disclosure via GitHub Private Vulnerability Reporting."
            ]
        ),
        HelpTopic(
            id: "third-party-notices",
            title: "Third Party Notices & Consent",
            keywords: "dependencies third party permissions accessibility excel numbers non-affiliation",
            paragraphs: [
                "Cruxbeam for macOS ships with zero third-party runtime dependencies.",
                "Cruxbeam is an independent product and is not affiliated with, sponsored by, or endorsed by Microsoft Corporation (Microsoft Excel) or Apple Inc. (Apple Numbers)."
            ]
        )
    ]

    /// Case-insensitive Boolean search supporting AND (explicit/implicit), OR, NOT, -exclusion, and "exact phrase".
    public static func search(_ query: String, in list: [HelpTopic] = topics) -> [HelpTopic] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return list }

        let tokens = tokenize(trimmed)
        guard !tokens.isEmpty else { return list }

        var orGroups: [[(term: String, negated: Bool)]] = [[]]
        var negateNext = false

        for raw in tokens {
            let upper = raw.uppercased()
            if raw == "(" || raw == ")" { continue }
            if upper == "OR" {
                if !orGroups[orGroups.count - 1].isEmpty {
                    orGroups.append([])
                }
                negateNext = false
                continue
            }
            if upper == "AND" { continue }
            if upper == "NOT" {
                negateNext = true
                continue
            }

            var negated = negateNext
            negateNext = false
            var term = raw
            if term.hasPrefix("-") && term.count > 1 {
                negated.toggle()
                term.removeFirst()
            }
            term = term.replacingOccurrences(of: "\"", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard !term.isEmpty else { continue }
            orGroups[orGroups.count - 1].append((term: term, negated: negated))
        }

        let activeGroups = orGroups.filter { !$0.isEmpty }
        guard !activeGroups.isEmpty else { return list }

        return list.filter { topic in
            let haystack = "\(topic.title) \(topic.keywords) \(topic.paragraphs.joined(separator: " "))".lowercased()
            return activeGroups.contains { clauses in
                clauses.allSatisfy { clause in
                    let present = haystack.contains(clause.term)
                    return clause.negated ? !present : present
                }
            }
        }
    }

    private static func tokenize(_ query: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        for ch in query {
            if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
            } else if ch.isWhitespace && !inQuotes {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
            } else if (ch == "(" || ch == ")") && !inQuotes {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
                result.append(String(ch))
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }
}
