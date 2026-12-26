#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
DOTNET="${DOTNET:-dotnet}"
lock_files=(ScreenMark.App/packages.lock.json ScreenMark.Core/packages.lock.json ScreenMark.Recording/packages.lock.json ScreenMark.Recording/Worker/packages.lock.json)
screenmark_lock_hashes=$(shasum -a 256 "${lock_files[@]}")
"$DOTNET" run --project ScreenMark.Core.Tests -c Release -p:RestoreLockedMode=true
"$DOTNET" run --project ScreenMark.Studio.Tests -c Release -p:RestoreLockedMode=true
"$DOTNET" run --project ScreenMark.Recording.Tests -c Release -p:RestoreLockedMode=true
"$DOTNET" restore ScreenMark.App --locked-mode
rm -rf artifacts/publish
rm -f artifacts/ScreenMark-win-x64.zip
"$DOTNET" publish ScreenMark.App -c Release -m:1 -r win-x64 --no-restore --self-contained true -p:RestoreLockedMode=true -o artifacts/publish
test "$screenmark_lock_hashes" = "$(shasum -a 256 "${lock_files[@]}")"
test -f artifacts/publish/ScreenMark.exe
for file in ScreenMark.Recording.Worker.exe ScreenMark.Recording.Worker.exe.config ScreenRecorderLib.dll ScreenRecorderLib.LICENSE.txt; do
  test -s "artifacts/publish/RecordingWorker/$file"
done
# Mixed-mode DLL must remain in its Framework worker, never in the .NET 10 host.
test ! -f artifacts/publish/ScreenRecorderLib.dll
cp -R docs artifacts/publish/docs
cp -R licenses artifacts/publish/licenses
git rev-parse HEAD > artifacts/publish/SOURCE-COMMIT.txt
if ! git diff --quiet -- .; then echo "Working tree modified; test package only" >> artifacts/publish/SOURCE-COMMIT.txt; fi
(cd artifacts/publish && zip -qr ../ScreenMark-win-x64.zip .)
shasum -a 256 artifacts/ScreenMark-win-x64.zip > artifacts/ScreenMark-win-x64.zip.sha256
