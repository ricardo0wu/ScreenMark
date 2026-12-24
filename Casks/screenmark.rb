cask "screenmark" do
  version "1.2.1"
  sha256 "6585a81fc0aa5c19b93858cce75e0f19a22146483841cc19b512712b0b2786af"

  name "ScreenMark"
  desc "Presentify-style screen annotation, region recording, and screenshot clothesline for macOS"
  homepage "https://github.com/ricardo0wu/ScreenMark"

  url "https://github.com/ricardo0wu/ScreenMark/releases/download/v#{version}/ScreenMark-v#{version}-macOS-arm64.dmg"
  app "ScreenMark.app"

  zap trash: [
    "~/Library/Preferences/com.screenmark.app.plist"
  ]
end