// Caipora - A native macOS file-automation app
// Copyright (C) 2026  Edgard Mello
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

/// A set's header row shares the table's selection with rules, so its id
/// gets a prefix no rule id (a UUID) can have.
enum RuleSetRowID {
    static let prefix = "set:"

    static func make(_ setId: String) -> String { prefix + setId }

    static func setId(_ rowId: String) -> String? {
        rowId.hasPrefix(prefix) ? String(rowId.dropFirst(prefix.count)) : nil
    }
}

/// One row of the rule table: a set's header or a rule.
struct RuleTableRow: Identifiable {
    enum Kind {
        case header(RuleSetLink, ruleCount: Int)
        case rule(Rule)
    }

    let kind: Kind

    var id: String {
        switch kind {
        case .header(let link, _): return RuleSetRowID.make(link.set.id)
        case .rule(let rule): return rule.id
        }
    }

    var rule: Rule? {
        if case .rule(let rule) = kind { return rule }
        return nil
    }

    var link: RuleSetLink? {
        if case .header(let link, _) = kind { return link }
        return nil
    }

    /// The rows for a folder's list: each set's header with its rules under
    /// it (unless folded). With a filter, only rules it shows, and only the
    /// sets that still have one.
    static func rows(layout: [FolderLayoutItem], visibleRuleIds: Set<String>?, collapsed: Set<String>) -> [RuleTableRow] {
        layout.flatMap { item -> [RuleTableRow] in
            switch item {
            case .rule(let rule):
                guard visibleRuleIds?.contains(rule.id) ?? true else { return [] }
                return [RuleTableRow(kind: .rule(rule))]
            case .set(let link, let rules):
                let shown = rules.filter { visibleRuleIds?.contains($0.id) ?? true }
                if visibleRuleIds != nil, shown.isEmpty { return [] }
                let header = RuleTableRow(kind: .header(link, ruleCount: rules.count))
                // A filter shows its finds even in a folded set.
                guard visibleRuleIds != nil || !collapsed.contains(link.set.id) else { return [header] }
                return [header] + shown.map { RuleTableRow(kind: .rule($0)) }
            }
        }
    }

    /// Where a row dropped at `index` of `rows` lands.
    static func dropAnchor(at index: Int, in rows: [RuleTableRow]) -> FolderLayout.DropAnchor {
        guard rows.indices.contains(index) else { return .end }
        switch rows[index].kind {
        case .header(let link, _):
            return .beforeEntry(link.set.id)
        case .rule(let rule):
            if let setId = rule.ruleSetId { return .beforeMember(setId: setId, ruleId: rule.id) }
            return .beforeEntry(rule.id)
        }
    }
}

enum RuleSetSummary {
    static func gate(_ set: RuleSet) -> String {
        guard set.hasGate else { return String(localized: "Every file enters") }
        let probe = Rule(folderId: "", name: "", conditionGroups: [set.gate])
        let terms = RuleSummary.conditions(probe)
        return set.gate.match == .none
            ? String(localized: "Enters if none of: \(terms)")
            : String(localized: "Enters if \(terms)")
    }

    static func contents(ruleCount: Int, stopsAfter: Bool) -> String {
        let rules = String(localized: "\(ruleCount) rule\(ruleCount == 1 ? "" : "s")")
        return stopsAfter ? rules + " · " + String(localized: "stops after") : rules
    }
}

/// Opens the set editor.
struct RuleSetEditorRequest: Identifiable {
    let id = UUID()
    var `set`: RuleSet
    var isNew: Bool
    var folderIds: Set<String>
    /// Rules that go into a new set.
    var moving: [Rule]
}

/// Name, gate, what happens after the set, and the folders it is in.
struct RuleSetEditorView: View {
    @EnvironmentObject private var model: AppModel
    @State private var `set`: RuleSet
    @State private var folderIds: Set<String>
    @State private var saveFailure: String?
    private let request: RuleSetEditorRequest
    let onClose: () -> Void

    init(request: RuleSetEditorRequest, onClose: @escaping () -> Void) {
        self.request = request
        self.onClose = onClose
        _set = State(initialValue: request.set)
        _folderIds = State(initialValue: request.folderIds)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(request.isNew ? "New Rule Set" : "Edit Rule Set")
                    .font(.title2.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 6)

            Form {
                Section {
                    TextField("Name", text: $set.name)
                    Toggle("On", isOn: $set.enabled)
                        .help("Turns the set off in every folder it's in. To turn it off in one folder only, use the checkbox in that folder's list.")
                    if request.isNew, !request.moving.isEmpty {
                        Text("The \(request.moving.count) selected rule\(request.moving.count == 1 ? "" : "s") will go into this set.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    if set.gate.conditions.isEmpty {
                        Text("No gate: every file reaches the rules of this set.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        ConditionGroupRows(group: $set.gate)
                    }
                    HStack {
                        Text("Add condition")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            set.gate.conditions.append(Condition(ruleId: set.id, kind: .name, operator: .contains, value: ""))
                        } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(.bordered)
                        .help("Add a gate condition")
                    }
                } header: {
                    HStack {
                        Text("Gate")
                        Spacer()
                        Picker("Gate", selection: $set.gate.match) {
                            Text("All").tag(ConditionMatch.all)
                            Text("Any").tag(ConditionMatch.any)
                            Text("None").tag(ConditionMatch.none)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                        .disabled(set.gate.conditions.count < 2 && set.gate.match != .none)
                    }
                } footer: {
                    Text("Only files that pass the gate reach the rules below it, so those rules don't have to repeat these conditions.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Toggle("Stop after this set", isOn: $set.stopsAfter)
                } footer: {
                    Text(localized(set.stopsAfter
                         ? "A file that passes the gate is only handled by this set: rules after it in the folder don't see it."
                         : "Rules after the set still see files that passed the gate, unless a rule in the set moved them away."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    ForEach(model.folders, id: \.id) { folder in
                        Toggle(isOn: folderBinding(folder.id)) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text((folder.path as NSString).lastPathComponent)
                                Text(folder.path)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                } header: {
                    Text("Folders")
                } footer: {
                    Text("The same rules run in every folder checked here. Editing the set changes it in all of them.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let saveFailure {
                    Section {
                        Label(saveFailure, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onClose)
                    .keyboardShortcut(.cancelAction)
                Button(request.isNew ? "Create Set" : "Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(set.name.trimmingCharacters(in: .whitespaces).isEmpty || folderIds.isEmpty)
            }
            .padding(16)
        }
        .frame(width: 600, height: 620)
    }

    private func folderBinding(_ folderId: String) -> Binding<Bool> {
        Binding(
            get: { folderIds.contains(folderId) },
            set: { on in
                if on { folderIds.insert(folderId) } else { folderIds.remove(folderId) }
            }
        )
    }

    private func save() {
        var saved = set
        saved.name = saved.name.trimmingCharacters(in: .whitespaces)
        if request.isNew {
            model.createRuleSet(saved, moving: request.moving, folderIds: folderIds)
            onClose()
            return
        }
        do {
            try model.saveRuleSet(saved, folderIds: folderIds)
            onClose()
        } catch {
            saveFailure = error.localizedDescription
        }
    }
}
