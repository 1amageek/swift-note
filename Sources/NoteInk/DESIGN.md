# Ink — Design (Stage I1)

Status: **proposal for review (2026-11-28).** Contracts are in [SPEC.md](SPEC.md).
As in NoteCore, the app owns the look of its tools: Ink draws strokes
and gives feedback that belongs to the surface; toolbars, tool pickers, color and
width controls are the app's views.

## 1. Who does what

```text
                 Apple Pencil                         finger
                      │                                  │
       ┌──────────────▼──────────────┐        ┌──────────▼──────────┐
       │ Ink Pencil recognizer        │        │ NoteCore             │
       │ (UIKit, pencil touches only) │        │ 1 finger: select,    │
       │  - on a Pencil-taking content│        │   move, resize       │
       │    → that content            │        │ 2 fingers: pan, zoom │
       │  - claimed by the app → app  │        └──────────────────────┘
       │  - otherwise → ink           │
       └──────────────┬──────────────┘
                      │ samples (world)
       ┌──────────────▼──────────────┐   commit   ┌──────────────────────┐
       │ live layer (UIKit, screen)  │ ─────────▶ │ ink layer in the     │
       │ active stroke + prediction  │  handoff   │ Canvas pass (tiles)  │
       └─────────────────────────────┘            └──────────────────────┘
```

## 2. Surface behavior

| Situation | What the user sees |
|---|---|
| Pencil touches empty surface or ink | A mark appears at the tip at once and follows it; the predicted tail is drawn ahead and corrected as samples arrive |
| Pencil lifts | The stroke stays exactly where it is; no flash, no shift, no change of width as it moves from the live layer to the tiles |
| Pencil touches a content the app marks as taking Pencil (a widget) | The content gets the touch; no ink |
| Pencil touches the edited content (its live view) | The content gets the touch |
| Palm rests on the screen while drawing | Nothing: no selection, no pan |
| Finger, one | Selects, moves, resizes contents (NoteCore, unchanged) |
| Fingers, two | Pan and zoom; ink stays aligned with contents |
| Finger drawing on (app setting) | One finger draws; two fingers pan and zoom; contents are selected with Pencil-free taps only when the app's tool is not a drawing tool (the app decides the mode) |
| Zoom out | Ink is drawn from coarser tiles; while sharper tiles are rendered the previous ones are shown scaled, never blank |
| Zoom in | The same, from finer tiles; a stroke is never shown blurrier than 2× magnification |

## 3. Tools (app-owned UI)

- The app chooses the current tool (pen, marker, eraser), color and width and passes
  it to Ink; Ink has no picker.
- Width is in screen points: a stroke looks as wide as the tool while drawn, at any
  zoom (SPEC I-D-4).
- Marker: translucent, does not darken where one stroke crosses itself.
- `InkTool.nibDiameter(force:)` gives the width a tool lays down on screen (a pen's at
  that force, 0.75 of its width without force; a marker's its width), so an app can mark
  where it will draw at the true size.
- Adaptive color: near-black ink follows the appearance (black on light, white on
  dark) when the app marks the color adaptive.
- Erasers (the app offers the kinds it wants, as PencilKit's tool picker does):

  | Eraser | While dragging | Lifting |
  |---|---|---|
  | Stroke (`vector`) | every stroke it touches is drawn dimmed, whole | they are removed, one undo step |
  | Pixel (`bitmap`) | the parts it passes over are drawn dimmed; tilting the Pencil widens it, like the side of a real eraser | those parts are removed; a stroke cut through the middle becomes two strokes; one undo step |
  | Pixel, fixed width (`fixedWidthBitmap`) | as pixel, always the chosen width | as pixel |

  A cut end is rounded, like a stroke's end. A cancelled drag removes nothing. Eraser
  width is in screen points at any zoom; the app may show its circle at the hover
  location.

## 4. Pencil gestures

- Double tap and squeeze (Apple Pencil Pro) are reported with the user's preferred
  action (switch to eraser, switch to previous tool, show palette, ignore); the app
  performs it. When the user set squeeze to a Shortcut, the app receives nothing.
- Hover (supported iPads): the app may show a preview of the tool at the hover
  location (for example a circle of the tool's width). Hover never draws or acts.

## 5. Feedback that belongs to the surface

- Live stroke: drawn above contents and selection decorations while active, so the
  tip is never hidden.
- Committed ink: below or above contents as the app places the layer (for example below
  widgets, or above nodes).
- No loading indicators for tiles; the scaled previous level stands in.

## 6. Out of scope for Stage I1

Lasso selection, ruler, shape recognition, handwriting recognition, textured brushes
(SPEC O-INK-9).

## 7. Mac

The mouse selects and moves contents as before. When the app turns on its drawing mode
(`allowsPointerDrawing`), a press draws (or erases) instead, except on a content that
takes Pencil; scrolling and pinching still pan and zoom. A tablet pen's pressure sets the
width as a Pencil's force does.
