cask "screenmark" do
  version File.read(File.expand_path("../../VERSION", __dir__)).strip
  sha256 :no_check

  name "ScreenMark"
  desc "Presentify-style screen annotation and capture for macOS"
  homepage "https://github.com/ricardo0wu/ScreenMark"

  url "https://github.com/ricardo0wu/ScreenMark/releases/download/v#{version}/ScreenMark-#{version}.dmg"
  app "ScreenMark.app"

  zap trash: [
    "~/Library/Preferences/com.screenmark.app.plist"
  ]
end