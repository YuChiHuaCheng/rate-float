import AppKit
import SwiftUI

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// An explicit AppKit drag target avoids SwiftUI text/chart views swallowing background drags.
final class WindowDragView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
}

final class WidgetHostingView<Content: View>: NSHostingView<Content> {
    private let dragHandle = WindowDragView()
    required init(rootView: Content) {
        super.init(rootView: rootView)
        dragHandle.setAccessibilityElement(true)
        dragHandle.setAccessibilityRole(.group)
        dragHandle.setAccessibilityLabel("拖动窗口")
        addSubview(dragHandle)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not supported") }
    override func layout() {
        super.layout()
        // NSHostingView uses top-down coordinates. Keep the native drag target over
        // the middle header area, leaving the left currency picker and right control buttons clickable.
        let headerY = isFlipped ? bounds.minY + 21 : bounds.maxY - 45
        dragHandle.frame = NSRect(x: bounds.minX + 144, y: headerY,
                                  width: max(0, bounds.width - 258), height: 24)
    }
}
