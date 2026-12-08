import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import NoteCore

/// Stage 3j: merged cells and cell ranges (TM, TL, TE-1..TE-4).
@Suite("NoteTable merges")
@MainActor
struct NoteTableMergeTests {

    private static func cell(_ row: Int, _ column: Int) -> NoteTableCell {
        NoteTableCell(row: row, column: column)
    }

    private static func range(_ r0: Int, _ c0: Int, _ r1: Int, _ c1: Int) -> NoteTableCellRange {
        NoteTableCellRange(cell(r0, c0), cell(r1, c1))
    }

    /// A body-only table filled with "r<row>c<column>".
    private static func filled(rows: Int, columns: Int, header: Int = 0) -> NoteTableContent {
        var table = NoteTableContent(rows: rows, columns: columns, columnWidth: 80, rowHeight: 24, headerRowCount: header)
        for row in 0..<rows {
            for column in 0..<columns { table[row, column] = "r\(row)c\(column)" }
        }
        return table
    }

    private static func layout(_ table: NoteTableContent, fitting size: CGSize? = nil) -> NoteTableLayout {
        NoteTableLayout(content: table, font: .system(size: 13), fitting: size, fontContext: EnvironmentValues().fontResolutionContext, scheme: .light)
    }

    // MARK: - Data (TM)

    @Test("Merging keeps every text in the anchor, empties the other cells and absorbs inner merges (TM-2)", .timeLimit(.minutes(1)))
    func mergeKeepsText() {
        var table = Self.filled(rows: 2, columns: 3)
        table[0, 1] = ""
        let result1 = table.merge(Self.range(0, 0, 0, 1))
        #expect(result1)
        let result2 = table.merge(Self.range(1, 1, 0, 0))
        #expect(result2, "any two corners")
        #expect(table.merges == [Self.range(0, 0, 1, 1)], "the inner merge was absorbed")
        #expect(table[0, 0] == "r0c0\nr1c0\nr1c1", "non-empty texts in reading order")
        #expect(table[0, 1] == "" && table[1, 0] == "" && table[1, 1] == "")
        #expect(table[0, 2] == "r0c2", "cells outside are untouched")
    }

    @Test("Invalid merges are refused without a change (TM-1)", .timeLimit(.minutes(1)))
    func refusals() {
        var table = Self.filled(rows: 3, columns: 3, header: 1)
        let result3 = table.merge(Self.range(1, 1, 2, 2))
        #expect(result3)
        let before = table
        let result4 = table.merge(Self.range(1, 0, 1, 1))
        #expect(!result4, "partly overlaps a merge")
        let result5 = table.merge(Self.range(2, 0, 2, 0))
        #expect(!result5, "a single cell")
        let result6 = table.merge(Self.range(2, 0, 3, 0))
        #expect(!result6, "outside the table")
        let result7 = table.merge(Self.range(0, 0, 1, 0))
        #expect(!result7, "crosses the header boundary")
        #expect(table == before)
        let result8 = table.merge(Self.range(0, 0, 0, 2))
        #expect(result8, "a merge inside the header rows")
    }

    @Test("Unmerging leaves the text in the anchor; writing a covered cell writes the anchor (TM-2, TM-3)", .timeLimit(.minutes(1)))
    func unmergeAndWrite() {
        var table = Self.filled(rows: 2, columns: 2)
        table.merge(Self.range(0, 0, 0, 1))
        table[0, 1] = "written"
        #expect(table[0, 0] == "written" && table[0, 1] == "", "TM-3")
        #expect(table.mergedRange(containing: Self.cell(0, 1)) == Self.range(0, 0, 0, 1))
        let result9 = table.unmerge(containing: Self.cell(0, 1))
        #expect(result9)
        #expect(table.merges.isEmpty && table[0, 0] == "written")
        let result10 = table.unmerge(containing: Self.cell(0, 1))
        #expect(!result10, "nothing left to unmerge")
    }

    @Test("Rows and columns inserted inside a merge widen it, before it move it (TM-4)", .timeLimit(.minutes(1)))
    func insertAdjusts() {
        var table = Self.filled(rows: 4, columns: 4)
        table.merge(Self.range(1, 1, 2, 2))
        table.insertRow(at: 2)
        #expect(table.merges == [Self.range(1, 1, 3, 2)], "inside: wider")
        table.insertRow(at: 0)
        #expect(table.merges == [Self.range(2, 1, 4, 2)], "before: moved")
        table.insertRow(at: 5)
        #expect(table.merges == [Self.range(2, 1, 4, 2)], "after: unchanged")
        table.insertColumn(at: 2)
        #expect(table.merges == [Self.range(2, 1, 4, 3)])
        table.insertColumn(at: 0)
        #expect(table.merges == [Self.range(2, 2, 4, 4)])
        #expect(table[2, 2] == "r1c1\nr1c2\nr2c1\nr2c2", "the anchor's text moved with it")
    }

    @Test("Removing the anchor's row or column moves its text; a merge left with one cell goes (TM-4)", .timeLimit(.minutes(1)))
    func removeAdjusts() {
        var table = Self.filled(rows: 3, columns: 3)
        table.merge(Self.range(0, 0, 1, 1))
        let text = table[0, 0]
        table.removeRow(at: 0)
        #expect(table.merges == [Self.range(0, 0, 0, 1)])
        #expect(table[0, 0] == text, "the anchor's text moved to the new anchor")
        table.removeColumn(at: 0)
        #expect(table.merges.isEmpty, "one cell left: no merge")
        #expect(table[0, 0] == text, "the text moved again with the anchor")

        var other = Self.filled(rows: 3, columns: 3)
        other.merge(Self.range(1, 1, 2, 2))
        other.removeRow(at: 0)
        other.removeColumn(at: 0)
        #expect(other.merges == [Self.range(0, 0, 1, 1)], "before: moved")
        other.removeRow(at: 1)
        #expect(other.merges == [Self.range(0, 0, 0, 1)], "inside: narrower")
    }

    @Test("Normalization drops invalid and overlapping merges and moves covered text to the anchor (TM-5)", .timeLimit(.minutes(1)))
    func normalization() {
        var table = Self.filled(rows: 3, columns: 3, header: 1)
        table.merges = [
            Self.range(1, 0, 2, 1),   // valid
            Self.range(2, 1, 2, 2),   // overlaps the first
            Self.range(1, 2, 1, 2),   // a single cell
            Self.range(2, 2, 5, 2),   // outside
            Self.range(0, 2, 1, 2),   // crosses the header boundary
        ]
        table.normalize()
        #expect(table.merges == [Self.range(1, 0, 2, 1)])
        #expect(table[1, 0] == "r1c0\nr1c1\nr2c0\nr2c1", "text left in covered cells moved to the anchor")
        #expect(table[2, 1] == "")

        table.headerRowCount = 2
        table.normalize()
        #expect(table.merges.isEmpty, "the header now crosses the merge")
    }

    @Test("Merges are saved; older tables decode without them and unmerged tables encode as before (TM-5)", .timeLimit(.minutes(1)))
    func coding() throws {
        var table = Self.filled(rows: 2, columns: 2)
        let plain = try JSONEncoder().encode(table)
        #expect(String(decoding: plain, as: UTF8.self).contains("merges") == false)
        #expect(try JSONDecoder().decode(NoteTableContent.self, from: plain) == table)

        table.merge(Self.range(0, 0, 1, 0))
        let merged = try JSONDecoder().decode(NoteTableContent.self, from: try JSONEncoder().encode(table))
        #expect(merged == table && merged.merges == [Self.range(0, 0, 1, 0)])

        let reversed = #"{"firstRow":1,"firstColumn":1,"lastRow":0,"lastColumn":0}"#
        #expect(try JSONDecoder().decode(NoteTableCellRange.self, from: Data(reversed.utf8)) == Self.range(0, 0, 1, 1))
    }

    // MARK: - Layout and drawing (TL)

    @Test("A merged cell spans its rows and columns; points in covered cells are its anchor (TL-1, TL-4)", .timeLimit(.minutes(1)))
    func mergedGeometry() {
        // Empty cells: every row is one line tall, 24 points.
        var table = NoteTableContent(rows: 3, columns: 3, columnWidth: 80, rowHeight: 24, headerRowCount: 0)
        table.merge(Self.range(1, 1, 2, 2))
        let layout = Self.layout(table)
        let merged = CGRect(x: 80, y: 24, width: 160, height: 48)
        #expect(layout.cellRect(Self.cell(2, 2)) == merged && layout.cellRect(Self.cell(1, 1)) == merged)
        #expect(layout.cell(at: CGPoint(x: 230, y: 70)) == Self.cell(1, 1))
        #expect(layout.gridCell(at: CGPoint(x: 230, y: 70)) == Self.cell(2, 2))
        #expect(layout.cell(at: CGPoint(x: 10, y: 70)) == Self.cell(2, 0), "outside the merge")
    }

    @Test("A merged cell's text wraps to the merged width (TL-1)", .timeLimit(.minutes(1)))
    func wrapsToMergedWidth() {
        var table = NoteTableContent(rows: 1, columns: 2, columnWidth: 60, rowHeight: 10, headerRowCount: 0)
        table[0, 0] = "a fairly long line of words"
        let narrow = Self.layout(table).rowHeights[0]
        table.merge(Self.range(0, 0, 0, 1))
        let wide = Self.layout(table).rowHeights[0]
        #expect(wide < narrow, "fewer lines at twice the width")
    }

    @Test("A merge over several rows grows its last row to fit, also when fitted to a size (TL-2)", .timeLimit(.minutes(1)))
    func spanGrowsLastRow() {
        var table = NoteTableContent(rows: 3, columns: 2, columnWidth: 80, rowHeight: 20, headerRowCount: 0)
        let line = Self.layout(table).rowHeights[0]
        table[0, 0] = "1\n2\n3\n4\n5\n6"
        let single = Self.layout(table).rowHeights[0]
        let merged = table.merge(Self.range(0, 0, 1, 0))
        #expect(merged)
        let layout = Self.layout(table)
        #expect(layout.rowHeights[0] == line, "the first row keeps its one-line height")
        #expect(abs(layout.rowHeights[0] + layout.rowHeights[1] - single) <= 1, "the span is as tall as the text needs")
        #expect(layout.rowHeights[2] == line)
        let squeezed = Self.layout(table, fitting: CGSize(width: 160, height: 30))
        #expect(squeezed.rowHeights[0] + squeezed.rowHeights[1] >= single - 1, "still fits after fitting")
    }

    @Test("No grid line is drawn inside a merged cell (TL-3)", .timeLimit(.minutes(1)))
    func gridSkipsMerges() {
        func lines(_ table: NoteTableContent) -> Set<String> {
            Set(Self.layout(table).gridSegments.map { "\($0.start.x),\($0.start.y)-\($0.end.x),\($0.end.y)" })
        }
        // Empty cells: rows of 24 points, columns of 80.
        var table = NoteTableContent(rows: 2, columns: 2, columnWidth: 80, rowHeight: 24, headerRowCount: 0)
        #expect(lines(table) == ["0.0,24.0-160.0,24.0", "80.0,0.0-80.0,48.0"])
        table.merge(Self.range(0, 0, 0, 1))
        #expect(lines(table) == ["0.0,24.0-160.0,24.0", "80.0,24.0-80.0,48.0"], "the column line stops at the merge")
        table.unmerge(containing: Self.cell(0, 0))
        table.merge(Self.range(0, 0, 1, 1))
        #expect(lines(table).isEmpty)
    }

    // MARK: - Editing (TE)

    @Test("Tab, Shift-Tab and Return skip covered cells (TE-2)", .timeLimit(.minutes(1)))
    func navigation() {
        var table = Self.filled(rows: 3, columns: 3)
        table.merge(Self.range(0, 1, 1, 2))
        let layout = Self.layout(table)
        #expect(layout.next(after: Self.cell(0, 0)) == Self.cell(0, 1))
        #expect(layout.next(after: Self.cell(0, 1)) == Self.cell(1, 0), "past the covered cells")
        #expect(layout.next(after: Self.cell(1, 2)) == Self.cell(1, 0), "from a covered cell: after its anchor")
        #expect(layout.previous(before: Self.cell(1, 0)) == Self.cell(0, 1))
        #expect(layout.previous(before: Self.cell(0, 0)) == Self.cell(2, 2), "wraps")
        #expect(layout.below(Self.cell(0, 1)) == Self.cell(2, 1), "under the merge's last row")
        #expect(layout.below(Self.cell(0, 0)) == Self.cell(1, 0))

        var whole = Self.filled(rows: 2, columns: 2)
        whole.merge(Self.range(0, 0, 1, 1))
        let one = Self.layout(whole)
        #expect(one.next(after: Self.cell(1, 1)) == Self.cell(0, 0) && one.below(Self.cell(0, 0)) == Self.cell(0, 0))
    }

    @Test("A selection grows to whole merges (TE-3)", .timeLimit(.minutes(1)))
    func selectionGrows() {
        var table = Self.filled(rows: 4, columns: 4)
        table.merge(Self.range(1, 1, 2, 2))
        table.merge(Self.range(2, 3, 3, 3))
        let layout = Self.layout(table)
        #expect(layout.expanded(Self.range(0, 0, 1, 1)) == Self.range(0, 0, 2, 2))
        #expect(layout.expanded(Self.range(1, 2, 2, 3)) == Self.range(1, 1, 3, 3), "grows through chained merges")
        #expect(layout.expanded(Self.range(3, 0, 3, 0)) == Self.range(3, 0, 3, 0))

        // A merge listed first that the selection reaches only after growing through a
        // later one: the growth repeats until nothing crosses the border.
        var chained = Self.filled(rows: 3, columns: 3)
        let below = chained.merge(Self.range(1, 0, 2, 0))
        let right = chained.merge(Self.range(0, 1, 1, 2))
        #expect(below && right)
        #expect(Self.layout(chained).expanded(Self.range(0, 0, 0, 1)) == Self.range(0, 0, 2, 2))
    }

    @Test("The context merges a valid selection and unmerges the focused merge (TE-1, TE-4)", .timeLimit(.minutes(1)))
    func contextActions() {
        var table = Self.filled(rows: 3, columns: 2, header: 1)
        table.merge(Self.range(1, 0, 1, 1))
        let layout = Self.layout(table)
        var changes: [NoteTableEditingContext.Structure] = []
        var focused: [NoteTableCell] = []
        func context(focus: NoteTableCell, selection: NoteTableCellRange) -> NoteTableEditingContext {
            NoteTableEditingContext(
                layout: layout, focused: focus, selection: selection, selectionKind: .range, isEditingText: false,
                table: AnyView(EmptyView()), editor: AnyView(EmptyView()), pressCount: { 1 },
                focusHandler: { focused.append($0) }, columnHandler: { _, _ in }, rowHandler: { _, _ in }, endHandler: {},
                structureHandler: { changes.append($0) }, selectionHandler: { _ in }, textHandler: { _ in }
            )
        }
        #expect(!context(focus: Self.cell(2, 0), selection: Self.range(2, 0, 2, 0)).canMergeSelection, "one cell")
        #expect(!context(focus: Self.cell(1, 0), selection: Self.range(1, 0, 1, 1)).canMergeSelection, "already that merge")
        #expect(!context(focus: Self.cell(0, 0), selection: Self.range(0, 0, 1, 1)).canMergeSelection, "crosses the header")
        let body = context(focus: Self.cell(1, 0), selection: Self.range(1, 0, 2, 1))
        #expect(body.canMergeSelection)
        body.mergeSelection()
        #expect(changes.count == 1)
        if case .merge(let range) = changes.first { #expect(range == Self.range(1, 0, 2, 1)) } else { Issue.record("no merge") }

        let merged = context(focus: Self.cell(1, 0), selection: Self.range(1, 0, 1, 1))
        #expect(merged.canUnmerge && !context(focus: Self.cell(2, 0), selection: Self.range(2, 0, 2, 0)).canUnmerge)
        merged.unmerge()
        if case .unmerge(let cell) = changes.last { #expect(cell == Self.cell(1, 0)) } else { Issue.record("no unmerge") }

        merged.focus(Self.cell(1, 1))
        #expect(focused.last == Self.cell(1, 0), "a covered cell focuses its anchor (TE-1)")
    }
}
