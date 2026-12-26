# Publish inspection, 2026-12-26

Actual macOS arm64 commands, SDK 10.0.405 isolated at /tmp/screenmark-recording-sdk:

```
dotnet publish windows/ScreenMark.Recording.Tests/Harness/RecordingHarness.csproj -c Release -r win-x64 --self-contained true -o /tmp/screenmark-recording-publish-isolated
python3 windows/ScreenMark.Recording.Tests/inspect_publish.py /tmp/screenmark-recording-publish-isolated
dotnet run --project windows/ScreenMark.Recording.Tests/ScreenMark.Recording.Tests.csproj -c Release
```

Publish completed; deliberate warning: VC++ runtime not bundled. C# compilation has no other warnings. Inspection `missing: []` confirms .NET host, coreclr, hostfxr, hostpolicy, managed library, and **transitively published** RecordingWorker/ScreenMark.Recording.Worker.exe, exe.config, ScreenRecorderLib.dll. Both worker and native DLL have PE machine 0x8664. No Windows execution was performed here.

ScreenRecorderLib.dll SHA256 `90721230f0cd531a522ec763b4d5d763f59ecf5e13c253621573044b9802aa71` from NuGet exact 6.6.0 (package content SHA512 in worker/packages.lock.json). .NET Framework 4.8 reference assemblies exact 1.0.3 are build-only, never published. Native backend is Framework C++/CLI, importing mscoree.dll: it is intentionally isolated in a net48 worker, **not loaded into the .NET 10 application**. Therefore ijwhost.dll is neither expected nor required for this process architecture. Windows 10 22H2/11 includes Framework 4.8 or later; OS component removal/corruption can still prevent worker launch. Host remains available on worker failure.

Native PE imports:

```
KERNEL32 SHLWAPI MSVCP140 AVRT WINMM WindowsCodecs CONCRT140 MF dwmapi d2d1
VCRUNTIME140 VCRUNTIME140_1 d3d11 dxgi MFPlat MFReadWrite USER32 GDI32 ole32
OLEAUT32 mscoree
api-ms-win-crt-{stdio,runtime,heap,string,math,filesystem,time,convert,locale}-l1-1-0
api-ms-win-core-winrt-l1-1-0 api-ms-win-core-winrt-error-l1-1-1
```

All are Windows components except four app-local VC++ DLLs: concrt140.dll, msvcp140.dll, vcruntime140.dll, vcruntime140_1.dll. The self-contained .NET distribution's vcruntime140_cor3.dll is **not** a substitute. Inspection confirms these four are absent in the tested publish; clean-machine recording is consequently **not certified**.

Redistribution permission for VC++ individual files is tied to licensed Visual Studio users and Microsoft terms: [official redistribution instructions](https://learn.microsoft.com/en-us/cpp/windows/redistributing-visual-cpp-files). No licensed VS redist source or accepted licensing entitlement was provided in this Mac workspace, so no DLLs were scraped or repackaged. A licensed release builder can supply the four matching x64 files from its official Visual Studio `VC/Redist/MSVC/<locked-version>/x64/Microsoft.VC143.CRT` directory using `-p:VCRuntimeDirectory=/absolute/licensed/path`; project copies them into RecordingWorker and fails if any file is missing. Release builder must record exact version, hashes and Microsoft license notices. This optional path has not been exercised with real VC++ files here. Alternative: user explicitly installs the [official latest supported VC++ x64 redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist), which may require elevation; it does not meet the no-prerequisite distribution goal. Missing dependencies produce a recording error while other app functions stay usable. Windows N/KN additionally needs the OS Media Feature Pack.

The published files and logs remain local temporary artifacts, not Git content. Re-run inspection after every packaging change and retain its JSON with the release acceptance evidence.
