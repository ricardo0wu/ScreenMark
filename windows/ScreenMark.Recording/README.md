# ScreenMark Windows recording / Windows 区域录屏

Based on main v1.2.2 `7746d4d9f78dcd7a2f22dc878fae9c77c656d694`.

## Integration / 集成

Reference ScreenMark.Recording.csproj from a win-x64 WPF .NET 10 application. Set the executable manifest to PerMonitorV2 **before creating any windows**; the standalone acceptance harness demonstrates this. Construct `RecordingController(bool chinese)` on the main STA Dispatcher. Call all methods and properties there. Start accepts virtual desktop physical pixels (negative origins supported); dimensions round down to even pixels for H.264. Callbacks run on that Dispatcher, exactly one per accepted Start. Busy Start throws synchronously. Completed returns the absolute MP4 path. Keep the controller alive until terminal callback; Dispose cancels. The host owns shortcuts, region selection, clipboard, result UI and clothesline integration. Do not invoke Stop from an Esc handler.

主程序须使用 PerMonitorV2、STA 主 Dispatcher。全局区域单位是物理像素，允许负坐标。成功回调返回 MP4 绝对路径，主程序负责剪贴板、晾衣架与完成提示。库中 Esc 不会停止录制。Dispose 取消并清理当前会话。

## Implemented behavior / 已实现行为

Explicit preflight confirmation; independent default WASAPI output loopback and microphone toggles; both enabled mixes through native backend; both disabled records silent video. Cursor option, 15/30/60 fps, pause/resume, mute, explicit stop, duration HUD; runtime defaults match macOS (system on, mic off, cursor on, 30fps). Preferences persist locally. Native asynchronous completion finalizes MP4 before a no-overwrite rename from a unique partial path. Failure deletes only that session's partial path. Device/permission/runtime errors propagate to host. No capture starts before confirmation.

Thin transparent click-through border, separate external drag handle, capture-excluded windows (Windows 10 2004+), full physical virtual desktop composition with source positions, fixed output size and dynamic crop. Drag uses immutable global cursor/initial rectangle, 33ms coalescing and final synchronous update; clamps to desktop bounds. Gaps between monitors can be black. No global keyboard hooks.

## Dependencies / 分发

ScreenRecorderLib **6.6.0**, exact NuGet version, MIT license, packages.lock.json locks content hash. Upstream https://github.com/sskodje/ScreenRecorderLib/tree/v6.6.0 . Uses Desktop Duplication, WASAPI and Microsoft Media Foundation; no FFmpeg executable, downloads at runtime, cloud calls or administrator capture privileges. NuGet native mixed-mode DLL must accompany output. Upstream requires VC++ 2015–2022 x64 runtime and Windows Media Foundation (N/KN needs Media Feature Pack). **App-local VC++ runtime packaging has not been supplied here, so clean-machine no-prerequisite distribution is not yet verified.** Host should publish self-contained win-x64 and include properly licensed app-local VC++ runtime. Do not ship only the managed library DLL.

## Verification / 验证

See ../ScreenMark.Recording.Tests/ACCEPTANCE.md. Mac build verifies API/packaging compilation, not Windows native execution. Windows true recording, audio synchronization, encoder behavior and UI/DPI acceptance remain unexecuted in this macOS workspace.

## Known limits / 已知限制

No Windows hardware available here. No claim of playable output or audio fidelity until real acceptance passes. Native failure recovery and Dispose during encoder finalization require Windows stress verification. Audio mute is combined; independent source enable switches are preflight only. Display layout changes safely stop recording; sources are re-enumerated on next Start. No bundled VC++ runtime; automated decode self-check exists but remains unexecuted on Windows. These are remaining delivery gaps, not passed tests.

## Follow-up architecture and reliability update

Native backend now lives in an automatically copied **net48 worker process**; the public library and application stay .NET 10 WPF. This avoids loading Framework C++/CLI into CoreCLR and isolates native crashes/missing dependencies. IPC is redirected local process stdin/stdout, no network or shared public endpoint. See ../ScreenMark.Recording.Tests/PUBLISH-EVIDENCE.md for actual self-contained publish and PE dependency inspection. Preserve the entire RecordingWorker folder when distributing.

Preferences now persist atomically in LocalAppData/ScreenMark/Recording/preferences.json. Diagnostic logs contain UTC timestamps and fixed event codes only, with a 64KiB rotation threshold and one previous file; no region coordinates, captured pixels, device names, file paths or native error text is logged. Terminal transitions use an atomic gate; stop requests are idempotent. A 20-second finalization timeout ends the UI session, retires/kills the worker asynchronously and retains the partial MP4 for recovery. Native failure disposal is bounded away from the UI thread.

Controls are physically placed within a real monitor rectangle even for full desktop, negative origins and disjoint layouts, preferring space outside capture and falling back inside with capture exclusion. Full-desktop immovable handle is hidden. WM_DISPLAYCHANGE requests safe stop/save with a bilingual title notice; layout is recomputed. WM_DPICHANGED recomputes placement on border, handle and control windows; hooks are removed at close. Policy is conservative: **any display topology/resolution change ends the current recording**, including changes where a region might remain valid; sources are re-enumerated on next recording. Region pan keeps output dimensions and the worker acknowledges applied crop commands, but native frame correctness remains a Windows acceptance item.

中文：录制后端已隔离成随包复制的 net48 子进程；主库仍为 .NET 10。偏好本机持久化；诊断仅记录固定事件码并限量轮转。停止去重，20 秒收尾超时保留临时文件。全屏和异形桌面控制条回退至可见屏幕内并排除采集，无法移动时隐藏拖柄；显示布局变化采用保守策略停止并保存，下一次录制重新枚举。真实发布与缺少 VC++ 运行库的准确证据见测试目录说明；尚未运行 Windows 实录或访问虚拟机。
