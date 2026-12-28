<img src=".github/logo.svg" width="72" height="72" alt="">

# nookshot

Takes screenshots and recordings on macOS from the menu bar, marks them up at once and keeps everything on the Mac.

## Install and update

Needs macOS 15 or newer. Open the disk image of the [latest release](https://github.com/umpty/nookshot/releases/latest) and drag nookshot to Applications. To update, quit nookshot first and do the same.

The application is not signed with an Apple certificate. When the disk image was downloaded with a browser, macOS refuses the first start: open System Settings, Privacy & Security, and click Open Anyway.

At the first start nookshot asks for Screen & System Audio Recording, the one permission it needs for pictures. Click Allow, switch nookshot on in System Settings, and click Reopen. At the first capture, and about once a month after that, macOS asks whether nookshot may go on. After an update macOS wants this again, because the permission belongs to one build.

## Usage

| Keys | Takes |
|---|---|
| ⌃⌘4 | An area |
| ⌃⌘5 | A window |
| ⌃⌘3 | The screen under the pointer |
| ⌃⌘2 | The last area again |
| ⌃⌘6 | A recording. Again to stop |
| ⌃⌘7 | A recording of the screen under the pointer. Again to stop |

Settings, Shortcuts changes them, also to combinations that programs use themselves.

While taking an area the screen stands still, so open menus are in the picture:

- Drag to take an area. Hold space to move it.
- Click to take the window under the pointer.
- Press space before dragging to switch between area and window.
- Arrow keys and return do the same without a mouse. With shift, arrows go ten pixels.
- Escape cancels.

The picture waits in the corner, and goes nowhere until you say so. With the pointer on it:

| | |
|---|---|
| ⌘C | Copy and close |
| ⌘E | Edit. When ⌘E takes a capture: ⌘↩ |
| ⌘S | Save and close |
| ⌘W | Close |
| ⌘⌫ | Delete, also from the history |
| Drag | Give the file to another program |
| Swipe or drag to the edge | Close |

Nothing is lost by itself: a capture that you neither copied, saved, dragged, closed nor deleted is in the corner again after a restart or a crash. When there is no room for all of them, the older ones wait.

The last captures are in the menu under Recent, and open in the editor. With ⌥ held, Recent deletes them. All Captures shows every one of them: return opens, ⌫ deletes.

### Editor

| Key | Tool | | Key | Tool |
|---|---|---|---|---|
| A | Arrow | | T | Text |
| L | Line | | N | Numbered steps |
| R | Rectangle | | B | Blur |
| O | Ellipse | | X | Pixelate |
| P | Pen | | F | Solid cover |
| H | Highlighter | | S | Spotlight |
| V | Select | | C | Crop |

- Drag to draw. The new mark can be moved and resized right away, with the same tool in hand. Shift makes lines straight and areas square.
- 1 to 8 choose the colour, [ and ] the thickness. Each tool remembers its own.
- Click a mark to select it, ⌘ click with any tool. Arrow keys move it, ⌥ with arrow keys resizes it, ⌘D duplicates, ⌫ deletes.
- Without a mouse: return puts a mark in the middle, tab goes through them.
- ⌘Z and ⇧⌘Z undo and redo everything since the editor opened.
- Pinch or ⌘ scroll to zoom, scroll or drag with space to move. ⌘0 fits, ⌘1 is the real size.
- ⌘C copies and closes. ⌘S saves. ⌘⌫ deletes the capture. The file symbol can be dragged to another program. Escape closes, and the preview comes back when the picture went nowhere.

The picture that was taken stays in the history, and the marks stay objects: opened again, they can still be moved or removed.

**Blur and pixelate hide for good.** They are not made from what is below them, so nothing can be read back. [Why that matters](docs/brief.md#hiding-something-for-good).

### Recording

Drag to record an area, click a window to record it alone, or click beside all windows to record the screen. Before that, one key each changes how, for this one recording. What it starts with is in Settings.

| Key | |
|---|---|
| G | GIF in place of MP4 |
| S | System sound |
| M | Microphone. macOS asks once whether nookshot may use it |
| P | Pointer |
| C | Clicks |

While it runs, the menu bar shows a red dot, the time, and a microphone when that is on. Click it to stop, or press the keys again. Nothing of nookshot is in the recording. A window that is recorded alone has a sign of macOS in its title bar, in place of its buttons. An area drawn around the window has none.

It ends in the corner like a picture. ⌘C copies the file, and Edit opens it to cut the start and the end:

- Drag the grips, or press I and O where it should start and end. ⌘Z takes all of it again.
- Space plays, the arrow keys go frame by frame, with ⇧ by seconds.
- MP4 or GIF, and the width of a GIF, can still be changed here. Sound is only there when it was recorded.
- What is cut off is not in the file that you pass on. The history keeps the whole recording.

A recording is on the disk while it is made. When the Mac or nookshot stops in the middle, it is back at the next start, without its last seconds. It ends by itself before the disk is full.

Previews that nobody copied, saved, dragged or closed stay, also after a restart. Close All in the menu closes them at once.

## Configuration

Everything is in Settings: what happens after a capture, the side and size of the preview, the folder, the name, PNG or JPG with its quality, full or single density, the shadow of windows, how many captures the history keeps and how much space they take, and for recordings the format, H.264 or HEVC, frames per second, sound, pointer and clicks. H.264 goes up to 4096 pixels, and a larger screen is made smaller for it. A name can use `{date}`, `{time}`, `{app}` and `{size}`.

Colours are converted to sRGB, so a picture looks the same on every display. An existing file is never replaced.

The history lies in `~/Library/Application Support/Nookshot/History`, readable by you only. Time Machine leaves it out.

## Development

```sh
make check
make bundle
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
