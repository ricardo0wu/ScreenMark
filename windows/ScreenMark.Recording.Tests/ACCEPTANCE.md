# Actual evidence and Windows acceptance / 实测证据与验收

2026-12-26 macOS arm64, isolated Microsoft SDK `/tmp/screenmark-recording-sdk`, SDK 10.0.405. Base commit 7746d4d.

Executed:

```
dotnet build windows/ScreenMark.Recording.Tests/Harness/RecordingHarness.csproj -c Release
dotnet run --project windows/ScreenMark.Recording.Tests/ScreenMark.Recording.Tests.csproj -c Release
```

Release library + harness compiled successfully, zero warnings/errors. Portable suite: PASS 1005 geometry assertions (negative desktop coordinates, drag lock, clamping, even dimensions, invalid region). This is algorithm verification, not simulated or real recording.

Windows 10 22H2 / 11 x64 **not run**. Reproduce with:

```
dotnet run --project windows/ScreenMark.Recording.Tests/Harness/RecordingHarness.csproj -c Release
```

Harness uses PerMonitorV2. Enter physical `x,y,width,height`, including negative coordinates, and click Record. Output is under Videos/ScreenMark. No automatic capture on launch. Save test logs with OS version, GPU, monitor geometry/scales and audio devices; avoid including private captured content.

Manual real-recording matrix (all pending):

1. Play a locally owned moving clock/color test scene and a locally owned tone. Record 10 seconds system audio, then mic only, both and neither. Stop explicitly. Verify each MP4 in Windows Media Player, fixed dimensions, nonzero duration, audio tracks as selected and audible sync at beginning/end. Record exact results and retain consented test files as evidence.
2. Drag handle while recording across monitors including x<0 and y<0, at 100/150/200% DPI. Verify decoded content follows frame, dimensions stay fixed, no accumulated offset or jump on release; seek start/middle/end.
3. Verify clicks pass through border; handle and HUD remain distinct; neither appears in decoded video. Verify edges, monitor gaps and full-desktop handle accessibility.
4. Cancel preflight, deny mic permissions, disconnect devices, lock/unlock, unplug display, exhaust destination permissions, dispose while preparing/recording/finalizing. Verify one terminal callback on STA, IsBusy transition, no partial file left and existing files intact.
5. Pause/resume and mute; verify output playback continuity and chosen source behavior. Hold Esc during recording: it must continue. Close control window: it initiates stop.
6. Publish self-contained x64 and launch on a clean standard-user Windows machine with no SDK; explicitly test native VC++/Media Foundation requirements. This clean-machine gate is currently unresolved.

中文：以上 Windows 真录、音轨解码、多屏混合 DPI、权限异常及干净机器分发均尚待执行；不能将 Mac 编译和几何测试视作真机通过。

## Follow-up portable and publish checks

Updated portable suite: PASS 1013 geometry/layout assertions plus 1000 concurrent terminal attempts with exactly one winner. Real self-contained publish and import evidence are in PUBLISH-EVIDENCE.md. These tests still do not establish native capture, mixed audio or DPI behavior.

## Isolated owned-window test (no desktop capture)

From the published folder on Windows, with VC++ runtime available:

```powershell
.\RecordingHarness.exe --isolated-self-check "$env:TEMP\ScreenMark-Isolated-Evidence"
$LASTEXITCODE
```

No interaction is required after this explicit command. It creates one uniquely named owned test window, sends that window's HWND and owner PID to the same native worker, uses **only** WindowRecordingSource(HWND), validates ownership, and never enumerates or falls back to desktop sources. System loopback, microphone and cursor are hard-disabled. Test records about six seconds using the product H.264/MP4 encoder options and the same Stop/terminal/final rename path. The test pattern changes red→green and a white marker moves over time. It auto-stops, decodes two points with the Windows media decoder, and produces MP4, isolated-before.png, isolated-after.png and isolated-evidence.json with HWND, owner PID, timestamps, dimensions, duration, RGB samples and HasVideo/HasAudio. Exit 0 means decoded color transition, video/duration and absence of audio passed; exit 1 means evidence failed; exit 2 means skipped/failed startup or decode, with isolated-error.json. Marker position can be independently inspected in PNGs. Unsupported Windows Graphics Capture or unavailable native dependencies produce failure evidence, never desktop fallback. Files contain only the owned test window. Run in a fresh empty output directory for each attempt.

This is **not** the true screen-region pan test: JSON explicitly sets ScreenRegionPanVerified=false. It verifies silent single-window capture/encode/finalization/decode only. The GUI's separate explicit real recording + decode self-check creates a red/green test scene, records a 120px region, moves the capture region mid-recording, and verifies decoded colors; select desired audio switches in its preflight. It emits evidence.json and before/after PNGs. Audio HasAudio confirms an audio stream, not source mix or audible synchronization; those still require the manual audio matrix. None of these Windows tests were run by this worker, and no VM was accessed.

## Decoder correction: exact samples instead of playback cache (2026-12-26)

The original Windows run produced a valid 640×480 H.264 silent video with 219 frames (7.3s), while both MediaPlayer render snapshots read stale red pixels. The acceptance harness now uses Windows **Media Foundation synchronous IMFSourceReader.ReadSample**, CPU RGB32 conversion and the returned sample PTS. It decodes sequentially to end-of-stream, keeping only requested frames; there is no seek, playback, RenderTargetBitmap, render surface cache, or fixed decoding delay. All COM/MF resources are released on the decoding thread. No external decoder is shipped or required.

The first returned sample at/after each target (1.0s and 4.5s for isolated capture, 0.7s and 3.5s for region pan) is saved as decoded-before.png / decoded-after.png. JSON records requested and **actual sample** times in 100ns ticks, sample duration, decoded frame ordinal, full decoded frame count, actual video endpoint/duration, dimensions, RGB, and white marker pixel count/centroid. Timing error greater than 100ms fails acceptance. Existing thresholds remain red R>180/G<80 and green G>180/R<80, duration >=4 seconds, isolated dimensions exactly 640×480 and no audio track. Isolated capture additionally requires >200 white pixels per frame and marker movement >30 pixels right and >10 pixels down. FailureReasons reports violated gates. A static red video, a stationary marker, stale timestamps, late samples, an unexpected audio stream and a short video all fail portable negative tests. Native errors include exception type, HRESULT and message in sample-error.json. The original files are never overwritten by decode-only mode.

Re-test an explicitly specified, existing owned test MP4 on Windows (no capture, no native recorder launch):

```powershell
$clip = Join-Path $env:TEMP 'ScreenMark-MF-Positive\isolated-60bd15b8f1174349a2ed2e62806ced79.mp4' # Use the filename from your own run.
Start-Process .\RecordingHarness.exe -ArgumentList @('--decode-isolated', ('"' + $clip + '"'), ('"' + "$env:TEMP\ScreenMark-Sample-Recheck" + '"')) -Wait -PassThru
```

The destination must be empty and outside the source evidence directory. Input must be named isolated-<32 hex>.mp4 beside a provenance isolated-evidence.json declaring real-owned-window-only and WindowRecordingSource(HWND), no desktop fallback. New isolated-evidence.json includes the input SHA256; expected original is `9bb42268004ef945414104129feec2e56a31913ce841bb16254686c72a611b6b`. Exit 0=all gates passed, 1=decoded evidence failed, 2=decode or validation error. Validation errors go to stderr; native decode errors also create sample-error.json. Use a fresh destination for each invocation.

Explicit true owned-window positive and static-red negative recording commands:

```powershell
Start-Process .\RecordingHarness.exe -ArgumentList @('--isolated-self-check', "$env:TEMP\ScreenMark-MF-Positive") -Wait -PassThru
Start-Process .\RecordingHarness.exe -ArgumentList @('--isolated-self-check-static-red', "$env:TEMP\ScreenMark-MF-Negative") -Wait -PassThru
```

Both remain owned HWND-only, silent and without cursor capture. Positive expects exit 0; static-red keeps the moving marker but never turns green and **must exit 1**. The negative control is identified in Capture.NegativeControl. These live commands still require product recording runtime prerequisites. Decode-only uses Windows MF directly and does not need the recorder's VC++ dependency.

Actual work performed on macOS: read original MP4/JSON without changes; installed ffmpeg independently decoded its target samples as RGB [255,0,0] and [0,254,0], white counts 1551/1596 and centroids (63.46,158.08)/(219.55,221.45), confirming existing marker thresholds fit the genuine recording. Source SHA256 verified unchanged. ffmpeg is solely a developer cross-check, not a new package dependency. Portable positive and six negative assertions passed alongside existing tests. win-x64 self-contained publish succeeded at /tmp/screenmark-recording-sample-decode with only the pre-existing VC++ distribution warning. The new MF path is compiled but **has not been run on Windows by this worker**; coordinator must run the decode-only command to verify the fix natively. No VM was accessed, no original evidence modified, and no production source or dependency lock file changed.

中文：新路径根据解码样本的真实 PTS 取帧，不再等待播放渲染；颜色、白块位移、时间、时长及无音轨门槛均保留或加强。仅复测已有测试文件的参数不会启动采集，输出目录必须与原证据隔离。Mac 独立解码确认原 MP4 正常，但 Windows 新接口实测由整合者执行。

## Shared MF argument failure and process status correction

The 1d31691 decode failure was a runtime error, **not** evidence that the red negative passed. The local read-only mf-final-evidence copy contained sample-error.json with DECODE_FAILURE / ArgumentException / 0x80070057; the integrator additionally reports both newer live captures reached the same shared decoder error. No content conclusion can be drawn from those failed decodes. Direct `prlctl exec` WinExe status is not a reliable substitute for a waited child process ExitCode.

A definite decoder argument defect was found: MF_MT_SUBTYPE used `f7e34c9a-42e8-4714-b783-5ebd4a3ae504`, while the [Microsoft SDK mfapi.h definition](https://github.com/microsoft/win32metadata/blob/main/generation/WinSDK/RecompiledIdlHeaders/um/mfapi.h) is **f7e34c9a-42e8-4714-b74b-cb29d72c35e5**. The old attribute key did not set a legal media subtype. The corrected shared MfContracts constants are now linked into portable regression tests. The old error did not record a stage, so exact historical failing call cannot be proven from that JSON alone; Windows replay remains necessary to confirm resolution. Source Reader, IMFAttributes, IMFSample and IMFMediaBuffer vtable slots, parameter widths and pointer parameters were checked against mfreadwrite.h/mfobjects.h. Missing negotiated stride now uses the platform MFGetStrideForBitmapInfoHeader function; copy verifies non-null buffer, current/max length, signed stride and last-row extent before accessing memory.

Native errors now retain HRESULT plus stage names such as reader.open-file, output.set-RGB32-type, output.frame-size, sample.read[N], sample.duration[N], sample.lock-buffer[N], sample.copy-RGB32[N] and sample.analyze-and-save[N]. Diagnostics contain operation identifiers, HRESULT, frame ordinal and exception class, no captured pixels, device identities or raw file paths in stage identifiers. sample-error.json preserves these fields. No gates were relaxed.

Main now returns Int32 and explicitly returns Application.Run() to the OS. Important qualification: [WPF Application.SetExitCode](https://github.com/dotnet/wpf/blob/main/src/Microsoft.DotNet.Wpf/src/PresentationFramework/System/Windows/Application.cs) also sets Environment.ExitCode, so the old void Main alone does **not** explain the outer channel's 0; it is not proof the validator returned 0. Each normal command emits harness-result.json containing Mode, ExitCode and PASS / EVIDENCE_FAILED / RUNTIME_ERROR, with the detail artifact name. Results remain 0=pass, 1=decoded content failed acceptance, 2=runtime/validation error. Failure to write the result changes the code to 2 and reports stderr. Invalid command shapes return 2 instead of opening the GUI. For rejected unsafe/nonempty output destinations no file is written there.

First verify exit propagation without recording or decoding:

```powershell
0..2 | ForEach-Object {
  $out = Join-Path $env:TEMP ("ScreenMark-exit-" + $_ + '-' + [guid]::NewGuid().ToString('N'))
  $p = Start-Process .\RecordingHarness.exe -ArgumentList @('--exit-code-self-test', "$_", ('"' + $out + '"')) -Wait -PassThru
  "requested=$_ actual=$($p.ExitCode)"
  Get-Content (Join-Path $out 'harness-result.json')
}
```

For each of the **existing** three explicitly known own test MP4s (old positive, newer positive, newer static-red), run this without starting any capture:

```powershell
$clip = '<absolute path of the existing isolated-GUID.mp4>'
$out = Join-Path $env:TEMP ('ScreenMark-MF-replay-' + [guid]::NewGuid().ToString('N'))
$p = Start-Process .\RecordingHarness.exe -ArgumentList @('--decode-owned-test', ('"' + $clip + '"'), ('"' + $out + '"')) -Wait -PassThru
$p.ExitCode
Get-Content (Join-Path $out 'harness-result.json')
```

`--decode-owned-test` is an explicit assertion that the named local isolated-<32 hex>.mp4 is the operator's own known test output. It bypasses the success-only provenance JSON requirement, because the failed old decodes never wrote that JSON. Filename restrictions, an empty destination outside the original evidence directory, decoder bounds and every content gate are unchanged. It does not launch a recorder or enumerate files. `--decode-isolated` retains its original provenance requirement. Expected true process codes: old/new moving red→green positives 0, static red 1; any MF error 2 with a named stage, never silently reclassified as content failure or pass. Inspect decoded samples and marker centroids before declaring success.

Actual macOS verification: self-contained x64 publish at /tmp/screenmark-recording-mf-guid-fix succeeded with only the pre-existing VC++ distribution warning; portable suite passed prior layout/terminal/content cases plus SDK constant checks, and PE metadata inspection of the actual published RecordingHarness.dll confirms its entry point returns Int32. Command:

```
dotnet run --project windows/ScreenMark.Recording.Tests/ScreenMark.Recording.Tests.csproj -c Release -- /tmp/screenmark-recording-mf-guid-fix/RecordingHarness.dll
```

The corrected native decoder and WPF exit probes have **not** been executed on Windows by this worker. No VM access, source evidence edit, production code change or lock file change was performed.

中文：旧负例结果是解码运行错误，不能记为内容通过；已修复 SDK subtype 常量，并为原生调用增加步骤定位。退出码以等待后的进程值和 harness-result.json 为准；WPF 原本也会设置 Environment.ExitCode，故不能把外层通道的 0 全部归因于 void Main。现有录制样本可用 --decode-owned-test 只读复验，无须重新采集。
