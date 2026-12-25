import AppKit
import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ScreenMarkCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Visibility policy

public enum ClotheslinePanelPolicy {
  public static func shouldShow(itemCount: Int, showsEmptyLine: Bool) -> Bool {
    itemCount > 0 || showsEmptyLine
  }

  /// Verifies a panel frame lies fully inside the screen visible area (with a small margin).
  public static func isFrameInsideVisibleArea(_ frame: NSRect, visibleFrame: NSRect, margin: CGFloat = 2) -> Bool {
    guard frame.width > 0, frame.height > 0 else { return false }
    let inset = visibleFrame.insetBy(dx: margin, dy: margin)
    return inset.contains(frame)
  }
}

// MARK: - Panel positioning

public enum ClotheslinePositioning {
  public static func topCenter(of frame: NSRect) -> NSPoint {
    NSPoint(x: frame.midX, y: frame.maxY)
  }

  /// Resolves clothesline panel frame; `customAnchorTopCenter` is the top-center anchor in screen coordinates.
  public static func resolveFrame(
    visibleFrame: NSRect,
    panelSize: NSSize,
    customAnchorTopCenter: NSPoint?,
    topInset: CGFloat = 4
  ) -> NSRect {
    let width = panelSize.width
    let height = panelSize.height
    guard width > 0, height > 0 else { return .zero }

    if let anchor = customAnchorTopCenter {
      var x = anchor.x - width * 0.5
      var y = anchor.y - height
      x = min(max(x, visibleFrame.minX), visibleFrame.maxX - width)
      y = min(max(y, visibleFrame.minY), visibleFrame.maxY - height)
      return NSRect(x: x, y: y, width: width, height: height)
    }

    let x = visibleFrame.midX - width * 0.5
    let y = visibleFrame.maxY - height - topInset
    return NSRect(x: x, y: y, width: width, height: height)
  }
}

// MARK: - Hover preview layout

public enum ClotheslineHoverPreviewLayout {
  public static let maxWidth: CGFloat = 420
  public static let maxHeight: CGFloat = 320
  public static let minEdge: CGFloat = 180
  public static let gapBelowCard: CGFloat = 10

  public struct Placement {
    public let size: NSSize
    public let origin: NSPoint
    public let showsAbove: Bool
  }

  public static func previewSize(pixelWidth: Int, pixelHeight: Int) -> NSSize {
    let pw = max(CGFloat(pixelWidth), 1)
    let ph = max(CGFloat(pixelHeight), 1)
    let aspect = pw / ph
    var w = maxWidth
    var h = w / aspect
    if h > maxHeight {
      h = maxHeight
      w = h * aspect
    }
    if min(w, h) < minEdge {
      if w < h {
        w = minEdge
        h = w / aspect
      } else {
        h = minEdge
        w = h * aspect
      }
      if w > maxWidth {
        w = maxWidth
        h = w / aspect
      }
      if h > maxHeight {
        h = maxHeight
        w = h * aspect
      }
    }
    return NSSize(width: w, height: h)
  }

  /// `cardBottomCenter` and `visibleFrame` use AppKit screen coordinates (origin bottom-left).
  public static func placement(
    cardBottomCenter: NSPoint,
    previewSize: NSSize,
    visibleFrame: NSRect,
    padding: CGFloat = 8
  ) -> Placement {
    let vf = visibleFrame.insetBy(dx: padding, dy: padding)
    let spaceBelow = cardBottomCenter.y - vf.minY
    let spaceAbove = vf.maxY - cardBottomCenter.y
    let needed = previewSize.height + gapBelowCard

    let showsAbove = spaceBelow < needed && spaceAbove > spaceBelow
    let originY: CGFloat
    if showsAbove {
      originY = min(cardBottomCenter.y + gapBelowCard, vf.maxY - previewSize.height)
    } else {
      originY = max(cardBottomCenter.y - gapBelowCard - previewSize.height, vf.minY)
    }
    var originX = cardBottomCenter.x - previewSize.width * 0.5
    originX = min(max(originX, vf.minX), vf.maxX - previewSize.width)
    return Placement(
      size: previewSize,
      origin: NSPoint(x: originX, y: originY),
      showsAbove: showsAbove
    )
  }
}

// MARK: - Rope geometry

struct ClotheslineRopeCurve {
  let width: CGFloat
  let baselineY: CGFloat
  let centerDip: CGFloat

  init(width: CGFloat, baselineY: CGFloat = 14, centerDip: CGFloat = 10) {
    self.width = max(width, 1)
    self.baselineY = baselineY
    self.centerDip = centerDip
  }

  var control: CGPoint { CGPoint(x: width * 0.5, y: baselineY + centerDip) }
  var start: CGPoint { CGPoint(x: 0, y: baselineY) }
  var end: CGPoint { CGPoint(x: width, y: baselineY) }

  /// Symmetric quadratic Bezier along the span; `x` is distance from the left anchor.
  func y(atX x: CGFloat) -> CGFloat {
    let t = min(max(x / width, 0), 1)
    let omt = 1 - t
    return omt * omt * baselineY + 2 * omt * t * (baselineY + centerDip) + t * t * baselineY
  }

  func point(atFraction fraction: CGFloat) -> CGPoint {
    let x = min(max(fraction, 0), 1) * width
    return CGPoint(x: x, y: y(atX: x))
  }
}

struct ClotheslineRopeShape: Shape {
  let curve: ClotheslineRopeCurve

  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.move(to: CGPoint(x: rect.minX + curve.start.x, y: rect.minY + curve.start.y))
    path.addQuadCurve(
      to: CGPoint(x: rect.minX + curve.end.x, y: rect.minY + curve.end.y),
      control: CGPoint(x: rect.minX + curve.control.x, y: rect.minY + curve.control.y)
    )
    return path
  }
}

/// Horizontal hang layout: snug rope span, card spacing, and panel width budgets.
enum ClotheslineHangLayout {
  static let cardWidth: CGFloat = 84
  static let cardGap: CGFloat = 20
  static let ropeEndInset: CGFloat = 28
  static let minRopeWidth: CGFloat = 336
  static let maxVisibleRopeWidth: CGFloat = 480
  static let trailingControlsWidth: CGFloat = 90
  static let ropeBaselineY: CGFloat = 16
  static let ropeDip: CGFloat = 10
  static let hangAreaHeight: CGFloat = 118

  static func naturalRopeWidth(itemCount: Int) -> CGFloat {
    let count = max(itemCount, 1)
    let cards = CGFloat(count) * cardWidth + CGFloat(max(0, count - 1)) * cardGap
    return ropeEndInset * 2 + cards
  }

  static func ropeWidth(itemCount: Int) -> CGFloat {
    max(minRopeWidth, naturalRopeWidth(itemCount: itemCount))
  }

  static func cardCenterX(index: Int, itemCount: Int, ropeWidth: CGFloat) -> CGFloat {
    guard itemCount > 0 else { return ropeWidth * 0.5 }
    let contentWidth = CGFloat(itemCount) * cardWidth + CGFloat(max(0, itemCount - 1)) * cardGap
    let groupStart = (ropeWidth - contentWidth) * 0.5
    return groupStart + cardWidth * 0.5 + CGFloat(index) * (cardWidth + cardGap)
  }

  static func expandedPanelWidth(itemCount: Int, screenVisibleWidth: CGFloat) -> CGFloat {
    let rope = min(maxVisibleRopeWidth, ropeWidth(itemCount: itemCount))
    let desired = rope + trailingControlsWidth + 36
    return min(screenVisibleWidth - 32, max(360, desired))
  }
}

enum ClotheslineCardMetrics {
  static let ropeLineFromTop: CGFloat = 8
  static let totalHeight: CGFloat = 96

  static func centerY(onRopeY ropeY: CGFloat) -> CGFloat {
    ropeY + (totalHeight * 0.5 - ropeLineFromTop)
  }

  static var ropeAnchorUnitPoint: UnitPoint {
    UnitPoint(x: 0.5, y: ropeLineFromTop / totalHeight)
  }
}

// MARK: - Native context menu target

@MainActor
private final class ClotheslineContextMenuTarget: NSObject {
  static let shared = ClotheslineContextMenuTarget()
  weak var manager: ClotheslineManager?

  @objc func copyAll() { manager?.copyAllItems() }
  @objc func collectAll() { _ = manager?.collectAll() }
  @objc func hide() { manager?.hideClothesline() }
  @objc func resetPosition() { manager?.resetPosition() }
}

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
  private(set) var hoverPreviewPanel: ClotheslineHoverPreviewPanel?
  let viewModel = ClotheslineViewModel()

  private var anchoredScreenFrame: CGRect?
  private var hoverPreviewTask: Task<Void, Never>?
  private var isManuallyHidden = false

  public var itemCount: Int { store.items.count }
  public var isHiddenByUser: Bool { isManuallyHidden }
  public var isPanelVisible: Bool {
    guard let panel, !isManuallyHidden else { return false }
    return panel.isVisible
  }
  public var windowNumber: Int? { panel?.windowNumber }
  public var windowNumbers: [Int] {
    var nums: [Int] = []
    if let n = panel?.windowNumber { nums.append(n) }
    if let n = hoverPreviewPanel?.windowNumber { nums.append(n) }
    return nums
  }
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
      self.hoverPreviewPanel = ClotheslineHoverPreviewPanel()
      viewModel.cardBottomCenterInScreen = { [weak clotheslinePanel] hostRect in
        guard let panel = clotheslinePanel else { return nil }
        let local = NSPoint(x: hostRect.midX, y: hostRect.maxY)
        return panel.convertHostingPointToScreen(local)
      }
      wireViewModelActions()
    }
  }

  private func wireViewModelActions() {
    viewModel.onToggleCollapsed = { [weak self] in
      self?.hideHoverPreview()
      self?.toggleCollapsed()
    }
    viewModel.onCollectAll = { [weak self] in
      self?.hideHoverPreview()
      self?.collectAll()
    }
    viewModel.onCopyAll = { [weak self] in self?.copyAllItems() }
    viewModel.onResetPosition = { [weak self] in self?.resetPosition() }
    viewModel.onRemove = { [weak self] id in
      self?.hideHoverPreview()
      self?.removeItem(id: id)
    }
    viewModel.onCopy = { [weak self] item in self?.copyItem(item) }
    viewModel.onDismissEmpty = { [weak self] in
      self?.hideHoverPreview()
      self?.dismissEmptyClothesline()
    }
    viewModel.onHide = { [weak self] in self?.hideClothesline() }
    viewModel.nativeContextMenuProvider = { [weak self] in
      guard let self else { return NSMenu() }
      return self.makeNativeContextMenu()
    }
    viewModel.onCardHover = { [weak self] item, cardBottomCenter in
      self?.handleCardHover(item: item, cardBottomCenter: cardBottomCenter)
    }
    viewModel.onMove = { [weak self] id, index in
      self?.moveItem(id: id, toIndex: index) ?? false
    }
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
    if !store.items.isEmpty {
      viewModel.showsEmptyLine = false
    }
    updatePanelVisibility()
  }

  public func showClothesline(preferredScreen: NSScreen? = nil) {
    isManuallyHidden = false
    let screen = preferredScreen ?? targetScreen()
    anchor(to: screen)
    if store.items.isEmpty {
      viewModel.showsEmptyLine = true
    }
    setCollapsed(false)
    viewModel.isCollapsed = false
    updatePanelVisibility()
  }

  public func hideClothesline() {
    isManuallyHidden = true
    viewModel.reorder = nil
    hideHoverPreview()
    panel?.orderOut(nil)
  }

  public func dismissEmptyClothesline() {
    viewModel.showsEmptyLine = false
    updatePanelVisibility()
  }

  @discardableResult
  public func hangRecordingVideo(_ result: RecordingResult, on screen: NSScreen? = nil) -> URL? {
    isManuallyHidden = false
    if let screen {
      anchor(to: screen)
    }
    do {
      let item = try store.addVideoItem(
        from: result.fileURL,
        pixelWidth: result.pixelWidth,
        pixelHeight: result.pixelHeight,
        durationSeconds: result.duration
      )
      viewModel.showsEmptyLine = false
      syncItemsToViewModel()
      setCollapsed(false)
      viewModel.isCollapsed = false
      let layoutScreen = screen ?? targetScreen()
      panel?.relayout(for: layoutScreen)
      panel?.orderFrontRegardless()
      showBanner(L10n.format("banner.clothesline_hung_video", result.pixelWidth, result.pixelHeight))
      return item.fileURL
    } catch {
      showBanner(L10n.format("banner.clothesline_hang_failed", error.localizedDescription))
      return nil
    }
  }

  @discardableResult
  public func hang(
    pngData: Data,
    pixelWidth: Int,
    pixelHeight: Int,
    on screen: NSScreen? = nil
  ) -> Bool {
    do {
      _ = try store.addItem(pngData: pngData, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
      isManuallyHidden = false
      if let screen { anchor(to: screen) }
      viewModel.showsEmptyLine = false
      syncItemsToViewModel()
      setCollapsed(false)
      viewModel.isCollapsed = false
      let layoutScreen = screen ?? targetScreen()
      panel?.relayout(for: layoutScreen)
      panel?.orderFrontRegardless()
      showBanner(L10n.format("banner.clothesline_hung", pixelWidth, pixelHeight))
      return true
    } catch {
      showBanner(L10n.format("banner.clothesline_hang_failed", error.localizedDescription))
      return false
    }
  }

  @discardableResult
  public func copyAllItems() -> Int {
    hideHoverPreview()
    let urls = store.items.map(\.fileURL)
    let count = pasteboard.writeFileURLs(urls)
    if count > 0 {
      showBanner(L10n.format("banner.clothesline_copy_all", count))
      viewModel.acknowledgeCopyAll()
    }
    return count
  }

  public func resetPosition() {
    panel?.customAnchorTopCenter = nil
    panel?.relayout(for: targetScreen())
    panel?.orderFrontRegardless()
  }

  public func hideHoverPreview() {
    hoverPreviewTask?.cancel()
    hoverPreviewTask = nil
    hoverPreviewPanel?.orderOut(nil)
  }

  private func handleCardHover(item: ClotheslineItem?, cardBottomCenter: NSPoint?) {
    hoverPreviewTask?.cancel()
    hoverPreviewTask = nil
    guard let item, let cardBottomCenter else {
      hoverPreviewPanel?.orderOut(nil)
      return
    }
    let screen = targetScreen()
    let vf = screen.visibleFrame
    hoverPreviewTask = Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: 100_000_000)
      guard !Task.isCancelled, let self else { return }
      guard self.viewModel.items.contains(where: { $0.id == item.id }) else { return }
      let previewSize = ClotheslineHoverPreviewLayout.previewSize(
        pixelWidth: item.pixelWidth,
        pixelHeight: item.pixelHeight
      )
      let placement = ClotheslineHoverPreviewLayout.placement(
        cardBottomCenter: cardBottomCenter,
        previewSize: previewSize,
        visibleFrame: vf
      )
      self.hoverPreviewPanel?.present(
        item: item,
        frame: NSRect(origin: placement.origin, size: placement.size)
      )
    }
  }

  @discardableResult
  public func collectAll() -> Int {
    hideHoverPreview()
    let count: Int
    do {
      count = try store.collectAll()
    } catch {
      showBanner(L10n.format("banner.clothesline_collect_failed", error.localizedDescription))
      return 0
    }
    withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
      syncItemsToViewModel()
      viewModel.showsEmptyLine = false
    }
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

  @discardableResult
  func moveItem(id: UUID, toIndex: Int) -> Bool {
    do {
      guard try store.moveItem(id: id, toIndex: toIndex) else { return false }
      withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
        viewModel.items = store.items
      }
      return true
    } catch {
      showBanner(L10n.format("banner.clothesline_reorder_failed", error.localizedDescription))
      return false
    }
  }

  public func toggleCollapsed() {
    hideHoverPreview()
    let next = !viewModel.isCollapsed
    viewModel.isCollapsed = next
    setCollapsed(next)
    panel?.relayout(for: targetScreen())
    panel?.orderFrontRegardless()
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
    guard FileManager.default.fileExists(atPath: item.fileURL.path) else { return }
    if item.mediaKind == .video {
      _ = pasteboard.writeFileURLs([item.fileURL])
      showBanner(L10n.string("banner.clothesline_copied"))
      return
    }
    guard let data = try? Data(contentsOf: item.fileURL),
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
      _ = pasteboard.writeFileURLs([item.fileURL])
      showBanner(L10n.string("banner.clothesline_copied"))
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

  func makeNativeContextMenu() -> NSMenu {
    let menu = NSMenu()
    if store.items.count > 0 {
      menu.addItem(withTitle: L10n.string("clothesline.copy_all"), action: #selector(ClotheslineContextMenuTarget.copyAll), keyEquivalent: "")
      menu.addItem(withTitle: L10n.format("clothesline.collect_count", store.items.count), action: #selector(ClotheslineContextMenuTarget.collectAll), keyEquivalent: "")
      menu.addItem(.separator())
    }
    menu.addItem(withTitle: L10n.string("clothesline.hide"), action: #selector(ClotheslineContextMenuTarget.hide), keyEquivalent: "")
    menu.addItem(withTitle: L10n.string("menubar.clothesline_reset_position"), action: #selector(ClotheslineContextMenuTarget.resetPosition), keyEquivalent: "")
    ClotheslineContextMenuTarget.shared.manager = self
    for item in menu.items {
      item.target = ClotheslineContextMenuTarget.shared
    }
    return menu
  }

  private func updatePanelVisibility() {
    guard let panel else { return }
    if isManuallyHidden {
      hideHoverPreview()
      panel.orderOut(nil)
      return
    }
    if ClotheslinePanelPolicy.shouldShow(
      itemCount: store.items.count,
      showsEmptyLine: viewModel.showsEmptyLine
    ) {
      panel.relayout(for: targetScreen())
      panel.orderFrontRegardless()
    } else {
      hideHoverPreview()
      panel.orderOut(nil)
    }
  }

  private func anchor(to screen: NSScreen) {
    anchoredScreenFrame = screen.frame
  }

  private func targetScreen() -> NSScreen {
    if let frame = anchoredScreenFrame,
       let match = NSScreen.screens.first(where: { $0.frame.equalTo(frame) }) {
      return match
    }
    let mouse = NSEvent.mouseLocation
    return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first!
  }
}

// MARK: - View Model

@MainActor
final class ClotheslineViewModel: ObservableObject {
  @Published var items: [ClotheslineItem] = []
  @Published var isCollapsed: Bool = false
  @Published var showsEmptyLine: Bool = false
  var onToggleCollapsed: (() -> Void)?
  var onCollectAll: (() -> Void)?
  var onCopyAll: (() -> Void)?
  var onResetPosition: (() -> Void)?
  var onRemove: ((UUID) -> Void)?
  var onCopy: ((ClotheslineItem) -> Void)?
  var onReveal: ((ClotheslineItem) -> Void)?
  var onOpenInPreview: ((ClotheslineItem) -> Void)?
  var onDismissEmpty: (() -> Void)?
  var onCardHover: ((ClotheslineItem?, NSPoint?) -> Void)?
  var onMove: ((UUID, Int) -> Bool)?
  @Published var reorder: ClotheslineReorder?
  var onHide: (() -> Void)?
  var nativeContextMenuProvider: (() -> NSMenu)?
  var cardBottomCenterInScreen: ((CGRect) -> NSPoint?)?
  @Published var copyAllAcknowledged = false

  func acknowledgeCopyAll() {
    copyAllAcknowledged = true
    Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: 900_000_000)
      self?.copyAllAcknowledged = false
    }
  }
}

// MARK: - Hover preview panel

@MainActor
final class ClotheslineHoverPreviewPanel: NSPanel {
  private var hostingView: NSHostingView<ClotheslineHoverPreviewView>!

  init() {
    let placeholder = ClotheslineItem(
      id: UUID(),
      fileURL: URL(fileURLWithPath: "/"),
      createdAt: Date(),
      pixelWidth: 0,
      pixelHeight: 0,
      displayName: ""
    )
    let hosting = NSHostingView(rootView: ClotheslineHoverPreviewView(item: placeholder, image: nil))
    hosting.autoresizingMask = [.width, .height]
    self.hostingView = hosting
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 240, height: 180),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    isFloatingPanel = true
    becomesKeyOnlyIfNeeded = true
    level = OverlayWindowLevel.floatingToolbar.windowLevel + 1
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    ignoresMouseEvents = true
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    contentView = hosting
  }

  func present(item: ClotheslineItem, frame: NSRect) {
    let image: NSImage?
    if item.mediaKind == .video {
      image = ClotheslineVideoThumbnailCache.shared.thumbnail(for: item.fileURL)
    } else {
      image = NSImage(contentsOf: item.fileURL)
    }
    hostingView.rootView = ClotheslineHoverPreviewView(
      item: item,
      image: image
    )
    hostingView.frame = NSRect(origin: .zero, size: frame.size)
    setFrame(frame, display: true)
    orderFrontRegardless()
  }
}

private struct ClotheslineHoverPreviewView: View {
  let item: ClotheslineItem
  let image: NSImage?

  var body: some View {
    ZStack(alignment: .bottomTrailing) {
      Group {
        if let image {
          Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
        } else {
          Color(white: 0.15)
        }
      }
      .padding(8)
      .background(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(Color(hex: 0xFAF7F2))
          .shadow(color: .black.opacity(0.28), radius: 16, y: 8)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .strokeBorder(Color.white.opacity(0.55), lineWidth: 1)
      )

      Text(previewBadge)
        .font(.system(size: 9, weight: .semibold, design: .monospaced))
        .foregroundStyle(.white.opacity(0.92))
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.black.opacity(0.55)))
        .padding(10)
    }
  }

  private var previewBadge: String {
    if item.mediaKind == .video {
      let duration = ClotheslineDurationFormatting.label(for: item.durationSeconds)
      return "MP4 · \(duration) · \(item.pixelWidth)×\(item.pixelHeight)"
    }
    return "\(item.pixelWidth) × \(item.pixelHeight)"
  }
}

enum ClotheslineVideoThumbnailGenerator {
  static func firstFrameCGImage(at url: URL, maxSize: CGSize) -> CGImage? {
    let asset = AVURLAsset(url: url)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = maxSize
    return try? generator.copyCGImage(at: .zero, actualTime: nil)
  }

  static func firstFrameImage(at url: URL, maxSize: CGSize) -> NSImage? {
    guard let cg = firstFrameCGImage(at: url, maxSize: maxSize) else { return nil }
    return NSImage(cgImage: cg, size: .zero)
  }
}

@MainActor
final class ClotheslineVideoThumbnailCache {
  static let shared = ClotheslineVideoThumbnailCache()
  private var cache: [String: NSImage] = [:]

  func thumbnail(for url: URL) -> NSImage? {
    if let cached = cache[url.path] { return cached }
    Task(priority: .utility) { [url] in
      let cg = await Task.detached(priority: .utility) {
        ClotheslineVideoThumbnailGenerator.firstFrameCGImage(at: url, maxSize: CGSize(width: 840, height: 640))
      }.value
      guard let cg else { return }
      cache[url.path] = NSImage(cgImage: cg, size: .zero)
    }
    return nil
  }

  func thumbnailSync(for url: URL) -> NSImage? {
    if let cached = cache[url.path] { return cached }
    guard let image = ClotheslineVideoThumbnailGenerator.firstFrameImage(
      at: url,
      maxSize: CGSize(width: 420, height: 320)
    ) else { return nil }
    cache[url.path] = image
    return image
  }
}

enum ClotheslineDurationFormatting {
  static func label(for seconds: Double?) -> String {
    guard let seconds, seconds.isFinite, seconds > 0 else { return "0:00" }
    let total = Int(seconds.rounded(.down))
    let m = total / 60
    let s = total % 60
    return String(format: "%d:%02d", m, s)
  }
}

// MARK: - Window drag handle

struct ClotheslineWindowDragView: NSViewRepresentable {
  var onDoubleClickReset: (() -> Void)?
  var contextMenuProvider: (() -> NSMenu)?

  func makeNSView(context: Context) -> ClotheslineWindowDragHandleView {
    let view = ClotheslineWindowDragHandleView()
    view.onDoubleClickReset = onDoubleClickReset
    view.contextMenuProvider = contextMenuProvider
    return view
  }

  func updateNSView(_ nsView: ClotheslineWindowDragHandleView, context: Context) {
    nsView.onDoubleClickReset = onDoubleClickReset
    nsView.contextMenuProvider = contextMenuProvider
  }
}

@MainActor
final class ClotheslineWindowDragHandleView: NSView {
  var onDoubleClickReset: (() -> Void)?
  var contextMenuProvider: (() -> NSMenu)?
  private var trackingArea: NSTrackingArea?

  override var isFlipped: Bool { true }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea { removeTrackingArea(trackingArea) }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.activeAlways, .mouseEnteredAndExited, .cursorUpdate],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
  }

  override func cursorUpdate(with event: NSEvent) {
    NSCursor.openHand.set()
  }

  override func mouseEntered(with event: NSEvent) {
    NSCursor.openHand.set()
  }

  override func mouseDown(with event: NSEvent) {
    if event.clickCount >= 2 {
      onDoubleClickReset?()
      return
    }
    window?.performDrag(with: event)
  }

  override func rightMouseDown(with event: NSEvent) {
    if let menu = contextMenuProvider?() {
      NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    contextMenuProvider?()
  }
}

// MARK: - Panel

@MainActor
final class ClotheslinePanel: NSPanel, NSWindowDelegate {
  private let viewModel: ClotheslineViewModel
  private weak var manager: ClotheslineManager?
  private var hostingView: NSHostingView<ClotheslineShelfView>!
  private nonisolated(unsafe) var screenParametersObserver: NSObjectProtocol?
  private var isProgrammaticFrameUpdate = false
  var customAnchorTopCenter: NSPoint?

  init(viewModel: ClotheslineViewModel, manager: ClotheslineManager) {
    self.viewModel = viewModel
    self.manager = manager
    let root = ClotheslineShelfView(viewModel: viewModel)
    let hosting = NSHostingView(rootView: root)
    hosting.autoresizingMask = [.width, .height]
    self.hostingView = hosting
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 520, height: 168),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    self.isFloatingPanel = true
    self.becomesKeyOnlyIfNeeded = true
    self.level = OverlayWindowLevel.floatingToolbar.windowLevel
    self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    self.isOpaque = false
    self.backgroundColor = .clear
    self.hasShadow = false
    self.isMovableByWindowBackground = true
    self.acceptsMouseMovedEvents = true
    self.delegate = self
    self.isReleasedWhenClosed = false
    self.hidesOnDeactivate = false
    hosting.frame = contentRect(forFrameRect: frame)
    contentView = hosting
    hosting.layoutSubtreeIfNeeded()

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

  func windowDidMove(_ notification: Notification) {
    guard !isProgrammaticFrameUpdate else { return }
    customAnchorTopCenter = ClotheslinePositioning.topCenter(of: frame)
  }

  func applyFrame(_ frame: NSRect, display: Bool) {
    isProgrammaticFrameUpdate = true
    setFrame(frame, display: display)
    isProgrammaticFrameUpdate = false
  }

  func convertHostingPointToScreen(_ point: NSPoint) -> NSPoint {
    let windowPoint = hostingView.convert(point, to: nil)
    return convertToScreen(NSRect(origin: windowPoint, size: .zero)).origin
  }

  deinit {
    if let observer = screenParametersObserver {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, event.keyCode == 53,
       event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
      if !event.isARepeat { cancelOperation(nil) }
      return
    }
    super.sendEvent(event)
  }

  override func cancelOperation(_ sender: Any?) {
    if viewModel.reorder != nil {
      viewModel.reorder = nil
    } else {
      manager?.hideClothesline()
    }
  }

  func refreshHostingRoot() {
    hostingView.rootView = ClotheslineShelfView(viewModel: viewModel)
  }

  func relayout(for screen: NSScreen) {
    hostingView.layoutSubtreeIfNeeded()
    let vf = screen.visibleFrame
    let itemCount = viewModel.items.count
    let collapsed = viewModel.isCollapsed

    let width: CGFloat = {
      if collapsed {
        return min(vf.width - 24, 300)
      }
      return ClotheslineHangLayout.expandedPanelWidth(itemCount: itemCount, screenVisibleWidth: vf.width)
    }()

    let height: CGFloat = {
      if collapsed { return 34 }
      if itemCount == 0, viewModel.showsEmptyLine { return 92 }
      return 188
    }()

    let target = ClotheslinePositioning.resolveFrame(
      visibleFrame: vf,
      panelSize: NSSize(width: width, height: height),
      customAnchorTopCenter: customAnchorTopCenter
    )
    applyFrame(target, display: true)
    hostingView.frame = NSRect(origin: .zero, size: frame.size)
    hostingView.layoutSubtreeIfNeeded()
  }

  func orderFrontIfNeeded() {
    if ClotheslinePanelPolicy.shouldShow(
      itemCount: viewModel.items.count,
      showsEmptyLine: viewModel.showsEmptyLine
    ) {
      orderFrontRegardless()
    }
  }
}

// MARK: - SwiftUI airy control pill

private struct ClotheslineAiryActionPill: View {
  let systemName: String
  let title: String
  let fill: Color
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Image(systemName: systemName)
          .font(.system(size: 10, weight: .semibold))
        Text(title)
          .font(.system(size: 10.5, weight: .medium))
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
      .foregroundStyle(.primary.opacity(0.9))
      .shadow(color: .black.opacity(0.45), radius: 0.6, y: 0.6)
      .shadow(color: .white.opacity(0.35), radius: 0.4, y: -0.4)
      .frame(maxWidth: .infinity)
      .frame(height: 23)
      .padding(.horizontal, 5)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(fill.opacity(isHovered ? 0.34 : 1.0))
          .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .strokeBorder(Color.primary.opacity(isHovered ? 0.22 : 0.14), lineWidth: 0.75)
          )
      )
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
  }
}

// MARK: - SwiftUI Shelf

struct ClotheslineShelfView: View {
  @ObservedObject var viewModel: ClotheslineViewModel

  private func windowDragView(width: CGFloat? = nil, height: CGFloat? = nil) -> some View {
    Group {
      if let width, let height {
        ClotheslineWindowDragView(
          onDoubleClickReset: { viewModel.onResetPosition?() },
          contextMenuProvider: { viewModel.nativeContextMenuProvider?() ?? NSMenu() }
        )
        .frame(width: width, height: height)
      } else {
        ClotheslineWindowDragView(
          onDoubleClickReset: { viewModel.onResetPosition?() },
          contextMenuProvider: { viewModel.nativeContextMenuProvider?() ?? NSMenu() }
        )
      }
    }
  }

  @ViewBuilder
  private var clotheslineWindowContextMenu: some View {
    if viewModel.items.count > 0 {
      Button(L10n.string("clothesline.copy_all")) { viewModel.onCopyAll?() }
      Button(L10n.format("clothesline.collect_count", viewModel.items.count)) { viewModel.onCollectAll?() }
      Divider()
    }
    Button(L10n.string("clothesline.hide")) { viewModel.onHide?() }
    Button(L10n.string("menubar.clothesline_reset_position")) { viewModel.onResetPosition?() }
  }

  var body: some View {
    Group {
      if viewModel.isCollapsed {
        collapsedBar
      } else {
        expandedClothesline
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .coordinateSpace(name: "clotheslineHost")
  }

  private var collapsedBar: some View {
    ZStack {
      windowDragView()
      HStack(spacing: 8) {
      ropePinDot
      Text(L10n.format("clothesline.collapsed_title", viewModel.items.count))
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.primary.opacity(0.88))
      Spacer(minLength: 2)
      Button { viewModel.onToggleCollapsed?() } label: {
        Image(systemName: "chevron.down.circle.fill")
          .font(.system(size: 14, weight: .medium))
          .symbolRenderingMode(.hierarchical)
          .foregroundStyle(Color(hex: 0xC4A574))
      }
      .buttonStyle(.plain)
      if viewModel.items.count > 0 {
        compactCollectButton
      }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
    }
    .background(collapsedCapsuleBackground)
    .contextMenu { clotheslineWindowContextMenu }
  }

  private var expandedClothesline: some View {
    let itemCount = viewModel.items.count

    return HStack(alignment: .top, spacing: 12) {
      if viewModel.items.isEmpty, viewModel.showsEmptyLine {
        emptyRopeStrip
      } else {
        ropeAndPhotosRow(itemCount: itemCount)
      }

      if viewModel.items.isEmpty, viewModel.showsEmptyLine {
        closeEmptyButton
          .padding(.top, 2)
      } else {
        trailingControls
          .padding(.top, 4)
      }
    }
    .padding(.horizontal, 10)
    .padding(.top, 4)
  }

  private var emptyRopeStrip: some View {
    let ropeWidth = ClotheslineHangLayout.minRopeWidth
    let curve = ClotheslineRopeCurve(
      width: ropeWidth,
      baselineY: ClotheslineHangLayout.ropeBaselineY,
      centerDip: ClotheslineHangLayout.ropeDip
    )
    return ZStack(alignment: .top) {
      windowDragView(width: ropeWidth + 6, height: 40)
      ropeLayer(curve: curve, originX: 0, width: ropeWidth)
        .frame(width: ropeWidth + 6, height: 36, alignment: .topLeading)
        .allowsHitTesting(false)
      emptyStateHint
        .padding(.top, 38)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .contextMenu { clotheslineWindowContextMenu }
  }

  private func ropeAndPhotosRow(itemCount: Int) -> some View {
    let ropeWidth = ClotheslineHangLayout.ropeWidth(itemCount: itemCount)
    let curve = ClotheslineRopeCurve(
      width: ropeWidth,
      baselineY: ClotheslineHangLayout.ropeBaselineY,
      centerDip: ClotheslineHangLayout.ropeDip
    )
    let scrollWidth = min(ropeWidth + 8, ClotheslineHangLayout.maxVisibleRopeWidth)

    return ScrollView(.horizontal, showsIndicators: false) {
      ZStack(alignment: .topLeading) {
        windowDragView(width: ropeWidth + 6, height: 38)
          .zIndex(0)

        ropeLayer(curve: curve, originX: 0, width: ropeWidth)
          .frame(width: ropeWidth + 6, height: 36, alignment: .topLeading)
          .allowsHitTesting(false)
          .zIndex(1)

        ForEach(Array(viewModel.items.enumerated()), id: \.element.id) { index, item in
          let drag = viewModel.reorder
          let moving = drag?.id == item.id
          let slotX = ClotheslineHangLayout.cardCenterX(
            index: drag?.previewIndex(for: index) ?? index,
            itemCount: itemCount,
            ropeWidth: ropeWidth
          )
          let centerX = moving ? drag?.centerX ?? slotX : slotX
          let ropeY = curve.y(atX: centerX)
          ClotheslineCardView(item: item, viewModel: viewModel, index: index)
            .opacity(moving ? 0.86 : 1)
            .scaleEffect(moving ? 1.08 : 1)
            .position(
              x: centerX,
              y: ClotheslineCardMetrics.centerY(onRopeY: ropeY)
            )
            .animation(moving ? nil : .easeOut(duration: 0.14), value: slotX)
            .transition(.asymmetric(
              insertion: .scale(scale: 0.82).combined(with: .offset(y: -24)),
              removal: .opacity.combined(with: .offset(y: 12))
            ))
            .zIndex(moving ? 3 : 2)
        }
      }
      .frame(width: ropeWidth + 4, height: ClotheslineHangLayout.hangAreaHeight + 10, alignment: .topLeading)
    }
    .frame(width: scrollWidth, height: ClotheslineHangLayout.hangAreaHeight + 10, alignment: .topLeading)
    .contextMenu { clotheslineWindowContextMenu }
  }

  private func ropeLayer(curve: ClotheslineRopeCurve, originX: CGFloat, width: CGFloat) -> some View {
    ZStack(alignment: .topLeading) {
      ropePinDot
        .position(x: originX - 2, y: curve.baselineY)
      ropePinDot
        .position(x: originX + width + 2, y: curve.baselineY)

      ClotheslineRopeShape(curve: curve)
        .stroke(
          Color.black.opacity(0.18),
          style: StrokeStyle(lineWidth: 3.6, lineCap: .round)
        )
        .offset(x: originX, y: 2)
        .blur(radius: 1.2)

      ClotheslineRopeShape(curve: curve)
        .stroke(
          LinearGradient(
            colors: [
              Color(hex: 0x8B6914).opacity(0.85),
              Color(hex: 0xD4B896),
              Color(hex: 0xE8D4B8),
              Color(hex: 0xC4A574),
              Color(hex: 0x8B6914).opacity(0.85)
            ],
            startPoint: .leading,
            endPoint: .trailing
          ),
          style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
        )
        .offset(x: originX, y: 0)
    }
    .frame(height: 36)
  }

  private var ropePinDot: some View {
    Circle()
      .fill(
        RadialGradient(
          colors: [Color(hex: 0xE8D4B8), Color(hex: 0xB8895A)],
          center: .center,
          startRadius: 0,
          endRadius: 5
        )
      )
      .frame(width: 8, height: 8)
      .overlay(Circle().strokeBorder(Color(hex: 0x6B4F2A).opacity(0.35), lineWidth: 0.6))
      .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
  }

  private var emptyStateHint: some View {
    Text(L10n.string("clothesline.empty_hint"))
      .font(.system(size: 11, weight: .medium))
      .foregroundStyle(.primary.opacity(0.82))
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .background(
        Capsule(style: .continuous)
          .fill(.ultraThinMaterial)
          .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6))
      )
      .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
  }

  private var closeEmptyButton: some View {
    Button { viewModel.onDismissEmpty?() } label: {
      Image(systemName: "xmark.circle.fill")
        .font(.system(size: 16))
        .symbolRenderingMode(.hierarchical)
        .foregroundStyle(.secondary)
    }
    .buttonStyle(.plain)
    .help(L10n.string("clothesline.dismiss"))
    .accessibilityLabel(L10n.string("clothesline.dismiss"))
  }

  private var trailingControls: some View {
    VStack(spacing: 4) {
      HStack(spacing: 4) {
        ZStack(alignment: .leading) {
          windowDragView(width: 36, height: 16)
          Image(systemName: "line.3.horizontal")
            .font(.system(size: 6.5, weight: .bold))
            .foregroundStyle(.primary.opacity(0.34))
            .allowsHitTesting(false)
        }
        .help(L10n.string("clothesline.drag_handle_tooltip"))

        Spacer(minLength: 0)

        Button { viewModel.onToggleCollapsed?() } label: {
          Image(systemName: "chevron.up.circle.fill")
            .font(.system(size: 16))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(Color(hex: 0xC4A574).opacity(0.92))
        }
        .buttonStyle(.plain)
        .help(L10n.string("clothesline.collapse_tooltip"))
      }

      if viewModel.items.count > 0 {
        ClotheslineAiryActionPill(
          systemName: viewModel.copyAllAcknowledged ? "checkmark.circle.fill" : "doc.on.doc",
          title: L10n.string("clothesline.copy_all"),
          fill: viewModel.copyAllAcknowledged
            ? Color(hex: 0x3D9A5F).opacity(0.38)
            : Color.white.opacity(0.14),
          action: { viewModel.onCopyAll?() }
        )
        .help(L10n.string("clothesline.copy_all_tooltip"))
        .accessibilityLabel(L10n.string("clothesline.copy_all"))

        ClotheslineAiryActionPill(
          systemName: "tshirt",
          title: L10n.format("clothesline.collect_count", viewModel.items.count),
          fill: Color(hex: 0xE8C9A8).opacity(0.22),
          action: { viewModel.onCollectAll?() }
        )
        .help(L10n.string("clothesline.collect_tooltip"))
        .accessibilityLabel(L10n.string("clothesline.collect"))
      }
    }
    .padding(5)
    .frame(width: ClotheslineHangLayout.trailingControlsWidth)
    .background(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(Color.clear)
        .background(.ultraThinMaterial.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
        )
    )
    .contextMenu { clotheslineWindowContextMenu }
  }

  private var collapsedCapsuleBackground: some View {
    Capsule(style: .continuous)
      .fill(.ultraThinMaterial)
      .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.2), lineWidth: 0.7))
      .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
  }

  private var compactCollectButton: some View {
    Button { viewModel.onCollectAll?() } label: {
      Image(systemName: "tray.and.arrow.down.fill")
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Color(hex: 0xE85D4C))
    }
    .buttonStyle(.plain)
    .help(L10n.string("clothesline.collect_tooltip"))
  }

}

// MARK: - Card

private struct ClotheslineCardView: View {
  let item: ClotheslineItem
  @ObservedObject var viewModel: ClotheslineViewModel
  let index: Int
  @State private var isHovered = false

  private static let tilts: [Double] = [-2.4, 1.8, -1.3, 2.1, -1.9, 2.4]

  private var tilt: Double {
    Self.tilts[index % Self.tilts.count]
  }

  var body: some View {
    VStack(spacing: 0) {
      woodenClothespin
      polaroidCard
    }
    .frame(width: ClotheslineHangLayout.cardWidth, height: ClotheslineCardMetrics.totalHeight, alignment: .top)
    .rotationEffect(.degrees(isHovered ? 0 : tilt), anchor: ClotheslineCardMetrics.ropeAnchorUnitPoint)
    .scaleEffect(isHovered ? 1.18 : 1.0, anchor: ClotheslineCardMetrics.ropeAnchorUnitPoint)
    .offset(y: isHovered ? -8 : 0)
    .zIndex(isHovered ? 10 : 0)
    .animation(.spring(response: 0.32, dampingFraction: 0.72), value: isHovered)
    .background {
      GeometryReader { geo in
        Color.clear
          .onChange(of: isHovered) { _, hovering in
            emitCardHover(geo: geo, hovering: hovering)
          }
          .onAppear {
            if isHovered { emitCardHover(geo: geo, hovering: true) }
          }
      }
    }
    .onHover { isHovered = $0 && viewModel.reorder == nil }
    .onChange(of: viewModel.reorder?.id) { _, id in
      if id != nil { isHovered = false }
    }
    .onTapGesture(count: 2) { viewModel.onOpenInPreview?(item) }
    .onTapGesture(count: 1) { viewModel.onCopy?(item) }
    .contextMenu {
      Button(L10n.string("clothesline.menu.copy")) { viewModel.onCopy?(item) }
      Button(L10n.string("clothesline.menu.preview")) { viewModel.onOpenInPreview?(item) }
      Button(L10n.string("clothesline.menu.reveal")) { viewModel.onReveal?(item) }
      Divider()
      Button(L10n.string("clothesline.menu.remove"), role: .destructive) { viewModel.onRemove?(item.id) }
      Divider()
      Button(L10n.string("clothesline.hide")) { viewModel.onHide?() }
    }
  }

  private var woodenClothespin: some View {
    ZStack(alignment: .top) {
      RoundedRectangle(cornerRadius: 1.5, style: .continuous)
        .fill(Color(hex: 0xD4A574))
        .frame(width: 9, height: 14)
        .offset(x: -4.5, y: 0)
      RoundedRectangle(cornerRadius: 1.5, style: .continuous)
        .fill(Color(hex: 0xB8895A))
        .frame(width: 9, height: 14)
        .offset(x: 4.5, y: 0)
      RoundedRectangle(cornerRadius: 0.5, style: .continuous)
        .fill(Color(white: 0.55))
        .frame(width: 14, height: 2.5)
        .offset(y: ClotheslineCardMetrics.ropeLineFromTop)
    }
    .frame(height: ClotheslineCardMetrics.ropeLineFromTop + 10, alignment: .top)
  }

  private var polaroidCard: some View {
    ZStack(alignment: .top) {
      VStack(spacing: 0) {
        ZStack {
          ClotheslineDragHost(item: item, viewModel: viewModel)
            .frame(width: 76, height: 58)
            .clipped()
          if item.mediaKind == .video {
            Image(systemName: "play.fill")
              .font(.system(size: 14, weight: .bold))
              .foregroundStyle(.white.opacity(0.88))
              .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
              .allowsHitTesting(false)
            VStack {
              Spacer()
              HStack {
                Spacer()
                Text(ClotheslineDurationFormatting.label(for: item.durationSeconds))
                  .font(.system(size: 8, weight: .bold, design: .rounded))
                  .foregroundStyle(.white)
                  .padding(.horizontal, 4)
                  .padding(.vertical, 2)
                  .background(Capsule().fill(Color.black.opacity(0.62)))
                  .padding(4)
              }
            }
            .frame(width: 76, height: 58)
            .allowsHitTesting(false)
          }
        }
        Spacer(minLength: 0)
          .frame(height: 12)
      }
      .padding(.top, 2)
      .padding(.horizontal, 4)
      .background(
        RoundedRectangle(cornerRadius: 3, style: .continuous)
          .fill(Color(hex: 0xFAF7F2))
      )
      .shadow(color: .black.opacity(0.22), radius: 5, y: 3)
      .shadow(color: .black.opacity(0.08), radius: 1, y: 1)

      if isHovered {
        HStack(spacing: 6) {
          hoverIcon(systemName: "doc.on.doc") { viewModel.onCopy?(item) }
          hoverIcon(systemName: "eye") { viewModel.onOpenInPreview?(item) }
          hoverIcon(systemName: "trash", destructive: true) { viewModel.onRemove?(item.id) }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(Capsule().fill(.ultraThinMaterial))
        .offset(y: -28)
      }
    }
  }

  private func emitCardHover(geo: GeometryProxy, hovering: Bool) {
    guard hovering else {
      viewModel.onCardHover?(nil, nil)
      return
    }
    let hostRect = geo.frame(in: .named("clotheslineHost"))
    let screenPoint = viewModel.cardBottomCenterInScreen?(hostRect)
    viewModel.onCardHover?(item, screenPoint)
  }

  private func hoverIcon(systemName: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: systemName)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(destructive ? Color(hex: 0xE85D4C) : .primary)
        .frame(width: 22, height: 22)
    }
    .buttonStyle(.plain)
  }
}

// MARK: - Preview snapshot helper (self-check)

enum ClotheslinePreviewSnapshot {
  @MainActor
  static func renderCombinedPreview(to url: URL, sampleItems: [ClotheslineItem]) throws {
    let items = sampleItems
    let viewModel = ClotheslineViewModel()
    viewModel.items = items
    viewModel.isCollapsed = false

    let ropeW = ClotheslineHangLayout.ropeWidth(itemCount: items.count)
    let previewW = ropeW + ClotheslineHangLayout.trailingControlsWidth + 48
    let size = NSSize(width: max(520, previewW), height: 200)
    let container = NSView(frame: NSRect(origin: .zero, size: size))
    container.wantsLayer = true

    let leftBG = NSView(frame: NSRect(x: 0, y: 0, width: size.width / 2, height: size.height))
    leftBG.wantsLayer = true
    leftBG.layer?.backgroundColor = NSColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1).cgColor
    let rightBG = NSView(frame: NSRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height))
    rightBG.wantsLayer = true
    rightBG.layer?.backgroundColor = NSColor(srgbRed: 0.10, green: 0.11, blue: 0.13, alpha: 1).cgColor
    container.addSubview(leftBG)
    container.addSubview(rightBG)

    let hosting = NSHostingView(rootView: ClotheslineShelfView(viewModel: viewModel))
    hosting.frame = NSRect(x: 24, y: 16, width: size.width - 48, height: 168)
    container.addSubview(hosting)
    hosting.layoutSubtreeIfNeeded()

    guard let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) else { return }
    container.cacheDisplay(in: container.bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else { return }
    try png.write(to: url)
  }

  static func writeSamplePNG(colors: [(CGFloat, CGFloat, CGFloat)], to directory: URL) throws -> [URL] {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var urls: [URL] = []
    for (index, rgb) in colors.enumerated() {
      let url = directory.appendingPathComponent("sample-\(index).png")
      guard let ctx = CGContext(
        data: nil,
        width: 120,
        height: 90,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ) else { continue }
      ctx.setFillColor(CGColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1))
      ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 90))
      guard let img = ctx.makeImage(),
            let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { continue }
      CGImageDestinationAddImage(dest, img, nil)
      CGImageDestinationFinalize(dest)
      urls.append(url)
    }
    return urls
  }

  static func writeSampleMP4(durationSeconds: Double, to directory: URL) throws -> URL {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent("sample-video.mp4")
    let width = 120
    let height = 90
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let settings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    input.expectsMediaDataInRealTime = true
    guard writer.canAdd(input) else { throw NSError(domain: "ClotheslinePreview", code: 1) }
    writer.add(input)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height
      ]
    )
    guard writer.startWriting() else { throw writer.error ?? NSError(domain: "ClotheslinePreview", code: 2) }
    writer.startSession(atSourceTime: .zero)
    var pixelBuffer: CVPixelBuffer?
    guard CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_32BGRA,
      nil,
      &pixelBuffer
    ) == kCVReturnSuccess, let pixelBuffer else {
      throw NSError(domain: "ClotheslinePreview", code: 3)
    }
    let frameCount = max(6, min(30, Int(durationSeconds * 12)))
    for frameIndex in 0..<frameCount {
      var spins = 0
      while !input.isReadyForMoreMediaData, spins < 400 {
        spins += 1
        RunLoop.current.run(until: Date().addingTimeInterval(0.002))
      }
      guard input.isReadyForMoreMediaData else { break }
      let pts = CMTime(seconds: Double(frameIndex) / 12.0, preferredTimescale: 600)
      _ = adaptor.append(pixelBuffer, withPresentationTime: pts)
    }
    input.markAsFinished()
    let semaphore = DispatchSemaphore(value: 0)
    writer.finishWriting { semaphore.signal() }
    _ = semaphore.wait(timeout: .now() + 8)
    guard writer.status == .completed else {
      throw writer.error ?? NSError(domain: "ClotheslinePreview", code: 4)
    }
    return url
  }
}

// MARK: - Native file drag host

struct ClotheslineDragHost: NSViewRepresentable {
  let item: ClotheslineItem
  let viewModel: ClotheslineViewModel

  func makeNSView(context: Context) -> ClotheslineDragSourceView {
    let view = ClotheslineDragSourceView()
    view.configure(item: item)
    view.viewModel = viewModel
    return view
  }

  func updateNSView(_ nsView: ClotheslineDragSourceView, context: Context) {
    nsView.configure(item: item)
    nsView.viewModel = viewModel
  }
}

enum ClotheslineDragMetrics {
  /// Cumulative pointer travel (points) before dragging a card.
  static let beginSessionDistance: CGFloat = 4.0

  static func exceedsDragThreshold(from start: CGPoint, to end: CGPoint) -> Bool {
    let dx = end.x - start.x
    let dy = end.y - start.y
    return hypot(dx, dy) >= beginSessionDistance
  }
}

/// Preview positions only. The underlying files and order stay untouched until mouse-up.
struct ClotheslineReorder: Equatable {
  let id: UUID
  let source: Int
  let centerX: CGFloat
  let destination: Int

  init(id: UUID, source: Int, count: Int, centerX: CGFloat) {
    self.id = id
    self.source = source
    self.centerX = centerX
    let width = ClotheslineHangLayout.ropeWidth(itemCount: count)
    let first = ClotheslineHangLayout.cardCenterX(index: 0, itemCount: count, ropeWidth: width)
    let step = ClotheslineHangLayout.cardWidth + ClotheslineHangLayout.cardGap
    destination = min(max(0, Int(((centerX - first) / step).rounded())), count - 1)
  }

  func previewIndex(for index: Int) -> Int {
    if index == source { return destination }
    if source < index && index <= destination { return index - 1 }
    if destination <= index && index < source { return index + 1 }
    return index
  }
}

@MainActor
final class ClotheslineDragSourceView: NSView {
  weak var viewModel: ClotheslineViewModel?
  private var itemID: UUID?
  private var fileURL: URL?
  private var previewImage: NSImage?
  private var cachedFilePath: String?
  private var mouseDownLocation: NSPoint?
  private var grabOffset: CGFloat = 0
  private var dragLocation: NSPoint?
  private nonisolated(unsafe) var scrollTimer: Timer?

  override var acceptsFirstResponder: Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }

  deinit { scrollTimer?.invalidate() }

  func configure(item: ClotheslineItem) {
    itemID = item.id
    fileURL = item.fileURL
    if cachedFilePath != item.fileURL.path {
      cachedFilePath = item.fileURL.path
      if item.mediaKind == .video {
        previewImage = ClotheslineVideoThumbnailCache.shared.thumbnailSync(for: item.fileURL)
          ?? NSImage(systemSymbolName: "film", accessibilityDescription: nil)
      } else {
        previewImage = NSImage(contentsOf: item.fileURL)
      }
    }
  }

  override func mouseDown(with event: NSEvent) {
    mouseDownLocation = event.locationInWindow
    grabOffset = event.locationInWindow.x - convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil).x
  }

  override func mouseUp(with event: NSEvent) {
    defer { endTracking() }
    guard let viewModel, let drag = viewModel.reorder, drag.id == itemID,
          let clip = enclosingScrollView?.contentView,
          clip.bounds.contains(clip.convert(event.locationInWindow, from: nil)) else { return }
    let x = clip.convert(event.locationInWindow, from: nil).x - grabOffset
    let drop = ClotheslineReorder(id: drag.id, source: drag.source, count: viewModel.items.count, centerX: x)
    _ = viewModel.onMove?(drag.id, drop.destination)
  }

  override func mouseDragged(with event: NSEvent) {
    guard let start = mouseDownLocation, let viewModel, let itemID, let url = fileURL else { return }
    if dragLocation == nil {
      guard ClotheslineDragMetrics.exceedsDragThreshold(from: start, to: event.locationInWindow) else { return }
      viewModel.onCardHover?(nil, nil)
    } else if viewModel.reorder == nil {
      endTracking()
      return
    }

    if viewModel.items.count > 1, let clip = enclosingScrollView?.contentView,
       clip.bounds.contains(clip.convert(event.locationInWindow, from: nil)) {
      if dragLocation == nil {
        window?.makeKey()
        window?.makeFirstResponder(self)
      }
      dragLocation = event.locationInWindow
      updateReorder(id: itemID, in: clip)
      return
    }

    // Only hand off to the system file drag once the pointer leaves the shelf.
    endTracking()
    let draggingItem = NSDraggingItem(pasteboardWriter: url as NSURL)
    let point = convert(event.locationInWindow, from: nil)
    let frame = bounds.offsetBy(dx: point.x - bounds.midX, dy: point.y - bounds.midY)
    if let img = previewImage {
      let thumb = NSImage(size: NSSize(width: 96, height: 72), flipped: false) { rect in
        img.draw(in: rect, from: .zero, operation: .copy, fraction: 1.0)
        return true
      }
      draggingItem.setDraggingFrame(frame, contents: thumb)
    } else {
      draggingItem.setDraggingFrame(frame, contents: nil)
    }
    beginDraggingSession(with: [draggingItem], event: event, source: self)
  }

  private func updateReorder(id: UUID, in clip: NSClipView) {
    guard let viewModel, let dragLocation,
          let source = viewModel.items.firstIndex(where: { $0.id == id }) else { return }
    let point = clip.convert(dragLocation, from: nil)
    viewModel.reorder = ClotheslineReorder(
      id: id, source: source, count: viewModel.items.count, centerX: point.x - grabOffset
    )
    let edge = NSRect(x: point.x - 24, y: point.y, width: 48, height: 1)
    guard !clip.bounds.contains(edge) else {
      scrollTimer?.invalidate()
      scrollTimer = nil
      return
    }
    if scrollTimer == nil {
      let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.scrollAtEdge() }
      }
      scrollTimer = timer
      RunLoop.main.add(timer, forMode: .common)
    }
  }

  private func scrollAtEdge() {
    guard let clip = enclosingScrollView?.contentView, let document = clip.documentView,
          let dragLocation, let id = itemID, viewModel?.reorder?.id == id else {
      endTracking()
      return
    }
    let p = document.convert(dragLocation, from: nil)
    let target = NSRect(x: p.x - 24, y: p.y, width: 48, height: 1)
    if document.scrollToVisible(target.intersection(document.bounds)) {
      updateReorder(id: id, in: clip)
    }
  }

  private func endTracking() {
    scrollTimer?.invalidate()
    scrollTimer = nil
    dragLocation = nil
    mouseDownLocation = nil
    if viewModel?.reorder?.id == itemID { viewModel?.reorder = nil }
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
