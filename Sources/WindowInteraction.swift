import AppKit
import SwiftUI

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let key = event.charactersIgnoringModifiers?.lowercased() {
            switch key {
            case "v":
                if NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self) { return true }
            case "c":
                if NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self) { return true }
            case "x":
                if NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self) { return true }
            case "a":
                if NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self) { return true }
            case "z":
                if NSApp.sendAction(Selector(("undo:")), to: nil, from: self) { return true }
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

// Explicit AppKit drag target prevents SwiftUI controls/lists from swallowing drags.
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
        // Keep the native drag target centered in the top header strip between the left
        // currency badge and the right action buttons.
        let headerY = isFlipped ? bounds.minY + 17 : bounds.maxY - 43
        let leftClearance: CGFloat = 158
        let rightClearance: CGFloat = 138
        dragHandle.frame = NSRect(
            x: bounds.minX + leftClearance,
            y: headerY,
            width: max(0, bounds.width - leftClearance - rightClearance),
            height: 26
        )
    }
}
