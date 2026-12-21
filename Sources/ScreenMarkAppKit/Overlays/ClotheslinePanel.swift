import AppKit
import CoreGraphics
import Foundation
import ScreenMarkCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Manager

@MainActor
public final class ClotheslineManager {
    public let store: ClotheslineStore
    private let pasteboard: any PasteboardWriting
    private let createPanel: Bool
    private let getCollapsed: () -> Bool
    private let setCollapsed: (Bool) -> Void
    private let showBanner: (String) -> Void

    private(set) var panel: ClotheslinePanel?
    let viewModel = ClotheslineViewModel()

    public var itemCount: Int { store.items.count }
    public var windowNumber: Int? { panel?.windowNumber }
    public var onItemCountChanged: ((Int) -> Void)?

    public init(
        store: ClotheslineStore = ClotheslineStore(),
        pasteboard: any PasteboardWriting = LivePasteboardWriter(),
        createPanel: Bool = true,
        getCollapsed: @escaping () -> Bool = { false },
        setCollapsed: @escaping (Bool) -> Void = { _ in },
        showBanner: @escaping (String) -> Void = { _ in }
    ) {
        self.store = store
        self.pasteboard = pasteboard
        self.createPanel = createPanel
        self.getCollapsed = getCollapsed
        self.setCollapsed = setCollapsed
        self.showBanner = showBanner
        viewModel.isCollapsed = getCollapsed()
        if createPanel {
            let clotheslinePanel = ClotheslinePanel(viewModel: viewModel, manager: self)
            self.panel = clotheslinePanel
            wireViewModelActions()
        }
    }

    private func wireViewModelActions() {
        viewModel.onToggleCollapsed = { [weak self] in self?.toggleCollapsed() }
        viewModel.onCollectAll = { [weak self] in self?.collectAll() }
        viewModel.onRemove = { [weak self] id in self?.removeItem(id: id) }
        viewModel.onCopy = { [weak self] item in self?.copyItem(item) }
        viewModel.onReveal = { item in
            NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
        }
        viewModel.onOpenInPreview = { item in
            NSWorkspace.shared.open(item.fileURL)
        }
    }

    public func restoreOnLaunch() {
        store.loadExistingItems()
        syncItemsToViewModel()
        viewModel.isCollapsed = getCollapsed()
        updatePanelVisibility()
    }

    public func hang(pngData: Data, pixelWidth: Int, pixelHeight: Int) {
        do {
            _ = try store.addItem(pngData: pngData, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
            syncItemsToViewModel()
            setCollapsed(false)
            viewModel.isCollapsed = false
            updatePanelVisibility()
            showBanner(L10n.format("banner.clothesline_hung", pixelWidth, pixelHeight))
        } catch {
            showBanner(L10n.format("banner.clothesline_hang_failed", error.localizedDescription))
        }
    }

    @discardableResult
    public func collectAll() -> Int {
        let count: Int
        do {
            count = try store.collectAll()
        } catch {
            showBanner(L10n.format("banner.clothesline_collect_failed", error.localizedDescription))
            return 0
        }
        syncItemsToViewModel()
        updatePanelVisibility()
        if count > 0 {
            showBanner(L10n.format("banner.clothesline_collected", count))
        }
        return count
    }

    public func removeItem(id: UUID) {
        do {
            _ = try store.removeItem(id: id)
            syncItemsToViewModel()
            updatePanelVisibility()
        } catch {
            showBanner(L10n.format("banner.clothesline_remove_failed", error.localizedDescription))
        }
    }

    public func toggleCollapsed() {
        let next = !viewModel.isCollapsed
        viewModel.isCollapsed = next
        setCollapsed(next)
        panel?.relayout(for: targetScreen())
        panel?.orderFrontIfNeeded()
    }

    public func setCollapsedExpanded(_ collapsed: Bool) {
        viewModel.isCollapsed = collapsed
        setCollapsed(collapsed)
        panel?.relayout(for: targetScreen())
        updatePanelVisibility()
    }

    public func refreshLocalization() {
        panel?.refreshHostingRoot()
    }

    public func handleScreenParametersChanged() {
        panel?.relayout(for: targetScreen())
    }

    private func copyItem(_ item: ClotheslineItem) {
        guard let data = try? Data(contentsOf: item.fileURL),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return
        }
        pasteboard.writeImage(pngData: data, cgImage: cg, playSound: false)
        showBanner(L10n.string("banner.clothesline_copied"))
    }

    private func syncItemsToViewModel() {
        viewModel.items = store.items
        onItemCountChanged?(store.items.count)
        panel?.relayout(for: targetScreen())
    }

    private func updatePanelVisibility() {
        guard let panel else { return }
        if store.items.isEmpty {
            panel.orderOut(nil)
        } else {
            panel.relayout(for: targetScreen())
            panel.orderFrontRegardless()
        }
    }

    private func targetScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first!
    }
}

// MARK: - View Model

@MainActor
final class ClotheslineViewModel: ObservableObject {
    @Published var items: [ClotheslineItem] = []
    @Published var isCollapsed: Bool = false
    var onToggleCollapsed: (() -> Void)?
    var onCollectAll: (() -> Void)?
    var onRemove: ((UUID) -> Void)?
    var onCopy: ((ClotheslineItem) -> Void)?
    var onReveal: ((ClotheslineItem) -> Void)?
    var onOpenInPreview: ((ClotheslineItem) -> Void)?
}

// MARK: - Panel

@MainActor
final class ClotheslinePanel: NSPanel {
    private let viewModel: ClotheslineViewModel
    private weak var manager: ClotheslineManager?
    private var hostingView: NSHostingView<ClotheslineShelfView>!
    private nonisolated(unsafe) var screenParametersObserver: NSObjectProtocol?

    init(viewModel: ClotheslineViewModel, manager: ClotheslineManager) {
        self.viewModel = viewModel
        self.manager = manager
        let root = ClotheslineShelfView(viewModel: viewModel)
        let hosting = NSHostingView(rootView: root)
        self.hostingView = hosting
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.level = OverlayWindowLevel.floatingToolbar.windowLevel
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.isMovableByWindowBackground = false
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false
        hosting.frame = contentRect(forFrameRect: frame)
        contentView = hosting

        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.manager?.handleScreenParametersChanged()
            }
        }
    }

    deinit {
        if let observer = screenParametersObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func refreshHostingRoot() {
        hostingView.rootView = ClotheslineShelfView(viewModel: viewModel)
    }

    func relayout(for screen: NSScreen) {
        hostingView.layoutSubtreeIfNeeded()
        let fitting = hostingView.fittingSize
        let vf = screen.visibleFrame
        let width = min(max(fitting.width, viewModel.isCollapsed ? 280 : 320), vf.width - 24)
        let height = viewModel.isCollapsed ? min(32, max(28, fitting.height)) : min(126, max(112, fitting.height))
        let x = vf.midX - width / 2
        let y = vf.maxY - height - 4
        setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        hostingView.frame = contentRect(forFrameRect: frame)
    }

    func orderFrontIfNeeded() {
        if !viewModel.items.isEmpty {
            orderFrontRegardless()
        }
    }
}

// MARK: - SwiftUI Shelf

struct ClotheslineShelfView: View {
    @ObservedObject var viewModel: ClotheslineViewModel

    var body: some View {
        Group {
            if viewModel.isCollapsed {
                collapsedBar
            } else {
                expandedShelf
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var collapsedBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "hanger")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(hex: 0xC4A574))
            Text(L10n.string("clothesline.title"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            countBadge
            Spacer(minLength: 4)
            collapseButton(expanded: false)
            collectButton(compact: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(barBackground)
    }

    private var expandedShelf: some View {
        VStack(spacing: 0) {
            ropeLine
            HStack(alignment: .top, spacing: 8) {
                collapseButton(expanded: true)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(viewModel.items) { item in
                            ClotheslineCardView(item: item, viewModel: viewModel)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 2)
                    .padding(.bottom, 8)
                }
                collectButton(compact: false)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(white: 0.11, opacity: 0.88))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                )
        )
    }

    private var ropeLine: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [Color(hex: 0x8B6914).opacity(0.55), Color(hex: 0xC4A574), Color(hex: 0x8B6914).opacity(0.55)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(height: 3)
            .padding(.horizontal, 12)
            .padding(.top, 8)
    }

    private var barBackground: some View {
        Capsule(style: .continuous)
            .fill(Color(white: 0.12, opacity: 0.92))
            .overlay(Capsule(style: .continuous).strokeBorder(Color(hex: 0xC4A574).opacity(0.35), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.28), radius: 8, y: 2)
    }

    private var countBadge: some View {
        Text("\(viewModel.items.count)")
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundStyle(Color(white: 0.12))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color(hex: 0xC4A574)))
    }

    private func collapseButton(expanded: Bool) -> some View {
        Button {
            viewModel.onToggleCollapsed?()
        } label: {
            Image(systemName: expanded ? "chevron.up.circle" : "chevron.down.circle")
                .font(.system(size: expanded ? 16 : 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
        }
        .buttonStyle(.plain)
        .help(expanded ? L10n.string("clothesline.collapse_tooltip") : L10n.string("clothesline.expand_tooltip"))
        .accessibilityLabel(expanded ? L10n.string("clothesline.collapse") : L10n.string("clothesline.expand"))
    }

    private func collectButton(compact: Bool) -> some View {
        Button {
            viewModel.onCollectAll?()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "trash")
                    .font(.system(size: compact ? 11 : 12, weight: .semibold))
                if !compact {
                    Text(L10n.string("clothesline.collect"))
                        .font(.system(size: 11.5, weight: .semibold))
                }
                if viewModel.items.count > 0 {
                    Text("\(viewModel.items.count)")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.white.opacity(0.22)))
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 8 : 10)
            .padding(.vertical, compact ? 5 : 6)
            .background(
                RoundedRectangle(cornerRadius: compact ? 6 : 8, style: .continuous)
                    .fill(Color(hex: 0xE85D4C).opacity(0.88))
            )
        }
        .buttonStyle(.plain)
        .help(L10n.string("clothesline.collect_tooltip"))
        .accessibilityLabel(L10n.string("clothesline.collect"))
    }
}

// MARK: - Card

private struct ClotheslineCardView: View {
    let item: ClotheslineItem
    @ObservedObject var viewModel: ClotheslineViewModel
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 0) {
            clothespin
            ZStack {
                ClotheslineDragHost(item: item)
                    .frame(width: 72, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.8)
                    )
                    .shadow(color: .black.opacity(isHovered ? 0.35 : 0.22), radius: isHovered ? 8 : 4, y: isHovered ? -3 : 2)
                    .offset(y: isHovered ? -4 : 0)
                    .animation(.easeOut(duration: 0.15), value: isHovered)

                if isHovered {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.black.opacity(0.12))
                        .frame(width: 72, height: 54)
                }
            }
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(L10n.string("clothesline.menu.copy")) { viewModel.onCopy?(item) }
            Button(L10n.string("clothesline.menu.preview")) { viewModel.onOpenInPreview?(item) }
            Button(L10n.string("clothesline.menu.reveal")) { viewModel.onReveal?(item) }
            Divider()
            Button(L10n.string("clothesline.menu.remove"), role: .destructive) { viewModel.onRemove?(item.id) }
        }
    }

    private var clothespin: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(Color(hex: 0xD4A574))
                .frame(width: 8, height: 14)
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(Color(hex: 0xB8895A))
                .frame(width: 8, height: 14)
        }
        .offset(y: 4)
    }
}

// MARK: - Native file drag host

struct ClotheslineDragHost: NSViewRepresentable {
    let item: ClotheslineItem

    func makeNSView(context: Context) -> ClotheslineDragSourceView {
        let view = ClotheslineDragSourceView()
        view.configure(item: item)
        return view
    }

    func updateNSView(_ nsView: ClotheslineDragSourceView, context: Context) {
        nsView.configure(item: item)
    }
}

enum ClotheslineDragMetrics {
    /// Cumulative pointer travel (points) before a file drag session begins.
    static let beginSessionDistance: CGFloat = 4.0

    static func exceedsDragThreshold(from start: CGPoint, to end: CGPoint) -> Bool {
        let dx = end.x - start.x
        let dy = end.y - start.y
        return hypot(dx, dy) >= beginSessionDistance
    }
}

@MainActor
final class ClotheslineDragSourceView: NSView {
    private var fileURL: URL?
    private var previewImage: NSImage?
    private var cachedFilePath: String?
    private var mouseDownLocation: NSPoint?
    private var didStartDragging = false

    override var acceptsFirstResponder: Bool { true }

    func configure(item: ClotheslineItem) {
        fileURL = item.fileURL
        if cachedFilePath != item.fileURL.path {
            cachedFilePath = item.fileURL.path
            previewImage = NSImage(contentsOf: item.fileURL)
        }
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownLocation = convert(event.locationInWindow, from: nil)
        didStartDragging = false
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownLocation = nil
        didStartDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let url = fileURL, !didStartDragging else { return }
        guard let start = mouseDownLocation else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard ClotheslineDragMetrics.exceedsDragThreshold(from: start, to: current) else { return }

        didStartDragging = true
        let draggingItem = NSDraggingItem(pasteboardWriter: url as NSURL)
        if let img = previewImage {
            let thumb = NSImage(size: NSSize(width: 96, height: 72), flipped: false) { rect in
                img.draw(in: rect, from: .zero, operation: .copy, fraction: 1.0)
                return true
            }
            draggingItem.setDraggingFrame(bounds, contents: thumb)
        } else {
            draggingItem.setDraggingFrame(bounds, contents: nil)
        }
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let img = previewImage else {
            NSColor(white: 0.2, alpha: 1).setFill()
            dirtyRect.fill()
            return
        }
        img.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1.0)
    }
}

extension ClotheslineDragSourceView: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        didStartDragging = false
        mouseDownLocation = nil
    }
}

private extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}