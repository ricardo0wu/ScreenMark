import Foundation

/// Sparkle 2 auto-update skeleton.
/// Add the Sparkle SPM package and uncomment integration in `AppDelegate` when
/// `SPARKLE_PRIVATE_KEY` and a signed appcast are available.
///
/// Placeholder feed URL: https://github.com/ricardo0wu/ScreenMark/releases/latest/download/appcast.xml
/// Generate releases with `scripts/generate-appcast.sh`.
@MainActor
public enum SparkleUpdater {
    public static let feedURL = URL(string: "https://github.com/ricardo0wu/ScreenMark/releases/latest/download/appcast.xml")!

    public static func configureIfAvailable() {
        #if canImport(Sparkle)
        // Wire SPUStandardUpdaterController here when Sparkle is added to Package.swift.
        #endif
    }
}