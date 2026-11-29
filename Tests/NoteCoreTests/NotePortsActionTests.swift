import CoreGraphics
import Synchronization
import Testing
@testable import NoteCore

@Suite("Ports action")
@MainActor
struct NotePortsActionTests {

    final class Received: Sendable {
        let declarations = Mutex<[([String], CGSize)]>([])
    }

    @Test("An appended action declares the view's ports and the app's, at the declared size, for the same content")
    func appending() {
        let received = Received()
        let base = NotePortsAction(owner: ObjectIdentifier(received), id: "table") { ports, size in
            received.declarations.withLock { $0.append((ports.map(\.name), size)) }
        }
        let combined = base.appending { size in
            [NotePort("out", position: CGPoint(x: size.width, y: size.height / 2), direction: .trailing, isHandle: true)]
        }
        #expect(combined == base, "it declares for the same content")

        combined([NotePort("row-0-leading", position: .zero, direction: .leading)], size: CGSize(width: 200, height: 80))
        combined([], size: CGSize(width: 300, height: 40))
        let declarations = received.declarations.withLock { $0 }
        #expect(declarations.map(\.0) == [["row-0-leading", "out"], ["out"]])
        #expect(declarations.map(\.1) == [CGSize(width: 200, height: 80), CGSize(width: 300, height: 40)])
        #expect(base != NotePortsAction(owner: ObjectIdentifier(received), id: "other") { _, _ in })
    }
}
