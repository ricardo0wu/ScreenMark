import CoreGraphics
import Foundation

/// Thin facade forwarding to the focused renderers (`WhiteboardRenderer`, `AnnotationRenderer`,
/// `CursorEffectsRenderer`, `RegionSelectionHUDRenderer`).
public enum CanvasRenderer {
    public static func renderWhiteboard(
        in ctx: CGContext,
        bounds: CGRect,
        settings: AppSettings
    ) {
        WhiteboardRenderer.render(in: ctx, bounds: bounds, settings: settings)
    }

    public static func renderAnnotations(
        in ctx: CGContext,
        items: [AnnotationItem],
        draftItem: AnnotationItem?,
        selectionRect: Rect2D?,
        settings: AppSettings,
        now: TimeInterval,
        hoveredItemID: UUID? = nil,
        hoveredMovableID: UUID? = nil,
        selectedItemID: UUID? = nil,
        hoveredHandle: TransformHandle? = nil,
        isDeleteBadgeHovered: Bool = false,
        hiddenItemID: UUID? = nil,
        mosaicSourceImage: CGImage? = nil,
        precomputedMosaicImages: [Int: CGImage] = [:],
        mosaicCache: MosaicPixelCache? = nil,
        canvasBounds: CGRect = .zero
    ) {
        AnnotationRenderer.renderAnnotations(
            in: ctx,
            items: items,
            draftItem: draftItem,
            selectionRect: selectionRect,
            settings: settings,
            now: now,
            hoveredItemID: hoveredItemID,
            hoveredMovableID: hoveredMovableID,
            selectedItemID: selectedItemID,
            hoveredHandle: hoveredHandle,
            isDeleteBadgeHovered: isDeleteBadgeHovered,
            hiddenItemID: hiddenItemID,
            mosaicSourceImage: mosaicSourceImage,
            precomputedMosaicImages: precomputedMosaicImages,
            mosaicCache: mosaicCache,
            canvasBounds: canvasBounds
        )
    }

    public static func renderItem(
        _ item: AnnotationItem,
        alpha: Double,
        settings: AppSettings,
        mosaicSourceImage: CGImage? = nil,
        precomputedMosaicImages: [Int: CGImage] = [:],
        mosaicCache: MosaicPixelCache? = nil,
        canvasBounds: CGRect = .zero,
        in ctx: CGContext
    ) {
        AnnotationRenderer.renderItem(
            item,
            alpha: alpha,
            settings: settings,
            mosaicSourceImage: mosaicSourceImage,
            precomputedMosaicImages: precomputedMosaicImages,
            mosaicCache: mosaicCache,
            canvasBounds: canvasBounds,
            in: ctx
        )
    }

    public static func makePixelatedImage(from source: CGImage, blockSizePx: CGFloat) -> CGImage? {
        AnnotationRenderer.makePixelatedImage(from: source, blockSizePx: blockSizePx)
    }

    public static func renderCursorEffects(
        in ctx: CGContext,
        bounds: CGRect,
        input: CursorEffectsRenderInput,
        settings: AppSettings,
        magnifierImage: CGImage?
    ) {
        CursorEffectsRenderer.render(
            in: ctx,
            bounds: bounds,
            input: input,
            settings: settings,
            magnifierImage: magnifierImage
        )
    }

    public static func renderRegionCaptureOverlay(
        in ctx: CGContext,
        bounds: CGRect,
        selectionRect: Rect2D?,
        scale: Double = 2.0,
        isAdjusting: Bool = false
    ) {
        RegionSelectionHUDRenderer.render(
            in: ctx,
            bounds: bounds,
            selectionRect: selectionRect,
            scale: scale,
            isAdjusting: isAdjusting
        )
    }
}
