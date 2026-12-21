import AppKit
import CoreGraphics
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
  static let trailingControlsWidth: CGFloat = 88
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

  private var anchoredScreenFrame: CGRect?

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
    viewModel.onDismissEmpty = { [weak self] in self?.dismissEmptyClothesline() }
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
    let screen = preferredScreen ?? targetScreen()
    anchor(to: screen)
    if store.items.isEmpty {
      viewModel.showsEmptyLine = true
    }
    setCollapsed(false)
    viewModel.isCollapsed = false
    updatePanelVisibility()
  }

  public func dismissEmptyClothesline() {
    viewModel.showsEmptyLine = false
    updatePanelVisibility()
  }

  public func hang(
    pngData: Data,
    pixelWidth: Int,
    pixelHeight: Int,
    on screen: NSScreen? = nil
  ) {
    if let screen {
      anchor(to: screen)
    }
    do {
      _ = try store.addItem(pngData: pngData, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
      viewModel.showsEmptyLine = false
      syncItemsToViewModel()
      setCollapsed(false)
      viewModel.isCollapsed = false
      let layoutScreen = screen ?? targetScreen()
      panel?.relayout(for: layoutScreen)
      panel?.orderFrontRegardless()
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

  public func toggleCollapsed() {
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
    if ClotheslinePanelPolicy.shouldShow(
      itemCount: store.items.count,
      showsEmptyLine: viewModel.showsEmptyLine
    ) {
      panel.relayout(for: targetScreen())
      panel.orderFrontRegardless()
    } else {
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
  var onRemove: ((UUID) -> Void)?
  var onCopy: ((ClotheslineItem) -> Void)?
  var onReveal: ((ClotheslineItem) -> Void)?
  var onOpenInPreview: ((ClotheslineItem) -> Void)?
  var onDismissEmpty: (() -> Void)?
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
    self.isMovableByWindowBackground = false
    self.acceptsMouseMovedEvents = true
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

  deinit {
    if let observer = screenParametersObserver {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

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
      return 172
    }()

    let x = vf.midX - width / 2
    let y = vf.maxY - height - 4
    setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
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

// MARK: - SwiftUI Shelf

struct ClotheslineShelfView: View {
  @ObservedObject var viewModel: ClotheslineViewModel

  var body: some View {
    Group {
      if viewModel.isCollapsed {
        collapsedBar
      } else {
        expandedClothesline
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var collapsedBar: some View {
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
    .background(collapsedCapsuleBackground)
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
      ropeLayer(curve: curve, originX: 0, width: ropeWidth)
        .frame(width: ropeWidth + 6, height: 36, alignment: .topLeading)
      emptyStateHint
        .padding(.top, 38)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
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
        ropeLayer(curve: curve, originX: 0, width: ropeWidth)
          .frame(width: ropeWidth + 6, height: 36, alignment: .topLeading)

        ForEach(Array(viewModel.items.enumerated()), id: \.element.id) { index, item in
          let centerX = ClotheslineHangLayout.cardCenterX(
            index: index,
            itemCount: itemCount,
            ropeWidth: ropeWidth
          )
          let ropeY = curve.y(atX: centerX)
          ClotheslineCardView(item: item, viewModel: viewModel, index: index)
            .position(
              x: centerX,
              y: ClotheslineCardMetrics.centerY(onRopeY: ropeY)
            )
            .transition(.asymmetric(
              insertion: .scale(scale: 0.82).combined(with: .offset(y: -24)),
              removal: .opacity.combined(with: .offset(y: 12))
            ))
        }
      }
      .frame(width: ropeWidth + 4, height: ClotheslineHangLayout.hangAreaHeight, alignment: .topLeading)
    }
    .frame(width: scrollWidth, height: ClotheslineHangLayout.hangAreaHeight, alignment: .topLeading)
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
    VStack(spacing: 5) {
      Button { viewModel.onToggleCollapsed?() } label: {
        Image(systemName: "chevron.up.circle.fill")
          .font(.system(size: 14))
          .symbolRenderingMode(.hierarchical)
          .foregroundStyle(Color(hex: 0xC4A574))
      }
      .buttonStyle(.plain)
      .help(L10n.string("clothesline.collapse_tooltip"))

      if viewModel.items.count > 0 {
        collectButton(compact: true)
      }
    }
    .padding(.horizontal, 6)
    .padding(.vertical, 5)
    .background(
      Capsule(style: .continuous)
        .fill(.ultraThinMaterial)
        .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
    )
    .shadow(color: .black.opacity(0.1), radius: 4, y: 1)
    .fixedSize()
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

  private func collectButton(compact: Bool) -> some View {
    Button {
      viewModel.onCollectAll?()
    } label: {
      HStack(spacing: 4) {
        Image(systemName: "tshirt")
          .font(.system(size: compact ? 10 : 11, weight: .semibold))
        Text(L10n.format("clothesline.collect_count", viewModel.items.count))
          .font(.system(size: 10.5, weight: .semibold))
      }
      .foregroundStyle(Color(white: 0.12))
      .padding(.horizontal, 8)
      .padding(.vertical, 5)
      .background(
        Capsule(style: .continuous)
          .fill(
            LinearGradient(
              colors: [Color(hex: 0xF5E6D3), Color(hex: 0xE8C9A8)],
              startPoint: .top,
              endPoint: .bottom
            )
          )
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
    .scaleEffect(isHovered ? 1.06 : 1.0, anchor: ClotheslineCardMetrics.ropeAnchorUnitPoint)
    .offset(y: isHovered ? -6 : 0)
    .animation(.spring(response: 0.32, dampingFraction: 0.72), value: isHovered)
    .onHover { isHovered = $0 }
    .contextMenu {
      Button(L10n.string("clothesline.menu.copy")) { viewModel.onCopy?(item) }
      Button(L10n.string("clothesline.menu.preview")) { viewModel.onOpenInPreview?(item) }
      Button(L10n.string("clothesline.menu.reveal")) { viewModel.onReveal?(item) }
      Divider()
      Button(L10n.string("clothesline.menu.remove"), role: .destructive) { viewModel.onRemove?(item.id) }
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
        ClotheslineDragHost(item: item)
          .frame(width: 76, height: 58)
          .clipped()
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
  static func renderCombinedPreview(to url: URL, sampleItemURLs: [URL]) throws {
    let items: [ClotheslineItem] = sampleItemURLs.enumerated().map { index, fileURL in
      ClotheslineItem(
        id: UUID(),
        fileURL: fileURL,
        createdAt: Date(),
        pixelWidth: 120,
        pixelHeight: 90,
        displayName: "sample-\(index).png"
      )
    }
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