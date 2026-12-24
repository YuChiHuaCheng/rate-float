import AppKit
import SwiftUI

@main struct WindowInteractionTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        for size in [NSSize(width: 402, height: 694), NSSize(width: 322, height: 426)] {
            let host = WidgetHostingView(rootView: Color.clear.frame(width: size.width, height: size.height))
            let parent = NSView(frame: NSRect(origin: .zero, size: size))
            parent.addSubview(host)
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            host.layout()
            let topY: CGFloat = host.isFlipped ? 33 : size.height - 33
            let bottomY: CGFloat = host.isFlipped ? size.height - 33 : 33
            // Left currency picker button must remain clickable
            precondition(!(host.hitTest(host.convert(NSPoint(x: 70, y: topY), to: parent)) is WindowDragView),
                         "Currency switcher button must remain clickable, size=\(size)")
            // Middle header drag handle must receive drags
            precondition(host.hitTest(host.convert(NSPoint(x: 165, y: topY), to: parent)) is WindowDragView,
                         "Visible middle top header must receive drag, size=\(size), flipped=\(host.isFlipped)")
            // Converter / chart / footer must not be swallowed
            precondition(!(host.hitTest(host.convert(NSPoint(x: 165, y: bottomY), to: parent)) is WindowDragView),
                         "Chart/footer must not become a drag region")
            // Right control buttons must remain clickable
            for x in [size.width - 83, size.width - 53, size.width - 23] {
                precondition(!(host.hitTest(host.convert(NSPoint(x: x, y: topY), to: parent)) is WindowDragView),
                             "Header buttons must remain clickable")
            }
            // Resize the same instance as the chart expands/collapses.
            let newSize = size.width == 402 ? NSSize(width: 322, height: 426) : NSSize(width: 402, height: 694)
            host.frame.size = newSize
            host.layout()
            let newY: CGFloat = host.isFlipped ? 33 : newSize.height - 33
            precondition(host.hitTest(host.convert(NSPoint(x: 165, y: newY), to: parent)) is WindowDragView)
            precondition(!(host.hitTest(host.convert(NSPoint(x: 70, y: newY), to: parent)) is WindowDragView))
        }
        print("PASS: AppKit header drag hit testing, currency picker exclusion, chart/footer exclusion, button exclusion, resize")
    }
}
