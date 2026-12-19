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

import Testing
@testable import CaiporaCore

/// Drag-to-reorder in the rules table: the drop index is a row of what is on
/// screen, the saved order is the folder's whole rule list.
@Suite struct RuleOrderingTests {
    private let all = ["a", "b", "c", "d"]

    @Test func droppingOnARowPutsTheRuleBeforeIt() {
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: all, dragging: "d", at: 0) == ["d", "a", "b", "c"])
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: all, dragging: "d", at: 2) == ["a", "b", "d", "c"])
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: all, dragging: "a", at: 3) == ["b", "c", "a", "d"])
    }

    @Test func droppingBelowTheLastRowPutsTheRuleLast() {
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: all, dragging: "b", at: 4) == ["a", "c", "d", "b"])
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: all, dragging: "d", at: 4) == nil)
    }

    @Test func droppingWhereTheRuleAlreadyIsChangesNothing() {
        // On itself, or just below itself: same slot either way.
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: all, dragging: "b", at: 1) == nil)
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: all, dragging: "b", at: 2) == nil)
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: all, dragging: "a", at: 0) == nil)
    }

    @Test func droppingOutsideTheListOrAnUnknownRuleChangesNothing() {
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: all, dragging: "b", at: 5) == nil)
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: all, dragging: "b", at: -1) == nil)
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: all, dragging: "zz", at: 0) == nil)
    }

    @Test func withASearchFilterTheRuleLandsRelativeToTheVisibleRows() {
        // "b" and "d" on screen; dropping d before b means before b in the folder too.
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: ["b", "d"], dragging: "d", at: 0) == ["a", "d", "b", "c"])
        // Below the last visible row means right after it — not after every hidden rule.
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: ["a", "c"], dragging: "a", at: 2) == ["b", "c", "a", "d"])
        // One hidden rule between the two visible ones: before "d" is still before "d".
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: ["a", "d"], dragging: "a", at: 1) == ["b", "c", "a", "d"])
        // A single visible rule can't go anywhere.
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: ["c"], dragging: "c", at: 0) == nil)
        #expect(RuleOrdering.idsAfterDrop(all: all, visible: ["c"], dragging: "c", at: 1) == nil)
    }
}
