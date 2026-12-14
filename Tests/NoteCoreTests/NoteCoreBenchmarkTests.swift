#if os(macOS)
import AppKit
import NoteCore
import Observation
import SwiftUI
import Testing

/// The NoteCore hot paths (`Sources/NoteCore/SPEC.md` P1, P4, P6, typing, tables) through
/// the real macOS input path: synthesized scroll-wheel events delivered to a visible
/// window, one synchronous layout and display pass after each mutation. Runs only with
/// `NOTE_BENCHMARK=1 env -u TOOLCHAINS swift test -c release --filter NoteCoreBenchmark`
/// (add a test name, for example `NoteCoreBenchmark/connectors`, for one scenario);
/// numbers from a debug build are not representative. Results are printed.
extension WindowHostedTests {
    @Suite(
        "NoteCoreBenchmark",
        .enabled(if: ProcessInfo.processInfo.environment["NOTE_BENCHMARK"] == "1")
    )
    @MainActor
    struct NoteCoreBenchmarkTests {

        @Test("Load, pan and app moves at 1k / 5k / 20k contents", .timeLimit(.minutes(10)))
        func standard() async {
            for count in [1_000, 5_000, 20_000] {
                print("N = \(count)")
                await Self.run(count: count, configuration: NoteConfiguration(), panSteps: 60)
            }
        }

        @Test("20k dense contents without and with 19,900 connectors, two rounds", .timeLimit(.minutes(10)))
        func connectors() async {
            for round in 1...2 {
                for connectors in [false, true] {
                    print("round \(round), N = 20000 dense, connectors: \(connectors ? "19900" : "none")")
                    await Self.run(count: 20_000, configuration: NoteConfiguration(), panSteps: 120, connectors: connectors)
                }
            }
        }

        @Test("Pan over 2,000 tables at several admission rates", .timeLimit(.minutes(10)))
        func tables() async {
            for admissions in [16, 8, 4, 2] { await Self.runTables(count: 2_000, admissions: admissions) }
        }

        @Test("Typing into an edited text box: value array and @Observable elements", .timeLimit(.minutes(10)))
        func typing() async {
            for count in [1_000, 5_000, 20_000] {
                print("typing N = \(count)")
                for objects in [false, true] { await Self.runTyping(count: count, keystrokes: 30, objects: objects) }
            }
        }

        @Test("Long typing run at 5k contents", .timeLimit(.minutes(10)))
        func typingLong() async {
            print("typing N = 5000")
            for objects in [false, true] { await Self.runTyping(count: 5_000, keystrokes: 400, objects: objects) }
        }

        @Test("P2 drags at 20k dense contents: one card and a 20-card selection", .timeLimit(.minutes(10)))
        func drags() async {
            for layer in [false, true] {
                for (label, count) in [("1 card", 1), ("20 cards", 20)] {
                    print("NoteCoreBenchmark drags, 20k dense, \(label), \(layer ? "with a drag layer over a bar" : "no drag layer")")
                    await Self.runDrag(count: 20_000, dragged: count, layer: layer)
                }
            }
        }

        @Test("contentsPerChunk 16...256 at 20k dense contents", .timeLimit(.minutes(10)))
        func chunks() async {
            for chunk in [16, 32, 64, 128, 256] {
                print("contentsPerChunk = \(chunk), N = 20000 dense")
                await Self.run(count: 20_000, configuration: NoteConfiguration(contentsPerChunk: chunk), panSteps: 60)
            }
        }

        @Test("A long pan at 20k dense contents, for profiling", .timeLimit(.minutes(10)))
        func profileDense() async {
            print("N = 20000 dense, long pan for profiling")
            await Self.run(count: 20_000, configuration: NoteConfiguration(), panSteps: 400)
        }

        @Test("20k contents at one, half and a third of the density", .timeLimit(.minutes(10)))
        func density() async {
            for spacing in [1, 2, 3] as [CGFloat] {
                print("N = 20000, spacing x\(spacing)")
                await Self.run(count: 20_000, configuration: NoteConfiguration(), panSteps: 60, spacing: spacing)
            }
        }

        @Test("Residency band margins at 20k contents", .timeLimit(.minutes(10)))
        func margins() async {
            for (enter, leave) in [(0.1, 0.3), (0.25, 0.5), (0.5, 1.0), (0.5, 1.5)] as [(CGFloat, CGFloat)] {
                print("enterMargin = \(enter), leaveMargin = \(leave), N = 20000")
                await Self.run(count: 20_000, configuration: NoteConfiguration(enterMargin: enter, leaveMargin: leave), panSteps: 60)
            }
        }

        @Test("admissionsPerPass 4...32 at 20k contents", .timeLimit(.minutes(10)))
        func admissions() async {
            for admissions in [4, 8, 16, 32] {
                print("admissionsPerPass = \(admissions), N = 20000")
                await Self.run(count: 20_000, configuration: NoteConfiguration(admissionsPerPass: admissions), panSteps: 60)
            }
        }

        // MARK: - Instrumentation

        @MainActor
        enum BodyCounter {
            static var count = 0
        }

        // MARK: - App model

        struct Card: Identifiable, Hashable {
            let id: Int
            var frame: CGRect
            var title: String
        }

        struct Link: Identifiable, Hashable {
            let id: Int
            var connection: NoteConnection<Int>
        }

        @MainActor
        @Observable
        final class BoardModel {
            var cards: [Card]
            /// One connector from each card to the next one in its row (IDs after the cards').
            var links: [Link] = []
            var viewport = Viewport()

            init(count: Int, spacing: CGFloat = 1, connectors: Bool = false) {
                cards = (0..<count).map { index in
                    Card(
                        id: index,
                        frame: CGRect(x: CGFloat(index % 200) * 40 * spacing, y: CGFloat(index / 200) * 30 * spacing, width: 36, height: 26),
                        title: "#\(index)"
                    )
                }
                if connectors {
                    links = (0..<count).filter { ($0 + 1) % 200 != 0 && $0 + 1 < count }.map { index in
                        Link(id: count + index, connection: NoteConnection(source: NoteEndpoint(index), target: NoteEndpoint(index + 1)))
                    }
                }
            }
        }

        struct CardView: View {
            let card: Card
            var body: some View {
                BodyCounter.count += 1
                return Text(card.title)
                    .font(.caption2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.gray.opacity(0.3))
            }
        }

        struct BoardView: View {
            @Bindable var model: BoardModel
            let configuration: NoteConfiguration

            var body: some View {
                Note(viewport: $model.viewport) {
                    NoteContents(model.cards, frame: \.frame) { card in
                        CardView(card: card)
                    }
                    NoteConnectors(model.links, connection: \.connection) { _ in NoteConnectorStyle(route: .curved) }
                }
                .noteConfiguration(configuration)
            }
        }

        struct DragBoardView: View {
            @Bindable var model: BoardModel
            let moves: NoteMoveController<Int>
            /// A bar over the note's lower part and a drag layer above both (Stage 3s).
            let layer: Bool

            var body: some View {
                if layer {
                    ZStack(alignment: .bottom) {
                        note
                        Color.yellow.frame(height: 120)
                    }
                    .noteDragLayer()
                } else {
                    note
                }
            }

            private var note: some View {
                Note(viewport: $model.viewport) {
                    NoteContents(model.cards, frame: \.frame) { card in
                        CardView(card: card)
                    }
                }
                .noteMoveController(moves)
            }
        }

        // MARK: - Typing

        struct TextItem: Identifiable, Hashable {
            let id: Int
            var frame: CGRect
            var text: String
        }

        @MainActor
        @Observable
        final class TextBoard {
            var items: [TextItem]
            var editing: Int? = 0
            init(count: Int) {
                items = (0..<count).map { TextItem(id: $0, frame: CGRect(x: CGFloat($0 % 200) * 40, y: CGFloat($0 / 200) * 30, width: 36, height: 26), text: "#\($0)") }
            }
            func text(for id: Int) -> Binding<String> {
                Binding(get: { self.items[id].text }, set: { self.items[id].text = $0 })
            }
        }

        struct TextBoardView: View {
            @Bindable var board: TextBoard
            var body: some View {
                Note(editing: $board.editing) {
                    NoteContents(board.items, frame: \.frame) { item in
                        // Counted so `Harness.drain()` sees admissions of text contents too.
                        let _ = BodyCounter.count += 1
                        NoteTextBox(text: board.text(for: item.id), font: .caption2)
                    }
                    .editable { _ in true }
                }
            }
        }

        /// The same board with one `@Observable` object per text, so typing changes one object
        /// and not the array the note is given.
        @MainActor
        @Observable
        final class TextObject: Identifiable {
            let id: Int
            var frame: CGRect
            var text: String
            init(id: Int, frame: CGRect, text: String) {
                self.id = id
                self.frame = frame
                self.text = text
            }
        }

        @MainActor
        @Observable
        final class ObjectTextBoard {
            var items: [TextObject]
            var editing: Int? = 0
            init(count: Int) {
                items = (0..<count).map { TextObject(id: $0, frame: CGRect(x: CGFloat($0 % 200) * 40, y: CGFloat($0 / 200) * 30, width: 36, height: 26), text: "#\($0)") }
            }
        }

        struct ObjectTextBoardView: View {
            @Bindable var board: ObjectTextBoard
            var body: some View {
                Note(editing: $board.editing) {
                    NoteContents(board.items, frame: \.frame) { item in
                        // Counted so `Harness.drain()` sees admissions of text contents too.
                        let _ = BodyCounter.count += 1
                        NoteTextBox(text: Bindable(item).text, font: .caption2)
                    }
                    .editable { _ in true }
                }
            }
        }

        @MainActor
        static func runTyping(count: Int, keystrokes: Int, objects: Bool) async {
            let textLength: () -> Int
            let harness: Harness
            if objects {
                let board = ObjectTextBoard(count: count)
                harness = Harness(ObjectTextBoardView(board: board))
                textLength = { board.items[0].text.count }
            } else {
                let board = TextBoard(count: count)
                harness = Harness(TextBoardView(board: board))
                textLength = { board.items[0].text.count }
            }
            _ = await harness.drain()
            guard let editor = harness.window.firstResponder as? NSTextView else {
                Issue.record("the edited text box did not take keyboard focus")
                harness.window.close()
                return
            }
            var stats = Stats()
            let letters = Array("abcdefghijklmnopqrstuvwxyz")
            for index in 0..<keystrokes {
                let start = CACurrentMediaTime()
                editor.insertText(String(letters[index % letters.count]), replacementRange: NSRange(location: NSNotFound, length: 0))
                _ = harness.pass()
                stats.add((CACurrentMediaTime() - start) * 1_000)
            }
            print("  typing x\(keystrokes) (\(objects ? "@Observable elements" : "value array")): median \(format(stats.median)) p95 \(format(stats.p95)) max \(format(stats.max)) ms, text length \(textLength())")
            harness.window.close()
        }

        // MARK: - Tables

        struct TableItem: Identifiable, Hashable {
            let id: Int
            var frame: CGRect
            var table: NoteTableContent
        }

        @MainActor
        @Observable
        final class TableBoard {
            var items: [TableItem]
            init(count: Int) {
                items = (0..<count).map { index in
                    var table = NoteTableContent(rows: 4, columns: 3, columnWidth: 70, rowHeight: 22)
                    for row in 0..<4 { for column in 0..<3 { table[row, column] = "r\(row)c\(column) #\(index)" } }
                    return TableItem(id: index, frame: CGRect(x: CGFloat(index % 40) * 230, y: CGFloat(index / 40) * 110, width: 210, height: 88), table: table)
                }
            }
        }

        struct TableBoardView: View {
            @Bindable var board: TableBoard
            let configuration: NoteConfiguration
            var body: some View {
                Note {
                    NoteContents(board.items, frame: \.frame) { item in
                        // Counted so `Harness.drain()` sees admissions of tables.
                        let _ = BodyCounter.count += 1
                        NoteTable(content: .constant(item.table), font: .system(size: 11))
                    }
                }
                .noteConfiguration(configuration)
            }
        }

        @MainActor
        static func runTables(count: Int, admissions: Int) async {
            let board = TableBoard(count: count)
            let harness = Harness(TableBoardView(board: board, configuration: NoteConfiguration(admissionsPerPass: admissions)))
            _ = harness.pass()
            let drained = await harness.drain(maxSeconds: 10)
            var pan = Stats()
            var bodies: [Int] = []
            for _ in 0..<60 {
                let before = BodyCounter.count
                harness.scroll(dx: -10, dy: 0)
                pan.add(harness.pass())
                bodies.append(BodyCounter.count - before)
            }
            print("  tables N=\(count) admissions/pass=\(admissions): drained \(drained.bodies) in \(format(drained.seconds * 1_000)) ms; "
                  + "pan 10pt median \(format(pan.median)) p95 \(format(pan.p95)) max \(format(pan.max)) ms, admissions/pass max \(bodies.max() ?? 0)")
            harness.window.close()
            await harness.spin(0.1)
        }

        // MARK: - Harness

        @MainActor
        final class Harness {
            let window: NSWindow

            init<V: View>(_ view: V) {
                window = NSWindow(
                    contentRect: NSRect(x: 120, y: 120, width: 900, height: 700),
                    styleMask: [.titled],
                    backing: .buffered,
                    defer: false
                )
                window.isReleasedWhenClosed = false
                window.contentView = NSHostingView(rootView: view)
                window.orderFrontRegardless()
            }

            /// Lets the main actor run (admission passes, `.task` work) for `seconds`. A test on
            /// the main actor must suspend here: a nested run loop would not run main-actor jobs.
            func spin(_ seconds: Double) async {
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            }

            /// One synchronous update + display pass, in milliseconds.
            func pass() -> Double {
                let start = CACurrentMediaTime()
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                return (CACurrentMediaTime() - start) * 1_000
            }

            /// ID of a card near the top-left of the current viewport.
            func visibleCardID(model: BoardModel) -> Int {
                let world = model.viewport.screenToWorld(CGPoint(x: 60, y: 60))
                let spacing = model.cards.count > 1 ? model.cards[1].frame.minX / 40 : 1
                let column = Int((world.x / (40 * spacing)).rounded(.up))
                let row = Int((world.y / (30 * spacing)).rounded(.up))
                return max(0, min(model.cards.count - 1, row * 200 + max(0, column)))
            }

            /// Lets pending admission passes run until no content body is evaluated for a while.
            func drain(maxSeconds: Double = 5) async -> (seconds: Double, bodies: Int) {
                let start = CACurrentMediaTime()
                let before = BodyCounter.count
                var quietSince = CACurrentMediaTime()
                var last = BodyCounter.count
                while CACurrentMediaTime() - start < maxSeconds {
                    await spin(0.008)
                    _ = pass()
                    if BodyCounter.count != last {
                        last = BodyCounter.count
                        quietSince = CACurrentMediaTime()
                    } else if CACurrentMediaTime() - quietSince > 0.25 {
                        break
                    }
                }
                return (quietSince - start, BodyCounter.count - before)
            }

            /// Sends a pixel scroll-wheel event at the window center through `NSWindow.sendEvent`.
            func scroll(dx: Int32, dy: Int32) {
                guard let cgEvent = CGEvent(
                    scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0
                ) else {
                    preconditionFailure("Could not create a scroll-wheel event")
                }
                let frame = window.frame
                let screenHeight = NSScreen.screens.first?.frame.height ?? frame.maxY
                cgEvent.location = CGPoint(x: frame.midX, y: screenHeight - frame.midY)
                guard let event = NSEvent(cgEvent: cgEvent) else {
                    preconditionFailure("Could not convert the scroll-wheel event")
                }
                window.sendEvent(event)
            }
        }

        struct Stats {
            var samples: [Double] = []
            mutating func add(_ value: Double) { samples.append(value) }
            var median: Double { samples.sorted()[samples.count / 2] }
            var p95: Double { samples.sorted()[min(samples.count - 1, Int(Double(samples.count) * 0.95))] }
            var max: Double { samples.max() ?? 0 }
        }

        static func format(_ value: Double) -> String { String(format: "%6.2f", value) }

        // MARK: - Scenarios

        @MainActor
        static func run(count: Int, configuration: NoteConfiguration, panSteps: Int, spacing: CGFloat = 1, connectors: Bool = false) async {
            let model = BoardModel(count: count, spacing: spacing, connectors: connectors)
            BodyCounter.count = 0
            let loadStart = CACurrentMediaTime()
            let harness = Harness(BoardView(model: model, configuration: configuration))
            let firstPass = harness.pass()
            let firstBodies = BodyCounter.count
            let drained = await harness.drain()
            let loadTotal = (CACurrentMediaTime() - loadStart) * 1_000
            print("  P6 load: first pass \(format(firstPass)) ms, bodies in first pass \(firstBodies), "
                  + "drained \(BodyCounter.count) bodies in \(format(drained.seconds * 1_000)) ms, total \(format(loadTotal)) ms")

            // P1: continuous panning, 10 pt per event, one pass per event.
            var pan = Stats()
            var bodiesPerPass: [Int] = []
            for _ in 0..<panSteps {
                let before = BodyCounter.count
                harness.scroll(dx: -10, dy: 0)
                pan.add(harness.pass())
                bodiesPerPass.append(BodyCounter.count - before)
            }
            let panDrain = await harness.drain()
            await harness.spin(0.3)
            let wroteBack = model.viewport.offset.x < 0
            print("  P1 pan 10pt x\(panSteps): median \(format(pan.median)) p95 \(format(pan.p95)) max \(format(pan.max)) ms, "
                  + "bodies/pass max \(bodiesPerPass.max() ?? 0), after-stop drain \(panDrain.bodies) bodies, "
                  + "viewport written back: \(wroteBack) (offset.x = \(model.viewport.offset.x))")

            // P4: the app moves one visible content.
            var move = Stats()
            var moveBodies: [Int] = []
            let visibleID = harness.visibleCardID(model: model)
            for step in 0..<15 {
                let before = BodyCounter.count
                model.cards[visibleID].frame.origin.y += step.isMultiple(of: 2) ? 1 : -1
                move.add(harness.pass())
                moveBodies.append(BodyCounter.count - before)
            }
            print("  P4 app moves 1 content: median \(format(move.median)) p95 \(format(move.p95)) max \(format(move.max)) ms, "
                  + "bodies/pass max \(moveBodies.max() ?? 0)")
            harness.window.close()
            await harness.spin(0.1)
        }

        /// P2: the app's move of `dragged` visible cards (one row) along 120 steps of 4 pt, one
        /// pass per step, the way a pointer drag moves them (Stage 2, Rendering during
        /// interactions).
        @MainActor
        static func runDrag(count: Int, dragged: Int, layer: Bool) async {
            let model = BoardModel(count: count)
            let moves = NoteMoveController<Int>()
            let harness = Harness(DragBoardView(model: model, moves: moves, layer: layer))
            _ = harness.pass()
            _ = await harness.drain()
            let first = harness.visibleCardID(model: model)
            let ids = Set((first..<min(first + dragged, count)).map { $0 })
            let origin = model.cards[first].frame.origin
            BodyCounter.count = 0
            guard moves.begin(ids, at: origin) else { preconditionFailure("The drag did not begin") }
            let begin = harness.pass()
            let beginBodies = BodyCounter.count
            var drag = Stats()
            var bodiesPerPass: [Int] = []
            for step in 1...120 {
                let before = BodyCounter.count
                moves.move(to: CGPoint(x: origin.x + CGFloat(step) * 4, y: origin.y + CGFloat(step) * 2))
                drag.add(harness.pass())
                bodiesPerPass.append(BodyCounter.count - before)
            }
            moves.cancel()
            let cancel = harness.pass()
            print("  P2 drag \(ids.count) x120: begin \(format(begin)) ms (\(beginBodies) bodies), "
                  + "median \(format(drag.median)) p95 \(format(drag.p95)) max \(format(drag.max)) ms, "
                  + "bodies/pass max \(bodiesPerPass.max() ?? 0), cancel \(format(cancel)) ms")
            harness.window.close()
            await harness.spin(0.1)
        }
    }
}
#endif
