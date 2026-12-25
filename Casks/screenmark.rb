cask "screenmark" do
  version "1.2.2"
  sha256 "6b4c4416fa2316c7d9a3746fc7664a97b791d4890189a9b086844f2a01e7ddf9"

  name "ScreenMark"
  desc "Presentify-style screen annotation, region recording, and screenshot clothesline for macOS"
  homepage "https://github.com/ricardo0wu/ScreenMark"

  url "https://github.com/ricardo0wu/ScreenMark/releases/download/v#{version}/ScreenMark-v#{version}-macOS-arm64.dmg"
  app "ScreenMark.app"

  zap trash: [
    "~/Library/Preferences/com.screenmark.app.plist"
  ]
end