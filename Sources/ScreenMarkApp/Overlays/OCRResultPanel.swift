import AppKit
import ScreenMarkCore
import SwiftUI

@MainActor
public final class OCRResultPanelController {
    private var panel: OCRResultNSPanel?
    private let viewModel = OCRResultViewModel()

    public init() {}

    public var windowNumber: Int? {
        guard let panel, panel.isVisible else { return nil }
        return panel.windowNumber
    }

    public func show(result: OCRRecognitionResult, nearScreenRect anchorRect: NSRect?, on screen: NSScreen?) {
        // Immediately copy full text to clipboard
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(result.text, forType: .string)

        viewModel.text = result.text
        viewModel.lineCount = result.lineCount
        viewModel.copiedRecently = true

        let targetPanel = panel ?? makePanel()
        panel = targetPanel

        let panelSize = NSSize(width: 480, height: 340)
        let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = targetScreen?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1200, height: 800)

        var origin: NSPoint
        if let anchor = anchorRect {
            // Place near the right edge or centered over/near the captured selection
            let desiredX = anchor.midX - panelSize.width / 2
            let desiredY = anchor.midY - panelSize.height / 2
            origin = NSPoint(
                x: min(max(visible.minX + 16, desiredX), visible.maxX - panelSize.width - 16),
                y: min(max(visible.minY + 16, desiredY), visible.maxY - panelSize.height - 16)
            )
        } else {
            origin = NSPoint(
                x: visible.midX - panelSize.width / 2,
                y: visible.midY - panelSize.height / 2
            )
        }

        targetPanel.setFrame(NSRect(origin: origin, size: panelSize), display: true)
        NSApp.activate(ignoringOtherApps: true)
        targetPanel.makeKeyAndOrderFront(nil)
    }

    public func close() {
        panel?.orderOut(nil)
    }

    public func refreshLocalization() {
        panel?.title = L10n.string("ocr.window_title")
        viewModel.localizationTick &+= 1
    }

    private func makePanel() -> OCRResultNSPanel {
        let p = OCRResultNSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 340),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.title = L10n.string("ocr.window_title")
        p.titlebarAppearsTransparent = true
        p.titleVisibility = .hidden
        p.isMovableByWindowBackground = true
        p.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 3)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.minSize = NSSize(width: 360, height: 220)
        p.isReleasedWhenClosed = false
        p.onEscape = { [weak self] in
            self?.close()
        }
        p.contentView = NSHostingView(
            rootView: OCRResultView(viewModel: viewModel) { [weak self] in
                self?.close()
            }
        )
        return p
    }
}

@MainActor
private final class OCRResultNSPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

@MainActor
private final class OCRResultViewModel: ObservableObject {
    @Published var text: String = ""
    @Published var lineCount: Int = 0
    @Published var copiedRecently: Bool = false
    @Published var localizationTick: Int = 0

    private var resetTask: Task<Void, Never>?

    func copyAll() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        copiedRecently = true
        resetTask?.cancel()
        resetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            self?.copiedRecently = false
        }
    }
}

private struct OCRResultView: View {
    @ObservedObject var viewModel: OCRResultViewModel
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(nsColor: .systemCyan))
                Text(L10n.string("ocr.header_title"))
                    .font(.system(size: 14, weight: .semibold))
                Text(L10n.format("ocr.stats_badge", viewModel.text.count, viewModel.lineCount))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.08), in: Capsule())

                Spacer()

                if viewModel.copiedRecently {
                    Label(L10n.string("ocr.auto_copied_badge"), systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.green)
                }
            }
            .id(viewModel.localizationTick)
            .padding(.top, 2)

            TextEditor(text: $viewModel.text)
                .font(.system(size: 13.5, design: .default))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )

            HStack {
                Text(L10n.string("ocr.footer_hint"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.string("ocr.close_button")) {
                    onClose()
                }
                .keyboardShortcut(.escape, modifiers: [])

                Button {
                    viewModel.copyAll()
                } label: {
                    Label(
                        viewModel.copiedRecently ? L10n.string("ocr.copied_button") : L10n.string("ocr.copy_all_button"),
                        systemImage: viewModel.copiedRecently ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 26)
        .padding(.bottom, 14)
        .background(.ultraThickMaterial)
    }
}
