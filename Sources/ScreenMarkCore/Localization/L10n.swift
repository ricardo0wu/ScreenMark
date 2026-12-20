import Foundation
import os

public enum AppLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system:
            return L10n.string("language.system")
        case .english:
            return "English"
        case .simplifiedChinese:
            return "简体中文"
        }
    }
}

public enum L10n: Sendable {
    private static let languageLock = OSAllocatedUnfairLock<AppLanguage>(initialState: .system)

    public static var language: AppLanguage {
        get { languageLock.withLock { $0 } }
        set { languageLock.withLock { $0 = newValue } }
    }

    public static func resolvedLocaleCode(
        for language: AppLanguage = L10n.language,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> String {
        switch language {
        case .english:
            return "en"
        case .simplifiedChinese:
            return "zh-Hans"
        case .system:
            for candidate in preferredLanguages {
                let lower = candidate.lowercased()
                if lower.hasPrefix("zh") {
                    return "zh-Hans"
                }
                if lower.hasPrefix("en") {
                    return "en"
                }
            }
            return "en"
        }
    }

    public static var resourceBundle: Bundle {
        // 1. Packaged .app bundle: Contents/Resources/ScreenMark_ScreenMarkCore.bundle
        if let resourceURL = Bundle.main.resourceURL {
            let bundled = resourceURL.appendingPathComponent("ScreenMark_ScreenMarkCore.bundle")
            if let bundle = Bundle(url: bundled) {
                return bundle
            }
        }
        // 2. Packaged .app bundle with lproj directly in Contents/Resources/
        if Bundle.main.path(forResource: "en", ofType: "lproj") != nil,
           Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: "en.lproj") != nil {
            return Bundle.main
        }
        // 3. SwiftPM build/run/test resource bundle next to main bundle
        let mainAdjacent = Bundle.main.bundleURL.appendingPathComponent("ScreenMark_ScreenMarkCore.bundle")
        if let bundle = Bundle(url: mainAdjacent) {
            return bundle
        }
        // 4. SwiftPM Bundle.module (swift test / swift run)
        return Bundle.module
    }

    public static func bundle(for localeCode: String) -> Bundle {
        let base = resourceBundle
        for candidate in [localeCode, localeCode.lowercased()] {
            if let path = base.path(forResource: candidate, ofType: "lproj"),
               let localized = Bundle(path: path) {
                return localized
            }
        }
        if let lprojURLs = base.urls(forResourcesWithExtension: "lproj", subdirectory: nil) {
            let target = localeCode.lowercased()
            if let match = lprojURLs.first(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == target }),
               let localized = Bundle(url: match) {
                return localized
            }
        }
        if let fallbackPath = base.path(forResource: "en", ofType: "lproj"),
           let fallback = Bundle(path: fallbackPath) {
            return fallback
        }
        return base
    }

    public static func string(_ key: String, language: AppLanguage? = nil) -> String {
        let code = resolvedLocaleCode(for: language ?? Self.language)
        return bundle(for: code).localizedString(forKey: key, value: nil, table: "Localizable")
    }

    public static func format(_ key: String, language: AppLanguage? = nil, _ arguments: CVarArg...) -> String {
        let code = resolvedLocaleCode(for: language ?? Self.language)
        let template = bundle(for: code).localizedString(forKey: key, value: nil, table: "Localizable")
        return String(format: template, locale: Locale(identifier: code), arguments: arguments)
    }

    /// Loads the raw Localizable.strings key-value table for a given locale code (used for verification & tests).
    public static func loadStringsTable(for localeCode: String) -> [String: String]? {
        guard let url = bundle(for: localeCode).url(forResource: "Localizable", withExtension: "strings"),
              let dict = NSDictionary(contentsOf: url) as? [String: String] else {
            return nil
        }
        return dict
    }
}
