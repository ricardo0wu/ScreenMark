# ScreenMark Implementation Plan

**Goal:** Build a complete native macOS Presentify replica (`ScreenMark`) with Swift 6, AppKit, CoreGraphics, SwiftUI, and ScreenCaptureKit, packaged as `build/ScreenMark.app` and verified with unit, rendering, and launch tests.

**Architecture:** Clean split between `ScreenMarkCore` (AppKit-free models, geometry, state, CoreGraphics renderer, fully unit-testable via `swift test`) and `ScreenMarkApp` (multi-display `NSPanel` overlays, Carbon global hotkeys, mouse tracker, ScreenCaptureKit magnifier, floating HUD toolbar, menu bar, and 5-tab SwiftUI Preferences).

**Tech Stack:** Swift 6.0.3, SwiftPM, AppKit, CoreGraphics, SwiftUI, Carbon HIToolbox (`RegisterEventHotKey`), ScreenCaptureKit, XCTest.

---

### Task 1: Package Manifest & Core Models (`ScreenMarkCore/Models`)
- Create `Package.swift` targeting macOS 14+ with `ScreenMarkCore`, `ScreenMarkApp`, and `ScreenMarkCoreTests`.
- Implement `ColorModels.swift`, `AnnotationModels.swift`, `ShortcutModels.swift`, and `AppSettings.swift`.

### Task 2: Geometry Engine, Document State & CoreGraphics Renderer (`ScreenMarkCore`)
- Implement `GeometryEngine.swift` (Catmull-Rom smoothing, Shift angle snapping, square/circle aspect lock, arrow head polygon, point-to-segment distance & bounding-box hit testing).
- Implement `AnnotationDocument.swift` (add/commit/undo/redo/clear/deleteByHit/deleteInRect, auto-erase fade alpha calculation & expiration pruning).
- Implement `PresentationCoordinatorState.swift` (active modes, interactive pass-through, whiteboard toggle, live `⌃-`/`⌃=` size adjustment).
- Implement `CanvasRenderer.swift` (CoreGraphics rendering of whiteboard themes/grids, freehand smooth paths, random gradient strokes, highlighter multiply blending, straight lines, arrows, filled/outlined rectangles & ellipses, text labels, cursor highlight shapes, click ripples, spotlight cutout with feathering, and magnifier lens).

### Task 3: Unit & Offscreen Rendering Tests (`ScreenMarkCoreTests`)
- Write thorough XCTest suites covering geometry, document state, auto-erase fade lifecycle, shortcut serialization, settings persistence, coordinator state transitions, and offscreen PNG rendering checks.
- Run `swift test` and confirm 100% green.

### Task 4: System Services (`ScreenMarkApp/Services`)
- Implement `PermissionsService.swift`, `GlobalHotKeyService.swift`, `MouseTrackerService.swift`, `MagnifierCaptureService.swift` (ScreenCaptureKit excluding own windows), and `ScreenshotService.swift`.

### Task 5: Multi-Display Overlays & HUDs (`ScreenMarkApp/Overlays`)
- Implement `AnnotationOverlayPanel.swift` (interactive drawing canvas, inline text editor overlay, keyboard shortcuts `F/H/A/R/C/T/E/W/1-6/⌘Z/⌫/Esc/Slash`, `Shift`/`Option`/`Control`/`⌘`/`Fn` modifiers).
- Implement `CursorEffectsOverlayPanel.swift` (always click-through high-Hz rendering for cursor highlight, click ripples, spotlight, and live magnifier lens).
- Implement `FloatingToolbarPanel.swift` (presentify-style translucent pill HUD at top of screen, draggable, collapsible) and `ShortcutsOverlayPanel.swift` (`/` cheatsheet).
- Implement `OverlayWindowManager.swift` (multi-monitor lifecycle & `didChangeScreenParametersNotification`).

### Task 6: App Controller, Menu Bar & 5-Tab Preferences (`ScreenMarkApp/App` & `Preferences`)
- Implement `AppController.swift`, `MenuBarController.swift`, `PreferencesView.swift` (General, Annotate, Cursor & Spotlight, Whiteboard, Shortcuts with live key recorder), `AppDelegate.swift`, and `main.swift`.

### Task 7: Packaging, Icon Generation & End-to-End Verification
- Create `scripts/generate-icon.swift` + `scripts/package-app.sh` to build release binary, generate `AppIcon.icns`, assemble `build/ScreenMark.app` with proper `Info.plist`, and ad-hoc codesign.
- Run full `swift test`, offscreen visual rendering export verification (inspect rendered PNGs using `read_file` to visually verify quality!), `codesign --verify`, and live launch smoke test of `ScreenMark.app`.
