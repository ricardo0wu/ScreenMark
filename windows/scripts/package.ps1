param([string]$Dotnet = 'dotnet')
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)
$locks = @('ScreenMark.App/packages.lock.json','ScreenMark.Core/packages.lock.json','ScreenMark.Recording/packages.lock.json','ScreenMark.Recording/Worker/packages.lock.json')
$before = @($locks | ForEach-Object { (Get-FileHash $_ -Algorithm SHA256).Hash })
function Invoke-Dotnet {
    & $Dotnet @args
    if ($LASTEXITCODE -ne 0) { throw "dotnet failed: $LASTEXITCODE" }
}
Invoke-Dotnet run --project ScreenMark.Core.Tests -c Release -p:RestoreLockedMode=true
Invoke-Dotnet run --project ScreenMark.Studio.Tests -c Release -p:RestoreLockedMode=true
Invoke-Dotnet run --project ScreenMark.Recording.Tests -c Release -p:RestoreLockedMode=true
Invoke-Dotnet restore ScreenMark.App --locked-mode
if (Test-Path artifacts/publish) { Remove-Item artifacts/publish -Recurse -Force }
Invoke-Dotnet publish ScreenMark.App -c Release -m:1 -r win-x64 --no-restore --self-contained true -p:RestoreLockedMode=true -o artifacts/publish
$after = @($locks | ForEach-Object { (Get-FileHash $_ -Algorithm SHA256).Hash })
if (Compare-Object $before $after) { throw "Lock files changed during packaging" }
foreach ($name in @('ScreenMark.Recording.Worker.exe','ScreenMark.Recording.Worker.exe.config','ScreenRecorderLib.dll','ScreenRecorderLib.LICENSE.txt')) {
    if (!(Test-Path "artifacts/publish/RecordingWorker/$name")) { throw "Missing recording worker file: $name" }
}
if (!(Test-Path artifacts/publish/ScreenMark.exe)) { throw 'Missing host executable' }
if (Test-Path artifacts/publish/ScreenRecorderLib.dll) { throw 'Mixed-mode DLL leaked into host directory' }
Copy-Item docs artifacts/publish/docs -Recurse
Copy-Item licenses artifacts/publish/licenses -Recurse
git rev-parse HEAD | Set-Content artifacts/publish/SOURCE-COMMIT.txt
if ($LASTEXITCODE -ne 0) { throw 'Cannot record source commit' }
Compress-Archive -Path artifacts/publish/* -DestinationPath artifacts/ScreenMark-win-x64.zip -Force
$hash = (Get-FileHash artifacts/ScreenMark-win-x64.zip -Algorithm SHA256).Hash.ToLowerInvariant()
"$hash  ScreenMark-win-x64.zip" | Set-Content artifacts/ScreenMark-win-x64.zip.sha256 -Encoding ascii
