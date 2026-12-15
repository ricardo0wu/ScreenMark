# ScreenMark

Native macOS presentation annotation & cursor spotlight app built with Swift 6, AppKit, CoreGraphics, SwiftUI, and ScreenCaptureKit.

## Features

- **Screen Annotation (`⌃A` / `⌃⌥A` clean mode)**: Freehand pen (`F`, hold `Shift` for straight lines), Highlighter (`H`), Line (`L`), Arrow (`A`), Rectangle (`R`, hold `Option` to fill, `Shift` for square), Circle (`C`, hold `Option` to fill, `Shift` for circle), Inline Text (`T`, `Esc` to exit), Stroke Eraser (`E`), `⌘` click/drag-select delete, 5 favorite colors (`1`–`5`), Random Gradient mode (`6`), Auto-Erase (hold `Control` while drawing to invert), Interactive Pass-Through (hold `Fn` / Caps Lock / toolbar toggle), Undo/Redo (`⌘Z` / `⌘⇧Z`), Clear (`⌫`), Shortcut Cheatsheet (`/`), and PNG Screenshot export.
- **Cursor Highlight (`⌃S`)**: Circle, Squircle, and Rhombus shapes; Always / While Moving / Click-only trigger modes; click ripple pulse animation; live resize (`⌃-` / `⌃=`).
- **Spotlight (`⌃L`)**: Full-screen dimmed mask with feathered Circle, Squircle, or Rectangle cutout around cursor; live resize (`⌃-` / `⌃=`).
- **Zoom Magnifier (`⌃Z`)**: Real-time `ScreenCaptureKit` magnification around cursor (excluding ScreenMark's own windows to prevent mirror feedback), configurable zoom factor & shape; live resize (`⌃-` / `⌃=`).
- **Whiteboard (`W` while annotating or `⌃⌥W`)**: Clean White, Blackboard, Warm Paper, or Custom Color canvas with Plain / Dot Matrix / Square Grid pattern.
- **Menu Bar & 5-Tab Settings**: Lives cleanly in the macOS menu bar (`LSUIElement = true`) with customizable global hotkeys and live permission status.

## Build & Run

```bash
# Run unit & offscreen render tests
swift test

# Build & package ScreenMark.app
chmod +x scripts/package-app.sh
./scripts/package-app.sh

# Launch the packaged app
open build/ScreenMark.app
```
