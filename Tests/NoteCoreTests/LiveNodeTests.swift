import CoreGraphics
import Testing
@testable import NoteCore

/// LiveNode presentation and coordinator (Stage 2j), against the properties of
/// `Verification/Live/Live.tla`.
@Suite("LiveNode")
@MainActor
struct LiveNodeTests {

    static func image(_ width: Int, _ height: Int, red: CGFloat = 1) -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            preconditionFailure("Could not create a bitmap context")
        }
        context.setFillColor(CGColor(red: red, green: 0, blue: 1 - red, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { preconditionFailure("Could not make an image") }
        return image
    }

    static func snapshot() -> NoteLiveSnapshot {
        NoteLiveSnapshot(cgImage: image(20, 20), scale: 1)
    }

    @Test("Every input combination keeps the contract's properties (L-2)", .timeLimit(.minutes(1)))
    func presentationProperties() {
        for registered in [false, true] {
            for hasPoster in [false, true] {
                for policy in [NoteLiveMountPolicy.onInteraction, .persistent] {
                    for editing in [false, true] {
                        for keep in [false, true] {
                          for input in [false, true] {
                            for latched in [false, true] {
                                for panning in [false, true] {
                                  for sharp in [false, true] {
                                    let p = LivePresentation.resolve(registered: registered, hasPoster: hasPoster, policy: policy,
                                                                     editing: editing, keep: keep, input: input, latched: latched, panning: panning,
                                                                     sharp: sharp)
                                    #expect(!(registered && p.owner == .canvas && !panning) || sharp || !hasPoster,
                                            "a still viewport shows only a sharp poster (L-7)")
                                    #expect(!(registered && panning && !editing && hasPoster) || p.owner == .canvas,
                                            "a moving viewport keeps the poster it has (L-7)")
                                    #expect(!p.isVisible || p.isMounted)
                                    #expect(!p.takesInput || (p.isVisible && (editing || input)), "the live condition alone gives no input")
                                    #expect(!(registered && input && !panning) || p.takesInput, "the app's input condition takes input while the viewport is still")
                                    #expect(!(registered && p.owner == .canvas) || hasPoster, "Canvas draws only a poster")
                                    #expect(!(registered && editing) || p.isVisible, "an edited content stays live")
                                    #expect(!(registered && latched && !panning) || p.isVisible, "the handoff holds the overlay")
                                    #expect(registered || (!p.isMounted && p.owner == .canvas))
                                  }
                          }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @Test("The minimum poster scale follows the zoom in powers of two, up to the display scale (L-7)", .timeLimit(.minutes(1)))
    func minimumPosterScale() {
        #expect(LiveCoordinator.minimumPosterScale(displayScale: 2, zoom: 1) == 2)
        #expect(LiveCoordinator.minimumPosterScale(displayScale: 2, zoom: 3) == 2)
        #expect(LiveCoordinator.minimumPosterScale(displayScale: 2, zoom: 0.99) == 1)
        #expect(LiveCoordinator.minimumPosterScale(displayScale: 2, zoom: 0.5) == 1)
        #expect(LiveCoordinator.minimumPosterScale(displayScale: 2, zoom: 0.3) == 0.5)
        #expect(LiveCoordinator.minimumPosterScale(displayScale: 2, zoom: 0.1) == 0.125)
        #expect(LiveCoordinator.minimumPosterScale(displayScale: 2, zoom: .nan) == 2)
        let image = NoteLiveSnapshot(cgImage: Self.image(160, 100), scale: 1)
        #expect(LiveCoordinator.isSharp(image, minimumScale: 1))
        #expect(!LiveCoordinator.isSharp(image, minimumScale: 2))
        #expect(LiveCoordinator.isSharp(image, minimumScale: nil), "not shown: no recapture")
    }

    @Test("Normalization keeps a capture with fewer pixels at its own scale, down to the minimum (L-4, L-7)", .timeLimit(.minutes(1)))
    func normalizeBetweenScales() throws {
        let size = CGSize(width: 160, height: 100)
        let half = NoteLiveSnapshot(cgImage: Self.image(160, 100), scale: 2)
        let kept = try LiveSnapshotQuality.normalize(half, logicalSize: size, minimumScale: 1, maximumScale: 2)
        #expect(kept.scale == 1 && kept.cgImage.width == 160)
        let full = NoteLiveSnapshot(cgImage: Self.image(640, 400), scale: 4)
        let capped = try LiveSnapshotQuality.normalize(full, logicalSize: size, minimumScale: 1, maximumScale: 2)
        #expect(capped.scale == 2 && capped.cgImage.width == 320)
        #expect(throws: LiveSnapshotCaptureError.self) {
            try LiveSnapshotQuality.normalize(half, logicalSize: size, minimumScale: 2, maximumScale: 2)
        }
    }

    @Test("Registration counts both passes; the last unregistration drops state (L-1, L-6)", .timeLimit(.minutes(1)))
    func registration() {
        let live = LiveCoordinator()
        live.register("a", phase: .rasterize, policy: .persistent)
        live.register("a", phase: .live, policy: .persistent)
        live.unregister("a", phase: .rasterize)
        #expect(live.isRegistered("a"), "still mounted in the overlay")
        live.unregister("a", phase: .live)
        #expect(!live.isRegistered("a"))
        live.unregister("a", phase: .live)
        #expect(!live.isRegistered("a"), "unbalanced unregistration is ignored")
    }

    @Test("Posters belong to a size; display-scale changes drop them all (L-6)", .timeLimit(.minutes(1)))
    func posters() {
        let live = LiveCoordinator()
        live.store(Self.snapshot(), for: "a", size: CGSize(width: 20, height: 20))
        #expect(live.poster(for: "a", size: CGSize(width: 20, height: 20)) != nil)
        #expect(live.poster(for: "a", size: CGSize(width: 30, height: 20)) == nil)
        live.dropAllPosters()
        #expect(live.poster(for: "a", size: CGSize(width: 20, height: 20)) == nil)
    }

    @Test("Interaction end holds the overlay until the capture succeeds (L-3)", .timeLimit(.minutes(1)))
    func handoffSuccess() async {
        let live = LiveCoordinator()
        live.register("a", phase: .rasterize, policy: .onInteraction)
        var captures = 0
        live.setInteractionEndProvider({ captures += 1; return true }, for: "a")
        live.setIntent(true, for: "a")
        #expect(live.latched == ["a"])
        live.setIntent(false, for: "a")
        #expect(live.latched == ["a"], "held while capturing")
        await Self.settle { live.latched.isEmpty }
        #expect(live.latched.isEmpty)
        #expect(captures == 1)
    }

    @Test("A failed capture keeps the latch; a new interaction cancels a pending capture (L-3)", .timeLimit(.minutes(1)))
    func handoffFailureAndCancel() async {
        let live = LiveCoordinator()
        live.register("a", phase: .rasterize, policy: .onInteraction)
        live.setInteractionEndProvider({ false }, for: "a")
        live.setIntent(true, for: "a")
        live.setIntent(false, for: "a")
        await Self.settle { false }
        #expect(live.latched == ["a"], "failure keeps the live view")

        var finished = false
        live.setInteractionEndProvider({
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return false }
            finished = true
            return true
        }, for: "a")
        live.setIntent(true, for: "a")
        live.setIntent(false, for: "a")
        live.setIntent(true, for: "a")   // the user comes back during the capture
        await Self.settle { false }
        #expect(live.latched == ["a"])
        #expect(!finished, "the pending capture was cancelled")
    }

    @Test("Unregistering during a pending handoff drops the poster; registering mid-interaction latches (L-1, L-6)", .timeLimit(.minutes(1)))
    func unregisterAndRegisterDuringInteraction() async {
        let live = LiveCoordinator()
        let size = CGSize(width: 20, height: 20)
        live.register("a", phase: .rasterize, policy: .onInteraction)
        live.store(Self.snapshot(), for: "a", size: size)
        live.setInteractionEndProvider({
            do { try await Task.sleep(for: .seconds(5)) } catch { return false }
            return true
        }, for: "a")
        live.setIntent(true, for: "a")
        live.setIntent(false, for: "a")
        live.unregister("a", phase: .rasterize)
        #expect(live.poster(for: "a", size: size) == nil, "the poster predates the interaction")
        #expect(live.latched.isEmpty)

        live.store(Self.snapshot(), for: "b", size: size)
        live.setIntent(true, for: "b")       // edited before its view registered
        live.register("b", phase: .live, policy: .onInteraction)
        #expect(live.latched == ["b"])
        #expect(live.presentation(for: "b", size: size, editing: false, keep: false, panning: false).isVisible,
                "after the edit ends the overlay holds until a fresh poster")
    }

    @Test("Interaction end without a provider is a reported failure; the provider registering again retries (L-3, L-3a)", .timeLimit(.minutes(1)))
    func noProviderThenRetry() async {
        let live = LiveCoordinator()
        var failures: [NoteLiveFailure] = []
        live.failureHandler = { _, failure in failures.append(failure) }
        live.register("a", phase: .rasterize, policy: .onInteraction)
        live.setIntent(true, for: "a")
        live.setIntent(false, for: "a")      // the row was unmounted: no provider
        await Self.settle { !failures.isEmpty }
        #expect(live.latched == ["a"], "no fresh poster: the latch stays")
        #expect(failures.map(\.stage) == [.noProvider])

        var captures = 0
        live.setIntent(true, for: "a")
        live.setInteractionEndProvider({ captures += 1; return true }, for: "a")
        await Self.settle { false }
        #expect(captures == 0, "no capture while the content is still live")
        live.setIntent(false, for: "a")
        await Self.settle { live.latched.isEmpty }
        #expect(captures == 1)

        // Latched again with no provider, then the row mounts again.
        live.setInteractionEndProvider(nil, for: "a")
        live.setIntent(true, for: "a")
        live.setIntent(false, for: "a")
        await Self.settle { failures.count == 2 }
        #expect(live.latched == ["a"])
        live.setInteractionEndProvider({ captures += 1; return true }, for: "a")
        await Self.settle { live.latched.isEmpty }
        #expect(captures == 2, "a provider registering for a latched content retries the handoff")
        #expect(live.latched.isEmpty)
    }

    @Test("Posters of resized and removed contents are dropped (L-6)", .timeLimit(.minutes(1)))
    func posterPruning() {
        let live = LiveCoordinator()
        let size = CGSize(width: 20, height: 20)
        live.store(Self.snapshot(), for: "a", size: size)
        live.store(Self.snapshot(), for: "b", size: size)
        live.store(Self.snapshot(), for: "c", size: size)
        live.retainPosters { $0 != AnyHashable("b") }
        #expect(live.poster(for: "a", size: size) != nil)
        #expect(live.poster(for: "b", size: size) == nil)
        #expect(live.hasPoster(sizedOtherThan: CGSize(width: 30, height: 20), for: "c"))
        #expect(!live.hasPoster(sizedOtherThan: size, for: "c"))
        live.dropPoster(for: "c")
        #expect(live.poster(for: "c", size: size) == nil)
    }

    @Test("A clipped window crop is rejected, not stretched (L-4)", .timeLimit(.minutes(1)))
    func clippedCrop() throws {
        let window = CGRect(x: 0, y: 0, width: 400, height: 300)
        let image = CGSize(width: 800, height: 600)
        let inside = try LiveWindowCropGeometry(
            contentScreenRect: CGRect(x: 40, y: 40, width: 100, height: 50), windowScreenFrame: window, imageSize: image
        )
        #expect(inside.pixelRect == CGRect(x: 80, y: 420, width: 200, height: 100))
        #expect(throws: LiveSnapshotCaptureError.self) {
            _ = try LiveWindowCropGeometry(
                contentScreenRect: CGRect(x: 350, y: 40, width: 100, height: 50), windowScreenFrame: window, imageSize: image
            )
        }
    }

    @Test("Shutdown ends a viewport interaction (L-5 deferral)", .timeLimit(.minutes(1)))
    func shutdownResetsViewportMoving() {
        let state = SurfaceState<String>()
        state.pan(by: CGSize(width: 10, height: 0))
        #expect(state.isViewportMoving)
        state.shutdown()
        #expect(!state.isViewportMoving, "a reappearing surface must not defer poster writes forever")
    }

    static func settle(_ done: () -> Bool) async {
        for _ in 0..<50 where !done() {
            do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
        }
    }
}
