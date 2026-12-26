# ScreenMark Studio / Windows 标注与演示库

Baseline / 基线：v1.2.2 `7746d4d9f78dcd7a2f22dc878fae9c77c656d694`。本目录及相邻 Tests 独立构建，不依赖主程序未提交代码。

## Integration / 集成

Reference `ScreenMark.Studio.csproj`. Create `StudioController(bool chinese)` on the main STA WPF dispatcher; use and dispose on that same dispatcher. Host executable must declare PerMonitorV2 DPI awareness. No global hotkeys are registered here.

`Edit(source, finished)` displays an editor. It renders and calls the host once with lowercase `apply/copy/save/pin/hang/cancel`; **the host owns clipboard, save dialogs, file writes, pins and hang windows**. Edit does not perform these output side effects. Cancel/close/dispose return the original source and `cancel`. Noncancel renders native source dimensions, except Quick Beautify adds configured padding. Returned bitmap is frozen. An editor callback exception is reported in the editor output error dialog and is not called again.

编辑器输出仅渲染并回调一次；复制、保存、贴图和挂架由主程序负责，避免重复对话框。独立白板的复制和 PNG 保存由白板自己完成，并使用同目录临时文件及替换保护已有文件；白板贴图/挂架打开独立置顶图片窗口。

`Toggle(key)` toggles these visible effects and `IsActive(key)` follows actual closure:

| key | Behavior / 行为 |
| --- | --- |
| highlight | Noninteractive yellow cursor halo and expanding click feedback / 鼠标黄圈与点击波纹 |
| laser | Red fading pointer trail / 红色渐隐轨迹 |
| spotlight | Dim desktop with cursor-centered clear circle / 聚光灯 |
| magnifier | Live GDI capture in circular magnified lens / 实时圆形放大镜 |
| whiteboard | Independent black multipage document editor / 独立多页黑板 |
| guide | Bilingual keyboard reference / 双语键位速查 |
| draw | Transparent interactive desktop InkCanvas, clear and exit controls / 桌面绘制、清空与退出 |

Noninteractive effects use layered topmost, tool-window, noactivate and mouse-transparent styles. Physical virtual-desktop bounds use Win32 metrics (negative origins allowed), cursor screen coordinates transform to actual WPF device units. Overlays request `WDA_EXCLUDEFROMCAPTURE` on Windows 10 2004+ to prevent recursive magnifier capture. Cursor polling runs on the owning dispatcher; timer and bitmap references clear on close. No hooks are installed. Capture happens only while the explicitly toggled magnifier is active; nothing is transmitted or persisted.

`DismissTop` closes guide → magnifier → spotlight → highlight → laser → draw → whiteboard; focused editor/preferences retain keyboard priority and return false to let their local controls consume Esc. Editors handle text input locally (Esc cancels text before editor); guide/draw have local Esc. Host routes global Esc when appropriate. Dispose closes owned windows and timers.

## Feature inventory / 功能对照

Reviewed `AnnotationModels.swift`, `BeautifyExporter.swift`, `BeautifyRenderService.swift`, `WhiteboardPageStack.swift`, `PresentationCoordinatorState.swift` and the previous inventory.

| Source feature | Windows implementation |
| --- | --- |
| V/F/H/L/A/R/C/M/B/N/T/E | Select, pen, highlighter, line, arrow, rectangle, ellipse, mosaic, Gaussian blur, numbered bubble, editable text, erase. Toolbar exposes every tool / 工具栏与原版字母键 |
| Selection | Drag selected mark to move, Shift+drag to scale, Delete/button to remove. Select text with T to edit again / 选择移动缩放删除、文字二次编辑 |
| Parameters | Color selector, stroke width slider; text size derives from width / 颜色与笔宽 |
| Document history | All add/delete/move/resize/text and privacy regions stored in immutable document snapshots; Ctrl+Z/Y and buttons / 统一撤销重做 |
| Privacy | Mosaic block averaging and separable Gaussian filtering modify BGRA pixels within clipped selection; exported image is a fresh flattened pixel bitmap, no original layer or metadata / 实际像素隐私处理 |
| Zoom | −/+ scale editor layout; pointer coordinates use inverse WPF layout mapping / 缩放坐标映射 |
| Quick Beautify | Toggle preview and exported result; gradient background, padding (48 default), radius (16), shadow (.32), configurable background color / 美化预览与真实导出 |
| Whiteboard | Previous/next/new page, independent per-page history, clear and export / 多页白板 |
| Preferences | Bilingual editable width/color/padding/radius/shadow/background/magnification/spotlight radius. Local JSON under LocalAppData/ScreenMark, atomic save, visible errors / 本地偏好持久化及错误反馈 |
| Presentation | All seven public keys implemented; no reserved blank buttons / 七种效果 |

Desktop draw currently uses InkCanvas pen (not every editor shape), and whiteboard is black with fixed 1280×720 pages. macOS-specific capture/record session suspension and keystroke visualization are not provided by this library interface. Gaussian/mosaic selection hit-testing uses region bounds; selection currently has no resize handles (Shift+drag performs resizing). These are behavioral differences, not claimed parity. Mixed DPI and capture exclusion require Windows execution below.

## Executed evidence / 已执行证据

macOS arm64, official Microsoft SDK 10.0.405 at `/tmp/screenmark-studio-sdk/sdk/dotnet` (outside repository). No Windows runtime or virtual machine has been accessed.

```
/tmp/screenmark-studio-sdk/sdk/dotnet run --project windows/ScreenMark.Studio.Tests -c Release
/tmp/screenmark-studio-sdk/sdk/dotnet build windows/ScreenMark.Studio.Tests -c Release -p:WindowsTests=true
```

Portable run: 18 assertions passed on production document/history/geometry/privacy/preferences/atomic-file/layer-order code. Windows test project and referenced WPF library cross-compiled Release with zero warnings/errors. `WindowsChecks.cs` has not been executed. Output paths are ignored `bin/Release/net10.0-windows10.0.19041.0/win-x64/` (DLLs, deps, runtimeconfig and Windows test exe). SDK and binaries are not committed.

## Windows acceptance / Windows 待执行验收

Run `dotnet run --project windows/ScreenMark.Studio.Tests -c Release -p:WindowsTests=true` on Windows 10 22H2 and 11 x64 in an interactive desktop. This STA executable checks rendered pixels/native dimensions/beautify output size, actual Apply button, each host output callback (save must return without a dialog), seven Toggle pairs, IsActive and layered closing. Capture tests require explicit operator execution since magnifier briefly captures local desktop. The executable opens then closes test windows; it does not install hotkeys.

Manual checks still pending / 尚待实机：

1. At 100/125/150/200% mixed DPI and negative-coordinate monitors, draw each shape, text/newline/re-edit, select/move/Shift-resize/Delete, undo/redo and erase. Inspect original pixel alignment after zoom.
2. Redact a legible secret using mosaic and blur, export through host, inspect decoded flattened PNG and confirm no underlying layer/metadata. Verify cancellation returns original, intentionally unredacted source only to host.
3. Toggle all effects over moving desktop content; click through noninteractive layers, confirm feedback and no magnifier recursion or capture of any Studio overlay. Verify bounds after monitor topology changes (current overlay bounds are taken at activation; retoggle after topology changes).
4. Draw overlay: ink, clear, Esc, repeat; whiteboard pages retain independent history. Close via X/host Toggle/Dispose and verify no timers or lingering windows.
5. Configure both languages, restart and verify persistence; invalid number/color and unwritable directory must show errors. Whiteboard save cancellation/failure must keep editor open and protect preexisting file; host editor save must only callback.
6. Exercise callback reentrancy/exceptions, clipboard lock, file access denial, long text and large 4K/8K images. Privacy filtering is CPU work on dispatcher and can pause interaction for large regions; no background threading claim.

## Follow-up integration / 本轮增量

Desktop `draw` now uses the same document tools, pen parameters, undo/redo, clear, text editing and native-pixel flattened export as the image editor. Its compact wrapping toolbar overlays a transparent physical-pixel virtual-desktop canvas. Desktop privacy M/B explicitly samples the desktop when that tool is pressed; only the selected processed patch is rendered on the otherwise transparent annotation layer. This is user-triggered local capture; exports contain annotations and processed patches, not a hidden source layer. Whiteboard starts at current physical virtual-desktop dimensions, offers editable `W×H` canvas size, black/white/green/cream backgrounds and none/dots/grid patterns. Pages keep separate documents/history; background and canvas dimensions apply across the board session.

桌面标注已复用完整文档工具栏，不再是单笔 InkCanvas。白板支持动态像素尺寸、背景和纹理，不再固定黑色 1280×720。桌面隐私工具仅在用户明确操作工具时采集本地画面，透明导出不含未遮挡原始底图层。

Desktop draw and passive overlays subscribe to their HWND's `WM_DISPLAYCHANGE` and `WM_DPICHANGED`; they requery virtual desktop bounds and reposition through `SetWindowPos`. Desktop canvas maps each source pixel through the inverse WPF device transform, relocates document marks when the virtual origin changes, and preserves original physical dimensions in export. Hooks are removed when windows close. Passive effects own exactly one timer, stopped during capture suspension and detached at close.

New public API: `using var suspension = studio.SuspendForCapture();` on the owning STA dispatcher. Keep the lease alive through actual host screenshot acquisition. Leases nest and Dispose is idempotent; only final release restores effects still enabled. An effect closed/toggled off while suspended stays closed; new effects remain hidden until release. Restore uses ShowActivated=false and does not request focus. After controller disposal a lease release cannot resurrect windows. The controller marshals lease disposal to its dispatcher when required. Screenshot host still owns capture timing; hiding must happen before acquisition begins.

新增 `SuspendForCapture()` 可嵌套、幂等释放；采集前隐藏效果并暂停采样，最后一层释放恢复仍启用的窗口，不激活窗口。关闭或异常路径请用 using/finally 释放；控制器退出后不会恢复浮层。

`Toggle("keystrokes")` / `IsActive("keystrokes")` is opt-in, default off. It polls **only** F1–F12, Escape, Delete and arrow virtual keys plus modifier state. It never queries printable keys, character translation, clipboard, focused applications or password fields. Ctrl/Alt/Shift prefixes are permitted only with those whitelisted nonprinting keys. One transient label expires in 1.2 seconds; there is no history, disk storage or network transfer. Closing stops the timer and clears the label. It intentionally omits printable shortcuts such as Ctrl+C to avoid observing text input. Esc priority is guide → keystrokes → magnifier → spotlight → highlight → laser → draw → whiteboard, with focused editor/text/preferences handling their own keys first.

按键提示仅明确打开后工作，仅显示白名单功能键及修饰键组合，1.2 秒后消失，不监听普通文字、不读取密码或其他应用数据、不保留历史。关闭立即停止采样并清空提示。

### Safe Windows self-check / 默认隔离自检

The existing command `dotnet run --project windows/ScreenMark.Studio.Tests -c Release -p:WindowsTests=true` now always constructs the controller through an **internal friend-test constructor** with its own fixed BitmapSource, controlled pointer and synthetic shortcut label. This branches before every desktop-capture/cursor/key sampling path, skips persistent preference reads, and suppresses standalone clipboard/dialog/file actions. Production's public constructor remains unchanged. The test uses no real input hook, desktop pixels, clipboard content or external application data and never falls back to native sampling. Its magnifier explicitly renders an injected frame to a bitmap and checks nonempty controlled output. It covers all eight effect toggles, nested suspend/resume visibility, board resize/export and host-only output callbacks (Save returns without a dialog). Real GDI capture/click-through/keyboard polling/monitor reconfiguration checks are **SKIPPED** by this self-check and require separately authorized manual testing.

默认 Windows STA 自检使用内部固定图源和指针/按键注入，从创建到销毁不采集桌面、不轮询真实按键、不读剪贴板或本地偏好。生产公开构造函数行为未变。真实采集、键盘轮询、混合 DPI、显示器热插拔属于明确跳过的人工验收项；本轮未访问虚拟机。

Latest Mac verification: 22 portable production assertions passed, including nested/idempotent capture leases and rejection of printable shortcut keys. Release Windows STA project cross-build passed with 0 warnings and 0 errors. Windows runtime checks remain unexecuted. Earlier pen-only/fixed-board/topology-retoggle limitations above are superseded by this follow-up; macOS-specific recording integration remains host responsibility.

## Acknowledged outputs / 宿主确认输出

`public Func<BitmapSource,string,bool>? BoardOutput { get; set; }` routes **all** whiteboard and desktop output actions to the host when assigned, including `pin/hang/save/copy/apply/cancel`. No internal clipboard, file dialog, file write or substitute image window runs on that path. Set it before toggling boards; it is looked up at each attempt. The host should return true only after it has completed the requested operation; cancellation/failure returns false. Host code must not close the editor itself.

`public void EditWithResult(BitmapSource source, Func<BitmapSource,string,bool> finished)` provides the same acknowledgement contract for normal screenshots and pinned-image editing. Existing `Edit(BitmapSource, Action<BitmapSource,string>)` remains source-compatible with its legacy notification semantics and host-owned side effects.

白板/桌面请设置 `BoardOutput`，普通图片编辑可使用 `EditWithResult`。宿主实际完成后返回 true，用户取消保存或失败返回 false；宿主无需也不应自行关闭编辑窗口。有宿主时库不会再复制、保存或生成临时贴图窗口。

A rejected or throwing output attempt keeps its rendered document, selected page and undo/redo history; an inline bilingual error/status message permits retry. Only accepted output marks the session complete and closes it. Explicit Cancel/X still notifies `cancel` once irrespective of the boolean result. Each synchronous callback runs behind a busy guard with editor input disabled; nested action, close, effect-toggle and layered-dismiss requests cannot interrupt it. Once complete, old buttons cannot emit another output or a trailing cancel. Callback exceptions on the new result-based path release the guard without completing the editor. Controller disposal requested inside output is deferred until the callback returns.

Standalone boards without `BoardOutput` retain real clipboard/atomic PNG saving; cancelled dialogs and write errors leave the document retryable. Pin/Hang without a host report an inline error and remain open; no temporary image window is created and success is never fabricated. Safe injected tests disable standalone real clipboard/file output.

本轮回归：Mac 便携生产断言 29 项通过；新增生产 OutputAttempt 的重入、取消、异常、重试成功和完成后防重复断言。Windows STA 安全测试增加假宿主的白板/桌面 pin、hang、save、copy 路由，false 后重试、模拟写入异常、撤销栈保留、回调期间关闭/再次输出拦截、成功后零重复及无宿主不得假成功；均只使用自有图源及注入输入。Windows 测试工程与 WPF 库 Release 交叉编译通过，0 警告/0 错误；尚未在 Windows 执行，也未访问虚拟机。

## Desktop construction crash fix / 桌面构造崩溃修复

The integrator reproduced a Windows 11 ARM64/x64 STA crash at `grid.Children.Add(surface)`. The previous constructor first assigned `surface` to `ScrollViewer.Content`, removed the viewer from its DockPanel, then added the still-owned canvas to a Grid. Removing a viewer from a panel does not clear its Content or the canvas's logical parent.

The constructor now chooses the layout before attaching the canvas: desktop attaches it directly to its overlay Grid; image editor and whiteboard attach it only to their ScrollViewer. Toolbar and status are detached from the unused panel before desktop attachment. No exception suppression or skipped failing mode is used. Other construction paths were inspected for reparenting; canvas image/text children are each attached once.

根因：移除 ScrollViewer 并不会解除它与 Content 的逻辑父子关系。现改为先按桌面/普通模式选择布局，再将画布仅附着一次；桌面完整工具栏、透明绘制与输出保持不变。

The safe injected Windows STA suite adds 12 cycles of whiteboard/draw open, tree-parent checks, actual document editing and accepted output, plus simultaneous visible whiteboard/draw followed by layered closure (hidden first to relinquish keyboard focus deliberately). Each cycle asserts no remaining editor windows and inactive effect state. It uses only injected images and synthetic actions, no real capture or input. Production HWND hooks remain covered by manual Windows lifecycle checks rather than being misrepresented as exercised by injection.

Mac verification: 29 portable assertions passed; WPF plus Windows STA tests cross-compiled Release with 0 warnings/errors; diff whitespace check passed. The reported Windows failure is the integrator's runtime evidence; this fix and subsequent STA scenarios still require their Windows rerun. No virtual machine was accessed.

## Dynamic canvas field fix / 动态画布字段修复

Integrator log `/tmp/screenmark-sdk-worker/studio-43f9-windows.txt` confirms output retries and 12 board/draw lifecycle cycles passed before the dynamic-board assertion failed. Root cause: constructor parameter `source` shadowed the instance field inside the resize/background closures. They replaced the captured parameter, while Render used the unchanged field. The old callback asserted dimensions before incrementing its counter; its exception was handled by the editor, causing the misleading subsequent callback-count error.

Resize and background handlers now explicitly read/write `this.source`. The safe STA regression performs multiple resizes plus a background change, invokes the real Apply control with the result-based host contract, records the actual callback before checking it, then verifies action=apply, dimensions=96×72, callbacks=1 and successful closure. Failure messages contain only expected/actual counts, action and pixel dimensions, never image content. Dynamic canvas, each effect toggle, injected magnifier/suspension and layered-dismissal cases collect independent failures, close their own windows in finally, and throw an AggregateException at the end for a nonzero exit. Earlier interdependent editing/lifecycle checks still fail immediately if their shared prerequisites break.

根因是闭包更新了被同名参数遮蔽的原图引用，渲染字段没有变化；已明确使用 this.source。测试不再在回调计数前抛出尺寸断言，改为按宿主结果接口先记录实参，再统一报告 expected/actual。后续独立用例会汇总失败，不删除断言、不跳过失败路径。

Mac: 29 portable production assertions passed; Release WPF/STA cross-build passed, zero warnings/errors. Windows runtime rerun remains with the integrator; no VM was accessed.

## Presentation commands / 演示内部命令

`TryExecutePresentationCommand(string)` consumes `sizeUp`, `sizeDown`, `toggleControls`, `togglePassthrough` when an applicable effect exists. Host retains tray, resident toolbar and global hotkey ownership. Size priority follows v1.2.2 PresentationCoordinatorState.adjustEffectSize: magnifier lens ±24 pixels (120–520), spotlight radius ±16 (50–420), cursor diameter ±8 (24–180), otherwise board/draw stroke ±1 (1.5–28). Actual render properties and brush slider update; lens sampling size respects magnification. Lens/cursor diameters and default control visibility are exposed in bilingual Configure and persisted; command size changes persist through the existing atomic preference writer (injected tests do not access preferences).

Drawing controls can be hidden/restored without clearing the document. Desktop passthrough reversibly sets WS_EX_TRANSPARENT on the drawing HWND. A separate owned, operable recovery window supplies Restore input, Tools and Exit in the selected language; it remains available when toolbar is hidden or the drawing layer is click-through, follows capture hiding, and closes with its editor. Local equivalents: Ctrl+F10 controls, Ctrl+F11 passthrough, Ctrl+plus/minus pen width. Text focus is respected; no global input hooks are added. Host maps any global equivalents to the command API. Tool buttons show symbols, selected color highlight and shortcut tooltips; background/pattern options now use the selected UI language.

工具隐藏和穿透保留独立恢复窗口，不清除笔迹；Ctrl+F10/F11 是窗口内操作，穿透后请使用恢复窗口或宿主入口。尺寸命令遵循 Mac 优先级、步长与限幅。输入框内不截获命令，不注册全局热键。

Safe Windows self-check now includes control visibility/passthrough roundtrip state, retained marks and recovery-window closure. Portable checks add all four size steps/limits (33 total assertions passed on Mac). Optional self-owned visual artifact: run `dotnet run --project windows/ScreenMark.Studio.Tests -c Release -p:WindowsTests=true -- --render-dir <empty-output-directory>` on Windows. It renders the injected drawing Window itself with RenderTargetBitmap to `studio-owned-drawing.png`, not a desktop screenshot; no real source is read. WPF/STA Release cross-compilation passed with zero warnings/errors; these Windows runtime tests and native click-through still await the integrator.

Remaining differences: Windows uses a reversible lock toggle rather than Mac's configurable held passthrough modifier; configurable color palettes/gradient stroke styles and dedicated highlighter/text size preferences are not yet equivalent. The recovery control is a standard compact owned WPF window rather than a native macOS floating palette. No claim of full visual parity or real Windows click-through verification is made.

## Remaining stroke parity / 笔触与临时穿透补齐

Compared against v1.2.2 `ColorModels.swift`: all eight start/end gradient presets are available through the bilingual Gradient button (cycles without repeating the current preset). A live swatch shows the selected brush. Each new mark stores its style in the existing Color string (solid strings remain compatible); renderer builds an absolute-bounds gradient so freehand segments share one palette rather than restarting it per segment. Shape/text/number preview and flattened export use that same renderer; immutable history retains the style. Older marks without FontSize retain the previous derived size behavior.

Configure now stores independent HighlighterWidth (8–64, default 22) and TextFontSize (14–72, default 28). New highlighter strokes use their own width; text input and rendered marks store the independent font size. Size commands advance stroke/highlighter/text together by 1/3/3 with Mac bounds. Color/gradient and width toolbar changes persist through the existing host-internal atomic preference writer and reload into future editors. Tests use only in-memory preferences. Existing Configure remains responsible for explicit highlighter/text parameter changes.

Optional held passthrough is a localized Configure checkbox mapping the Mac hardware-specific modifier to Windows Shift, default disabled. Only the active desktop drawing window reads WPF Keyboard.Modifiers; text entry is excluded. No hook, character translation, ordinary input content or external key polling is used. Release or focus loss clears temporary passthrough; closing clears it too. The locked toggle and its recovery window remain independent, and releasing a temporary hold never removes an intentional locked state. Shift resize remains available when this opt-in mode is disabled; enable temporary passthrough only when that modifier behavior is desired.

渐变预设、独立荧光笔宽和文字字号均按原版补齐。笔触预览、撤销重做及扁平导出保留样式；参数自动保存并在后续编辑器恢复。按住 Shift 临时穿透仅对激活的桌面绘制窗口生效，松开/失焦/退出恢复，不采集输入内容，锁定穿透仍可通过原恢复控件解除。

Mac verification: 37 portable assertions passed (including palette/history preservation, style-preference serialization and held focus/text/release safety); WPF plus isolated STA Release cross-build passed with zero warnings/errors. Safe Windows STA adds gradient endpoint-pixel comparison and synthetic temporary passthrough focus/release checks. Windows runtime, actual held-key click-through and visual appearance await integrator execution; no VM access or push occurred. These features supersede the previous remaining-gradient/independent-size/held-modifier gaps; Windows uses optional Shift rather than Mac Fn/CapsLock hardware behavior.
