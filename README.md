# LTspice Quick Look

A macOS Quick Look extension that previews LTspice files the way LTspice draws them:

- **`.asc` schematics**, with symbols from your LTspice library (`~/Library/Application Support/LTspice/lib/sym`)
  or next to the schematic, and your LTspice color settings.
- **`.raw` simulation results**, drawn like LTspice's waveform window using the `.plt` saved next to them.
  Without a `.plt`, all node voltages are plotted. `.op.raw` files show a table of values. Camera RAW photos
  (macOS treats `.raw` as Panasonic RAW) still preview normally.
- **`.plt` plot settings** show the saved plot when a `.raw` file with the same base name is in the same folder.
  Without the matching file, the preview shows the document icon and file details with a note explaining how to see the plot.

## Screenshots

| Schematic preview (`.asc`) | Plot preview (`.plt` and `.raw`) |
| --- | --- |
| [![Finder Quick Look showing an LT8362 circuit schematic](Assets/ltspice-schematic-preview.png)](Assets/ltspice-schematic-preview.png) | [![Finder Quick Look plotting the output voltage V(out) and enable voltage V(en) over time](Assets/ltspice-plot-preview.png)](Assets/ltspice-plot-preview.png) |

## Install

On macOS 14 or later, download the **LTspice-Quick-Look** ZIP under **Assets** on the
[latest GitHub release](https://github.com/electric-relaxation/ltspice-quicklook/releases/latest).
Unzip it, move **LTspice Quick Look.app** to **Applications**, and open it once.
Then select an LTspice file in Finder and press **Space** to preview it.

### Build from source

Requires Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and an Apple Development certificate
(team set in `project.yml`).

```bash
make install
```

This builds the app, copies it to `~/Applications`, and registers and enables the extension. If previews don't
appear, enable **LTspice Preview** in System Settings › General › Login Items & Extensions › Quick Look.
