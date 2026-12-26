# ScreenMark Windows / Windows 版本

## 开始使用 / Getting started

支持 Windows 10 22H2 或 Windows 11 x64。完整解压后，以普通用户启动 ScreenMark.exe，保留所有子目录。工具条首次显示在当前工作区底部居中。拖动左端手柄可保存位置。已存位置挡住桌面绘制工具时，主栏在绘制期间临时移开。关闭绘制后恢复原位，期间手动拖动则使用新位置。

Extract the entire archive and run ScreenMark.exe as a standard user on Windows 10 22H2 or Windows 11 x64. Keep all subdirectories. A new toolbar starts at the bottom center of the work area. Drag its left grip to save a position. If a saved position covers the desktop drawing tools, the bar moves temporarily. Closing drawing restores its position unless you dragged it elsewhere.

- 区域截图用浮条、托盘“区域截图”或默认 Ctrl+Alt+2。拖动框选，单击或右键选窗口，Esc 取消。托盘“全桌面截图”会立即截取整个虚拟桌面。
- Use the toolbar, the tray’s Region capture command or the default Ctrl+Alt+2. Drag a region, click or right-click a window, or press Escape to cancel. Capture entire desktop immediately captures all screens.
- 结果窗点“贴图”或“挂架”。贴图双击编辑，点“应用”更新原贴图，点“悬挂”输出到晾衣架。贴图盖住编辑按钮时先拖开贴图。关闭内容窗口后可从浮条或托盘继续操作，完全退出请用托盘“退出”。
- Choose Pin or Hang. Double-click a pin to edit. Apply updates the pin and Hang sends the result to the clothesline. Move a pin aside if it covers editor buttons. Close content windows to keep working, or use Quit in the tray to exit.
- 桌面标注获得焦点时，Ctrl+F10 显隐绘制工具，Ctrl+F11 切换锁定穿透。启用按住 Shift 临时穿透后，失焦时会等当前鼠标点击松开再恢复绘制。
- With drawing focused, Ctrl+F10 toggles tools and Ctrl+F11 toggles locked click-through. When temporary Shift click-through is enabled, a click that transfers focus stays with the receiving window until release.
- 晾衣架保留顺序和内容。拖出可复制文件，“复制全部”会写入系统剪贴板。收衣可将受管文件移入回收站。录制成功后加入晾衣架，是否复制文件由偏好设置控制。
- The clothesline keeps items in order across launches. Drag out to copy files. Copy all replaces the system clipboard with an ordered file list. Removing managed files can send them to the Recycle Bin. Completed recordings are added to the clothesline. Automatic file copying is configurable.

## 构建与验证 / Build and verification

从仓库根目录使用 .NET SDK 10.0.405 执行 `DOTNET=/absolute/path/dotnet bash windows/scripts/package.sh`。脚本执行跨平台回归，按锁文件还原并打包实际 Studio 和 Recording 项目。以包内 SOURCE-COMMIT.txt 和包外 SHA256SUMS.txt 识别具体交付。

Run the command above from the repository root with .NET SDK 10.0.405. The package script runs portable checks, restores locked dependencies and builds the integrated Studio and Recording implementations. Match SOURCE-COMMIT.txt to the external checksum manifest.

**历史实测 60db27e / Tested baseline 60db27e** — 本机 Parallels Windows 11 ARM64 普通用户运行 x64 包。中文无参数启动、拖选后贴图与挂架、贴图编辑后悬挂、失焦取消、关闭再用和重启保留均经过外部鼠标键盘操作。该构建默认位置可能遮挡绘制第二排或恢复按钮，Ctrl+F10 可找回绘制工具，拖动浮条可让开。后续构建的验收以对应 ZIP 外部报告为准。

On the Windows 11 ARM64 VM, an ordinary user ran the x64 package from revision 60db27e. External mouse and keyboard checks covered region selection, Pin, Hang, editing a pin and hanging the result, focus loss, closing and reusing windows, and restart persistence. Its toolbar could overlap a second row or recovery controls. Ctrl+F10 restored the tools and dragging the toolbar cleared the overlap. Use the matching external report for later revisions.

上述基线的独立主包自检和 Windows STA 测试分别输出 13、73 条 PASS，两个进程均以 0 退出。内部测试、实点结果与其他版本分开记录。未由此验证所有多屏 DPI 组合、原生 x64 机器、系统和麦克风音频、真实登录启动或用户剪贴板。

The baseline host self-test and Windows STA suite reported 13 and 73 PASS lines respectively, both with exit code 0. These checks are separate from external interaction tests. They do not establish mixed-DPI coverage, native x64 results, system or microphone audio, actual sign-in startup or use of the user's clipboard.

## Runtime prerequisites / 运行前置条件

The ZIP includes .NET 10 x64 for the WPF host. Recording runs in RecordingWorker/ScreenMark.Recording.Worker.exe (.NET Framework 4.8, built into the supported Windows versions) with its configuration, ScreenRecorderLib.dll and MIT license. The mixed-mode DLL is deliberately excluded from the .NET 10 process.

ZIP 内含主程序的 .NET 10 x64 运行时。录屏后端需要 Windows 自带 .NET Framework 4.8、Media Foundation，以及 Microsoft Visual C++ x64 运行库。未捆绑、复制或安装任何 VC++ 组件。缺件会显示明确录屏错误，其他功能仍可使用；不能将此包称为无需前置组件的全新机器录屏认证包。

If dependencies are missing, use Microsoft's [official Visual C++ runtime guidance](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist/) and [official x64 installer](https://aka.ms/vc14/vc_redist.x64.exe). Installing it is a separate user/admin action; ScreenMark does not elevate or install it. Windows N/KN may also require the official Media Feature Pack. No prerequisites were installed or changed during this task.

## Isolated self-check / 隔离自检

`ScreenMark.exe --self-test C:\unique\temporary\evidence` bypasses normal tray settings and hotkeys, renders only its own WPF content (including shelf and selection test windows), probes the worker using EXIT only, writes PNG/text evidence, and exits. It never sends START, records audio, reads clipboard, or takes a desktop screenshot. Check the actual process exit code, require the expected final PASS markers in self-test.txt and reject any FAIL entry. The exit code alone cannot establish success.

Separate Studio STA tests use injected image/pointer input. RecordingHarness `--isolated-self-check` verifies a process-owned HWND with audio and pointer capture disabled and no desktop fallback. Neither these checks nor ARM64 x64 emulation results certify mixed-DPI multi-monitor selection, native x64 hardware capture, screen-region panning, or microphone/system audio.

## 登录启动与数据目录 / Launch at login and data folders

把整个 ZIP 解压到长期保留的固定目录，运行其中的 `ScreenMark.exe`，不要在压缩包或临时目录内启动。打开齿轮或托盘的「快捷键设置」，勾选「登录时启动」并保存。下次当前用户登录时，Windows 会按 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` 下的 `ScreenMark` 字符串启动带双引号的完整程序路径。取消勾选并保存会移除该值。移动或删除程序前请先关闭此开关，移动后从新路径重新启用。开关核对当前可执行文件的注册路径，Windows 启动应用禁用状态或组织策略仍可能阻止实际启动。

Extract the full ZIP to a permanent folder. In Preferences, enable Launch at login and save. This registers the quoted absolute path of this copy of ScreenMark.exe in the current user's Run key. Disable and save before moving or removing it, then enable from its new location. Windows startup restrictions may still apply.

普通模式继续使用 `%LOCALAPPDATA%\ScreenMark` 下的 `Media`、`studio.json` 和 `Recording`。测试时只给子进程指定 `SCREENMARK_DATA_ROOT` 到新的独立目录。该目录直接存放主设置、晾衣架索引、默认媒体及 `studio.json`，其 `Recording` 子目录存放录制偏好和诊断日志。自动截图和录制输出目录须位于此根内。此模式使用根内的 `login-startup.json` 模拟登录项，不读写真实 Run 项，也不会在登录时启动。隔离目录不会隔离系统剪贴板、截图范围或快捷键。测试前请在根内预设 `settings.json` 为 `{"Shortcuts":{},"RecordingAutoCopy":false}`，仅在专用场景使用截图和录屏功能。
