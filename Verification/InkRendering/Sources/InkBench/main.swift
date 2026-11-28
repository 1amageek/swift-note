#if os(macOS)
import AppKit
import Observation
import SwiftUI

// Measures candidate ways to draw Pencil ink on the note's SwiftUI Canvas, through
// the same method as NoteCoreBenchmark: mutate state, then one synchronous layout and
// display of a visible window; the time is main-thread work for that pass.

struct Stats {
    var values: [Double] = []
    mutating func add(_ value: Double) { values.append(value) }
    var summary: String {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return "n=0" }
        func q(_ p: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * p))] }
        return String(format: "median %6.2f ms  p95 %6.2f ms  max %6.2f ms  (n=%d)", q(0.5), q(0.95), sorted.last!, sorted.count)
    }
}

enum Mode: String, CaseIterable {
    /// One fill per visible stroke, outline built every pass.
    case outlineEveryPass
    /// One fill per visible stroke from cached world-space outlines.
    case cachedPerStroke
    /// Cached outlines merged per tile and color: one fill per tile and color.
    case cachedPerTile
    /// Strokes rasterized into tile images; the pass draws images only.
    case rasterTiles
}

@MainActor
@Observable
final class InkModel {
    var offset = CGPoint.zero
    var zoom: CGFloat = 1
    var active: [InkSample] = []
    @ObservationIgnored let strokes: [InkStroke]
    @ObservationIgnored let grid: InkGrid
    @ObservationIgnored var outlines: [Path] = []
    @ObservationIgnored var tilePaths: [Int64: [(Color, Path)]] = [:]
    @ObservationIgnored var tileImages: [Int64: CGImage] = [:]
    @ObservationIgnored let mode: Mode
    static let tile: CGFloat = 512

    init(strokes: [InkStroke], mode: Mode) {
        self.strokes = strokes
        self.mode = mode
        grid = InkGrid(strokes: strokes, cell: Self.tile)
    }

    func prepare(scale: CGFloat) -> Double {
        let start = CACurrentMediaTime()
        switch mode {
        case .outlineEveryPass:
            break
        case .cachedPerStroke:
            outlines = strokes.map(InkOutline.path)
        case .cachedPerTile:
            outlines = strokes.map(InkOutline.path)
            for (key, indices) in grid.buckets {
                var byColor: [Color: Path] = [:]
                // A stroke spanning tiles belongs to the tile of its first sample only.
                for index in indices where Self.key(strokes[index].samples[0].point) == key {
                    byColor[strokes[index].color, default: Path()].addPath(outlines[index])
                }
                tilePaths[key] = byColor.map { ($0.key, $0.value) }
            }
        case .rasterTiles:
            outlines = strokes.map(InkOutline.path)
            for key in grid.buckets.keys {
                tileImages[key] = rasterize(key: key, scale: scale)
            }
        }
        return (CACurrentMediaTime() - start) * 1000
    }

    static func key(_ point: CGPoint) -> Int64 {
        (Int64(floor(point.x / tile)) << 32) ^ (Int64(floor(point.y / tile)) & 0xFFFF_FFFF)
    }

    func tileOrigin(_ key: Int64) -> CGPoint {
        CGPoint(x: CGFloat(Int32(truncatingIfNeeded: key >> 32)) * Self.tile, y: CGFloat(Int32(truncatingIfNeeded: key)) * Self.tile)
    }

    func rasterize(key: Int64, scale: CGFloat) -> CGImage? {
        let pixels = Int(Self.tile * scale)
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let origin = tileOrigin(key)
        context.translateBy(x: 0, y: CGFloat(pixels))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -origin.x, y: -origin.y)
        let rect = CGRect(origin: origin, size: CGSize(width: Self.tile, height: Self.tile))
        for index in grid.query(rect, strokes: strokes) {
            context.addPath(outlines[index].cgPath)
            context.setFillColor(NSColor(strokes[index].color).cgColor)
            context.fillPath()
        }
        return context.makeImage()
    }
}

struct InkCanvas: View {
    let model: InkModel
    var body: some View {
        let offset = model.offset, zoom = model.zoom, active = model.active
        return Canvas(rendersAsynchronously: false) { context, size in
            var world = context
            world.translateBy(x: offset.x, y: offset.y)
            world.scaleBy(x: zoom, y: zoom)
            let visible = CGRect(x: -offset.x / zoom, y: -offset.y / zoom, width: size.width / zoom, height: size.height / zoom)
            switch model.mode {
            case .outlineEveryPass:
                for index in model.grid.query(visible, strokes: model.strokes) {
                    world.fill(InkOutline.path(model.strokes[index]), with: .color(model.strokes[index].color))
                }
            case .cachedPerStroke:
                for index in model.grid.query(visible, strokes: model.strokes) {
                    world.fill(model.outlines[index], with: .color(model.strokes[index].color))
                }
            case .cachedPerTile:
                for key in model.grid.keys(visible.insetBy(dx: -64, dy: -64)) {
                    for (color, path) in model.tilePaths[key] ?? [] { world.fill(path, with: .color(color)) }
                }
            case .rasterTiles:
                for key in model.grid.keys(visible) {
                    guard let image = model.tileImages[key] else { continue }
                    world.draw(Image(decorative: image, scale: 1), in: CGRect(origin: model.tileOrigin(key), size: CGSize(width: InkModel.tile, height: InkModel.tile)))
                }
            }
            if active.count > 1 {
                world.fill(InkOutline.path(InkStroke(samples: active, width: 2.5, color: .black, bounds: .zero)), with: .color(.black))
            }
        }
    }
}

@MainActor
func pass(_ window: NSWindow, _ mutate: () -> Void) -> Double {
    mutate()
    let start = CACurrentMediaTime()
    window.contentView?.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    return (CACurrentMediaTime() - start) * 1000
}

@MainActor
func run() {
    let arguments = CommandLine.arguments
    let count = Int(arguments.dropFirst().first ?? "20000") ?? 20000
    let samples = Int(arguments.dropFirst(2).first ?? "120") ?? 120
    let size = CGSize(width: 1366, height: 1024)
    print("Ink scene: \(count) strokes × \(samples) samples, window \(Int(size.width)) × \(Int(size.height)) pt")

    // Geometry cost.
    let strokes = InkScene.make(count: count, samplesPerStroke: samples)
    var geometry = Stats()
    for _ in 0..<3 {
        let start = CACurrentMediaTime()
        for stroke in strokes { _ = InkOutline.path(stroke) }
        geometry.add((CACurrentMediaTime() - start) * 1000)
    }
    let perStroke = geometry.values.min()! / Double(count) * 1000
    print(String(format: "Outline geometry: %.1f µs per stroke (%.2f µs per sample)", perStroke, perStroke / Double(samples)))

    for mode in Mode.allCases {
        let model = InkModel(strokes: strokes, mode: mode)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: InkCanvas(model: model))
        window.orderFrontRegardless()
        let prepare = model.prepare(scale: window.backingScaleFactor)
        for _ in 0..<5 { _ = pass(window) { model.offset.y -= 1 } }

        for zoom in [1.0, 0.25] as [CGFloat] {
            model.zoom = zoom
            model.offset = .zero
            _ = pass(window) {}
            let visible = model.grid.query(CGRect(x: 0, y: 0, width: size.width / zoom, height: size.height / zoom), strokes: strokes).count
            var pan = Stats()
            for _ in 0..<120 { pan.add(pass(window) { model.offset.y -= 7 }) }
            print("  \(mode.rawValue.padding(toLength: 17, withPad: " ", startingAt: 0)) zoom \(zoom) visible \(visible): pan \(pan.summary)")
        }
        // A live stroke drawn in the same Canvas: one pass per Pencil event (4 samples).
        model.zoom = 1
        model.offset = .zero
        var live = Stats()
        model.active = []
        var point = CGPoint(x: 200, y: 200)
        for step in 0..<120 {
            live.add(pass(window) {
                for _ in 0..<4 {
                    point.x += 1.2; point.y += CGFloat(sin(Double(step) / 6)) * 1.5
                    model.active.append(InkSample(point: point, force: 0.7))
                }
            })
        }
        print("  \(mode.rawValue.padding(toLength: 17, withPad: " ", startingAt: 0)) live stroke in Canvas: \(live.summary); prepare \(String(format: "%.0f", prepare)) ms")
        window.close()
    }
}

/// Continuous pan driven by the display: every frame moves the viewport, so the render
/// server rasterizes every visible stroke every frame. Prints frame intervals.
@MainActor
final class Animator: NSObject {
    let model: InkModel
    let window: NSWindow
    let seconds: Double
    var last: CFTimeInterval = 0
    var start: CFTimeInterval = 0
    var intervals: [Double] = []
    var refresh: Double = 0
    var link: CADisplayLink?

    init(model: InkModel, window: NSWindow, seconds: Double) {
        self.model = model
        self.window = window
        self.seconds = seconds
    }

    func begin() {
        guard let view = window.contentView else { return }
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        refresh = link.duration
        if last > 0 { intervals.append((now - last) * 1000) } else { start = now }
        last = now
        model.offset.y -= 6
        if model.offset.y < -12_000 * model.zoom { model.offset.y = 0 }
        if now - start > seconds {
            link.invalidate()
            let sorted = intervals.sorted()
            let frame = refresh * 1000
            let long = intervals.filter { $0 > frame * 1.5 }.count
            func q(_ p: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * p))] }
            print(String(format: "  %@ zoom %.2f: frame %.2f ms, interval median %.2f p95 %.2f max %.2f ms, long frames %d / %d",
                         model.mode.rawValue, model.zoom, frame, q(0.5), q(0.95), sorted.last ?? 0, long, intervals.count))
            NSApplication.shared.terminate(nil)
        }
    }
}

let arguments = CommandLine.arguments
if arguments.count > 1, arguments[1] == "tile" {
    let strokes = InkScene.make(count: 20000, samplesPerStroke: 120)
    for scale in [1.0, 2.0, 3.0] as [CGFloat] {
        let r = TileCost.measure(strokes: strokes, scale: scale)
        print(String(format: "  tile 512 pt @%.0fx: %d strokes, %.2f ms, %.1f MB", scale, r.strokes, r.ms, Double(r.bytes) / 1_048_576))
    }
} else if arguments.count > 1, arguments[1] == "animate" {
    MainActor.assumeIsolated {
        let mode = Mode(rawValue: arguments[2]) ?? .cachedPerStroke
        let zoom = CGFloat(Double(arguments[3]) ?? 1)
        let seconds = Double(arguments[4]) ?? 5
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let model = InkModel(strokes: InkScene.make(count: 20000, samplesPerStroke: 120), mode: mode)
        model.zoom = zoom
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1366, height: 1024), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: InkCanvas(model: model))
        _ = model.prepare(scale: window.backingScaleFactor)
        window.makeKeyAndOrderFront(nil)
        app.activate()
        let animator = Animator(model: model, window: window, seconds: seconds)
        objc_setAssociatedObject(app, "animator", animator, .OBJC_ASSOCIATION_RETAIN)
        animator.begin()
        app.run()
    }
} else {
    MainActor.assumeIsolated { run() }
}
#endif
