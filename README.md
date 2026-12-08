# Devly

A tiny dark, code-editor-style notes app that lives in your macOS menu bar.
Every tab is a plain `.txt` file in a folder you choose.

<p align="center"><img src="AppIcon.png" width="128" alt="Devly icon"></p>

## Features

- Menu bar window with tabs, auto-save and native undo / redo
- One `.txt` file per tab, so notes are easy to sync and back up
- Double-click a tab to rename it, drag a tab to reorder it
- Open any outside text file (a copy is added to your notes folder)
- Close a tab without deleting its file, then reopen it from the menu
- Resizable window and small / big preset
- Zoom the text, size is remembered
- Optional launch at login
- 100% local: all data stays on your Mac

## System Requirements

### To run
- **OS**: macOS 13.0 (Ventura) or later
- **Architecture**: Apple Silicon (`arm64`) or Intel (`x86_64`)
- **Network**: Not required (works 100% offline)

### To build from source
- **Xcode Command Line Tools**: `xcode-select --install` (provides `swiftc` and `codesign`)
- **Dependencies**: None (uses only built-in Apple frameworks: SwiftUI, AppKit, and ServiceManagement)

## Download

Download the latest universal macOS build (Apple Silicon & Intel) from [GitHub Releases](https://github.com/krButani/devly/releases):

- [Download `Devly-universal.dmg`](https://github.com/krButani/devly/releases/latest/download/Devly-universal.dmg) — open the disk image and drag `Devly.app` to **Applications**
- [Download `Devly-universal.zip`](https://github.com/krButani/devly/releases/latest/download/Devly-universal.zip) — unzip and move `Devly.app` to `/Applications`

### First launch (macOS Gatekeeper warning)

Because `Devly.app` is ad-hoc signed (not notarized with a paid Apple Developer ID), macOS shows a warning such as *"Apple could not verify 'Devly.app' is free of malware"* when opening a downloaded copy for the first time.

To allow it:

1. Move `Devly.app` to `/Applications` and try opening it once, then click **Done** (not **Move to Trash**).
2. Open **System Settings → Privacy & Security**, scroll to **Security**, and click **Open Anyway** next to the `Devly.app` notice.

Or run this in Terminal after moving `Devly.app` to `/Applications`:

```bash
xattr -cr /Applications/Devly.app
open /Applications/Devly.app
```

## Build

Building from source on your Mac avoids the download quarantine warning:

```bash
git clone https://github.com/krButani/devly.git
cd devly
chmod +x build.sh
./build.sh
mv Devly.app /Applications
open /Applications/Devly.app
```

## Usage

Click the `</>` icon in the menu bar to open or hide the window. Right-click the icon to quit.

| Action | How |
| --- | --- |
| New note | `+` button or `⌘T` |
| Rename tab | Double-click the tab |
| Reorder tabs | Drag a tab |
| Jump to any note | List button next to `+` |
| Close tab | `✕` on the tab or `⌘W` |
| Delete note for good | Right-click tab, then **Delete Note…** |
| Undo / redo | `⌘Z` / `⇧⌘Z` |
| Zoom text | `⌘+` / `⌘-` / `⌘0` |
| Small / big window | Arrow button, or drag the window edges |
| Hide window | `✕` at the top right |

The gear menu has: launch at login, open text file, reopen closed note, choose storage folder, show folder in Finder, reload folder and quit.

## Privacy: your data stays on your Mac

Devly keeps everything local. Your notes are plain text files in a folder on your own computer. There is no account, no cloud service, no analytics and no network access, so nothing you write ever leaves your Mac. If you want syncing or backup, that is up to you: point the notes folder at iCloud Drive, Dropbox or a Git repo.

## Where notes are stored

Default folder: `~/Documents/devly-notes`

- Each tab is `<tab name>.txt`.
- Tab order and closed tabs are kept in a hidden `.stickybar-order.json` in the same folder.
- Change the folder from the gear menu. If the new folder already has `.txt` files, they open as tabs.
- After a reinstall, pick the same folder again and everything comes back.
- Closing an empty note moves its file to the Trash. Other closed notes stay in the folder.

## Project files

| File | Purpose |
| --- | --- |
| `main.swift` | The whole app (SwiftUI + AppKit) |
| `build.sh` | Compiles with `swiftc` and creates `Devly.app` |
| `AppIcon.icns` / `AppIcon.png` | App icon |

## Discussions

Have questions, ideas, or feedback? Join the conversation in [GitHub Discussions](https://github.com/krButani/devly/discussions).
