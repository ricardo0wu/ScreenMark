cask "screenmark" do
  version "1.2.0"
  sha256 "86d7f73f580723a25d3c238b057959193adf331cf83037c8226fd412a3014cfb"

  name "ScreenMark"
  desc "Presentify-style screen annotation, region recording, and screenshot clothesline for macOS"
  homepage "https://github.com/ricardo0wu/ScreenMark"

  url "https://github.com/ricardo0wu/ScreenMark/releases/download/v#{version}/ScreenMark-v#{version}-macOS-arm64.dmg"
  app "ScreenMark.app"

  zap trash: [
    "~/Library/Preferences/com.screenmark.app.plist"
  ]
end