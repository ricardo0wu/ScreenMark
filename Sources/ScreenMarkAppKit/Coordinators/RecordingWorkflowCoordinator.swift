import AppKit
import Foundation
import ScreenMarkCore
import SwiftUI

@MainActor
public final class RecordingWorkflowCoordinator {
    public let selectionController = RegionRecordingSelectionController()
    public let hudController = RecordingHUDController()

    private let recordingService: any ScreenRecordingServicing
    private let permissions: any PermissionChecking
    private let pasteboard: any PasteboardWriting
    private let getState: () -> PresentationCoordinatorState
    private let mutateState: ((inout PresentationCoordinatorState) -> Void) -> Void
    private let getSettings: () -> AppSettings
    private let excludedWindowNumbersProvider: () -> Set<Int>
    private let capturePreviousAppFocus: () -> Void
    private let restorePreviousAppFocus: () -> Void
    private let showBanner: (String) -> Void
    private let hangRecordingVideo: ((RecordingResult) -> URL?)?

    private var activeScreen: NSScreen?
    private var activeRect: Rect2D?
    private var activeAudioConfig: RecordingAudioConfig?

    public var isRecordingActive: Bool {
        recordingService.isRecording
    }

    public var recordingWindowNumbers: Set<Int> {
        var nums = hudController.borderWindowNumbers
        if let n = hudController.controlWindowNumber { nums.insert(n) }
        return nums
    }

    public init(
        recordingService: any ScreenRecordingServicing,
        permissions: any PermissionChecking,
        pasteboard: any PasteboardWriting,
        getState: @escaping () -> PresentationCoordinatorState,
        mutateState: @escaping ((inout PresentationCoordinatorState) -> Void) -> Void,
        getSettings: @escaping () -> AppSettings,
        excludedWindowNumbersProvider: @escaping () -> Set<Int>,
        capturePreviousAppFocus: @escaping () -> Void,
        restorePreviousAppFocus: @escaping () -> Void,
        showBanner: @escaping (String) -> Void,
        hangRecordingVideo: ((RecordingResult) -> URL?)? = nil
    ) {
        self.recordingService = recordingService
        self.permissions = permissions
        self.pasteboard = pasteboard
        self.getState = getState
        self.mutateState = mutateState
        self.getSettings = getSettings
        self.excludedWindowNumbersProvider = excludedWindowNumbersProvider
        self.capturePreviousAppFocus = capturePreviousAppFocus
        self.restorePreviousAppFocus = restorePreviousAppFocus
        self.showBanner = showBanner
        self.hangRecordingVideo = hangRecordingVideo
    }

    public func beginRegionRecordingSelection() {
        if getState().isRegionRecordingActive {
            Task { await stopAndSave() }
            return
        }
        if getState().isRegionRecordingSelectionActive {
            cancelSelection()
            return
        }
        if getState().isRegionCaptureActive { return }

        let initial = getState()
        let wasAnnotating = initial.isAnnotating || initial.isWhiteboardActive
        if !wasAnnotating { capturePreviousAppFocus() }
        var began = false
        mutateState { began = $0.beginRegionRecordingSelection() != nil }
        guard began else { return }

        let config = getSettings().recordingAudioConfig
        selectionController.begin(audioConfig: config) { [weak self] outcome in
            self?.handleSelectionOutcome(outcome)
        }
    }

    public func beginRecordingHandoff(screen: NSScreen, rect: Rect2D, audioConfig: RecordingAudioConfig? = nil) {
        let settings = getSettings()
        let config = audioConfig ?? settings.recordingAudioConfig
        var began = false
        mutateState { began = $0.beginRegionRecordingSelection() != nil }
        guard began else { return }
        mutateState { _ = $0.beginRegionRecording() }
        Task { [weak self] in
            await self?.startRecording(on: screen, rect: rect, audioConfig: config)
        }
    }

    private func handleSelectionOutcome(_ outcome: RegionRecordingSelectionOutcome) {
        switch outcome {
        case .cancel:
            cancelSelection()
        case .start(let screen, let rect, let config):
            mutateState { _ = $0.beginRegionRecording() }
            Task { await startRecording(on: screen, rect: rect, audioConfig: config.audioConfig) }
        }
    }

    private func cancelSelection() {
        selectionController.cancel(notify: false)
        var ctx: SuspendedCaptureContext?
        mutateState { ctx = $0.cancelRegionRecording() }
        if let ctx { restoreFocusIfNeeded(ctx) }
    }

    private func startRecording(on screen: NSScreen, rect: Rect2D, audioConfig: RecordingAudioConfig) async {
        activeScreen = screen
        activeRect = rect
        activeAudioConfig = audioConfig

        if !permissions.hasScreenRecordingPermission {
            _ = permissions.requestScreenRecordingPermission()
        }

        let settings = getSettings()
        let dirPath = (settings.effectiveRecordingDirectoryPath as NSString).expandingTildeInPath
        let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        } catch {
            showBanner(L10n.format("recording.banner.failed", error.localizedDescription))
            cancelActiveRecording(restoreState: true)
            return
        }
        let fileURL = RecordingOutputNaming.resolveUniqueURL(
            in: dirURL,
            baseFilename: RecordingOutputNaming.makeFilename()
        )

        hudController.show(
            screen: screen,
            selectionRect: rect,
            onPause: { [weak self] in Task { await self?.pauseRecording() } },
            onResume: { [weak self] in Task { await self?.resumeRecording() } },
            onStop: { [weak self] in Task { await self?.stopAndSave() } },
            onCancel: { [weak self] in Task { await self?.cancelRecording() } },
            onRegionChanged: { [weak self] newRect in
                self?.handleRecordingRegionChanged(newRect)
            }
        )

        var excluded = excludedWindowNumbersProvider()
        excluded.formUnion(recordingWindowNumbers)

        do {
            try await recordingService.start(
                screen: screen,
                selectionRect: rect,
                audioConfig: audioConfig,
                excludedWindowNumbers: excluded,
                outputURL: fileURL
            )
        } catch RecordingServiceError.microphonePermissionDenied {
            hudController.hide()
            switch microphoneDeniedChoice() {
            case .recordWithoutMicrophone:
                var cfg = audioConfig
                cfg.captureMicrophone = false
                await startRecording(on: screen, rect: rect, audioConfig: cfg)
            case .openSettings, .cancel:
                hudController.hide()
                cancelActiveRecording(restoreState: true)
            }
            return
        } catch {
            hudController.hide()
            showBanner(L10n.format("recording.banner.failed", error.localizedDescription))
            cancelActiveRecording(restoreState: true)
            return
        }
    }

    private func pauseRecording() async {
        await recordingService.pause()
        hudController.setPaused(true)
    }

    private func resumeRecording() async {
        await recordingService.resume()
        hudController.setPaused(false)
    }

    func handleRecordingRegionChanged(_ newRect: Rect2D) {
        activeRect = newRect
        Task { [weak self] in
            guard let self else { return }
            try? await self.recordingService.updateRegion(newRect)
        }
    }

    public func stopAndSave() async {
        hudController.hide()
        do {
            let result = try await recordingService.stop()
            finishRecordingState()
            presentCompletion(for: result)
        } catch RecordingServiceError.noFramesCaptured {
            showBanner(L10n.string("error.recording.no_frames_captured"))
            cancelActiveRecording(restoreState: true)
        } catch {
            showBanner(L10n.format("recording.banner.failed", error.localizedDescription))
            cancelActiveRecording(restoreState: true)
        }
    }

    public func cancelRecording() async {
        hudController.hide()
        await recordingService.cancel()
        cancelActiveRecording(restoreState: true)
        showBanner(L10n.string("recording.banner.discarded"))
    }

    private func cancelActiveRecording(restoreState: Bool) {
        hudController.hide()
        activeScreen = nil
        activeRect = nil
        activeAudioConfig = nil
        if restoreState {
            var ctx: SuspendedCaptureContext?
            mutateState { ctx = $0.cancelRegionRecording() }
            if let ctx { restoreFocusIfNeeded(ctx) }
        }
    }

    private func finishRecordingState() {
        activeScreen = nil
        activeRect = nil
        activeAudioConfig = nil
        var ctx: SuspendedCaptureContext?
        mutateState { ctx = $0.finishRegionRecording() }
        if let ctx { restoreFocusIfNeeded(ctx) }
    }

    private func restoreFocusIfNeeded(_ ctx: SuspendedCaptureContext) {
        if !ctx.wasAnnotating { restorePreviousAppFocus() }
    }

    func copyRecordingFileToPasteboard(_ fileURL: URL) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        _ = pasteboard.writeFileURLs([fileURL])
        showBanner(L10n.string("recording.banner.copied"))
    }

    private func presentCompletion(for result: RecordingResult) {
        let hungURL = hangRecordingVideo?(result) ?? result.fileURL
        let fileExists = FileManager.default.fileExists(atPath: hungURL.path)
        let autoCopy = getSettings().recordingAutoCopyToClipboard
        if fileExists, autoCopy {
            _ = pasteboard.writeFileURLs([hungURL])
            showBanner(L10n.string("recording.banner.saved_and_copied"))
        } else if fileExists {
            showBanner(L10n.string("recording.banner.saved_only"))
        } else {
            showBanner(L10n.format(
                "recording.banner.saved",
                result.pixelWidth,
                result.pixelHeight,
                Int(result.duration.rounded())
            ))
        }
        let displayResult = RecordingResult(
            fileURL: hungURL,
            duration: result.duration,
            pixelWidth: result.pixelWidth,
            pixelHeight: result.pixelHeight,
            fileSizeBytes: result.fileSizeBytes
        )
        RecordingCompletionPanel.show(
            for: displayResult,
            onCopy: { [weak self] in self?.copyRecordingFileToPasteboard(hungURL) }
        )
    }

    private enum MicrophoneDeniedChoice {
        case openSettings
        case recordWithoutMicrophone
        case cancel
    }

    private func microphoneDeniedChoice() -> MicrophoneDeniedChoice {
        let alert = NSAlert()
        alert.messageText = L10n.string("recording.alert.mic_denied.title")
        alert.informativeText = L10n.string("recording.alert.mic_denied.message")
        alert.addButton(withTitle: L10n.string("recording.alert.mic_denied.open_settings"))
        alert.addButton(withTitle: L10n.string("recording.alert.mic_denied.record_without_mic"))
        alert.addButton(withTitle: L10n.string("recording.action.cancel"))
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                NSWorkspace.shared.open(url)
            }
            return .openSettings
        case .alertSecondButtonReturn:
            return .recordWithoutMicrophone
        default:
            return .cancel
        }
    }
}

@MainActor
enum RecordingCompletionPanel {
    private static var panel: NSPanel?

    static func show(for result: RecordingResult, onCopy: @escaping () -> Void) {
        panel?.orderOut(nil)
        let view = RecordingCompletionView(
            result: result,
            onReveal: {
                NSWorkspace.shared.activateFileViewerSelecting([result.fileURL])
                panel?.orderOut(nil)
            },
            onOpen: {
                NSWorkspace.shared.open(result.fileURL)
                panel?.orderOut(nil)
            },
            onCopy: {
                onCopy()
                panel?.orderOut(nil)
            },
            onDismiss: { panel?.orderOut(nil) }
        )
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = OverlayWindowLevel.toast.windowLevel
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.contentView = hosting
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.maxY - size.height - 80))
        }
        p.orderFrontRegardless()
        panel = p
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(8))
            p.orderOut(nil)
        }
    }
}

private struct RecordingCompletionView: View {
    let result: RecordingResult
    let onReveal: () -> Void
    let onOpen: () -> Void
    let onCopy: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.string("recording.completion.title"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
            HStack(spacing: 8) {
                actionButton(L10n.string("recording.completion.reveal"), action: onReveal)
                actionButton(L10n.string("recording.completion.open"), action: onOpen)
                actionButton(L10n.string("recording.completion.copy_video"), action: onCopy)
            }
        }
        .padding(14)
        .background(Color(white: 0.08, opacity: 0.94), in: RoundedRectangle(cornerRadius: 12))
        .onTapGesture(perform: onDismiss)
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.94), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}