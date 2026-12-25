# ScreenMark

[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-007AFF.svg)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138.svg)](https://swift.org)
[![Language](https://img.shields.io/badge/UI-English%20%7C%20%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-38B6FF.svg)](README.zh-CN.md)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

**English** | [简体中文](README.zh-CN.md)

A native macOS screen annotation, cursor spotlight, region screen recording, screenshot clothesline, and pinned screenshot app built with **Swift 6, AppKit, CoreGraphics, SwiftUI, and ScreenCaptureKit**. Lightweight and resident in the menu bar (`LSUIElement`), with full **English & Simplified Chinese** UI support, designed for live demos, screen recordings, code reviews, and everyday screenshot markup.

**Latest release [v1.2.2](https://github.com/ricardo0wu/ScreenMark/releases/tag/v1.2.2)** — Drag to reorder clothesline cards, return pinned screenshots to the clothesline, and press `Esc` to dismiss the magnifier and other presentation effects one at a time.

![ScreenMark screen annotation with floating capsule toolbar, arrows, frosted multiline text, and Esc click-through](docs/images/en/hero-annotation.png)

---

## Feature Highlights

### Screenshot Clothesline
Hang captures on a draggable **clothesline** shelf instead of losing them to the clipboard: from region capture tap **Hang** to pin Polaroid-style cards on a gently curved rope with wooden clips. Hover for a crisp full-size preview, drag files natively into WeChat, Lark, Finder, and other apps, **Copy All**, or **Collect** everything to the Trash in one gesture. Move the shelf anywhere, right-click to hide, or collapse to a slim transparent rope bar.

![Screenshot Clothesline with curved rope, wooden clips, Polaroid cards, and hover preview](docs/images/en/clothesline.png)

### Region Screen Recording
Start from the menu bar, **`⇧⌘6`**, or the region-capture toolbar. Draw a live semi-transparent selection with **window snapping**, toggle **system audio** and **microphone**, then record with a red border that is **100% mouse-transparent** inside the capture area. An external **Move Frame** handle repositions the capture region in real time (`SCStream.updateConfiguration`) without blocking clicks underneath. When you stop, the MP4 is **copied to the clipboard** (`⌘V` to paste) and **hung on the clothesline**; dismiss the completion toast by clicking outside.

### Region Capture 2.0, Quick Beautify, Pins & Presentation Mode 2.0
- **Region Capture 2.0**: Window snapping while selecting, **RGB/HEX** color picker, numbered callout bubbles, Gaussian blur, QR/barcode scanning, and one-click **Quick Beautify** export (rounded card on gradient wallpaper).
- **Pinned screenshots**: Offline **OCR** and non-destructive in-place secondary annotation on floating pins (double-click or right-click → Re-annotate).
- **Presentation Mode 2.0**: Laser pointer trail, key-stroke echo HUD, and multi-page whiteboard for longer demos.

---

## Core Workflow

1. **Annotate on Screen (`⌃A`)**: Draw arrows, boxes, circles, highlighter strokes, pixel mosaic, or frosted-glass text directly over any application window. Use the Select tool (`V`) or hold `Space` to reposition drawings and text at any time, and click the translucent `×` button at the top-right corner of the selection box for one-click deletion.
2. **Toggle Click-Through (`Esc`)**: Press `Esc` while annotating to switch immediately into **interactive click-through mode** so you can scroll, switch tabs, or click underlying apps; press `Esc` again to return to drawing mode.
3. **Adjustable Region Capture (`X` / `⌘S` / `⌃⇧X`)**: Dragging a selection keeps it editable—move the region by dragging inside it, refine edges with 8 resize handles, or nudge pixel-by-pixel with arrow keys. The floating capture toolbar includes **rectangle, circle, line, arrow, freehand pen, pixel mosaic (brush / rectangle block), text, undo**, **offline Chinese/English `OCR`**, **`↓` save PNG**, **`📌` pin floating screenshot in place**, and **`✓` (or Return / double-click selection) to copy to clipboard and finish**.
4. **Floating Pinned Screenshots**: Clicking **`📌`** on the capture toolbar pins the region directly in place on screen and copies it to the clipboard. Drag to reposition, scroll to zoom, hover near the bottom edge for a slim opacity slider, or click the top-right copy button; double-click a pin (or right-click → **Re-annotate**) to draw directly on it with a floating annotation toolbar and apply updates at full Retina resolution. Press `Esc` or `⌘W` to close a pin, and press `⌃⇧R` to restore the last 5 closed pins.

---

## Key Features

### Screen Annotation & Interactive Click-Through
- **Full Drawing Toolset**: Freehand pen (`F`, hold `Shift` for straight lines), highlighter (`H`), line (`L`), arrow (`A`), rectangle (`R`), circle (`C`, hold `Option` for translucent fill, `Shift` to lock 1:1 square/circle), **true pixel mosaic (`M`, brush by default, hold `Option` for rectangular mosaic blocks)**, inline frosted-glass text box (`T`, click existing text to edit in place, supports `Shift+Enter` multiline input and CJK IME composition), and stroke eraser (`E`).
- **Precision Selection & Editing**: Use the Select tool (`V`) or hold `Space` from any tool to move strokes and text; overlapping shapes prioritize the most recently drawn item, with forgiving edge hit-testing and arrow-key nudging. Click the translucent frosted-white `×` at the top-right corner of a selected item to delete it, or `⌘`-click / marquee-select for batch deletion.
- **Linked Stroke Width & Font Size**: Toolbar `-` / `+` buttons and `[` / `]` keys adjust both stroke width and text font size together, with live preview while typing or when text is selected.
- **Colors & Auto-Erase**: 5 customizable preset colors (`1`–`5`) plus random gradient colors (`6`). Optional auto-erase fade-out mode, with `Control` held during drawing to temporarily invert auto-erase for the current stroke.
- **One-Key Click-Through / Draw Toggle**: While annotating, press **`Esc`** to toggle freely between **interactive click-through mode** and **drawing mode** (also supports holding `Fn` for temporary click-through, Caps Lock, `⌃⌥I`, or the toolbar button).
- **Multi-Display Isolation & History**: Each display maintains its own canvas coordinate space and rendering, with Undo/Redo (`⌘Z` / `⌘⇧Z`) and Clear Canvas (`⌫`).

### Screenshots, Pixel Mosaic, Offline OCR & Pinned Windows
- **Full-Screen Capture (`S` / `⌃⇧S`)**: Copies the full screen including on-screen annotations directly to the clipboard (with optional auto-save to PNG).
- **Editable Region Capture (`X` / `⌘S` / `⌃⇧X`)**: Keeps the selection interactive after dragging—drag inside to pan or adjust via 8 corner/edge handles. The bottom HUD toolbar supports drawing shapes, arrows, mosaic, and text inside the selection, **offline Chinese/English Vision OCR (auto-copies full text and opens a floating panel for partial text selection)**, `↓` save PNG, `📌` pin in place, and `✓` (or Return / double-click) to copy and finish.

![Adjustable region capture HUD with 8-handle resize, true pixel mosaic redaction, and offline Vision OCR result panel](docs/images/en/region-capture-ocr.png)

- **Pinned screenshots** support dragging, scrolling to zoom, and a bottom opacity slider. Double-click to re-annotate. Right-click and choose **Hang on Clothesline** or click the hanger button. The pin closes once the full-resolution PNG with applied annotations is on the shelf.
- **Organize the clothesline** by dragging an image or recording left or right. Cards move aside as you drag. Dropping saves the order for **Copy All** and future launches. Drag out to copy a file to another app. Press `Esc` to cancel a reorder or hide the focused shelf while keeping its files.

![Floating pinned screenshot cards with scroll zoom badge, slim opacity slider, and secondary annotation](docs/images/en/pinned-screenshots.png)

### Presentation Aids & Bilingual UI
- **Cursor Highlight (`⌃S`)**: Circular, squircle, or diamond halo with Always On / On Move / On Click modes, click ripple animation, and live resizing via `⌃-` / `⌃=`.
- **Spotlight (`⌃L`)**: Dims the entire screen while softly spotlighting the area around the cursor (circle / squircle / rectangle), with live resizing.
- **Screen Magnifier (`⌃Z`)**: Real-time magnification powered by `ScreenCaptureKit` that automatically excludes ScreenMark's own overlays (preventing infinite recursion), with configurable zoom level, shape, and size.
- **Standalone Whiteboard (`W` / `⌃⌥W`)**: Pure white, blackboard, warm paper, or custom background color with none / dot-grid / square-grid patterns, stored separately from desktop annotations.

![Presentation aids overview: Spotlight, Cursor Highlight with click ripple, Screen Magnifier loupe, and Standalone Whiteboard](docs/images/en/presentation-aids.png)

### Floating Toolbar, Preferences & Bilingual Language Switching
- Draggable top floating control bar with 2-second delayed tooltips, plus a toolbar-free clean annotation mode (`⌃⌥A`).
- Press `/` anytime to open the in-app usage guide and keyboard shortcuts cheatsheet.
- **Native English & Simplified Chinese UI**: Automatically follows your macOS system language (`en` / `zh-Hans`), and lets you switch live at any time without restarting via **Menu Bar → Language / 语言** or **Preferences → General → App Language** (`Follow System` / `English` / `简体中文`).
- 5-tab Preferences window (General, Annotation, Cursor & Zoom, Whiteboard, and Shortcuts customization with conflict detection), featuring live `ScreenCaptureKit` permission status checks and a one-click reset for stale TCC permissions.

---

## Keyboard Shortcuts

### Global Shortcuts (Customizable in Preferences)

| Action | Default Shortcut |
| --- | --- |
| Start / Stop Screen Annotation | `⌃A` |
| Clean Annotation (Hide Floating Toolbar) | `⌃⌥A` |
| Toggle Interactive Click-Through Mode | `⌃⌥I` (or press `Esc` directly while annotating) |
| Toggle Whiteboard Canvas | `⌃⌥W` |
| Cursor Highlight / Spotlight / Screen Magnifier | `⌃S` / `⌃L` / `⌃Z` |
| Decrease / Increase Cursor & Lens Size | `⌃-` / `⌃=` |
| Full-Screen Capture / Region Capture | `⌃⇧S` / `⌃⇧X` |
| Region Screen Recording | `⇧⌘6` |
| Restore Recently Closed Pinned Screenshot | `⌃⇧R` |

Each press of `Esc` dismisses one layer, in order from the shortcuts guide to the magnifier, spotlight, and cursor highlight (including the laser pointer). Region selections, focused pins, text editors, and dialogs handle `Esc` first. Pressing `Esc` during a recording keeps the recording running.

### In-Annotation Shortcuts

| Shortcut | Action |
| --- | --- |
| `Esc` | Toggle **interactive click-through** and **drawing** once the shortcuts guide and presentation effects are closed |
| Hold `Fn` | Temporary interactive click-through to operate underlying windows |
| `V` / Hold `Space` | Select and drag any stroke or text (nudge with arrow keys) |
| `F` / `H` / `L` / `A` | Freehand Pen / Highlighter / Line / Arrow |
| `R` / `C` / `M` / `T` / `E` | Rectangle / Circle / Mosaic (`Option` for rectangle block) / Text / Eraser |
| `1` – `5` / `6` | Preset colors 1–5 / Random gradient color |
| `[` / `]` | Decrease / Increase stroke width and text font size |
| `S` / `X` (or `⌘S`) | Full-screen copy capture / Adjustable region capture |
| `W` / `/` | Toggle whiteboard / Open usage guide & shortcuts cheatsheet |
| `⌘Z` / `⌘⇧Z` / `⌫` | Undo / Redo / Delete selection or clear canvas |

---

## Installation & Usage

### Option 1: Download Prebuilt Release (Recommended)

Download the [**DMG**](https://github.com/ricardo0wu/ScreenMark/releases/download/v1.2.2/ScreenMark-v1.2.2-macOS-arm64.dmg) or [**ZIP**](https://github.com/ricardo0wu/ScreenMark/releases/download/v1.2.2/ScreenMark-v1.2.2-macOS-arm64.zip) for [v1.2.2](https://github.com/ricardo0wu/ScreenMark/releases/tag/v1.2.2) on Apple silicon. Intel Mac users can build from source.

1. Open the DMG or unzip the ZIP, then drag `ScreenMark.app` into `/Applications`.
2. Because the prebuilt bundle uses local ad-hoc signing (not notarized with an Apple Developer ID), if macOS warns that the developer cannot be verified or the app is damaged on first launch, remove the quarantine attribute once in Terminal:
   ```bash
   xattr -cr /Applications/ScreenMark.app
   open /Applications/ScreenMark.app
   ```

### Option 2: Build from Source

Requirements: **macOS 14.0+** and **Swift 6.0+** (Xcode 16+ or Swift Toolchain).

```bash
# Clone the repository
git clone https://github.com/ricardo0wu/ScreenMark.git
cd ScreenMark

# Run unit tests, localization parity tests & offscreen rendering tests
swift test

# Build Release binary and package ScreenMark.app
chmod +x scripts/package-app.sh
./scripts/package-app.sh

# Launch the app
open build/ScreenMark.app
```

---

## macOS Permissions

- **Screen Recording**: Required for **full-screen / region screenshots** and real-time capture in the **Screen Magnifier**.
- **Accessibility (Optional)**: Used to detect mouse click ripples and temporary click-through via `Fn` / `Caps Lock` while other apps are in the foreground.
- If Screen Recording permissions become stale after rebuilding and replacing the app, open **Preferences → General** from the menu bar and use the built-in reset permissions & relaunch button.

---

## Project Structure

```text
ScreenMark/
├── Package.swift                 # Swift Package manifest (macOS 14+ / Swift 6 / defaultLocalization: en)
├── Sources/
│   ├── ScreenMarkCore/           # AppKit-free core engine (independently unit-testable)
│   │   ├── Geometry/             # Shape geometry, snapping, and hit-testing
│   │   ├── Localization/         # Thread-safe bilingual L10n engine & AppLanguage model
│   │   ├── Models/               # Annotation models, colors, shortcuts, and settings
│   │   ├── Rendering/            # CoreGraphics offscreen and real-time renderer
│   │   ├── Resources/            # en.lproj & zh-Hans.lproj Localizable.strings tables
│   │   └── State/                # Document undo stack and presentation state machine
│   └── ScreenMarkApp/            # Native macOS application layer
│       ├── App/                  # AppDelegate, AppController, and menu bar controller
│       ├── Overlays/             # Multi-display canvases, floating toolbar, pins, region capture, OCR & cheatsheet panels
│       ├── Preferences/          # 5-tab SwiftUI Preferences UI
│       └── Services/             # Carbon global hotkeys, screenshots, OCR, magnifier, mouse tracking & permissions
├── Tests/ScreenMarkCoreTests/    # Core geometry, state, localization parity, and offscreen rendering tests
├── docs/images/                  # Bilingual Retina product showcase screenshots (en/ & zh/)
└── scripts/
    ├── generate-icon.swift           # Programmatic app icon generator
    ├── package-app.sh                # Build, codesign, localize, and bundle ScreenMark.app (--universal, --self-check-ui)
    ├── create-dmg.sh                 # DMG packaging for releases
    ├── notarize-app.sh               # Apple notarization + stapling (requires NOTARY_* env vars)
    ├── generate-appcast.sh           # Sparkle 2 placeholder appcast stub
    └── generate-readme-showcase.sh   # Regenerate EN/zh README UI showcase PNGs
```

### Regenerating README showcase images

After building the app bundle, run:

```bash
./scripts/generate-readme-showcase.sh
```

This drives `--self-check-ui` and writes PNGs under `build/selfcheck-readme/` for copy into `docs/images/en` and `docs/images/zh`.

---

## License

This project is licensed under the [MIT License](LICENSE).
