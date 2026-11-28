# Ink rendering — measurement

Standalone package (not part of `swift-note`'s products) that measures candidate ways
to draw committed Pencil ink in the note's SwiftUI `Canvas` pass. It decides the
rendering design of [Sources/NoteInk/SPEC.md](../../Sources/NoteInk/SPEC.md) (I-R-1, O-METAL).

## Scene

Synthetic dense handwriting: 20,000 strokes of 120 samples (about half a second of
Pencil input at 240 Hz each), 40 columns × 500 rows of 40 × 30 pt cells, three colors,
widths 1.5 / 2.5 / 4 pt, pressure-varying width. Window 1366 × 1024 pt (an 11-inch
iPad in landscape). Visible strokes: 1,206 at zoom 1, 5,480 at zoom 0.25.

## Run

```bash
cd Verification/InkRendering
env -u TOOLCHAINS swift build -c release
.build/release/InkBench 20000 120          # per-pass main-thread cost
.build/release/InkBench animate <mode> <zoom> <seconds>   # frame intervals while panning
.build/release/InkBench tile               # raster cost of one dense tile
```

Modes: `outlineEveryPass`, `cachedPerStroke`, `cachedPerTile`, `rasterTiles`.

## Results (2026-11-28, Apple M4 Max, macOS 27.2, 120 Hz display)

### Frame intervals during a continuous pan (display link moves the viewport every frame)

This is the deciding measurement: it includes the render server and GPU work that
the main-thread pass time below does not.

| Mode | Zoom 1 (1,206 visible) | Zoom 0.25 (5,480 visible) |
|---|---|---|
| Vector fill per stroke (`cachedPerStroke`) | median 8.33 ms, 2 / 475 long frames | **median 17.19 ms, p95 23.59 ms, 196 / 229 long frames** |
| Vector fill merged per tile and color (`cachedPerTile`) | median 8.33 ms, 3 / 474 long | **median 16.68 ms, p95 21.98 ms, 217 / 230 long** |
| Raster tiles (`rasterTiles`) | median 8.33 ms, 2 / 479 long | **median 8.33 ms, p95 8.33 ms, 0 / 480 long** |

A long frame is an interval over 1.5 × the 8.33 ms frame. The isolated long frames
at zoom 1 occur at the start of a run in every mode.

### Main-thread cost of one pass (mutate, layout, display)

Records drawing commands only; rasterization happens later on the render server.

| Mode | Zoom 1 | Zoom 0.25 | Live stroke drawn in the same Canvas, per event |
|---|---|---|---|
| Outline built every pass | 7.42 ms | 33.87 ms | 7.28 ms |
| Cached outline per stroke | 0.29 ms | 1.19 ms | 0.27 ms |
| Cached per tile | 0.02 ms | 0.04 ms | 0.03 ms |
| Raster tiles | 0.02 ms | 0.03 ms | 0.03 ms |

Outline geometry: 4.0 µs per 120-sample stroke (0.03 µs per sample).

### Tile raster cost (Core Graphics, one dense 512 pt tile, 241 strokes)

| Scale | Time | Memory |
|---|---|---|
| 1× | 5.34 ms | 1.0 MB |
| 2× | 7.43 ms | 4.0 MB |
| 3× | 9.33 ms | 9.0 MB |

## Conclusions

- Vector paths for every visible stroke keep 120 Hz only while few strokes are visible;
  zoomed out they halve the frame rate, and merging paths does not help (the cost is
  rasterizing path coverage every frame, not the number of fill calls).
- Raster tiles keep 120 Hz at both zooms: a frame draws a few images.
- Rasterizing a dense tile costs milliseconds, so tiles are rendered off the main
  thread and only changed tiles are redrawn.
- Building outlines every pass is too costly on the main thread; outlines are cached
  per stroke.

## Not covered (evidence is this Mac only)

- iPad GPU and CPU (target hardware): the same runs on an iPad are pending.
- Pencil input-to-display latency of the live stroke: needs a real Pencil on an iPad.
- Whether a UIKit layer and the SwiftUI Canvas change in the same displayed frame
  (the live-to-committed handoff): needs frame capture on an iPad.
