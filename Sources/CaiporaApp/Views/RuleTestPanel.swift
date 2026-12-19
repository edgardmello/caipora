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

import SwiftUI
import CaiporaCore

/// Inline dry-run results shown inside the rule editor: which files the
/// draft matched, how each condition evaluated, and what each action would
/// do. Kept inline (rather than a sheet over the editor sheet) so the rule
/// can be tweaked and re-tested without closing anything.
struct RuleTestPanel: View {
    let result: PreviewResult?
    let isTesting: Bool

    /// Filters the zero-match diagnostics down to the (empty) match list.
    /// Only offered while non-match samples are actually on screen — there
    /// is nothing to filter when matches are shown (they already are the
    /// only rows) or when no diagnostics were collected.
    @State private var matchedOnly = false

    private var subtitle: String {
        guard let result else { return "" }
        let matchText = result.reachedMatchLimit
            ? "\(result.matches.count)+ matched"
            : "\(result.matches.count) matched"
        return "\(result.filesScanned) items scanned · \(matchText)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "wand.and.stars")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(CaiporaTheme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Test results")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Color.primary)
                    if !isTesting, result != nil {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                    }
                }
                Spacer()
                if !isTesting, let result, result.matches.isEmpty, !result.nonMatches.isEmpty {
                    Toggle("Matched only", isOn: $matchedOnly)
                        .font(.caption)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .foregroundStyle(Color.secondary)
                }
                if isTesting {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Scanning folder…")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                }
            }

            if isTesting {
                Spacer()
            } else if let result {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if result.reachedMatchLimit, let matchLimit = result.matchLimit {
                            matchLimitNote(matchLimit)
                        }
                        if result.matches.isEmpty {
                            if result.nonMatches.isEmpty {
                                Text("None of the \(result.filesScanned) scanned items were eligible for this rule.")
                                    .font(.callout)
                                    .foregroundStyle(Color.secondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 24)
                            } else {
                                Text("No items matched — the rule's conditions failed on every scanned file. Samples below show which conditions didn't pass.")
                                    .font(.callout)
                                    .foregroundStyle(Color.secondary)
                                    .padding(.vertical, 8)
                                if matchedOnly {
                                    Text("Turn off “Matched only” to review why the other \(result.nonMatches.count) files didn't match.")
                                        .font(.subheadline)
                                        .foregroundStyle(Color.secondary)
                                        .padding(.bottom, 12)
                                } else {
                                    if result.reachedNonMatchLimit {
                                        HStack(spacing: 8) {
                                            Image(systemName: "list.bullet.rectangle")
                                                .font(.callout.weight(.semibold))
                                                .foregroundStyle(CaiporaTheme.accent)
                                            Text("Showing the first \(result.nonMatches.count) non-matches.")
                                                .font(.callout.weight(.medium))
                                                .foregroundStyle(Color.secondary)
                                        }
                                        .padding(.bottom, 2)
                                    }
                                    ForEach(result.nonMatches, id: \.path) { nonMatch in
                                        FilePreviewRow(match: nonMatch)
                                    }
                                }
                            }
                        } else {
                            if !result.takenEarlier.isEmpty {
                                takenEarlierNote(result.takenEarlier, matched: result.matches.count)
                            }
                            ForEach(result.matches, id: \.path) { match in
                                FilePreviewRow(match: match)
                            }
                        }
                    }
                }
                .textSelection(.enabled)
                .scrollIndicators(.never)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 240)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(CaiporaTheme.accent.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(CaiporaTheme.accent.opacity(0.18))
        )
    }

    /// Rules above this one that would take some of the matched files
    /// first, so this rule never sees them in the folder.
    private func takenEarlierNote(_ taken: [String: Int], matched: Int) -> some View {
        let lines = taken.sorted { $0.value > $1.value }.map { name, count in
            "“\(name)” runs first and takes \(count) of the \(matched) matched file\(matched == 1 ? "" : "s")."
        }
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(lines, id: \.self) { line in
                    Text(line)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Color.primary)
                }
                Text("This rule only gets what's left. Move it above, or narrow the other rule's conditions.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(0.1)))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func matchLimitNote(_ matchLimit: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "list.bullet.rectangle")
                .font(.callout.weight(.semibold))
                .foregroundStyle(CaiporaTheme.accent)
            Text("Showing the first \(matchLimit) matches. Narrow the folder scope or conditions to see fewer results.")
                .font(.callout.weight(.medium))
                .foregroundStyle(Color.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(CaiporaTheme.accent.opacity(0.10)))
    }
}

// MARK: - Shared dry-run rendering (also used by the folder-wide PreviewSheet)

/// One matched file: name, path, and the per-rule breakdown of how each
/// condition evaluated and what each action would do.
struct FilePreviewRow: View {
    let match: FilePreview

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "doc.fill").font(.subheadline).foregroundStyle(CaiporaTheme.accent)
                Text(match.name).font(.headline).foregroundStyle(Color.primary)
            }
            Text(match.path)
                .font(.caption)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
                .truncationMode(.head)
            ForEach(Array(match.rules.enumerated()), id: \.offset) { _, rulePreview in
                RulePreviewBreakdown(rulePreview: rulePreview)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(CaiporaTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(CaiporaTheme.surfaceBorder))
    }
}

/// How one rule evaluated against a file: every condition with a pass/fail
/// mark (plus the strategy it used, when relevant) and the planned actions.
struct RulePreviewBreakdown: View {
    let rulePreview: RulePreview
    var showsRuleName = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showsRuleName {
                Text(rulePreview.ruleName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.secondary)
            }
            ForEach(Array(rulePreview.conditions.enumerated()), id: \.offset) { _, condition in
                ConditionPreviewRow(condition: condition)
            }
            if !rulePreview.captures.isEmpty {
                Text(rulePreview.captures.keys.sorted().map { "{\($0)} = \(rulePreview.captures[$0] ?? "")" }.joined(separator: " · "))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
            if rulePreview.actions.isEmpty {
                if rulePreview.matched {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle")
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                        Text("No actions configured for this rule.")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                    .padding(.leading, 6)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "xmark.circle")
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                        Text("Conditions didn't match — this rule's actions were skipped.")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                    .padding(.leading, 6)
                }
            } else {
                ForEach(Array(rulePreview.actions.enumerated()), id: \.offset) { _, action in
                    ActionPreviewRow(action: action)
                }
            }
        }
        .padding(.leading, 6)
    }
}

struct ConditionPreviewRow: View {
    let condition: ConditionPreview

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: condition.matched ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(condition.matched ? CaiporaTheme.accent : .red.opacity(0.85))
                Text(condition.label)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let detail = condition.detail {
                Text(localized(detail))
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .padding(.leading, 15)
            }
        }
        .padding(.leading, 6)
    }
}

struct ActionPreviewRow: View {
    let action: ActionPreview

    /// Keep conflict and warning details. For ordinary file operations the
    /// separate path row already spells out the entire rename or move.
    private var title: String {
        if let target = action.targetPath, action.status == .wouldRun {
            let simple = ["Move to \(target)", "Copy to \(target)", "Sort to \(target)",
                          "Rename to \((target as NSString).lastPathComponent)"]
            if simple.contains(action.description) { return localized(action.kind.label) }
        }
        return localized(action.description)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: action.statusIcon)
                    .font(.caption)
                    .foregroundStyle(action.statusColor)
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(Color.primary)
                Text(action.statusLabel)
                    .font(.caption.weight(.medium))
                    .fixedSize()
                    .foregroundStyle(action.statusColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(action.statusColor.opacity(0.12)))
            }
            if let targetPath = action.targetPath {
                let showPath = [.moveToFolder, .copyToFolder, .sortIntoSubfolder, .syncToFolder].contains(action.kind)
                Text("\((action.sourcePath as NSString).lastPathComponent) → \(showPath ? targetPath : (targetPath as NSString).lastPathComponent)")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .textSelection(.enabled)
            }
            if let warning = action.warning {
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }
}

extension ConditionPreview {
    var label: String {
        let text = "\(localized(kind.label)) \(localized(operator_.label)) \(value)"
        return caseInsensitive ? "\(text) (\(String(localized: "ignoring case")))" : text
    }
}

extension ActionPreview {
    var statusLabel: String {
        if warning != nil { return localized("Likely to fail") }
        switch status {
        case .wouldRun: return localized("Would run")
        case .wouldSkip: return localized("Would skip")
        case .blockedByConflict: return localized("Blocked by conflict")
        case .needsConfirmation: return localized("Needs confirmation")
        }
    }

    var statusIcon: String {
        if warning != nil { return "exclamationmark.triangle.fill" }
        switch status {
        case .wouldRun: return "arrow.turn.down.right"
        case .wouldSkip: return "minus.circle"
        case .blockedByConflict: return "exclamationmark.triangle.fill"
        case .needsConfirmation: return "questionmark.circle.fill"
        }
    }

    @MainActor var statusColor: Color {
        if warning != nil { return .orange }
        switch status {
        case .wouldRun: return CaiporaTheme.accent
        case .wouldSkip: return Color.secondary
        case .blockedByConflict: return .orange
        case .needsConfirmation: return .purple
        }
    }
}
