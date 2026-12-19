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

/// The rules of the selected folder as a native table, in execution order.
/// Selection is multiple (⌘/⇧), double-click or Return edits, and the
/// context menu carries every per-rule action. Order changes by dragging a
/// row (the row is the drag source, the list the drop target) or with
/// Move Up / Move Down for a single step.
struct RuleTableView: View {
    @EnvironmentObject var model: AppModel
    /// Set headers and rules, in run order.
    let rows: [RuleTableRow]
    let orderById: [String: Int]
    let matchHints: [String: String]
    /// For Move to / Copy to in the context menu.
    let otherFolders: [WatchedFolder]
    let onEdit: (Rule) -> Void
    let onEditJSON: (Rule) -> Void
    let onReview: (Rule) -> Void
    let onExplain: (Rule) -> Void
    let onDelete: ([Rule]) -> Void
    let onDeleteSet: (RuleSetLink) -> Void

    private var rules: [Rule] { rows.compactMap(\.rule) }

    var body: some View {
        Table(of: RuleTableRow.self, selection: $model.selectedRuleIds) {
            TableColumn("On") { row in
                switch row.kind {
                case .header(let link, _):
                    Toggle("", isOn: Binding(get: { link.isActive }, set: { model.toggleRuleSetHere(link, enabled: $0) }))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .disabled(!link.set.enabled)
                        .help(link.set.enabled
                              ? (link.enabled ? "Turn this set off in this folder" : "Turn this set on in this folder")
                              : "This set is off in every folder. Turn it on in Edit Set.")
                case .rule(let rule):
                    Toggle("", isOn: Binding(get: { rule.enabled }, set: { model.toggleRule(rule, enabled: $0) }))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .help(rule.enabled ? "Disable this rule" : "Enable this rule")
                }
            }
            .width(28)

            TableColumn("#") { row in
                switch row.kind {
                case .header(let link, _):
                    let folded = model.collapsedRuleSetIds.contains(link.set.id)
                    Button {
                        if folded { model.collapsedRuleSetIds.remove(link.set.id) } else { model.collapsedRuleSetIds.insert(link.set.id) }
                    } label: {
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(folded ? 0 : 90))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(folded ? "Show the rules in this set" : "Hide the rules in this set")
                case .rule(let rule):
                    Text("\(orderById[rule.id] ?? 0)")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .width(28)
            .alignment(.leading)

            TableColumn("Name") { row in
                switch row.kind {
                case .header(let link, _):
                    HStack(spacing: 5) {
                        Image(systemName: "square.stack.3d.up")
                            .foregroundStyle(CaiporaTheme.accent)
                        Text(link.set.name)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                        if link.folderIds.count > 1 {
                            Text("\(link.folderIds.count) folders")
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                                .help("This set runs in \(link.folderIds.count) folders. Editing it changes it in all of them.")
                        }
                    }
                    .opacity(link.isActive ? 1 : 0.55)
                case .rule(let rule):
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(rule.name)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            if let linked = model.linkedFolderCounts[rule.id] {
                                Image(systemName: "link")
                                    .font(.caption)
                                    .foregroundStyle(Color.secondary)
                                    .help("Shared with \(linked) other folder\(linked == 1 ? "" : "s")")
                            }
                        }
                        if let hint = matchHints[rule.id] {
                            Text(hint)
                                .font(.caption)
                                .foregroundStyle(CaiporaTheme.accent)
                                .lineLimit(1)
                        }
                    }
                    // Rules in a set sit under its header.
                    .padding(.leading, rule.ruleSetId == nil ? 0 : 18)
                    .opacity(rule.enabled && isActive(rule) ? 1 : 0.55)
                }
            }
            .width(min: 120, ideal: 180)

            TableColumn("If") { row in
                let text = row.link.map { RuleSetSummary.gate($0.set) } ?? row.rule.map { RuleSummary.conditions($0) } ?? ""
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .help(text)
            }
            .width(min: 120, ideal: 220)
            .alignment(.leading)

            TableColumn("Then") { row in
                let text: String = {
                    switch row.kind {
                    case .header(let link, let count): return RuleSetSummary.contents(ruleCount: count, stopsAfter: link.set.stopsAfter)
                    case .rule(let rule): return RuleSummary.actions(rule)
                    }
                }()
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .help(text)
            }
            .width(min: 120, ideal: 200)
            .alignment(.leading)

            TableColumn("Runs") { row in
                if let rule = row.rule {
                    let stats = model.runStats(for: rule)
                    let runs = (stats?.successCount ?? 0) + (stats?.failedCount ?? 0)
                    HStack(spacing: 4) {
                        Text(runs == 0 ? "—" : "\(runs)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Color.secondary)
                        if let failed = stats?.failedCount, failed > 0 {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help("Last 30 days: \(stats?.successCount ?? 0) successful, \(stats?.failedCount ?? 0) failed")
                }
            }
            .width(56)
            .alignment(.leading)
        } rows: {
            ForEach(rows) { row in
                TableRow(row)
                    .draggable(row.id)
            }
            .dropDestination(for: String.self) { index, ids in
                guard let id = ids.first else { return }
                model.drop(id, at: RuleTableRow.dropAnchor(at: index, in: rows))
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if ids.count == 1, let setId = ids.first.flatMap(RuleSetRowID.setId),
               let link = model.folderRuleSets.first(where: { $0.set.id == setId }) {
                setMenu(link)
            } else {
                ruleMenu(rules.filter { ids.contains($0.id) })
            }
        } primaryAction: { ids in
            guard ids.count == 1, let id = ids.first else { return }
            if let setId = RuleSetRowID.setId(id), let link = model.folderRuleSets.first(where: { $0.set.id == setId }) {
                model.editRuleSet(link)
            } else if let rule = rules.first(where: { $0.id == id }) {
                onEdit(rule)
            }
        }
        .onKeyPress(.return) {
            if let setId = model.selectedRuleSetId, let link = model.folderRuleSets.first(where: { $0.set.id == setId }) {
                model.editRuleSet(link)
                return .handled
            }
            guard let rule = model.selectedRule else { return .ignored }
            onEdit(rule)
            return .handled
        }
        .scrollContentBackground(.hidden)
    }

    private func isActive(_ rule: Rule) -> Bool {
        guard let setId = rule.ruleSetId else { return true }
        return model.folderRuleSets.first { $0.set.id == setId }?.isActive ?? true
    }

    @ViewBuilder
    private func setMenu(_ link: RuleSetLink) -> some View {
        Button("Edit Set…") { model.editRuleSet(link) }
        Button("New Rule in Set") { model.startNewRule(inSet: link.set.id) }
        Divider()
        Button("Move Up") { model.moveSelectedRule(by: -1) }
            .disabled(!model.canMoveSelection(by: -1))
        Button("Move Down") { model.moveSelectedRule(by: 1) }
            .disabled(!model.canMoveSelection(by: 1))
        Divider()
        Button(link.enabled ? "Turn Off in This Folder" : "Turn On in This Folder") {
            model.toggleRuleSetHere(link, enabled: !link.enabled)
        }
        .disabled(!link.set.enabled)
        if link.folderIds.count == 1 {
            Button("Ungroup") { model.ungroupRuleSet(link) }
                .help("The rules stay in this folder, on their own, where the set was. The gate is dropped.")
        }
        Divider()
        Button("Delete Set…", role: .destructive) { onDeleteSet(link) }
    }

    @ViewBuilder
    private func ruleMenu(_ targets: [Rule]) -> some View {
        if targets.count == 1, let rule = targets.first {
            Button("Edit…") { onEdit(rule) }
            Button("Edit as JSON…") { onEditJSON(rule) }
            if model.aiSettings.enabled {
                Button("Review with AI…") { onReview(rule) }
                Button("Explain with AI…") { onExplain(rule) }
            }
            Divider()
            Button("Move Up") { model.moveSelectedRule(by: -1) }
                .disabled(!model.canMoveSelection(by: -1))
            Button("Move Down") { model.moveSelectedRule(by: 1) }
                .disabled(!model.canMoveSelection(by: 1))
            setMembershipMenu(rule)
            Divider()
            Button("Duplicate") { model.duplicateRule(rule) }
            Button("Copy Share Link") { model.copyShareLink(for: rule) }
            if !otherFolders.isEmpty {
                Menu("Move to") {
                    ForEach(otherFolders, id: \.id) { folder in
                        Button((folder.path as NSString).lastPathComponent) {
                            model.moveRule(rule, toFolder: folder.id)
                        }
                    }
                }
                Menu("Copy to") {
                    ForEach(otherFolders, id: \.id) { folder in
                        Button((folder.path as NSString).lastPathComponent) {
                            model.duplicateRule(rule, toFolder: folder.id)
                        }
                    }
                }
            }
            Divider()
            Button(rule.enabled ? "Disable" : "Enable") {
                model.toggleRule(rule, enabled: !rule.enabled)
            }
            Divider()
            Button("Delete…", role: .destructive) { onDelete(targets) }
        } else if !targets.isEmpty {
            Button("Enable") { model.setRulesEnabled(targets, true) }
            Button("Disable") { model.setRulesEnabled(targets, false) }
            Divider()
            Button("Group in New Set…") { model.startNewRuleSet() }
            Button("Duplicate \(targets.count) Rules") { targets.forEach { model.duplicateRule($0) } }
            Button("Delete \(targets.count) Rules…", role: .destructive) { onDelete(targets) }
        }
    }

    @ViewBuilder
    private func setMembershipMenu(_ rule: Rule) -> some View {
        let sets = model.folderRuleSets.filter { $0.set.id != rule.ruleSetId }
        if !sets.isEmpty {
            Menu("Move to Set") {
                ForEach(sets) { link in
                    Button(link.set.name) { model.moveRule(rule, intoSet: link.set.id) }
                }
            }
        }
        if rule.ruleSetId != nil {
            Button("Remove from Set") { model.moveRule(rule, intoSet: nil) }
        } else {
            Button("Group in New Set…") { model.startNewRuleSet() }
        }
    }
}

struct RuleContextActions: View {
    @EnvironmentObject var model: AppModel
    let targets: [Rule]
    let otherFolders: [WatchedFolder]
    let onEdit: (Rule) -> Void
    let onEditJSON: (Rule) -> Void
    let onReview: (Rule) -> Void
    let onDelete: ([Rule]) -> Void
    var onExplain: ((Rule) -> Void)? = nil

    var body: some View {
        if targets.count == 1, let rule = targets.first {
            Button("Edit…") { onEdit(rule) }
            Button("Edit as JSON…") { onEditJSON(rule) }
            if model.aiSettings.enabled {
                Button("Review with AI…") { onReview(rule) }
                if let onExplain {
                    Button("Explain with AI…") { onExplain(rule) }
                }
            }
            Divider()
            Button("Move Up") { move(rule, by: -1) }
            Button("Move Down") { move(rule, by: 1) }
            let sets = model.folderRuleSets.filter { $0.set.id != rule.ruleSetId }
            if !sets.isEmpty {
                Menu("Move to Set") {
                    ForEach(sets) { link in
                        Button(link.set.name) { model.moveRule(rule, intoSet: link.set.id) }
                    }
                }
            }
            if rule.ruleSetId != nil {
                Button("Remove from Set") { model.moveRule(rule, intoSet: nil) }
            }
            Divider()
            Button("Duplicate") { model.duplicateRule(rule) }
            Button("Copy Share Link") { model.copyShareLink(for: rule) }
            if !otherFolders.isEmpty {
                Menu("Move to") {
                    ForEach(otherFolders, id: \.id) { folder in
                        Button((folder.path as NSString).lastPathComponent) {
                            model.moveRule(rule, toFolder: folder.id)
                        }
                    }
                }
                Menu("Copy to") {
                    ForEach(otherFolders, id: \.id) { folder in
                        Button((folder.path as NSString).lastPathComponent) {
                            model.duplicateRule(rule, toFolder: folder.id)
                        }
                    }
                }
            }
            Divider()
            Button(rule.enabled ? "Disable" : "Enable") { model.toggleRule(rule, enabled: !rule.enabled) }
            Divider()
            Button("Delete…", role: .destructive) { onDelete(targets) }
        } else if !targets.isEmpty {
            Button("Enable") { model.setRulesEnabled(targets, true) }
            Button("Disable") { model.setRulesEnabled(targets, false) }
            Divider()
            Button("Group in New Set…") {
                model.selectedRuleIds = Set(targets.map(\.id))
                model.startNewRuleSet()
            }
            Button("Duplicate \(targets.count) Rules") { targets.forEach { model.duplicateRule($0) } }
            Button("Delete \(targets.count) Rules…", role: .destructive) { onDelete(targets) }
        }
    }

    private func move(_ rule: Rule, by step: Int) {
        model.selectedRuleIds = [rule.id]
        model.moveSelectedRule(by: step)
    }
}

/// Right-hand inspector: what the selected rule does and how it has been
/// doing, with the common actions on it. Without a single selection it says so.
struct RuleInspector: View {
    @EnvironmentObject var model: AppModel
    let rules: [Rule]
    let onEdit: (Rule) -> Void
    let onEditJSON: (Rule) -> Void

    /// Read from the model rather than passed in, so the inspector follows
    /// every selection change, including ⌘-clicks that add to it.
    private var selectedRules: [Rule] {
        rules.filter { model.selectedRuleIds.contains($0.id) }
    }

    var body: some View {
        if selectedRules.count == 1, let rule = selectedRules.first {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(rule.name)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .textSelection(.enabled)
                        Spacer()
                        Toggle("", isOn: Binding(get: { rule.enabled }, set: { model.toggleRule(rule, enabled: $0) }))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                            .help(rule.enabled ? "Disable this rule" : "Enable this rule")
                    }

                    RuleDetails(rule: rule)

                    Divider().overlay(CaiporaTheme.divider)

                    VStack(alignment: .leading, spacing: 8) {
                        infoRow("arrow.down.to.line.compact", "Scope", scopeText(rule))
                        infoRow("clock", "Last matched", lastMatchedText(rule))
                        infoRow("chart.bar", "Last 30 days", statsText(rule))
                    }

                    HStack(spacing: 8) {
                        Button {
                            onEdit(rule)
                        } label: {
                            Label("Edit", systemImage: "pencil").onAccent()
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            model.copyShareLink(for: rule)
                        } label: {
                            Label("Share Link", systemImage: "link")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            onEditJSON(rule)
                        } label: {
                            Label("Edit as JSON…", systemImage: "curlybraces").labelStyle(.iconOnly)
                        }
                        .buttonStyle(.bordered)
                        .help("Edit as JSON…")
                    }
                }
                .padding(14)
            }
            .scrollIndicators(.never)
        } else if selectedRules.count > 1 {
            ContentUnavailableView {
                Label("\(selectedRules.count) rules selected", systemImage: "checklist")
            } description: {
                Text("Use the Actions menu in the toolbar, or right-click the rules, to change them together.")
            }
        } else {
            ContentUnavailableView {
                Label("No rule selected", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("Select a rule to see what it does.")
            }
        }
    }

    private func infoRow(_ icon: String, _ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
                .frame(width: 14)
            Text(label)
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
                .frame(width: 84, alignment: .leading)
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.primary)
                .textSelection(.enabled)
        }
    }

    private func scopeText(_ rule: Rule) -> String {
        switch rule.recursionDepth {
        case nil: return String(localized: "This folder and all subfolders")
        case 0?: return String(localized: "This folder only")
        case let depth?: return String(localized: "\(depth) level\(depth == 1 ? "" : "s") of subfolders")
        }
    }

    private func lastMatchedText(_ rule: Rule) -> String {
        guard let date = model.db.withLock({ db in try? db.getRuleLastMatchedAt(ruleId: rule.id) }) else {
            return String(localized: "Never")
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func statsText(_ rule: Rule) -> String {
        guard let stats = model.runStats(for: rule), stats.successCount + stats.failedCount > 0 else {
            return String(localized: "No runs")
        }
        return stats.failedCount == 0
            ? String(localized: "\(stats.successCount) successful")
            : String(localized: "\(stats.successCount) successful, \(stats.failedCount) failed")
    }
}

/// One-line summaries of a rule's conditions and actions, for the table.
enum RuleSummary {
    static func conditions(_ rule: Rule) -> String {
        let terms = RuleSearch.searchableTerms(of: rule).filter { $0.field == .condition }.map(\.text)
        guard !terms.isEmpty else { return String(localized: "Every file") }
        let joiner: String
        switch rule.conditionGroups.count == 1 ? rule.conditionGroups[0].match : rule.conditionMatch {
        case .any: joiner = String(localized: " or ")
        default: joiner = String(localized: " and ")
        }
        let text = terms.joined(separator: joiner)
        return rule.conditionMatch == .none ? String(localized: "None of: \(text)") : text
    }

    static func actions(_ rule: Rule) -> String {
        let kinds = rule.actions.sorted { $0.position < $1.position }.map(\.kind.label)
        return kinds.isEmpty ? String(localized: "Nothing") : kinds.joined(separator: " → ")
    }
}
