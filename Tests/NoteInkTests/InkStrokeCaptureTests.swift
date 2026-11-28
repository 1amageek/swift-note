import CoreGraphics
import Testing
@testable import NoteInk

/// The transition table of `Verification/Ink` (checked by `Ink.tla`) on the Swift machine.
@Suite("Ink stroke capture")
struct InkStrokeCaptureTests {

    static func s(_ x: CGFloat, index: Int? = nil) -> InkCapturedSample {
        InkCapturedSample(sample: InkSample(location: CGPoint(x: x, y: 0), timeOffset: Double(x), force: 0.5), updateIndex: index)
    }

    static func machine() -> InkStrokeCapture {
        InkStrokeCapture(kind: .pen, color: .black, width: 2)
    }

    @Test("A stroke claims the input, shows live, commits one add at the end, and leaves the live layer only after a pass drew it", .timeLimit(.minutes(1)))
    func lifecycle() {
        var m = Self.machine()
        #expect(m.begin(Self.s(0), blocked: false, claimed: false, erasing: false) == [.claim, .showLive])
        #expect(m.showsLive)
        #expect(m.move([Self.s(1), Self.s(2)], predicted: [InkSample(location: CGPoint(x: 9, y: 0))]) == [.showLive])
        #expect(m.predicted.count == 1)
        let end = m.end()
        #expect(end.first == .release)
        guard case .emit(.add(let stroke)) = end.last else {
            Issue.record("expected an add")
            return
        }
        #expect(stroke.samples.map(\.location.x) == [0, 1, 2], "predicted samples are never committed")
        #expect(m.phase == .committed && m.showsLive, "the live layer keeps the stroke after the commit")
        #expect(m.passDrew().isEmpty, "a pass before the app answered changes nothing")
        #expect(m.appApplied(present: true).isEmpty)
        #expect(m.passDrew() == [.clearLive])
        #expect(!m.showsLive)
        #expect(m.end().isEmpty && m.passDrew().isEmpty, "never a second edit")
    }

    static func forced(_ x: CGFloat, _ force: Double?, index: Int? = nil) -> InkCapturedSample {
        InkCapturedSample(sample: InkSample(location: CGPoint(x: x, y: 0), timeOffset: Double(x), force: force), updateIndex: index)
    }

    @Test("A stroke whose settled force is all zero (a Pencil without pressure) is committed without force (I-D-7)", .timeLimit(.minutes(1)))
    func zeroForceIsNoForce() {
        // Estimated force 0.08, updated to 0, as Apple Pencil (USB-C) reports it.
        var m = Self.machine()
        _ = m.begin(Self.forced(0, 0.08, index: 1), blocked: false, claimed: false, erasing: false)
        _ = m.move([Self.forced(1, 0.05, index: 2), Self.forced(2, 0.0, index: 3)], predicted: [])
        _ = m.update(1, with: InkSample(location: CGPoint(x: 0, y: 0), force: 0), final: true)
        _ = m.update(2, with: InkSample(location: CGPoint(x: 1, y: 0), force: 0), final: true)
        let end = m.end() + m.update(3, with: InkSample(location: CGPoint(x: 2, y: 0), force: 0), final: true)
        guard case .emit(.add(let stroke)) = end.last else {
            Issue.record("expected an add, got \(end)")
            return
        }
        #expect(stroke.samples.allSatisfy { $0.force == nil }, "zero is not a measurement of pressure")
        #expect(m.measuresForce == false)

        // Any force above zero is a measurement: kept as it is.
        var pressed = Self.machine()
        _ = pressed.begin(Self.forced(0, 0), blocked: false, claimed: false, erasing: false)
        _ = pressed.move([Self.forced(1, 0.4)], predicted: [])
        guard case .emit(.add(let kept)) = pressed.end().last else {
            Issue.record("expected an add")
            return
        }
        #expect(kept.samples.map(\.force) == [0, 0.4])
        #expect(pressed.measuresForce == true)

        // Committed by the timeout, the zeros are estimates still waiting for their values:
        // not a measurement, so no force either, but nothing is learned about the Pencil.
        var timed = Self.machine()
        _ = timed.begin(Self.forced(0, 0, index: 7), blocked: false, claimed: false, erasing: false)
        _ = timed.move([Self.forced(1, 0)], predicted: [])
        #expect(timed.end().count == 2, "release and live; waiting for update 7")
        guard case .emit(.add(let waited)) = timed.timeout().last else {
            Issue.record("expected an add at the timeout")
            return
        }
        #expect(waited.samples.allSatisfy { $0.force == nil })
        #expect(timed.measuresForce == nil, "a timed-out stroke says nothing about the Pencil")

        // Input without force tells nothing.
        var finger = Self.machine()
        _ = finger.begin(Self.forced(0, nil), blocked: false, claimed: false, erasing: false)
        _ = finger.end()
        #expect(finger.measuresForce == nil)
    }

    @Test("Estimated values update samples before and after the end; the commit waits for them or the timeout (I-IN-4)", .timeLimit(.minutes(1)))
    func estimatedUpdates() {
        var m = Self.machine()
        _ = m.begin(Self.s(0, index: 1), blocked: false, claimed: false, erasing: false)
        _ = m.move([Self.s(1, index: 2)], predicted: [])
        var updated = InkSample(location: CGPoint(x: 0.5, y: 0), force: 0.9)
        #expect(m.update(1, with: updated, final: true) == [.showLive])
        #expect(m.samples[0].force == 0.9 && m.samples[0].timeOffset == 0, "the update keeps the sample's time")
        #expect(m.end() == [.release, .showLive], "sample 2 still expects an update: no commit")
        #expect(m.phase == .ended)
        updated = InkSample(location: CGPoint(x: 1, y: 0), force: 0.2)
        let effects = m.update(2, with: updated, final: true)
        guard case .emit(.add(let stroke)) = effects.last else {
            Issue.record("the last expected update commits")
            return
        }
        #expect(stroke.samples[1].force == 0.2)
        #expect(m.update(2, with: InkSample(location: .zero, force: 1), final: true).isEmpty, "after the commit nothing changes")

        var timed = Self.machine()
        _ = timed.begin(Self.s(0, index: 7), blocked: false, claimed: false, erasing: false)
        _ = timed.end()
        #expect(timed.phase == .ended)
        #expect(timed.timeout().count == 1 && timed.phase == .committed)
        #expect(timed.timeout().isEmpty)

        var given = Self.machine()
        _ = given.begin(Self.s(0, index: 3), blocked: false, claimed: false, erasing: false)
        _ = given.end()
        #expect(given.noLongerExpected(3).count == 1 && given.phase == .committed, "an update no longer expected settles too")
    }

    @Test("Cancel emits nothing; claimed and blocked strokes draw nothing and emit no ink edit (I-IN-5, I-IN-7, I-IN-8)", .timeLimit(.minutes(1)))
    func alternatives() {
        var cancelled = Self.machine()
        _ = cancelled.begin(Self.s(0), blocked: false, claimed: false, erasing: false)
        #expect(cancelled.cancel() == [.release, .clearLive])
        #expect(cancelled.end().isEmpty && !cancelled.showsLive)

        var claimed = Self.machine()
        #expect(claimed.begin(Self.s(0), blocked: false, claimed: true, erasing: false) == [.claim, .report(.began(Self.s(0).sample))])
        #expect(claimed.move([Self.s(1)], predicted: []) == [.report(.moved([Self.s(1).sample]))])
        #expect(claimed.end() == [.release, .report(.ended)])
        #expect(!claimed.showsLive)

        var blocked = Self.machine()
        #expect(blocked.begin(Self.s(0), blocked: true, claimed: false, erasing: false).isEmpty, "no claim: the content gets it")
        #expect(blocked.end().isEmpty)

        var rejected = Self.machine()
        _ = rejected.begin(Self.s(0), blocked: false, claimed: false, erasing: false)
        _ = rejected.end()
        #expect(rejected.appApplied(present: false) == [.clearLive], "a stroke the app did not store leaves")
    }
}
