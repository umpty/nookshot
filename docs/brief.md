# Brief

| Field | Value |
|---|---|
| Size | application |
| Blueprint | [desktop-app.md](https://github.com/umpty/handbook/blob/main/blueprints/desktop-app.md) |
| Stack | swift |
| Owner | ssl |

## Problem

Taking a part of the screen, marking it and passing it on is done many times a day. What comes with macOS has a thumbnail that waits, one place to put files and an editor that is slow to reach. The programs that do it well are paid, or have grown to dozens of tools with cloud accounts, and ask for more permissions than a picture needs.

## Users

People who show others what is on their screen: support, developers, designers, writers. They use a Mac all day, want one shortcut in every program, and do not want their screen to leave the machine.

## Prior art

The three open ones were installed on a worker with macOS 27.0 and an area was started in each. The paid one was judged from its public pages.

| Tool | Used or read | Gets right | Gets wrong | We take |
|---|---|---|---|---|
| CleanShot X | Read, its public pages | Freezes the screen. A preview in the corner that is dragged, copied or swiped away. An editor with one key for each tool | Paid. Accounts, uploads and dozens of settings around the daily use | The preview in the corner, the order of the steps |
| Snapzy 2.3 (BSD) | Used | The most complete one, with a preview and an editor | 105 MB. Starts with an introduction over the whole screen, which used a processor core for as long as it was open. Its users report a stuck pointer from its tap on the keyboard | Its issues, as a list of traps |
| Capso 1.4 (MIT) | Used | 27 MB, 19 MB of memory, overlay after 106 to 224 ms | Translation, uploads and PDF next to the picture. Its overlay starts with a magnifier and a mode of its own | How fast an overlay has to be at least |
| macshot 4.4 (GPL), its offline edition | Used | Everything in one overlay, 33 MB of memory | Marks up on the overlay, so the screen is covered until everything is done. No copy of its code can be used here | Nothing |
| Flameshot (GPL), Kap (MIT) | Read, their issues | Flameshot marks up quickly, Kap made small recordings easy | Flameshot is reported to shift the picture on macOS, Kap not to work on current versions | Nothing |

What their users report most often, from the open and closed issues of these projects, is a list of traps. Each one is a rule here, and a test where a machine can check it:

- A tap on all keyboard events, which needs a permission and left the pointer stuck on macOS 27.2. We have none.
- Pictures without their density, shown at twice their size elsewhere. Ours always carry it.
- Washed out colours from displays with their own profile. Ours are converted to sRGB and tagged.
- One copy that writes the clipboard twice, or adds a file path that other programs paste instead. Ours writes one picture in one format.
- Windows and menus without their shadows. The older call of ScreenCaptureKit leaves them out of a picture of a display on macOS 27, found here by comparing with the tool of the system.
- The preview in the next picture, a first click on it that is ignored, and a card that closes before the other program has the file.
- A permission that is lost with every update and then asks forever.

## What makes this one worth using

1. It asks for one permission, to record the screen, and for the microphone only when that is switched on. It never opens a network connection. There is no account, no update check and no setting for them.
2. Taking an area and copying it never takes the keyboard from the program in use, and the tests prove it from outside with a real program on macOS.
3. What is blurred or pixelated is gone, whichever tool is used. See [Hiding something for good](#hiding-something-for-good).
4. It stays small: the few tools that are used every day, each on one key.

## Stack

Swift, because it runs on macOS only and is built on ScreenCaptureKit, AppKit and SwiftUI ([stack.md](https://github.com/umpty/handbook/blob/main/stack.md), step 1). No dependencies.

## Scope

In this order, each a slice that works by itself:

1. Global shortcuts, area, window and screen, repeat, the preview, copy, save, drag out, settings, history.
2. An editor: arrow, line, rectangle, ellipse, free drawing, highlighter, text, numbered steps, blur, pixelate, solid cover, spotlight and crop.
3. Recording to video and GIF, with trimming.

## Non goals

- Scrolling capture, uploads, accounts, recognising text, backgrounds, pinned pictures.
- An area that runs over two displays. It stays on the display where it began.
- HDR. A picture is sRGB with eight bits per channel.
- Any other system than macOS.

## Hiding something for good

People blur a password or an address and expect it to be gone. It is not. A blur and a mosaic are fixed steps: each point of the result is a mean of what was below it, so it still depends on every letter there. Somebody who knows the font, which the rest of the picture shows, puts every possible text through the same steps and compares. That was shown for documents [in 2016](https://petsymposium.org/popets/2016/popets-2016-0047.php) and works [for screenshots](https://bishopfox.com/blog/unredacter-tool-never-pixelation), however strong the blur looks. The usual advice is a solid bar.

Here blur and pixelate look like themselves and are as safe as the bar, because they are not made from what is below them:

- The colours come only from the visible pixels right outside the area. Pixels below another hidden area, or outside the crop, do not count as visible.
- The pattern comes from random numbers that belong to the mark.
- The result is one flat picture. Nothing is laid over the original, and the file has no second picture and no data besides its size, density and colour space.

There is no other kind of blur, so no setting has to be found first. The tests do what an attacker would. The comparison that reads the usual mosaic back in every case gets, for eight different texts below the same area, eight times the same bytes from ours.

The original stays in the history, so that a mark can be moved later. It never leaves the Mac by itself, and Delete removes both.

## Recording

- **Nothing is lost.** AVFoundation writes a movie whose index comes last, so a crash leaves a file that nothing can open. In fragments, each two seconds can be read without what follows. Tried on a disk of 12 MB: it was full after 9.75 seconds, and 8.5 of them could be played. The file is a QuickTime movie while it grows, and an MP4 with its index in front when it is passed on.
- **`SCRecordingOutput` is not used.** The system can write the file itself since macOS 15, but mixes system sound and microphone only from macOS 27 on, and gives no way to fill the time while nothing moves.
- **The GIF encoder is our own**, about 400 lines. The one with the best pictures, gifski, is under the AGPL. ImageIO, which comes with macOS, stores whole pictures: for a film with noise in it, its file was three times as large as ours. Ten seconds of a page that scrolls beside a moving shape, 800 pixels wide, take 3.9 MB, and 6.2 to 7.0 MB with the palette filters of ffmpeg 7.1 at the same frame rate, with no difference that we could see. Ours chooses 256 colours for the whole film, spreads the rest with a fixed pattern that does not flicker, and stores only what changed.
- **15 frames per second for a GIF**, because browsers slow down anything above 50, and what people show in one is rarely faster.
- **30 frames per second for a movie**, 60 as a choice. A screen only sends frames when something changes, so a recording of a page that is read is small either way.
- **sRGB is written into the file** as what it is. Most programs write the curve of television in its place, and QuickTime then shows the colours too light.

## Signature

macOS ties the permission to record the screen to the signature of the program. There is no Apple developer membership, so the disk image is signed ad hoc for now. What that means was tried on workers with macOS 26.7 and 27.0, with two builds of a small program that only differ in one line:

| Signature | What macOS remembers | After an update |
|---|---|---|
| Ad hoc | The hash of that one build | The permission is gone, although System Settings still shows it switched on |
| A certificate made by ourselves | The identifier and the hash of the certificate | The permission stays |
| Ad hoc with a requirement that names only the identifier | The identifier | The permission stays, for every program that takes the same identifier |

The last one is ruled out: any program could then record the screen in the name of Nookshot.

With ad hoc signatures Nookshot notices that it had the permission before, says so, removes the old entry with `tccutil` when the user clicks Allow, and asks again. That is one click, one switch and a restart for every update.

**Proposal: one certificate for code signing, made by ourselves, for all versions.** What it changes: the permission survives every update. What it does not change: macOS does not trust it, so the first start still goes through Open Anyway in System Settings, and the monthly question stays. Risks:

- Whoever has the private key can make a program that macOS takes for Nookshot, with its permission. There is no way to revoke it. So the key exists in one secret of the `release` environment, which only a release tag can read, and in one offline backup. The job that signs runs no code of the project.
- When the key is lost or has to be replaced, everybody gives the permission once more.
- It is made for 20 years, because an expired certificate can no longer sign, and a new one is a new identity.
- A later membership means one more change of identity, and one more question.

It needs a decision of the owner, because the key is a secret of the organization. Nothing of it is made yet.

The question of macOS whether Nookshot may keep recording without its own window picker comes at the first capture and then about once a month. It is asked of every program of this kind, there is no setting against it, and the ways around it change files that belong to the system. Nookshot does not.

## Shortcuts

Hot keys of Carbon need no permission and work in every program, also with combinations that a program uses itself, such as Command E. The header of the system says that an exclusive hot key is refused when another program has the same one. On macOS 27 that is only so when the other one is exclusive as well. Against an ordinary one ours is accepted, and the other program no longer gets the keys. So all of ours are exclusive: a shortcut either works, or Nookshot says that it is taken. While a combination is being recorded, the keys of another program would never arrive. So as long as the modifiers are held, every key with them is held exclusively for that moment, and those that cannot be had are watched. Shortcuts that macOS uses itself are compared with its own list, because the system does not refuse them. When a program quits, ours are tried again.

A shortcut is stored with its character and looked up again when the keyboard layout changes, so Command E stays on the key that types E.

## Updates

Not released yet. The application comes as a disk image with every release. An update is the next disk image. The application does not look for one. Preferences and history stay where they are, see [architecture.md](architecture.md#data).

## Budgets

In [architecture.md](architecture.md#constraints).

## Entry points

In [architecture.md](architecture.md#threats).

## Deviations

- **No Xcode project.** Swift Package Manager builds the program, and `make bundle` puts it into an application, as the desktop skeleton does for Rust. There is no store to satisfy, no real identity to sign with and no asset that needs Xcode, and one build system less can drift.
- **No App Sandbox.** The sandbox does not allow `tccutil`, without which an update could not renew its permission, and saving into a folder the user names would need a stored permission for each folder. The program reads no files of others and has no network code.
- **Coverage of 80 percent** instead of 90. The calls to the real screen, hot keys and login item cannot run in `make check`. The live tests cover them.

## Done

- The live tests pass on macOS 15, 26 and 27 with the packaged application.
- Text under blur or pixelation cannot be brought back from an exported file, shown by a test that tries to. Done.
- A recording that is killed can be played up to the last seconds. Done.
- A person used it for a day in place of another program, with two displays of different density, in a full screen space and with Stage Manager.
- Every preference is documented and does what it says.
