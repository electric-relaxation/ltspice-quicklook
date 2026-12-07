# LTspice rendering notes

How LTspice 17.2.4 (macOS) draws schematics, as measured from screenshots of the fixtures in
`Fixtures/calibration/` (captured with `scripts/ltspice-snap.sh`, compared with `scripts/overlay.py`).
Values are in schematic units unless marked "pt" (screen points, constant at any zoom).

## Coordinates and transforms
- y grows downward. `R90` rotates clockwise on screen: (x, y) → (−y, x). `M*` rotates, then negates x.
- Symbol text never renders upside down or mirrored. The text keeps the area the rotated text would
  cover but is redrawn horizontal or vertical (bottom-to-top), with the justification flipped to match
  (`Justification.placed(in:)`, table in `GeometryTests.swift`).
- `.asc` WINDOW lines override the `.asy` WINDOW with the same number. Their coordinates are in the
  symbol's unrotated frame.
- Logos (`TEXT … LT` / `TEXT … ADI` in a symbol) are always upright and keep a fixed size regardless of the
  TEXT size index.

## Text
- Font: Geneva. Size index 0–7 → 22 × {0.625, 1, 1.5, 2, 2.5, 3.5, 5, 7} × 2/3 (index 2 = 22 units).
- Line box = font ascent above the baseline to descent below (Geneva 22: 22 / 5.5).
  - Left/Right/Center center the first line's box on the anchor.
  - Top puts the box top on the anchor.
  - Bottom puts the last line's box bottom on the anchor (the block grows upward).
- Line pitch: one font size (22 at index 2).
- Vertical text sits descent/2 (2.75) further right than the box-centered position.
- Size 0 is a real (tiny) size, not "hidden". Third-party libraries use it for every label.
- Component values show a `u`/`U` that directly follows a digit as `µ` ("10uF" → "10µF", "1u5" → "1µ5").
  Comments and directives are left as written.
- Text colors: component text 5, flag text 6, directives 7, comments 8 (indices into `SchematicColorN`).

## Lines and shapes
- Lines are 1 pt (`SchPenWidth`) at every zoom. "Wide" draws at the same width as Normal.
- Dash patterns in pt, butt caps: 1 = [8,3], 2 = [3,3], 3 = [8,3,3,3], 4 = [8,3,3,3,3,3].
- CIRCLE is an ellipse inscribed in its box. ARC is an elliptical arc in its box, drawn counter-clockwise
  on screen from start to end.
- Symbol RECTANGLEs are filled with "component fill" (color 4, pale yellow) only when the symbol's
  Prefix is `X` (subcircuits). Plain, BLOCK-type and C/V-prefix rectangles are not filled.
- `.asc` LINE/RECTANGLE/CIRCLE/ARC use the component body color (2).
- Colors are COLORREF (0x00BBGGRR) in `com.analog.LTspice.App` prefs. They display as sRGB, so a
  screenshot on a P3 display shows sRGB (0,0,255) as (0,0,245).

## Connectivity markers
- Junction: a filled square 10 units on a side where three or more connections meet. Connections are
  wire ends and pins; a wire passing through counts twice. Crossing wires without an end get no junction.
- Unconnected pin or flag: an open 4×4-unit square, white fill, 1 pt outline in color 9.

## Flags (FLAG / IOPIN)
- Ground (`0`): a triangle with base half-width 14 and height 14. The base sits on the point, and it
  points away from the attached wire (down when there is no wire).
- `COM`: an open chevron with arms 14 back and 14 across. Its tip is on the point and it points away
  from the wire.
- Net label text touches the point (no gap):
  - Exactly one wire end attached: the text runs away from it (Left / Right / VLeft / VRight).
  - On a horizontal wire's interior, at a corner, or free: centered above the point (Bottom).
  - On a vertical wire's interior: vertical text left of the wire (VBottom).
  - On a symbol pin with no wire: away from the symbol body.
- `$G_` (global) labels get a dashed box around the text, padded about 12 units on the far side.
- Port (IOPIN) outline = the text's line box plus pointed ends. The tip is about 10.5 units long; the
  box is the text width plus about 6.
  - In: tip at the connection.
  - Out: flat at the connection, tip at the far end; the text starts 2.3 units in.
  - BiDir: tips at both ends.
- DATAFLAG: its expression (or `???` when empty) in wire color, Left-justified 4 units right of the point.

## Symbol lookup
1. The schematic's folder, by path, then by basename.
2. `lib/sym/<path>.asy`, case-insensitive.
3. Anywhere under `lib/sym` by basename: the **first match in directory-enumeration (readdir) order**.
   It is not alphabetical and does not prefer ADI folders. For example, `AD8397` resolves to
   `Bordodynov/ZZZ/OpAmp/ad8397.asy`, while `diac` resolves to `Misc/DIAC.asy`. Verified on 10
   ambiguous names (`Fixtures/calibration/zoom/z-resolve*.asc`).

## Not replicated
- LTspice's zoom-to-fit ignores some text extents. The preview always includes all text.
- Grid dots (off by default in LTspice).

# Waveform viewer (.raw)

Measured against LTspice's waveform window for `lt8362.raw` and `Fixtures/waveforms/*.raw`.

## File format
- Header: UTF-16LE without a BOM (ASCII in old files), ending with `Binary:` or `Values:`.
- Binary real data: the first variable is a float64, the rest float32 (all float64 with the `double` flag).
  `complex` stores two float64 per value. `fastaccess` is column-major.
- Use the absolute value of time (negative values are a compression flag).
- `stepped`: runs are concatenated; a new run starts where the x value returns to its first value.
- A stepped `.op.raw` lists the step parameter as its first variable.

## Plot settings (.plt)
- One section per analysis. **Panes appear in reverse file order** (the first pane in the file is drawn
  at the bottom).
- A trace id's low byte selects `WaveColor<n>` (2–13).
- Traces LTspice can't evaluate (for example a subcircuit current that wasn't saved) are left out,
  along with their label and axis.
- `Active Pane:` uses the axis color (`WaveColor1`, 175 gray); the other panes use `InActiveAxisColor` (150).
- Axis tuples are `(prefix, decimals, min, step, max)`. Labels start at `min` and use step × {1, 2, 5, 10…},
  the smallest multiple that keeps labels at least ~16.5 pt apart.
- AC magnitude axes are stored as linear gain (`Log: x 2 …` means dB) and drawn in dB. Phase is in degrees on
  the right axis, as a dashed curve in the trace's color.
- `GridStyle: 1`: dotted grid ([3,3] pt) in `GridColor` at the label ticks, plus 2–9 minor lines per log decade.
- macOS LTspice can leave garbage after the last section. It's ignored.

## Look
- Black background (`WaveColor0`); Menlo 14 labels.
- Traces are 1.5 pt per `PlotLineThickness` step. Stepped runs share one color.
- Each pane has an empty row (16.5 pt) above it holding the trace names: centered for one trace, at
  (i + ½)/n of the width for n traces, in trace colors.
- 7 pt tick marks; labels right-aligned left of the frame (right axis: left-aligned to the right). X labels
  appear under the bottom pane only.
- No `.plt`: LTspice shows an empty plot. The preview instead plots up to 12 top-level node voltages.
- `.op.raw`: LTspice shows an empty plot. The preview lists the values instead.
