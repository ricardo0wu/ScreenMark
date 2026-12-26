# Source feature audit / 功能对照

Source baseline v1.2.2 7746d4d9f78dcd7a2f22dc878fae9c77c656d694. Reviewed actual AppSettings schema 4, ShortcutModels, MenuBarController, ScreenshotService, ClotheslinePanel, RegionCaptureOverlayPanel, PinAnnotationToolbarPanel and CaptureWorkflowCoordinator, beyond README coverage.

| Source behavior | Windows implementation and evidence boundary |
|---|---|
| Tray, language, preferences, quit | Native notification menu, zh/en/auto preference (restart to change language), STA lifecycle and session-local single-instance mutex |
| Region/window/full capture | Physical virtual-desktop coordinates, negative origins, hover window bounds/DWM frame, click snap or drag region, right-click window, delayed capture, full virtual desktop; physical region capture exercised on Windows 11 with a dedicated opaque test scene |
| Region toolbar | Compact own-image popup: edit/copy/save/pin/hang/OCR/barcode, deactivation/Esc dismissal |
| Screenshot editing | Real Studio EditWithResult; host returns false on save cancellation/failure; full-resolution bitmap. Studio owns shapes/text/mosaic/blur/undo/pages/beautify |
| Presentation | Real highlight/laser/spotlight/magnifier/whiteboard/guide/draw/keystrokes menu; per-effect checks; BoardOutput routes to common host bool output; capture suspension restores on cancel/failure |
| Global shortcuts | Opt-in custom bindings for host commands/effects, Ctrl+Alt or Ctrl+Shift, conflict detection and rollback; only region Ctrl+Alt+2 enabled initially |
| Escape ordering | Own editors/dialogs/selection/pin own keyboard; transient Esc hook only while effects exist closes Studio layer when another app is foreground; no recording-stop call on Esc |
| Pins | Native resize and drag, full-resolution source, double-click re-edit, successful output only then close, copy/save/hang context actions, opacity 100/75/50/25%, restore closed pin, close-all, hide/show |
| Clothesline | Curved rope, wooden clips, image/muted-video previews, edit/open cards, native file drag out, threshold-based drag reorder and Escape native cancellation, move left, persistent order/placement/collapse, ordered file clipboard, collect/remove to recycle bin only managed paths, hide content during move |
| Image file lifetime | All disk images decoded from disposed streams with OnLoad and Freeze; preview videos closed and detached before recycle; failed recycle restores index |
| Recording | Real net48 worker, normal full/region entry and options; MP4 callback indexed then file clipboard/hung; no output on failed/cancelled callbacks |
| History | Clothesline is persistent screenshot/video history; external saved paths are preserved on collection |
| Startup/security | Current-user Run key only explicit settings; asInvoker manifest, PerMonitorV2, x64 WPF; local-only media; no administrator requirement for host |
| Build/self-check | .NET10.0.405 pinned; actual portable checks and Release compile; self-contained .NET10 ZIP with Framework worker; isolated own-content render/output tests |

The host now supplies the persistent floating toolbar and presentation commands; see HOST-UI.md. Remaining differences include platform-specific modifier conventions and standalone repeat-capture workflows. General settings expose a subset of macOS preferences. Host language changes take effect after restart. Rich media previews depend on installed Windows decoders. Native x64 Windows10/11, mixed-DPI/multiple physical monitors, full multi-display panning, user clipboard integration, login startup and system/microphone audio remain acceptance items. ARM64 emulation and self-owned HWND tests do not certify them.

The integrated package includes the WPF Studio and Recording components and the .NET Framework recording worker. Revision 60db27e covered the recording stop and crop fixes. Subsequent revisions adjust toolbar and drawing recovery placement. Check SOURCE-COMMIT.txt and the external per-build report for evidence linked to each ZIP.
