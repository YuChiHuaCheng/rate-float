import AppKit
import SwiftUI

@main struct WindowInteractionTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        for size in [NSSize(width: 430, height: 674), NSSize(width: 358, height: 496)] {
            let host = WidgetHostingView(rootView: Color.clear.frame(width: size.width, height: size.height))
            let parent = NSView(frame: NSRect(origin: .zero, size: size))
            parent.addSubview(host)
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            host.layout()
            let topY: CGFloat = host.isFlipped ? 30 : size.height - 30
            let bottomY: CGFloat = host.isFlipped ? size.height - 30 : 30
            // Left currency switcher pill must remain clickable
            precondition(!(host.hitTest(host.convert(NSPoint(x: 80, y: topY), to: parent)) is WindowDragView),
                         "Currency switcher button must remain clickable, size=\(size)")
            // Middle header drag handle must receive drags
            precondition(host.hitTest(host.convert(NSPoint(x: 185, y: topY), to: parent)) is WindowDragView,
                         "Visible middle top header must receive drag, size=\(size), flipped=\(host.isFlipped)")
            // Converter / drawer / footer must not be swallowed
            precondition(!(host.hitTest(host.convert(NSPoint(x: 185, y: bottomY), to: parent)) is WindowDragView),
                         "Drawer/footer must not become a drag region")
            // Right 4 control buttons must remain clickable
            for x in [size.width - 115, size.width - 85, size.width - 55, size.width - 25] {
                precondition(!(host.hitTest(host.convert(NSPoint(x: x, y: topY), to: parent)) is WindowDragView),
                             "Header buttons must remain clickable at x=\(x)")
            }
            // Resize the same instance as the drawer expands/collapses.
            let newSize = size.width == 430 ? NSSize(width: 358, height: 496) : NSSize(width: 430, height: 674)
            host.frame.size = newSize
            host.layout()
            let newY: CGFloat = host.isFlipped ? 30 : newSize.height - 30
            precondition(host.hitTest(host.convert(NSPoint(x: 185, y: newY), to: parent)) is WindowDragView)
            precondition(!(host.hitTest(host.convert(NSPoint(x: 80, y: newY), to: parent)) is WindowDragView))
        }
        print("PASS: AppKit header drag hit testing, currency picker exclusion, drawer/footer exclusion, 4-button exclusion, resize")
    }
}
