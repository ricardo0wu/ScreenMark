import Foundation

/// Multi-page whiteboard: a stack of `AnnotationDocument` pages with a current index.
public struct WhiteboardPageStack: Equatable, Sendable {
    public private(set) var pages: [AnnotationDocument]
    public private(set) var currentIndex: Int

    public init(pages: [AnnotationDocument] = [AnnotationDocument()], currentIndex: Int = 0) {
        self.pages = pages.isEmpty ? [AnnotationDocument()] : pages
        self.currentIndex = min(max(0, currentIndex), self.pages.count - 1)
    }

    public var pageCount: Int { pages.count }

    public var currentDocument: AnnotationDocument {
        get { pages[currentIndex] }
        set { pages[currentIndex] = newValue }
    }

    public mutating func goToNext() -> Bool {
        guard currentIndex + 1 < pages.count else { return false }
        currentIndex += 1
        return true
    }

    public mutating func goToPrevious() -> Bool {
        guard currentIndex > 0 else { return false }
        currentIndex -= 1
        return true
    }

    public mutating func insertPageAfterCurrent() {
        let insertAt = currentIndex + 1
        pages.insert(AnnotationDocument(), at: insertAt)
        currentIndex = insertAt
    }

    public mutating func clearCurrent() {
        pages[currentIndex].clear()
    }

    public mutating func resetToSinglePage() {
        pages = [AnnotationDocument()]
        currentIndex = 0
    }
}