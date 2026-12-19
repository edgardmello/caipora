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

import Foundation

/// Execution-order arithmetic for dragging a rule to a new row in the table.
public enum RuleOrdering {
    /// The folder's complete rule order after `dragging` is dropped at `index`
    /// of `visible` — the rows on screen, which a search may have filtered
    /// down to a subset of `all`.
    ///
    /// The rule lands *before* the visible row at `index`, or right after the
    /// last visible row when `index == visible.count`. Dropping a rule where
    /// it already is, or an index outside the list, changes nothing: nil.
    public static func idsAfterDrop(all: [String], visible: [String], dragging: String, at index: Int) -> [String]? {
        guard (0...visible.count).contains(index) else { return nil }
        guard let from = all.firstIndex(of: dragging) else { return nil }

        var ordered = all
        ordered.remove(at: from)

        let target: Int
        if index < visible.count {
            let anchor = visible[index]
            guard anchor != dragging else { return nil }
            target = ordered.firstIndex(of: anchor) ?? ordered.count
        } else {
            guard let after = visible.last, after != dragging else { return nil }
            target = (ordered.firstIndex(of: after).map { $0 + 1 }) ?? ordered.count
        }
        guard target != from else { return nil }

        ordered.insert(dragging, at: target)
        return ordered
    }
}
