import CoreGraphics
import Foundation

/// A measured sample as input delivers it: its values, and the estimation update index
/// when some of its values are estimated and expect an update (I-IN-4).
struct InkCapturedSample: Sendable, Equatable {
    var sample: InkSample
    var updateIndex: Int?
}

/// What the app hears about a Pencil stroke it claimed at its start (I-IN-8).
public enum InkClaimedStroke: Sendable, Equatable {
    case began(InkSample)
    case moved([InkSample])
    case ended
    case cancelled
}

/// The lifecycle of one Pencil touch (I-IN-2..I-IN-9, I-R-4), the transition table of
/// `Verification/Ink/README.md` checked by `Verification/Ink/Ink.tla`. Pure: it returns
/// effects for the caller to perform.
struct InkStrokeCapture: Sendable {

    enum Origin: Sendable, Equatable {
        case ink, claimed, blocked, eraser
    }

    enum Phase: Sendable, Equatable {
        case idle
        case active(Origin)
        /// Ink ended; waiting for estimated values to settle.
        case ended
        /// The `add` edit was emitted; the live layer still shows the stroke.
        case committed
        case cancelled
        case done
    }

    enum Effect: Sendable, Equatable {
        /// Take the surface's input claim (N-INPUT-2).
        case claim
        case release
        /// The live layer shows `samples` + `predicted`.
        case showLive
        case clearLive
        case emit(InkEdit)
        case report(InkClaimedStroke)
    }

    let id: UUID
    let kind: InkKind
    let color: InkColor
    /// World width.
    let width: Double
    private(set) var phase: Phase = .idle
    private(set) var samples: [InkSample] = []
    /// Shown after the measured samples while active; never stored or emitted (I-IN-3).
    private(set) var predicted: [InkSample] = []
    /// Estimation update index → position in `samples`, for samples that expect updates.
    private var expecting: [Int: Int] = [:]
    private var located: [Int: Int] = [:]
    /// The app answered whether it stored the stroke.
    private(set) var applied: Bool?
    /// Whether the input measured force, known at the commit (I-D-7): true when a settled
    /// value is above zero, false when all were zero, nil for input without force.
    private(set) var measuresForce: Bool?
    /// The commit came from the bounded wait, with values still estimated.
    private var timedOut = false

    init(id: UUID = UUID(), kind: InkKind, color: InkColor, width: Double) {
        self.id = id
        self.kind = kind
        self.color = color
        self.width = width
    }

    var isExpectingUpdates: Bool { !expecting.isEmpty }

    /// Whether a sample still expects an update with this index.
    func expectsUpdate(_ updateIndex: Int) -> Bool { expecting[updateIndex] != nil }

    /// True from the first sample until the live layer is cleared.
    var showsLive: Bool {
        switch phase {
        case .active(.ink), .ended, .committed: true
        default: false
        }
    }

    mutating func begin(_ first: InkCapturedSample, blocked: Bool, claimed: Bool, erasing: Bool) -> [Effect] {
        guard phase == .idle else { return [] }
        if blocked {
            phase = .active(.blocked)
            return []
        }
        if claimed {
            phase = .active(.claimed)
            return [.claim, .report(.began(first.sample))]
        }
        if erasing {
            phase = .active(.eraser)
            return [.claim]
        }
        phase = .active(.ink)
        append(first)
        return [.claim, .showLive]
    }

    mutating func move(_ measured: [InkCapturedSample], predicted: [InkSample]) -> [Effect] {
        switch phase {
        case .active(.ink):
            for sample in measured { append(sample) }
            self.predicted = predicted
            return [.showLive]
        case .active(.claimed):
            return measured.isEmpty ? [] : [.report(.moved(measured.map(\.sample)))]
        default:
            return []
        }
    }

    /// New values for a sample that had estimated ones. `final` when no more are expected.
    /// After the commit the emitted stroke does not change (I-IN-4).
    mutating func update(_ updateIndex: Int, with values: InkSample, final: Bool) -> [Effect] {
        guard let position = located[updateIndex] else { return [] }
        switch phase {
        case .active(.ink), .ended:
            var updated = values
            updated.timeOffset = samples[position].timeOffset
            samples[position] = updated
            if final { expecting[updateIndex] = nil }
            return phase == .ended ? settleIfReady() : [.showLive]
        default:
            return []
        }
    }

    mutating func noLongerExpected(_ updateIndex: Int) -> [Effect] {
        guard expecting[updateIndex] != nil else { return [] }
        switch phase {
        case .active(.ink):
            expecting[updateIndex] = nil
            return []
        case .ended:
            expecting[updateIndex] = nil
            return settleIfReady()
        default:
            return []
        }
    }

    mutating func end() -> [Effect] {
        guard case .active(let origin) = phase else { return [] }
        switch origin {
        case .ink:
            phase = .ended
            predicted = []
            return [.release, .showLive] + settleIfReady()
        case .eraser:
            phase = .done
            return [.release]
        case .claimed:
            phase = .done
            return [.release, .report(.ended)]
        case .blocked:
            phase = .done
            return []
        }
    }

    mutating func cancel() -> [Effect] {
        guard case .active(let origin) = phase else { return [] }
        switch origin {
        case .ink:
            phase = .cancelled
            predicted = []
            return [.release, .clearLive]
        case .eraser:
            phase = .done
            return [.release]
        case .claimed:
            phase = .done
            return [.release, .report(.cancelled)]
        case .blocked:
            phase = .done
            return []
        }
    }

    /// The bounded wait for estimated values ended (O-INK-4): commit with the values the
    /// samples have.
    mutating func timeout() -> [Effect] {
        guard phase == .ended, !expecting.isEmpty else { return [] }
        expecting = [:]
        timedOut = true
        return commit()
    }

    /// Whether the app stored the emitted stroke.
    mutating func appApplied(present: Bool) -> [Effect] {
        guard phase == .committed, applied == nil else { return [] }
        applied = present
        if present { return [] }
        phase = .done
        return [.clearLive]
    }

    /// A Canvas pass drew the stroke (as a pending vector or from tiles).
    mutating func passDrew() -> [Effect] {
        guard phase == .committed, applied == true else { return [] }
        phase = .done
        return [.clearLive]
    }

    var stroke: InkStroke {
        InkStroke(id: id, kind: kind, color: color, width: width, samples: samples)
    }

    private mutating func append(_ captured: InkCapturedSample) {
        samples.append(captured.sample)
        if let index = captured.updateIndex {
            expecting[index] = samples.count - 1
            located[index] = samples.count - 1
        }
    }

    private mutating func settleIfReady() -> [Effect] {
        guard phase == .ended, expecting.isEmpty else { return [] }
        return commit()
    }

    private mutating func commit() -> [Effect] {
        phase = .committed
        // A Pencil without pressure reports zero force: zero everywhere is no
        // measurement, so the stroke has no force (I-D-7).
        // Values that timed out are estimates: they say nothing about the Pencil.
        let forces = samples.compactMap(\.force)
        if !forces.isEmpty {
            let measured = forces.contains { $0 > 0 }
            if !timedOut { measuresForce = measured }
            if !measured {
                for index in samples.indices { samples[index].force = nil }
            }
        }
        return [.emit(.add(stroke))]
    }
}
