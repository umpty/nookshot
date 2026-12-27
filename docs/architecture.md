# Architecture

## Context

Nookshot is a menu bar application. It talks to:

- the window server, through ScreenCaptureKit for pictures, recordings and sound, and the window list for positions;
- the keyboard, through Carbon hot keys, which need no permission;
- the clipboard, the folder the user chose, and its own folders in the library of the user.

It never opens a network connection. The live tests look for one.

## Components

| Component | Responsible for | May depend on |
|---|---|---|
| `NookshotCore` | Values and rules: pictures and files, the selection, the editor and its marks, hiding, shortcuts, names, preferences, history. No windows | The system frameworks for pictures and files |
| `NookshotFilm` | Recordings as files: `FilmWriter`, which writes while the recording goes on, `Film`, which reads one, and its export to MP4 and GIF. Knows nothing of the screen | `NookshotCore`, AVFoundation |
| `NookshotInterface` | Views and windows. `Capturer` takes a picture, `Recorder` makes a recording, `Captures` and `Films` own what is on the screen as a preview or in a window, and `Application` connects the parts. Reaches the system only through the protocols in `Platform.swift` | `NookshotCore`, `NookshotFilm` |
| `NookshotSystem` | The real screen, camera, hot keys, clipboard, keyboard layout and login item | `NookshotCore`, `NookshotFilm`, `NookshotInterface` |
| `NookshotApp` | Hands the real system to `Application` and starts it | All |

Everything above the protocols is tested with made pictures and without a window on a screen. What is below them is tested by the live tests in `live/`, which use the packaged application on a worker.

## Concurrency

The main actor owns all state that is shown. Work on pixels and files runs in `@concurrent` functions on values that can be sent. The history on disk is an actor. Frames and sound of a recording arrive on a queue that ScreenCaptureKit asks for, and `FilmWriter` keeps its state in one lock, because it is told from there and from the main actor. An export has threads of its own: reading a film blocks until the system has decoded something, and on a machine with three cores three exports at once took all the threads that the system needed for that. Unsafe code is limited to calls of the system that hand over pointers, and each one says why it holds.

## Data

| What | Where | Format |
|---|---|---|
| Preferences | The defaults of `io.github.umpty.nookshot` | One key for each preference. One that cannot be read falls back alone |
| History | `~/Library/Application Support/Nookshot/History/<id>/` | `picture.png` as it was taken, `capture.json`, and `drawing.json` with the marks once there are any. A recording has `recording.mov` in place of the picture, and `cut.json` with the part that is wanted. All of them have a `version`. What another version wrote is left alone |
| Files to drag out | `~/Library/Caches/io.github.umpty.nookshot/Files/<id>/` | The file as it would be saved, also what was copied of a recording. Removed when the preview closes. What another program took is removed a day later |

The history is readable by its owner only, left out of Time Machine, and holds the last 50 captures and 5 GB unless set otherwise. A capture is open until somebody copied, saved, dragged, closed or deleted it. An open one, one that is still being recorded and one that cannot be read are never removed by a limit, also when the history is off. Whatever is open when the application starts is a preview again.

Nothing is removed at a start before every other copy of the application has ended, because it may still write to the same folder. A recording grows as `recording.mov` and becomes `recording.mp4`, which takes its place. Files to drag out share the bytes of the history where the file system can. They are removed when the preview closes, unless another program took them.

## Flows

**An area.** The hot key arrives. The window list and a picture of every display are taken before anything is shown, so menus and hover states are in it. A panel that does not activate the application covers each display with its picture. The selection is a value, `TargetSelector`, that turns mouse and keys into an area or a window. The area is cut out of the frozen picture, converted to sRGB and shown in the corner. The bytes for the clipboard and the file are made in the background from that moment on, so that copying does not wait.

**A window.** The same, but a click takes the window by itself, without what covers it, with or without its shadow. When it closed in the meantime it is cut out of the frozen picture.

**A preview.** A panel that never takes the keyboard. While the pointer is on it, its keys are registered as hot keys, and released when it leaves. So they work without taking the focus from the program in use. The windows of previews are left out of every picture by their number.

**A change in the editor.** `Editor` is a value that turns mouse and keys into a `Drawing`: marks from back to front, and a crop. Every earlier drawing is kept, and undo goes back to it. A drag, a run of arrow keys and the typing of a text are one step. After each step the drawing is written next to the picture in the history, so closing loses nothing and asks nothing. Only when the history is off or cannot be written does the window ask.

**A result.** The picture is cut to its crop, the hidden areas are replaced by what `Redaction` makes, and the other marks are drawn on top, into one new picture. Clipboard, file, preview and drag all get that one. The file that was made for the preview before the editing is removed.

**A recording.** Choosing works as for an area, with what can be changed about it at the bottom. Then ScreenCaptureKit sends frames whenever something changes, with everything of ours left out except ordinary windows. `FilmWriter` compresses them at once into a QuickTime movie in the history, which is written in fragments of two seconds: each one can be played without what comes after it. A frame is repeated every second while nothing moves, and a silent track is filled with silence, because a file only goes on when every track does.

**The end of a recording.** The keys, a click in the menu bar, a window that closes, less than 500 MB on the disk, or quitting. The movie is completed and becomes a capture like others. When the program is killed there is no end, so `capture.json` still says that the recording goes on. At the next start, once no other copy is running, such recordings are read up to their last fragment and shown again.

**A file of a recording.** An MP4 of the whole recording takes the frames as they are and mixes the sound into one track. When a part is cut out, its frames are compressed again, because a frame in the middle needs those before it, and they would stay in the file. A GIF has one palette for the whole film, so that nothing flickers, and each picture only holds what changed since the last one.

**On the screen** the picture is a layer of its own that the graphics card scales, and the marks are drawn above it by the same code that makes the result. A test compares both.

**The list of windows can be a moment behind.** A panel that was just shown is missing in it for a few milliseconds, and would then be in the picture. So a list is only used when it has every panel that is on the screen.

**Pictures of the screen are asked for in two steps.** Listing what is on the screen takes about 10 ms, and is done whenever a window of ours appears, so a capture only waits for the picture.

## Threats

| Asset | Entry point | Trust boundary | Threat | Defence |
|---|---|---|---|---|
| What is on the screen | The permission to record it | The system gives it to one signature | Another program poses as Nookshot | See Signature in [brief.md](brief.md#signature) |
| What is heard | The microphone | The system asks | Recording without being noticed | Off until it is switched on, and asked for only then. While it is on, macOS shows its own sign, and the menu bar the time |
| What is on the screen | History and cache | Other users of the machine | Reading old captures | Folders for the owner only, a limit, an off switch, delete removes both |
| What was hidden | A file or a copy that is passed on | The person who gets it | Reading it back from a blur, a layer, the metadata or an earlier file | Nothing below a hidden area is read, one flat picture, see [brief.md](brief.md#hiding-something-for-good) |
| What was cut off | A recording that is passed on | The person who gets it | Finding frames or sound from before the start | A part is compressed again and holds nothing else. A test counts its frames |
| Files of the user | Name pattern, and the name of an application in it | An application chooses its own name | Writing outside the folder, hiding the real name | Slashes, control and direction characters are replaced, a leading dot is removed, the length is limited |
| Files of the user | Saving | Files that exist | Replacing one | A complete temporary file gets a free name in one step. No file is ever replaced |
| The application | Preferences and history on disk | Another program of the same user | Values that make it fail | Each value is checked on its own and falls back. Unknown folders in the history are ignored and never removed. Marks with impossible numbers are refused, and the picture then opens as a capture of its own |

Out of scope: a program that already runs as the same user, which can read the history and the clipboard. Content that its owner protects against recording is black in the picture, and stays so.

## Constraints

macOS 15, 26 and 27, on Apple silicon and Intel. The live tests run on Apple silicon.

| Budget | Target | Measured on workers without a graphics card | By |
|---|---|---|---|
| From shortcut to overlay, median of ten | under 150 ms | 40 to 90 ms. The first one after a start 55 to 370 ms | `live/main.swift` |
| From preview to editor, median of seven | under 400 ms | 90 to 300 ms. A single one up to 710 ms | `live/main.swift` |
| A frame while drawing on a picture of 5120 by 2880 pixels | under 33 ms | 21 ms at worst, on an Apple M4 Max held back to its slow cores | by hand |
| From letting go to the preview | under 250 ms | at most 43 ms | `live/main.swift` |
| From letting go to the recording | under 500 ms | 150 to 330 ms | `live/recording.swift` |
| From stopping to the preview | under 500 ms | 90 to 300 ms | `live/recording.swift` |
| From preview to the window of a recording | under 600 ms | 120 to 570 ms | `live/recording.swift` |
| Processor for 10 s of a screen of 1024 by 768 pixels | under 1 s | 0.5 to 0.8 s | `live/recording.swift` |
| What a crash takes of a recording | under 4 s | 1.5 s | `live/recording.swift` |
| Processor when idle for 20 s | under 0.1 s | 0.01 to 0.07 s | `live/run.sh` |
| Memory after the live tests | under 150 MB | 40 to 60 MB | `live/run.sh` |
| Disk image | under 5 MB | 2.1 MB | `make bundle` |

## Design tokens

`Sources/NookshotInterface/Theme.swift`. Everything that lies on a picture has the same colours in light and dark, because the picture below can have any. All other surfaces and controls are those of the system.
