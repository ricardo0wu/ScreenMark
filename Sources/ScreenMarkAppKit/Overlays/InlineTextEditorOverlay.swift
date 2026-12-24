import AppKit
import Foundation
import ScreenMarkCore

/// Shared Apple-style frosted-glass multiline inline text editor used by both
/// `AnnotationCanvasView` and `RegionCaptureView`.
/// Handles adaptive light/dark glass vibrancy, auto-growing multiline sizing,
/// CJK IME `hasMarkedText()` protection, and live font/color updates.
@MainActor
public final class InlineTextEditorOverlay: NSObject, NSTextFieldDelegate {
    private var containerView: NSView?
    private var blurView: NSVisualEffectView?
    private var textField: NSTextField?
    private weak var hostView: NSView?

    private var origin: Point2D?
    private var currentStyle: StrokeColorStyle = .solid(.presentifyRed)
    private var currentFontSize: Double = 28.0
    private var editingExistingItem: AnnotationItem?

    public var onCommit: ((String, Point2D, Double, StrokeColorStyle, AnnotationItem?) -> Void)?
    public var onEscapeAfterCommit: (() -> Void)?

    public override init() {
        super.init()
    }

    public var isActive: Bool {
        textField != nil
    }

    public var editingItemID: UUID? {
        editingExistingItem?.id
    }

    public func contains(pointInHost point: CGPoint) -> Bool {
        guard let container = containerView else { return false }
        return container.frame.contains(point)
    }

    public func open(request: TextEditorRequest, in parentView: NSView) {
        dismissWithoutCommit()

        self.hostView = parentView
        self.origin = request.origin
        self.currentStyle = request.style
        self.currentFontSize = request.fontSize
        self.editingExistingItem = request.editingItem

        let cgFontSize = CGFloat(request.fontSize)
        let padX: CGFloat = 14
        let padY: CGFloat = 8
        let font = NSFont.systemFont(ofSize: cgFontSize, weight: .semibold)
        let desiredSize = computeContainerSize(
            for: request.initialText,
            font: font,
            padX: padX,
            padY: padY,
            originX: request.origin.x,
            in: parentView.bounds
        )

        let clampedX = max(12.0, min(request.origin.x - Double(padX), Double(parentView.bounds.width) - Double(desiredSize.width) - 16.0))
        let firstLineTopY = request.origin.y + Double(cgFontSize) * 1.13 + Double(padY)
        let clampedTopY = min(Double(parentView.bounds.height) - 12.0, max(Double(desiredSize.height) + 12.0, firstLineTopY))
        let clampedY = max(12.0, clampedTopY - Double(desiredSize.height))

        let shadowWrapper = NSView(frame: CGRect(x: clampedX, y: clampedY, width: Double(desiredSize.width), height: Double(desiredSize.height)))
        shadowWrapper.wantsLayer = true
        shadowWrapper.shadow = {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.32)
            s.shadowBlurRadius = 18
            s.shadowOffset = NSSize(width: 0, height: -6)
            return s
        }()

        let rgb = request.style.primaryColor
        let useLightGlass = isDarkInk(rgb)

        let blur = NSVisualEffectView(frame: shadowWrapper.bounds)
        blur.autoresizingMask = [.width, .height]
        blur.material = useLightGlass ? .popover : .hudWindow
        blur.appearance = NSAppearance(named: useLightGlass ? .aqua : .darkAqua)
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 11
        blur.layer?.cornerCurve = .continuous
        blur.layer?.masksToBounds = true
        blur.layer?.borderWidth = 0.75
        blur.layer?.borderColor = (useLightGlass
            ? NSColor.black.withAlphaComponent(0.14)
            : NSColor.white.withAlphaComponent(0.28)).cgColor

        let field = NSTextField(frame: NSRect(
            x: padX,
            y: padY - 2,
            width: desiredSize.width - padX * 2,
            height: desiredSize.height - padY * 2 + 2
        ))
        field.autoresizingMask = [.width, .height]
        field.isBordered = false
        field.isBezeled = false
        field.focusRingType = .none
        field.drawsBackground = false
        field.backgroundColor = .clear
        field.usesSingleLineMode = false
        field.maximumNumberOfLines = 0
        field.lineBreakMode = .byWordWrapping
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.textColor = NSColor(cgColor: rgb.cgColor) ?? .labelColor
        field.font = font
        field.placeholderAttributedString = makePlaceholder(font: font, useLightGlass: useLightGlass)
        field.stringValue = request.initialText
        field.delegate = self

        blur.addSubview(field)
        shadowWrapper.addSubview(blur)
        parentView.addSubview(shadowWrapper)

        containerView = shadowWrapper
        blurView = blur
        textField = field

        parentView.needsDisplay = true
        parentView.window?.makeFirstResponder(field)

        if let editor = field.currentEditor() as? NSTextView {
            editor.insertionPointColor = NSColor(cgColor: rgb.cgColor) ?? .controlAccentColor
            if !request.initialText.isEmpty {
                editor.selectedRange = NSRange(location: (request.initialText as NSString).length, length: 0)
            }
        }
    }

    public func applyLiveStyleUpdate(fontSize: Double?, style: StrokeColorStyle?) {
        guard let field = textField,
              let container = containerView,
              let origin,
              let parentBounds = hostView?.bounds else { return }

        if let fontSize { currentFontSize = fontSize }
        if let style { currentStyle = style }

        let cgFontSize = CGFloat(currentFontSize)
        let padX: CGFloat = 14
        let padY: CGFloat = 8
        let font = NSFont.systemFont(ofSize: cgFontSize, weight: .semibold)
        let currentText = (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
        let newSize = computeContainerSize(
            for: currentText,
            font: font,
            padX: padX,
            padY: padY,
            originX: origin.x,
            in: parentBounds
        )

        var frame = container.frame
        let topEdge = frame.maxY
        frame.size = newSize
        frame.origin.y = max(12, topEdge - newSize.height)
        if frame.maxX > parentBounds.width - 12 {
            frame.origin.x = max(12, parentBounds.width - 12 - newSize.width)
        }
        if frame.maxY > parentBounds.height - 12 {
            frame.origin.y = max(12, parentBounds.height - 12 - newSize.height)
        }
        container.frame = frame

        let rgb = currentStyle.primaryColor
        let useLightGlass = isDarkInk(rgb)
        if let blur = blurView {
            blur.material = useLightGlass ? .popover : .hudWindow
            blur.appearance = NSAppearance(named: useLightGlass ? .aqua : .darkAqua)
            blur.layer?.borderColor = (useLightGlass
                ? NSColor.black.withAlphaComponent(0.14)
                : NSColor.white.withAlphaComponent(0.28)).cgColor
        }

        field.font = font
        field.textColor = NSColor(cgColor: rgb.cgColor) ?? .labelColor
        field.placeholderAttributedString = makePlaceholder(font: font, useLightGlass: useLightGlass)
        if let editor = field.currentEditor() as? NSTextView {
            editor.insertionPointColor = NSColor(cgColor: rgb.cgColor) ?? .controlAccentColor
        }
        hostView?.needsDisplay = true
    }

    @discardableResult
    public func commitIfActive() -> Bool {
        guard let field = textField, let origin else { return false }
        let rawText = (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
        let existing = editingExistingItem
        let fontSize = currentFontSize
        let style = currentStyle
        let parent = hostView

        dismissWithoutCommit()
        onCommit?(rawText, origin, fontSize, style, existing)
        if let parent {
            parent.window?.makeFirstResponder(parent)
            parent.needsDisplay = true
        }
        return true
    }

    public func dismissWithoutCommit() {
        containerView?.removeFromSuperview()
        containerView = nil
        blurView = nil
        textField = nil
        origin = nil
        editingExistingItem = nil
    }

    public func controlTextDidChange(_ obj: Notification) {
        resizeContainerToFit()
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        // Respect active Chinese/CJK IME composition before treating Return or Esc as commit/cancel
        if textView.hasMarkedText() {
            return false
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
                resizeContainerToFit()
                return true
            }
            commitIfActive()
            return true
        }
        if commandSelector == #selector(NSResponder.insertLineBreak(_:)) {
            textView.insertNewlineIgnoringFieldEditor(nil)
            resizeContainerToFit()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            commitIfActive()
            onEscapeAfterCommit?()
            return true
        }
        return false
    }

    private func resizeContainerToFit() {
        guard let field = textField,
              let container = containerView,
              let origin,
              let parentBounds = hostView?.bounds else { return }
        let font = field.font ?? NSFont.systemFont(ofSize: CGFloat(currentFontSize), weight: .semibold)
        let currentText = (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
        let newSize = computeContainerSize(
            for: currentText,
            font: font,
            padX: 14,
            padY: 8,
            originX: origin.x,
            in: parentBounds
        )
        var frame = container.frame
        if abs(frame.width - newSize.width) > 2 || abs(frame.height - newSize.height) > 2 {
            let topEdge = frame.maxY
            frame.size = newSize
            frame.origin.y = max(12, topEdge - newSize.height)
            if frame.maxX > parentBounds.width - 12 {
                frame.origin.x = max(12, parentBounds.width - 12 - newSize.width)
            }
            if frame.maxY > parentBounds.height - 12 {
                frame.origin.y = max(12, parentBounds.height - 12 - newSize.height)
            }
            container.frame = frame
        }
    }

    private func computeContainerSize(
        for text: String,
        font: NSFont,
        padX: CGFloat,
        padY: CGFloat,
        originX: Double,
        in parentBounds: NSRect
    ) -> NSSize {
        let lines = text.isEmpty
            ? [L10n.string("text_input.placeholder")]
            : text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var maxLineW: CGFloat = 0
        for line in lines {
            let sample = line.isEmpty ? " " : line
            let w = (sample as NSString).size(withAttributes: [.font: font]).width
            maxLineW = max(maxLineW, w)
        }
        let minW = min(168.0, max(64.0, parentBounds.width - 24.0))
        let maxBoundW = max(minW, parentBounds.width - 24.0)
        let maxAvailW = min(maxBoundW, max(min(200.0, maxBoundW), parentBounds.width - CGFloat(originX) - 24.0))
        let width = min(maxAvailW, max(minW, ceil(maxLineW) + padX * 2 + 36.0))
        let lineCount = max(1, lines.count)
        let lineHeight = ceil(font.pointSize * 1.30)
        let maxAvailH = max(36.0, parentBounds.height - 24.0)
        let height = min(maxAvailH, CGFloat(lineCount) * lineHeight + ceil(font.pointSize * 0.12) + padY * 2)
        return NSSize(width: width, height: height)
    }

    private func isDarkInk(_ rgb: RGBAColor) -> Bool {
        let luminance = 0.2126 * rgb.red + 0.7152 * rgb.green + 0.0722 * rgb.blue
        return luminance < 0.26
    }

    private func makePlaceholder(font: NSFont, useLightGlass: Bool) -> NSAttributedString {
        NSAttributedString(
            string: L10n.string("text_input.placeholder"),
            attributes: [
                .font: font,
                .foregroundColor: useLightGlass
                    ? NSColor.black.withAlphaComponent(0.32)
                    : NSColor.white.withAlphaComponent(0.42)
            ]
        )
    }
}
