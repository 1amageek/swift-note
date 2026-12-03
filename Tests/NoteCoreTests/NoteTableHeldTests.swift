import Foundation
import SwiftUI
import Testing
@testable import NoteCore

/// Stage 3k TS: contents held by a table's cells.
@Suite("Held contents in tables")
@MainActor
struct NoteTableHeldTests {

    private func table(rows: Int = 3, columns: Int = 3) -> NoteTableContent {
        NoteTableContent(rows: rows, columns: columns, columnWidth: 100, rowHeight: 28)
    }

    private func layout(_ content: NoteTableContent, fitting size: CGSize? = nil) -> NoteTableLayout {
        NoteTableLayout(content: content, font: .system(size: 13), fitting: size, fontContext: EnvironmentValues().fontResolutionContext, scheme: .light)
    }

    private func cell(_ row: Int, _ column: Int) -> NoteTableCell { NoteTableCell(row: row, column: column) }

    @Test("A cell holds one name, a name is held once, and text, bad cells and bad ratios are refused (TS-1, TS-2)")
    func holding() {
        var content = table()
        content[0, 0] = "text"
        let ok24 = content.hold("a", at: cell(1, 1), aspectRatio: 2)
        #expect(ok24)
        for refused in [cell(1, 1), cell(0, 0), cell(3, 0), cell(0, -1)] {
            let ok27 = !content.hold("b", at: refused, aspectRatio: 2)
            #expect(ok27)
        }
        let ok30 = !content.hold("a", at: cell(2, 2), aspectRatio: 2)
        #expect(ok30)
        for ratio in [0, -1, CGFloat.nan, .infinity] {
            let held = content.hold("b", at: cell(2, 2), aspectRatio: ratio)
            #expect(!held)
        }
        #expect(content.held.map(\.name) == ["a"])
        content[1, 1] = "typed"
        #expect(content[1, 1].isEmpty && content.heldContent(at: cell(1, 1))?.name == "a")
        let ok36 = content.setAspectRatio(1.5, of: "a") && content.held[0].aspectRatio == 1.5
        #expect(ok36)
        let ok38 = !content.setAspectRatio(0, of: "a") && !content.setAspectRatio(1, of: "b")
        #expect(ok38)
        let ok40 = content.release("a") == cell(1, 1) && content.release("a") == nil
        #expect(ok40)
        content[1, 1] = "typed"
        #expect(content[1, 1] == "typed")
    }

    @Test("Held names move with their cells; a removed cell releases its name, a surviving anchor keeps it (TS-3)")
    func shape() {
        var content = table()
        content.hold("a", at: cell(0, 0), aspectRatio: 1)
        content.hold("b", at: cell(2, 2), aspectRatio: 1)
        content.insertRow(at: 1)
        content.insertColumn(at: 0)
        #expect(content.cell(holding: "a") == cell(0, 1) && content.cell(holding: "b") == cell(3, 3))
        content.removeRow(at: 1)
        content.removeColumn(at: 0)
        #expect(content.cell(holding: "a") == cell(0, 0) && content.cell(holding: "b") == cell(2, 2))
        content.removeRow(at: 2)
        #expect(content.cell(holding: "b") == nil && content.cell(holding: "a") == cell(0, 0))
        content.removeColumn(at: 0)
        #expect(content.held.isEmpty)

        var merged = table()
        let ok63 = merged.merge(NoteTableCellRange(cell(1, 0), cell(2, 1)))
        #expect(ok63)
        let ok65 = merged.hold("m", at: cell(2, 1), aspectRatio: 1)
        #expect(ok65, "a covered cell means its anchor")
        #expect(merged.cell(holding: "m") == cell(1, 0))
        merged.removeRow(at: 1)
        #expect(merged.cell(holding: "m") == cell(1, 0))
        merged.removeColumn(at: 0)
        #expect(merged.cell(holding: "m") == nil || merged.cell(holding: "m") == cell(1, 0))
    }

    @Test("A merge takes one held name and then no text; unmerging leaves it in the anchor (TS-4)")
    func merging() {
        var content = table()
        content.hold("a", at: cell(1, 1), aspectRatio: 1)
        let range = NoteTableCellRange(cell(1, 0), cell(2, 1))
        content[2, 0] = "text"
        let ok80 = !content.merge(range)
        #expect(ok80)
        content[2, 0] = ""
        content.hold("b", at: cell(2, 0), aspectRatio: 1)
        let ok84 = !content.merge(range)
        #expect(ok84)
        content.release("b")
        let ok87 = content.merge(range) && content.cell(holding: "a") == cell(1, 0)
        #expect(ok87)
        let ok89 = content.unmerge(containing: cell(2, 1)) && content.cell(holding: "a") == cell(1, 0)
        #expect(ok89)
    }

    @Test("A holding cell is as high as its ratio at the column's width, with the padding, also merged and fitted (TS-5)")
    func heights() {
        var content = table()
        content.hold("a", at: cell(1, 0), aspectRatio: 2)
        // The content fills the cell: 100 wide, 50 high.
        #expect(layout(content).rowHeights == [28, 50, 28])
        #expect(layout(content).heldRect(cell(1, 0)) == CGRect(x: 0, y: 28, width: 100, height: 50))
        content.columnWidths[0] = 200
        #expect(layout(content).rowHeights[1] == 100)
        let padded = NoteTableLayout(
            content: content, font: .system(size: 13), style: NoteTableStyle(heldContentPadding: CGSize(width: 10, height: 5)),
            fontContext: EnvironmentValues().fontResolutionContext, scheme: .light
        )
        #expect(padded.rowHeights[1] == 100 && padded.heldRect(cell(1, 0)) == CGRect(x: 10, y: 33, width: 180, height: 90))
        var spanning = table()
        spanning.merge(NoteTableCellRange(cell(1, 0), cell(2, 0)))
        spanning.hold("a", at: cell(1, 0), aspectRatio: 0.5)
        #expect(layout(spanning).rowHeights == [28, 28, 172])
        let geometry = content.geometry(font: .system(size: 13))
        #expect(geometry.rowHeights == layout(content).rowHeights)
        #expect(geometry.contentRect(cell(1, 0)) == CGRect(x: 0, y: 28, width: 200, height: 100))
        #expect(geometry.cell(at: CGPoint(x: 10, y: 40)) == cell(1, 0) && geometry.cell(at: CGPoint(x: -1, y: 0)) == nil)
    }

    @Test("Text is never lost to a held name; invalid names are dropped; old data and tables that hold nothing code as before (TS-6)")
    func coding() throws {
        var content = table()
        let plain = try JSONEncoder().encode(content)
        #expect(!String(decoding: plain, as: UTF8.self).contains("held"))
        #expect(try JSONDecoder().decode(NoteTableContent.self, from: plain) == content)
        content.hold("a", at: cell(1, 1), aspectRatio: 1.5)
        #expect(try JSONDecoder().decode(NoteTableContent.self, from: JSONEncoder().encode(content)) == content)
        let json = """
        {"columnWidths":[100,100],"minimumRowHeights":[28,28],"cells":[["text",""],["",""]],"headerRowCount":0,"held":[
        {"name":"onText","row":0,"column":0,"aspectRatio":1},{"name":"ok","row":0,"column":1,"aspectRatio":1},
        {"name":"same cell","row":0,"column":1,"aspectRatio":1},{"name":"ok","row":1,"column":0,"aspectRatio":1},
        {"name":"outside","row":9,"column":0,"aspectRatio":1},{"name":"ratio","row":1,"column":1,"aspectRatio":0}]}
        """
        let opened = try JSONDecoder().decode(NoteTableContent.self, from: Data(json.utf8))
        #expect(opened.held.map(\.name) == ["ok"] && opened[0, 0] == "text")
    }

    @Test("Slots: one per holding cell; with acceptsContents one per vacant cell; none otherwise (TS-7)")
    func slots() {
        var content = table(rows: 2, columns: 2)
        #expect(layout(content).slots(acceptsContents: false).isEmpty)
        content[0, 0] = "text"
        content.hold("a", at: cell(0, 1), aspectRatio: 1)
        #expect(layout(content).slots(acceptsContents: false).map(\.holds) == ["a"])
        let all = layout(content).slots(acceptsContents: true)
        #expect(all.filter(\.accepts).map(\.name) == ["cell-1-0", "cell-1-1"])
        #expect(NoteTable.cell(ofSlot: "cell-1-0") == cell(1, 0))
        for bad in ["cell-1", "cell-x-0", "row-1-0"] { #expect(NoteTable.cell(ofSlot: bad) == nil) }
        // A column without slots changes only the size, which is declared too.
        var wider = content
        wider.columnWidths[1] = 100
        #expect(layout(wider).slotDeclaration(acceptsContents: false) == layout(content).slotDeclaration(acceptsContents: false))
        wider.insertColumn(at: 2, width: 40)
        #expect(layout(wider).slotDeclaration(acceptsContents: false) != layout(content).slotDeclaration(acceptsContents: false))
    }

    @Test("The focus skips holding cells (TS-8)")
    func focus() {
        var content = table(rows: 3, columns: 2)
        content.hold("a", at: cell(0, 1), aspectRatio: 1)
        content.hold("b", at: cell(1, 0), aspectRatio: 1)
        let layout = layout(content)
        #expect(layout.next(after: cell(0, 0)) == cell(1, 1))
        #expect(layout.previous(before: cell(1, 1)) == cell(0, 0))
        #expect(layout.below(cell(0, 0)) == cell(2, 0))
        #expect(layout.focusable(cell(0, 1)) == cell(1, 1) && layout.focusable(cell(2, 1)) == cell(2, 1))
        var full = table(rows: 1, columns: 1)
        full.hold("a", at: cell(0, 0), aspectRatio: 1)
        #expect(self.layout(full).focusable(cell(0, 0)) == nil)
        var last = table(rows: 2, columns: 1)
        last.hold("a", at: cell(1, 0), aspectRatio: 1)
        #expect(self.layout(last).below(cell(0, 0)) == cell(0, 0))
    }
}
