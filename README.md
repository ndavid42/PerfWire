# PerfWire

A SketchUp extension for drawing the **hook-up wiring on a perfboard (THT / THD) model**.

You already have the board and the components modelled. PerfWire lets you click from mark to mark, or "drive" a wire with the keyboard like a game character (one hole forward, turn, go over another wire, down through a via), and it builds the wire as a real round tube. It also keeps a cut list, so you know how long each piece of wire has to be.

![PerfWire example](docs/images/example.png)

> **Status:** a personal project, version 0.5.1. Developed and used with SketchUp 2024 on Windows. Other versions and macOS are untested. Expect rough edges, and please report them.

## Features

- **Click routing**: click the start mark, click the following marks, finish. The cursor snaps to SketchUp inference points (endpoints, circle centres, guide points) on your marks.
- **Drive mode**: step along the hole grid with hotkeys: forward and back by one hole, turn 90 or 45 degrees, go up or down a level, go through a via. Type a distance (`3`, `2.5`, `6mm`) to move several holes at once.
- **Automatic hop-over**: where a new wire crosses an existing one it is lifted over it. Stacks of wires (a wire over a wire over a wire) are handled, and the whole stack is cleared.
- **Vias**: the wire goes through the board and continues on the other side. You can route both sides of the board.
- **Wires are real geometry**: every wire is a group on its own `PerfWire` tag with a colour material, a net name and stored lengths.
- **Cut list**: wire count, total length per colour, and a CSV export with real-size lengths (including stripping allowance).
- **Toolbar and menu**, with settings that apply immediately.
- **Built-in uninstall**, which helps because the extension is unsigned and the Extension Manager cannot remove it.

## Requirements and assumptions

- SketchUp 2024 (Ruby 3.2). Older versions may work but are untested.
- Your board and components are already modelled, and the hole positions are **marked** in the model in a way SketchUp can snap to (for example circle centres or edge endpoints). PerfWire does not search for holes.
- Many people model small parts larger than real (the author uses 10x). That is supported through the **model scale** setting (default 10). All "model mm" values below are measured in the SketchUp model; "real mm" values are real-world sizes.

## Installation

PerfWire is not signed, so SketchUp will ask you to allow it.

1. Download `perfwire.rbz` from the **Releases** page of this repository.
2. In SketchUp: **Extensions > Extension Manager > Install Extension**, pick the `.rbz`.
3. When SketchUp asks about an unidentified extension, choose to load it.
4. A **PerfWire** menu appears under **Extensions**, and a **PerfWire** toolbar. If the toolbar is not visible, enable it under **View > Toolbars > PerfWire**.

**Manual install** (if the Extension Manager gives trouble): close SketchUp, rename the `.rbz` to `.zip`, and extract it straight into your Plugins folder, so that `dave_perfwire.rb` and the `dave_perfwire` folder sit next to your other plugins:

- Windows: `%APPDATA%\SketchUp\SketchUp 2024\SketchUp\Plugins`
- macOS: `~/Library/Application Support/SketchUp 2024/SketchUp/Plugins`

**Uninstall:** use **Extensions > PerfWire > Uninstall PerfWire...** and restart SketchUp. It deletes the extension's files and offers to delete the wires in the open model too; otherwise they stay as ordinary groups. You can also delete `dave_perfwire.rb` and the `dave_perfwire` folder from the Plugins folder by hand.

## Quick start

1. Select the **Wire tool** (first toolbar button, or **Extensions > PerfWire > Wire tool**).
2. Click the **start mark**. A green marker means the cursor snapped to a mark; grey means a free point on the board surface.
3. Click the next marks, or drive with the keys (see below).
4. Finish with **Enter**, or by clicking the last point again. **Esc** cancels, **Backspace** undoes the last step.

The wire lies on the board face that faces the camera. To wire the solder side, orbit to the underside and click there.

Before the first click, typing a number in the value box (bottom right) and pressing Enter sets the wire **diameter** in model mm. After the first click, the same box takes a **forward distance** (see drive mode).

## Drive mode

Click a start mark with the Wire tool, then use the keys. A green arrow at the end of the wire shows where the next step goes. The status bar shows the heading (`X+`, `Y-`, `diagonal`, ...), the current level and the size of one hole step.

| Key | Action |
|---|---|
| `Up` / `W` | forward one hole |
| `Down` / `S` | back one hole |
| `Left` / `A` | turn left 90 degrees (hold `Shift`, or press `,`, for 45 degrees) |
| `Right` / `D` | turn right 90 degrees (hold `Shift`, or press `.`, for 45 degrees) |
| `PageUp` / `E` | go up one level (to pass over another wire) |
| `PageDown` / `Q` | go down one level |
| `V` | via: down to the board, through it, and continue on the other side |
| `G` | snap the heading to the nearest board axis (`X+`, `Y-`, ...) |
| number + `Enter` | forward that many holes: `3`, `2.5`, `-1` (back). A length such as `6mm` is read as real millimetres. A decimal comma is accepted. |
| `Backspace` | undo the last step, turn or level change |
| `Enter` | finish the wire |
| `Esc` | cancel the wire |
| `Home` / `End` / `C` | next / previous wire colour |
| `H` | automatic hop on / off |

Notes:

- The first heading is the first world axis (X, then Y, then Z) that lies in the board plane. "Left" is counter-clockwise as seen from the side the wire is on.
- One **level** is one wire diameter plus the hop clearance. Level 0 lies on the board.
- One hole step is `hole pitch x model scale`, which is 25.4 model mm with the defaults (2.54 mm pitch, scale 10).
- Mouse clicks still work and can be mixed with the keys.

## Hopping over other wires

With **Auto hop** on (the default), a segment that crosses another PerfWire wire at the same level is lifted over it: ramp up, run across, ramp down. If the crossing wires are themselves stacked, the new wire goes over the whole stack. If you raised the wire yourself with the level keys, it is not hopped again unless it still collides.

- While you route, an **orange X** in the preview marks where the tool thinks the new wire crosses another one.
- If a crossing is too close to a corner for a full ramp, the status bar reports a "tight" hop. Check those by eye.
- A new wire that starts close to the height of existing wires on the same side joins their height (within 5 model mm), so all wires on one side of the board sit at the same level.
- Only wires made by PerfWire are considered, not component leads or other geometry.

## Settings

**Extensions > PerfWire > Wire settings...** (second toolbar button). Changes apply at once, even while the tool is running.

| Setting | Meaning | Default |
|---|---|---|
| Wire diameter | model mm, from 0.2 to 14 | 8 |
| Lift above surface | extra height of the wire above the board, model mm | 0 |
| Colour | red, black, blue, green, yellow, white, orange, brown, grey, tinned (silver) | red |
| Net name | optional label stored on the wire and used in its name | empty |
| Model scale | how many times larger than real the model is | 10 |
| Board thickness for vias | model mm; how far a via goes through the board | 16 |
| Auto hop over crossing wires | yes / no | yes |
| Hop clearance | extra space between a hop and the wire below, model mm | 0.5 |
| Only snap to marks | refuse clicks that are not on a snap point | no |
| Extra length per end | real mm, added to each end in the cut list | 5 |
| Round sides | number of sides of the round tube, 6 to 24 | 12 |
| Hole pitch | real mm, used by the drive keys | 2.54 |

![PerfWire settings](docs/images/settings.png)

## Menu and toolbar

Toolbar buttons, left to right: **Wire tool**, **Wire settings**, **Auto hop** (shown pressed while on), **Hide / show wires** (shown pressed while hidden), **Wire list / cut lengths**, **Drive keys help**.

Menu only: **Select all wires**, **Edit selected wires (net / colour)**, **Delete all wires**, **Uninstall PerfWire**.

## Wire list and CSV export

**Wire list / cut lengths** shows the number of wires and the total cut length per colour, then offers a CSV export with these columns: `Name; Net; Colour; Segments; Length_mm; Cut_length_mm`.

- Lengths are real-size: the model length divided by the model scale the wire was drawn with. The cut length adds the extra length at both ends.
- The file is UTF-8 with a byte-order mark, separated by `;` with a decimal comma, which suits a Hungarian-locale Excel. For an English-locale Excel, set `CSV_SEP = ','` and `CSV_DECIMAL = '.'` at the top of `src/dave_perfwire/main.rb`.

## Troubleshooting

- **A key does nothing.** SketchUp may use that letter for its own tool shortcut. Use the arrow keys, `PageUp` and `PageDown` instead, which have no default shortcut. To see what SketchUp sends, open the Ruby Console (**Window > Ruby Console**) and run `DaveTools::PerfWire.debug_keys = true`. The tool then prints every key code it receives.
- **No hop happens.** Before you click the start mark, the status bar shows how many other wires the tool knows (`auto-hop (ON, N wires known)`). If N is 0, no wires were found. The Ruby Console also lists each hop with the wires it hops over.
- **Wires look slightly broken at tight corners.** Paths with very short or sharply reversing segments are built from separate cylinders instead of a single tube, which can leave small gaps. The Ruby Console notes when this happens.
- **Anything else:** messages from the extension start with `[PerfWire]` in the Ruby Console. Please include them in bug reports, along with the SketchUp version.

## Known limitations

- Unsigned; not on the Extension Warehouse.
- Hop-over only considers PerfWire wires.
- A via has a fixed depth (the board thickness setting). It is not detected from the model.
- Hole positions come from snapping, not detection. Drive-mode steps follow the hole pitch setting, so a model whose pitch differs from `pitch x scale` will drift from the marks.
- Tested by one person on one kind of model. Reports and pull requests are welcome.

## Building from source

The source lives in `src/`. An `.rbz` is a zip with the loader file at its top level:

```
# Windows 10 / 11 (PowerShell or cmd)
tar --format=zip -cf perfwire.rbz -C src dave_perfwire.rb dave_perfwire

# Linux / macOS
cd src && zip -r ../perfwire.rbz dave_perfwire.rb dave_perfwire
```

```
src/
  dave_perfwire.rb          loader: registers the extension
  dave_perfwire/
    main.rb                 menu, toolbar, commands, CSV export, uninstall
    settings.rb             saved settings and the settings dialog
    wire_tool.rb            the Wire tool: picking, drive mode, preview
    crossing.rb             hop-over planning
    wire_builder.rb         builds the wire tube and stores its data
    icons/                  toolbar icons
```

## License

See the [LICENSE](LICENSE) file.

---

*Built with the help of Claude (Anthropic)*
