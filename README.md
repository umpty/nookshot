<img src=".github/logo.svg" width="72" height="72" alt="">

# nookshot

Takes screenshots on macOS from the menu bar and keeps everything on the Mac.

Not released yet.

## Install and update

Needs macOS 15 or newer. Open the disk image and drag Nookshot to Applications. Do the same to update.

The application is not signed with an Apple certificate. When the disk image was downloaded with a browser, macOS refuses the first start: open System Settings, Privacy & Security, and click Open Anyway.

At the first start Nookshot asks for Screen & System Audio Recording, the one permission it needs. Click Allow, switch Nookshot on in System Settings, and click Reopen. At the first capture, and about once a month after that, macOS asks whether Nookshot may go on. After an update macOS wants this again, because the permission belongs to one build.

## Usage

| Keys | Takes |
|---|---|
| ⌃⌘4 | An area |
| ⌃⌘5 | A window |
| ⌃⌘3 | The screen under the pointer |
| ⌃⌘2 | The last area again |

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
| ⌘S | Save and close |
| ⌘W | Close |
| ⌘⌫ | Delete, also from the history |
| Drag | Give the file to another program |
| Swipe or drag to the edge | Close |

The last captures are in the menu under Recent.

## Configuration

Everything is in Settings: what happens after a capture, the side and size of the preview, the folder, the name, PNG or JPG with its quality, full or single density, the shadow of windows, and how many captures the history keeps. A name can use `{date}`, `{time}`, `{app}` and `{size}`.

Colours are converted to sRGB, so a picture looks the same on every display. An existing file is never replaced.

## Development

```sh
make check
make bundle
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
