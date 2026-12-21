import AppKit
import CoreGraphics
import Foundation
import ScreenMarkCore

@MainActor
public protocol HotKeyRegistering: AnyObject {
    var onAction: ((GlobalHotKeyAction) -> Void)? { get set }
    var onDynamicEscapePressed: (() -> Void)? { get set }
    var isDynamicEscapeHotKeyRegistered: Bool { get }
    @discardableResult func registerAll(from settings: AppSettings) -> Set<GlobalHotKeyAction>
    func unregisterAll()
    func suspend()
    @discardableResult func resume() -> Set<GlobalHotKeyAction>
    func setDynamicEscapeHotKeyEnabled(_ enabled: Bool)
}

@MainActor
public protocol ScreenCapturing: AnyObject {
    func capture(
        screen: NSScreen,
        cropRectInView: Rect2D?,
        document: AnnotationDocument,
        isWhiteboard: Bool,
        settings: AppSettings,
        excludedWindowNumbers: Set<Int>,
        copyToClipboard: Bool,
        saveToDisk: Bool,
        completion: (@MainActor (Result<ScreenshotResult, Error>) -> Void)?
    )

    func captureDisplaySnapshots(
        for screens: [NSScreen],
        document: AnnotationDocument?,
        isWhiteboard: Bool,
        settings: AppSettings?,
        excludedWindowNumbers: Set<Int>
    ) async throws -> [CGDirectDisplayID: CGImage]

    func composeFromSnapshot(
        snapshotImage: CGImage,
        screenSize: CGSize,
        scale: CGFloat,
        cropRectInView: Rect2D,
        items: [AnnotationItem],
        settings: AppSettings,
        copyToClipboard: Bool,
        saveToDisk: Bool,
        explicitSaveURL: URL?
    ) async throws -> ScreenshotResult
}

public protocol TextRecognizing: Sendable {
    func recognizeText(in cgImage: CGImage) async throws -> OCRRecognitionResult
}

@MainActor
public protocol PermissionChecking: AnyObject {
    var hasScreenRecordingPermission: Bool { get }
    var hasAccessibilityPermission: Bool { get }
    @discardableResult func requestScreenRecordingPermission() -> Bool
    func probeScreenRecordingLive() async -> Bool
}

@MainActor
public protocol PasteboardWriting: AnyObject {
    func writeImage(pngData: Data, cgImage: CGImage, playSound: Bool)
    func writeString(_ text: String)
    /// Writes existing file URLs to the pasteboard. Returns the count of files written; 0 leaves the pasteboard unchanged.
    func writeFileURLs(_ urls: [URL]) -> Int
}

@MainActor
public protocol LaunchAtLoginManaging: AnyObject {
    func setLaunchAtLogin(_ enabled: Bool)
}

// MARK: - Live Production Implementations

extension GlobalHotKeyService: HotKeyRegistering {}
extension ScreenshotService: ScreenCapturing {}
extension PermissionsService: PermissionChecking, LaunchAtLoginManaging {}

public struct LiveTextRecognizer: TextRecognizing {
    public init() {}

    public func recognizeText(in cgImage: CGImage) async throws -> OCRRecognitionResult {
        try await OCRService.recognizeText(in: cgImage)
    }
}

@MainActor
public struct AppDependencies {
    public let hotKeyService: any HotKeyRegistering
    public let screenCapture: any ScreenCapturing
    public let recordingService: any ScreenRecordingServicing
    public let textRecognizer: any TextRecognizing
    public let permissions: any PermissionChecking
    public let pasteboard: any PasteboardWriting
    public let launchAtLogin: any LaunchAtLoginManaging
    public let settingsDefaults: UserDefaults

    public init(
        hotKeyService: any HotKeyRegistering,
        screenCapture: any ScreenCapturing,
        recordingService: any ScreenRecordingServicing,
        textRecognizer: any TextRecognizing,
        permissions: any PermissionChecking,
        pasteboard: any PasteboardWriting,
        launchAtLogin: any LaunchAtLoginManaging,
        settingsDefaults: UserDefaults = .standard
    ) {
        self.hotKeyService = hotKeyService
        self.screenCapture = screenCapture
        self.recordingService = recordingService
        self.textRecognizer = textRecognizer
        self.permissions = permissions
        self.pasteboard = pasteboard
        self.launchAtLogin = launchAtLogin
        self.settingsDefaults = settingsDefaults
    }

    public static var live: AppDependencies {
        let writer = LivePasteboardWriter()
        let permissions = PermissionsService.shared
        return AppDependencies(
            hotKeyService: GlobalHotKeyService(),
            screenCapture: ScreenshotService(permissions: permissions, pasteboard: writer),
            recordingService: ScreenRecordingService(permissions: permissions),
            textRecognizer: LiveTextRecognizer(),
            permissions: permissions,
            pasteboard: writer,
            launchAtLogin: permissions,
            settingsDefaults: .standard
        )
    }
}
