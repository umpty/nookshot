# Architecture

## Context

Nookshot is a menu bar application. It talks to:

- the window server, through ScreenCaptureKit for pictures and the window list for positions;
- the keyboard, through Carbon hot keys, which need no permission;
- the clipboard, the folder the user chose, and its own folders in the library of the user.

It never opens a network connection. The live tests look for one.

## Components

| Component | Responsible for | May depend on |
|---|---|---|
| `NookshotCore` | Values and rules: pictures and files, the selection, the editor and its marks, hiding, shortcuts, names, preferences, history. No windows | The system frameworks for pictures and files |
| `NookshotInterface` | Views, windows, `Capturer`, which takes a picture, `Captures`, which owns every capture that is on the screen as a preview or in an editor, and `Application`, which connects the parts. Reaches the system only through the protocols in `Platform.swift` | `NookshotCore` |
| `NookshotSystem` | The real screen, hot keys, clipboard, keyboard layout and login item. The only target with unsafe code, apart from two marked lines | `NookshotCore`, `NookshotInterface` |
| `NookshotApp` | Hands the real system to `Application` and starts it | All |

Everything above the protocols is tested with made pictures and without a window on a screen. What is below them is tested by the live tests in `live/`, which use the packaged application on a worker.

## Concurrency

The main actor owns all state that is shown. Work on pixels and files runs in `@concurrent` functions on values that can be sent. The history on disk is an actor. There are no locks and no queues of our own.

## Data

| What | Where | Format |
|---|---|---|
| Preferences | The defaults of `io.github.umpty.nookshot` | One key for each preference. One that cannot be read falls back alone |
| History | `~/Library/Application Support/Nookshot/History/<id>/` | `picture.png` as it was taken, `capture.json`, and `drawing.json` with the marks once there are any. Both have a `version`. What another version wrote is left alone |
| Files to drag out | `~/Library/Caches/io.github.umpty.nookshot/Files/<id>/` | The file as it would be saved. Removed a day later at the next start |

The history is readable by its owner only, holds the last 50 captures unless set otherwise, and is empty when it is off. Delete removes a capture from the history and the cache.

## Flows

**An area.** The hot key arrives. The window list and a picture of every display are taken before anything is shown, so menus and hover states are in it. A panel that does not activate the application covers each display with its picture. The selection is a value, `TargetSelector`, that turns mouse and keys into an area or a window. The area is cut out of the frozen picture, converted to sRGB and shown in the corner. The bytes for the clipboard and the file are made in the background from that moment on, so that copying does not wait.

**A window.** The same, but a click takes the window by itself, without what covers it, with or without its shadow. When it closed in the meantime it is cut out of the frozen picture.

**A preview.** A panel that never takes the keyboard. While the pointer is on it, its keys are registered as hot keys, and released when it leaves. So they work without taking the focus from the program in use. The windows of previews are left out of every picture by their number.

**A change in the editor.** `Editor` is a value that turns mouse and keys into a `Drawing`: marks from back to front, and a crop. Every earlier drawing is kept, and undo goes back to it. A drag, a run of arrow keys and the typing of a text are one step. After each step the drawing is written next to the picture in the history, so closing loses nothing and asks nothing. Only when the history is off or cannot be written does the window ask.

**A result.** The picture is cut to its crop, the hidden areas are replaced by what `Redaction` makes, and the other marks are drawn on top, into one new picture. Clipboard, file, preview and drag all get that one. The file that was made for the preview before the editing is removed.

**On the screen** the picture is a layer of its own that the graphics card scales, and the marks are drawn above it by the same code that makes the result. A test compares both.

**The list of windows can be a moment behind.** A panel that was just shown is missing in it for a few milliseconds, and would then be in the picture. So a list is only used when it has every panel that is on the screen.

**Pictures of the screen are asked for in two steps.** Listing what is on the screen takes about 10 ms, and is done whenever a window of ours appears, so a capture only waits for the picture.

## Threats

| Asset | Entry point | Trust boundary | Threat | Defence |
|---|---|---|---|---|
| What is on the screen | The permission to record it | The system gives it to one signature | Another program poses as Nookshot | See Signature in [brief.md](brief.md#signature) |
| What is on the screen | History and cache | Other users of the machine | Reading old captures | Folders for the owner only, a limit, an off switch, delete removes both |
| What was hidden | A file or a copy that is passed on | The person who gets it | Reading it back from a blur, a layer, the metadata or an earlier file | Nothing below a hidden area is read, one flat picture, see [brief.md](brief.md#hiding-something-for-good) |
| Files of the user | Name pattern, and the name of an application in it | An application chooses its own name | Writing outside the folder, hiding the real name | Slashes, control and direction characters are replaced, a leading dot is removed, the length is limited |
| Files of the user | Saving | Files that exist | Replacing one | A complete temporary file gets a free name in one step. No file is ever replaced |
| The application | Preferences and history on disk | Another program of the same user | Values that make it fail | Each value is checked on its own and falls back. Unknown folders in the history are ignored and never removed. Marks with impossible numbers are refused, and the picture then opens as a capture of its own |

Out of scope: a program that already runs as the same user, which can read the history and the clipboard. Content that its owner protects against recording is black in the picture, and stays so.

## Constraints

macOS 15, 26 and 27, on Apple silicon and Intel. The live tests run on Apple silicon.

| Budget | Target | Measured on workers without a graphics card | By |
|---|---|---|---|
| From shortcut to overlay, median of ten | under 150 ms | 40 to 90 ms. The first one after a start 55 to 370 ms | `live/driver.swift` |
| From preview to editor | under 400 ms | 160 to 450 ms, median 230 ms | `live/driver.swift` |
| A frame while drawing on a picture of 5120 by 2880 pixels | under 33 ms | 21 ms at worst, on an Apple M4 Max held back to its slow cores | by hand |
| From letting go to the preview | under 250 ms | at most 43 ms | `live/driver.swift` |
| Processor when idle for 20 s | under 0.1 s | 0.01 to 0.07 s | `live/run.sh` |
| Memory after the live tests | under 150 MB | 57 to 60 MB | `live/run.sh` |
| Disk image | under 5 MB | 1.1 MB | `make bundle` |

## Design tokens

`Sources/NookshotInterface/Theme.swift`. Everything that lies on a picture has the same colours in light and dark, because the picture below can have any. All other surfaces and controls are those of the system.
