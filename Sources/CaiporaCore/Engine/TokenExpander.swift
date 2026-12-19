// Caipora - A native macOS file-automation app
// Copyright (C) 2026  Lab421
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.

import Foundation

/// Failures of token evaluation. These surface as the
/// action's error message in the rule history and the Dry Run, so they
/// must read like an explanation, not a stack trace.
public enum TokenExpanderError: LocalizedError {
    case missingCapture(String)
    case noMatch(regex: String)
    case unreadableContent
    case unterminatedToken(String)
    case invalidRegex(String)

    public var errorDescription: String? {
        switch self {
        case .missingCapture(let name):
            return String(localized: "No value for {\(name)}. Require a matching capture or provide a default.")
        case .noMatch(let regex):
            return "content token found no match for /\(regex)/ in the file's text"
        case .unreadableContent:
            return "content token needs the file's text, but none could be extracted"
        case .unterminatedToken(let snippet):
            return String(localized: "Missing closing brace in \(snippet)…")
        case .invalidRegex(let regex):
            return "content token regex /\(regex)/ does not compile"
        }
    }
}

/// Token substitution shared by the Rename action's pattern and the
/// Move/Copy actions' destination path — e.g. `{year}-{month}` for a
/// monthly archive folder, or `{name}-{current_date}.{extension}` for a
/// renamed file.
public enum TokenExpander {
    /// Values captured by the matched rule's named regex groups, set by
    /// `RuleEngine` around a rule's actions so `{year}`-style tokens resolve
    /// to what the conditions found. Built-in tokens win a name clash.
    @TaskLocal public static var captures: [String: String] = [:]

    /// Substitutes tokens against a real file at `path`: `{name}`,
    /// `{extension}`, `{current_date}`, `{year}`, `{month}`, `{day}`,
    /// `{date_modified}`, `{date_created}`, `{size}`, and
    /// `{content:REGEX}`. The attribute tokens and `{content:...}` require
    /// the file to exist; every other token only needs `path` for its
    /// name/extension and doesn't touch the disk. `now` is the moment of
    /// evaluation (rule run or Dry Run) — the date tokens use it, not any
    /// date embedded in the file itself.
    ///
    /// `{content:REGEX}` extracts a value from the file's text (the same
    /// extraction machinery as the Contents condition — plain text, PDF,
    /// Word…): the first match of REGEX, using capture group 1 when the
    /// pattern has one. A trailing `|title`/`|upper`/`|lower` transforms
    /// the captured text, and `|padN` (2–9) zero-pads a purely numeric
    /// capture so page numbers sort correctly. Regex braces nest naturally,
    /// so quantifiers like `\d{4}` work: `{content:IPTU (\d{4})}` yields
    /// `2026`. A token whose regex finds nothing throws — a rename must
    /// never silently produce a name with a missing field.
    public static func expand(_ template: String, path: String, now: Date = Date()) throws -> String {
        let url = URL(fileURLWithPath: path)
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension

        guard template.contains("{") else { return template }
        lazy var documentText = ContentExtractor.extract(path: previewSource ?? path).text?.precomposedStringWithCanonicalMapping
        // Inspect only the original template. Text captured from a document
        // or a filename containing braces must never be evaluated as a token.
        var result = ""
        var start = template.startIndex
        while let opening = template[start...].firstIndex(of: "{") {
            result += template[start..<opening]
            let bodyStart = template.index(after: opening)
            guard let (body, end) = scanContentToken(in: template, from: bodyStart) else {
                throw TokenExpanderError.unterminatedToken(String(template[opening...].prefix(60)))
            }
            if let (token, transform) = builtInTransform(body) {
                // `{extension|upper}`: a built-in token, then its case changed.
                result += transform(try expand("{\(token)}", path: path, now: now))
                start = end
                continue
            }
            switch body {
            case "name": result += stem
            case "extension": result += ext
            case "current_date": result += dayFormatter.string(from: now)
            case "year": result += yearFormatter.string(from: now)
            case "month": result += monthFormatter.string(from: now)
            case "day": result += dayOfMonthFormatter.string(from: now)
            case "size", "date_created", "date_modified":
                let attrs = try FileManager.default.attributesOfItem(atPath: previewSource ?? path)
                if body == "size" {
                    result += formatFileSize((attrs[.size] as? UInt64) ?? 0)
                } else {
                    let key: FileAttributeKey = body == "date_created" ? .creationDate : .modificationDate
                    result += dayFormatter.string(from: (attrs[key] as? Date) ?? now)
                }
            case _ where body.hasPrefix("content:"):
                guard let text = documentText else { throw TokenExpanderError.unreadableContent }
                result += try contentValue(String(body.dropFirst("content:".count)), in: text)
            case _ where body.hasPrefix("ai:"):
                guard let text = documentText, !text.isEmpty else { throw LocalAIError.unreadableContent }
                let question = body.dropFirst("ai:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                result += try LocalAI.extract(question: question, text: text, fileName: url.lastPathComponent)
                    .replacingOccurrences(of: "/", with: "-")
                    .replacingOccurrences(of: ":", with: "-")
            default:
                let parts = body.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                let name = String(parts[0])
                let value = captures[name]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let fallback = parts.count == 2 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
                let resolved = value.isEmpty ? fallback : value
                guard !resolved.isEmpty else { throw TokenExpanderError.missingCapture(name) }
                result += resolved.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            }
            start = end
        }
        return result + template[start...]
    }

    /// A planned rename or move changes the visible name, but the bytes
    /// and attributes are still at the original path during a dry run.
    @TaskLocal static var previewSource: String?

    /// The plain `{word}` tokens Caipora fills in, with what each becomes —
    /// the one list the AI prompt and the token check read.
    public static let builtInTokens: [(token: String, meaning: String)] = [
        ("name", "the file name without its extension"),
        ("extension", "the extension, without the dot"),
        ("current_date", "today's date as YYYY-MM-DD, at the moment the rule runs"),
        ("year", "the current year, e.g. 2026, at the moment the rule runs"),
        ("month", "the current month as 01-12, at the moment the rule runs"),
        ("day", "the current day of the month as 01-31, at the moment the rule runs"),
        ("date_modified", "the file's modification date as YYYY-MM-DD"),
        ("date_created", "the file's creation date as YYYY-MM-DD"),
        ("size", "the file size, e.g. 1.2MB"),
    ]

    /// Letter-case changes a built-in token can end with, as in
    /// `{extension|upper}` (PNG) or `{name|title}`.
    static let caseTransforms: [String: @Sendable (String) -> String] = [
        "upper": { $0.uppercased() },
        "lower": { $0.lowercased() },
        "title": { $0.lowercased().capitalized },
    ]

    /// `token|transform` when `token` is built in and `transform` changes
    /// letter case. On a capture name, `|` keeps meaning "fallback value".
    static func builtInTransform(_ body: String) -> (token: String, transform: @Sendable (String) -> String)? {
        guard let pipe = body.firstIndex(of: "|") else { return nil }
        let token = String(body[..<pipe])
        guard builtInTokens.contains(where: { $0.token == token }),
              let transform = caseTransforms[String(body[body.index(after: pipe)...])] else { return nil }
        return (token, transform)
    }

    /// Capture references outside embedded regexes and AI questions.
    static func captureReferences(in template: String) -> [(name: String, hasDefault: Bool)] {
        guard template.contains("{") else { return [] }
        var references: [(String, Bool)] = []
        var start = template.startIndex
        while let opening = template[start...].firstIndex(of: "{"),
              let (body, end) = scanContentToken(in: template, from: template.index(after: opening)) {
            start = end
            if body.hasPrefix("content:") || body.hasPrefix("ai:") { continue }
            let parts = body.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(parts[0])
            if builtInTokens.contains(where: { $0.token == body }) || builtInTransform(body) != nil { continue }
            references.append((name, parts.count == 2 && !parts[1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        }
        return references
    }

    public static func unknownTokens(in template: String, captureNames: Set<String> = []) -> [String] {
        var seen = Set<String>()
        return captureReferences(in: template).compactMap { reference in
            guard !reference.hasDefault, !captureNames.contains(reference.name), seen.insert(reference.name).inserted else { return nil }
            return "{\(reference.name)}"
        }
    }

    /// Same token set with placeholder values (a fixed sample name/extension
    /// and size, `now`'s date, no disk access, never throws) — for live
    /// previews in the rule editor before a concrete file exists to
    /// evaluate against.
    public static func previewExpand(_ template: String, now: Date = Date()) -> String {
        var template = template
        for item in builtInTokens {
            for (name, transform) in caseTransforms where template.contains("{\(item.token)|\(name)}") {
                template = template.replacingOccurrences(
                    of: "{\(item.token)|\(name)}",
                    with: transform(previewExpand("{\(item.token)}", now: now))
                )
            }
        }
        let common = substituteCommonTokens(template, name: "file", extension: "txt", now: now)
            .replacingOccurrences(of: "{date_modified}", with: dayFormatter.string(from: now))
            .replacingOccurrences(of: "{date_created}", with: dayFormatter.string(from: now))
            .replacingOccurrences(of: "{size}", with: "1.2MB")
        // No real file to read in a live preview — a readable placeholder so
        // the pattern's shape still shows. Malformed tokens stay as typed.
        return replaceTokensForPreview(replaceTokensForPreview(common, prefix: "{content:", placeholder: "content"), prefix: "{ai:", placeholder: "ai")
    }

    private static func substituteCommonTokens(_ template: String, name: String, extension ext: String, now: Date) -> String {
        template
            .replacingOccurrences(of: "{name}", with: name)
            .replacingOccurrences(of: "{extension}", with: ext)
            .replacingOccurrences(of: "{current_date}", with: dayFormatter.string(from: now))
            .replacingOccurrences(of: "{year}", with: yearFormatter.string(from: now))
            .replacingOccurrences(of: "{month}", with: monthFormatter.string(from: now))
            .replacingOccurrences(of: "{day}", with: dayOfMonthFormatter.string(from: now))
    }

    // MARK: - Content-capture tokens ({content:REGEX})

    /// Validate embedded patterns even when no selected file triggers the action.
    static func contentPatternProblems(in template: String) -> [String] {
        var start = template.startIndex
        var problems: [String] = []
        while let opening = template.range(of: "{content:", range: start..<template.endIndex) {
            guard let (body, end) = scanContentToken(in: template, from: opening.upperBound) else {
                return [TokenExpanderError.unterminatedToken(String(template[opening.lowerBound...].prefix(60))).localizedDescription]
            }
            let pattern = splitContentTransform(body).regex
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else {
                return [TokenExpanderError.invalidRegex(pattern).localizedDescription]
            }
            if regex.firstMatch(in: "", range: NSRange(location: 0, length: 0)) != nil {
                problems.append(String(localized: "Regex matches empty text: \(pattern)"))
            }
            start = end
        }
        return problems
    }

    private static func contentValue(_ body: String, in text: String) throws -> String {
        let (regex, transform) = splitContentTransform(body)
        guard let re = try? NSRegularExpression(pattern: regex.precomposedStringWithCanonicalMapping, options: [.anchorsMatchLines]) else {
            throw TokenExpanderError.invalidRegex(regex)
        }
        guard let match = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), match.range.length > 0 else {
            throw TokenExpanderError.noMatch(regex: regex)
        }
        // Use the first participating group in an alternation. Only use
        // the entire match when the pattern has no capture groups at all.
        let first = match.numberOfRanges == 1 ? 0 : 1
        for group in first..<match.numberOfRanges {
            guard let range = Range(match.range(at: group), in: text) else { continue }
            let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { throw TokenExpanderError.noMatch(regex: regex) }
            return transform?(value) ?? value
        }
        throw TokenExpanderError.noMatch(regex: regex)
    }

    /// Non-throwing variant for `previewExpand`: replaces each well-formed
    /// `{content:...}`/`{ai:...}` token with a placeholder; unterminated
    /// tokens stay as typed.
    private static func replaceTokensForPreview(_ template: String, prefix: String, placeholder: String) -> String {
        guard template.contains(prefix) else { return template }
        var output = ""
        var scanFrom = template.startIndex
        while let opening = template.range(of: prefix, range: scanFrom..<template.endIndex) {
            output += template[scanFrom..<opening.lowerBound]
            guard let (_, end) = scanContentToken(in: template, from: opening.upperBound) else {
                return output + template[opening.lowerBound...]
            }
            output += placeholder
            scanFrom = end
        }
        output += template[scanFrom...]
        return output
    }

    /// Scans one `{content:...}` token whose body starts at `start`, honoring
    /// nested braces so regex quantifiers like `\d{4}` don't end the token
    /// early. Returns the body and the index just past the closing `}`.
    private static func scanContentToken(in template: String, from start: String.Index) -> (body: String, end: String.Index)? {
        var depth = 1
        var cursor = start
        var body = ""
        while cursor < template.endIndex {
            let ch = template[cursor]
            if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 {
                    return (body, template.index(after: cursor))
                }
            }
            body.append(ch)
            cursor = template.index(after: cursor)
        }
        return nil
    }

    /// Splits a token body into regex and optional trailing transform. The
    /// last `|` only introduces a transform when what follows is a known
    /// name — regex alternation (`foo|bar`) stays part of the pattern, and a
    /// pattern literally ending in `|title` can be written as `|(?:title)`.
    private static func splitContentTransform(_ body: String) -> (regex: String, transform: ((String) -> String)?) {
        if let pipe = body.lastIndex(of: "|") {
            let name = String(body[body.index(after: pipe)...])
            let pattern = String(body[..<pipe])
            switch name {
            case "title": return (pattern, { $0.lowercased().capitalized })
            case "upper": return (pattern, { $0.uppercased() })
            case "lower": return (pattern, { $0.lowercased() })
            default:
                if let width = padWidth(named: name) {
                    return (pattern, { padded($0, width: width) })
                }
            }
        }
        return (body, nil)
    }

    /// `|pad2` … `|pad9`: zero-pad a purely numeric capture to `width` digits
    /// so page numbers sort correctly (`fls02` before `fls10`).
    private static func padWidth(named name: String) -> Int? {
        guard name.count == 4,
              name.hasPrefix("pad"),
              let width = name.last?.wholeNumberValue,
              (2...9).contains(width) else { return nil }
        return width
    }

    /// A capture that isn't all ASCII digits — "2/10", "123.456" — is
    /// returned unchanged; padding mixed text would only mangle it.
    private static func padded(_ capture: String, width: Int) -> String {
        guard capture.count < width,
              capture.allSatisfy({ $0.isASCII && $0.isNumber }) else { return capture }
        return String(repeating: "0", count: width - capture.count) + capture
    }

    private static func formatFileSize(_ bytes: UInt64) -> String {
        let kb: Double = 1024
        let mb = 1024 * kb
        let gb = 1024 * mb
        let value = Double(bytes)
        if value >= gb { return String(format: "%.1fGB", value / gb) }
        if value >= mb { return String(format: "%.1fMB", value / mb) }
        if value >= kb { return String(format: "%.1fKB", value / kb) }
        return "\(bytes)B"
    }

    private static var dayFormatter: DateFormatter { formatter("yyyy-MM-dd") }
    private static var yearFormatter: DateFormatter { formatter("yyyy") }
    private static var monthFormatter: DateFormatter { formatter("MM") }
    private static var dayOfMonthFormatter: DateFormatter { formatter("dd") }

    private static func formatter(_ dateFormat: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = dateFormat
        formatter.timeZone = .current
        return formatter
    }
}
