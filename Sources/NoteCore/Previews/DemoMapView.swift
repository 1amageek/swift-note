#if DEBUG
import MapKit
import _MapKit_SwiftUI
import SwiftUI

/// A map content: a real `Map` while live (double click to pan and zoom), a poster from
/// `MKMapSnapshotter` in the Canvas. The map keeps its identity (`.persistent`) because
/// MapKit's renderer does not survive remounting reliably, and the region lives in the
/// app's data so the poster and a remounted map show the same place.
struct DemoMapView: View {
    @Bindable var item: DemoItem

    var body: some View {
        LiveNode(mount: .persistent) { live in
            DemoLiveMap(item: item, isInteractive: live.isInteractive)
        } placeholder: {
            ZStack {
                Color(white: 0.9)
                Image(systemName: "map").font(.largeTitle).foregroundStyle(.secondary)
            }
        }
        .overlay(alignment: .bottomLeading) {
            Text("Double-click to use the map")
                .font(.caption2).padding(4)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
                .padding(6)
        }
    }
}

private struct DemoLiveMap: View {
    @Bindable var item: DemoItem
    let isInteractive: Bool

    @Environment(\.noteLivePosterContext) private var poster
    @State private var position: MapCameraPosition

    init(item: DemoItem, isInteractive: Bool) {
        self.item = item
        self.isInteractive = isInteractive
        // Start at the app's region, so the map never reports a default camera first.
        _position = State(initialValue: .region(Self.region(item.mapRegion)))
    }

    var body: some View {
        Map(position: $position, interactionModes: isInteractive ? .all : [])
            .onMapCameraChange(frequency: .onEnd) { context in
                // Only the user's panning and zooming changes the stored region.
                guard isInteractive else { return }
                item.mapRegion = DemoMapRegion(
                    latitude: context.region.center.latitude, longitude: context.region.center.longitude,
                    latitudeDelta: context.region.span.latitudeDelta, longitudeDelta: context.region.span.longitudeDelta
                )
            }
            .onAppear {
                let item = item
                poster?.registerPosterProvider { await Self.snapshot(item) }
            }
    }

    static func region(_ region: DemoMapRegion) -> MKCoordinateRegion {
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: region.latitude, longitude: region.longitude),
            span: MKCoordinateSpan(latitudeDelta: region.latitudeDelta, longitudeDelta: region.longitudeDelta)
        )
    }

    /// The poster: the app's region rendered by MapKit, without screen capture.
    @MainActor
    static func snapshot(_ item: DemoItem) async -> NoteLiveSnapshot? {
        let options = MKMapSnapshotter.Options()
        options.region = region(item.mapRegion)
        options.size = item.frame.size
        let scale: CGFloat = 2
        #if os(macOS)
        options.appearance = NSAppearance(named: .aqua)
        #else
        options.traitCollection = UITraitCollection(displayScale: scale)
        #endif
        do {
            let snapshot = try await MKMapSnapshotter(options: options).start()
            #if os(macOS)
            var rect = CGRect(origin: .zero, size: snapshot.image.size)
            guard let image = snapshot.image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
            let pixelScale = CGFloat(image.width) / max(item.frame.width, 1)
            #else
            guard let image = snapshot.image.cgImage else { return nil }
            let pixelScale = snapshot.image.scale
            #endif
            return NoteLiveSnapshot(cgImage: image, scale: pixelScale)
        } catch {
            // The note reports a missing poster; the map stays live until one exists.
            return nil
        }
    }
}
#endif
