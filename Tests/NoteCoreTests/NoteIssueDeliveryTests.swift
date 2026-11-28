#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import NoteCore

/// Runs a real `Note` in a window and checks what reaches the app.
extension WindowHostedTests {
    @Suite("Note issue delivery")
    @MainActor
    struct NoteIssueDeliveryTests {

    struct Card: Identifiable {
        let id: String
        var frame: CGRect
    }

    @MainActor
    final class Recorder {
        var issues: [NoteIssue<String>] = []
    }

    static func host<V: View>(_ view: V) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        for _ in 0..<10 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        return window
    }

    @Test("Duplicate IDs and invalid frames are reported to the app (I-6)", .timeLimit(.minutes(1)))
    func reportsDataIssues() {
        let recorder = Recorder()
        let cards = [
            Card(id: "a", frame: CGRect(x: 0, y: 0, width: 50, height: 50)),
            Card(id: "a", frame: CGRect(x: 60, y: 0, width: 50, height: 50)),
            Card(id: "bad", frame: CGRect(x: 0, y: 0, width: -1, height: 50)),
        ]
        let window = Self.host(
            Note {
                NoteContents(cards, frame: \.frame) { card in Text(card.id) }
            }
            .onNoteIssue { recorder.issues.append(contentsOf: $0) }
        )
        defer { window.close() }
        #expect(recorder.issues == [.duplicateID("a"), .invalidFrame("bad")])
    }

    @Test("An invalid viewport from the binding is reported and not adopted", .timeLimit(.minutes(1)))
    func reportsInvalidViewport() {
        let recorder = Recorder()
        let cards = [Card(id: "a", frame: CGRect(x: 0, y: 0, width: 50, height: 50))]
        let invalid = Viewport(zoom: 0)
        let window = Self.host(
            Note(viewport: .constant(invalid)) {
                NoteContents(cards, frame: \.frame) { card in Text(card.id) }
            }
            .onNoteIssue { recorder.issues.append(contentsOf: $0) }
        )
        defer { window.close() }
        #expect(recorder.issues == [.invalidViewport(invalid)])
    }
}
}
#endif
