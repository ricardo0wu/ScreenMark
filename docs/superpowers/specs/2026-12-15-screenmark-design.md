# ScreenMark — Native macOS Presentify Replica Design Spec

## 1. Goal & Scope
ScreenMark is a native macOS menu-bar presentation assistant replicating Presentify's complete feature set for personal learning and everyday screen presentations:
- **Screen Annotation**: Freehand pen, highlighter, straight line (`Shift`), arrow, rectangle & circle/oval (`Option` for semi-transparent fill, `Shift` for 1:1 aspect), inline text tool (`T`, `Esc` to commit), stroke eraser (`E`), `⌘` click/drag-select delete, 5 customizable favorite colors (`1`–`5`), random gradient strokes (`6`), auto-erase fade-out (with live `Control`-key override), interactive click-through mode (`Fn` hold / Caps Lock option / toolbar toggle), Undo/Redo (`⌘Z`/`⌘⇧Z`), Clear (`⌫`), Shortcut cheatsheet overlay (`/`), and PNG screenshot export (manual & optional auto-save).
- **Cursor Highlight**: Circle, Squircle, and Rhombus shapes; customizable color, size, opacity, border; Always / Moving-only / Click-only trigger modes; click pulse ring animation; live resize (`⌃-` / `⌃=`).
- **Spotlight**: Full-screen dim overlay with soft-edged cutout around cursor (Circle, Rectangle, Squircle), customizable dim opacity and size (`⌃-` / `⌃=`).
- **Zoom / Magnifier**: Real-time screen magnification around cursor powered by macOS `ScreenCaptureKit` (excluding ScreenMark's own windows to prevent mirror feedback), configurable zoom level (1.5x–4.0x), lens shape, and size (`⌃-` / `⌃=`).
- **Whiteboard**: Instant clean canvas toggle (`W` while annotating or from menu bar) with White, Blackboard, Warm Paper, and Custom color themes, plus optional dot/grid pattern, sharing the annotation toolset and undo stack.
- **Menu Bar, Floating Control Strip & Preferences**: `LSUIElement = true` menu-bar-only app, draggable floating HUD toolbar (plus `⌃⌥A` Annotate Without Controls mode), 5-tab SwiftUI Preferences window (General, Annotate, Cursor & Spotlight, Whiteboard, Shortcuts), and customizable global Carbon hotkeys.

## 2. Architecture & Module Boundaries

```text
ScreenMark/
├── Package.swift
├── Sources/
│   ├── ScreenMarkCore/           # Pure Swift, AppKit-free core (tested via `swift test`)
│   │   ├── Models/
│   │   │   ├── ColorModels.swift       # RGBAColor, GradientPreset, FavoritePalette
│   │   │   ├── AnnotationModels.swift  # DrawingTool, AnnotationItem, StrokeStyle, Point2D
│   │   │   ├── ShortcutModels.swift    # KeyCombo, HotKeyAction, Carbon modifier mapping
│   │   │   └── AppSettings.swift       # Codable UserDefaults-backed complete preferences
│   │   ├── Geometry/
│   │   │   └── GeometryEngine.swift    # Catmull-Rom smoothing, Shift snap, arrow head, hit testing
│   │   ├── State/
│   │   │   ├── AnnotationDocument.swift # Undo/redo stack, auto-erase fade lifecycle, selection
│   │   │   └── PresentationCoordinatorState.swift # Active mode state machine & resizing
│   │   └── Rendering/
│   │       └── CanvasRenderer.swift    # Pure CoreGraphics renderer (reused by NSView & PNG tests)
│   └── ScreenMarkApp/            # macOS AppKit + SwiftUI executable
│       ├── main.swift
│       ├── App/
│       │   ├── AppDelegate.swift
│       │   ├── AppController.swift     # Central @MainActor orchestrator
│       │   └── MenuBarController.swift # NSStatusItem & rich menu
│       ├── Overlays/
│       │   ├── OverlayWindowManager.swift      # Multi-display NSScreen lifecycle manager
│       │   ├── AnnotationOverlayPanel.swift    # Drawing + whiteboard + text input NSView
│       │   ├── CursorEffectsOverlayPanel.swift # Halo, click ripples, spotlight, zoom lens
│       │   ├── FloatingToolbarPanel.swift      # Draggable SwiftUI HUD control strip
│       │   └── ShortcutsOverlayPanel.swift     # `/` in-app shortcut cheatsheet HUD
│       ├── Services/
│       │   ├── GlobalHotKeyService.swift       # Carbon RegisterEventHotKey wrapper
│       │   ├── MouseTrackerService.swift       # High-Hz mouse location + global click/modifier monitor
│       │   ├── MagnifierCaptureService.swift   # ScreenCaptureKit live frame provider
│       │   ├── ScreenshotService.swift         # Annotated screen / whiteboard PNG saver
│       │   └── PermissionsService.swift        # Screen Recording & Accessibility checks + System Settings links
│       └── Preferences/
│           └── PreferencesView.swift           # 5-tab SwiftUI Preferences + ShortcutRecorder
├── Tests/
│   └── ScreenMarkCoreTests/      # Comprehensive unit & offscreen PNG rendering tests
└── scripts/
    └── package-app.sh            # Release build + icon generation + Info.plist + ad-hoc sign -> ScreenMark.app
```

## 3. Window Layering & Multi-Display Contract
For each connected `NSScreen`:
1. **`AnnotationOverlayPanel`** (`level = .screenSaver - 1`, `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`, `isOpaque = false`, `backgroundColor = .clear`):
   - Active drawing / whiteboard mode: `ignoresMouseEvents = false`, accepts keyboard shortcuts (`F/H/A/R/C/T/E/W/1-6/⌘Z/⌫/Esc/Slash`).
   - Interactive / pass-through mode (`Fn` held or toggled): `ignoresMouseEvents = true`, annotations remain visible while clicks reach underlying apps.
2. **`CursorEffectsOverlayPanel`** (`level = .screenSaver`, always `ignoresMouseEvents = true`):
   - Renders cursor highlight shape, click ripple animations, spotlight dimmed mask, and zoom magnifier lens.
   - Runs independently of annotation mode across all displays.
3. **`FloatingToolbarPanel`** (`level = .screenSaver + 1`, `.nonactivatingPanel`):
   - Appears centered near the top of the active display when annotation starts (unless `Annotate Without Controls` is active). Draggable anywhere.

## 4. Error Handling & Permissions
- **Global Hotkeys (`RegisterEventHotKey`)**: Work without Accessibility permission; registration failures are surfaced gracefully without crashing.
- **Screen Recording (`ScreenCaptureKit`)**: Required only for Zoom Magnifier and full-screen composite screenshots. If not granted, Zoom displays a clean non-blocking permission banner inside the HUD/Preferences with a one-click button to open System Settings; all other features continue unaffected.
- **Accessibility**: Optional; used to observe global clicks/modifier keys while ScreenMark is not frontmost. Cursor tracking still functions via `NSEvent.mouseLocation` polling even without Accessibility.
- **Display Changes**: `NSApplication.didChangeScreenParametersNotification` tears down stale screen panels and recreates panels cleanly for all current displays.

## 5. Verification Plan
1. `swift test` passing all unit tests (geometry, smoothing, Shift snapping, arrow vertices, hit testing, undo/redo, auto-erase fade alpha, settings persistence, Carbon shortcut mapping) + offscreen CoreGraphics PNG snapshot tests verifying visual rendering of every tool, gradient, whiteboard grid, cursor halo, and spotlight.
2. `scripts/package-app.sh` producing a signed, valid `build/ScreenMark.app` with generated `.icns` app icon, `Info.plist`, and verified `codesign --verify`.
3. Live launch smoke test of `ScreenMark.app`: process stays running without crash logs, clean shutdown, and visual inspection of rendered PNG verification sheets.
