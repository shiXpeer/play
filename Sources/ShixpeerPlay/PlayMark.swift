import AppKit
import SwiftUI

/// The opposed rounded corners echo the menu bar mark used by Shixpeer Wink.
enum PlayMark {
    static let gold = Color(red: 0.80, green: 0.61, blue: 0.34)

    static func image(playing: Bool?) -> NSImage {
        let image = NSImage(size: NSSize(width: 19, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            let corners = NSBezierPath()
            corners.lineWidth = 1.55
            corners.lineCapStyle = .round
            corners.move(to: NSPoint(x: 2, y: 9.5))
            corners.line(to: NSPoint(x: 2, y: 12))
            corners.curve(to: NSPoint(x: 5.2, y: 15.4),
                          controlPoint1: NSPoint(x: 2, y: 14.1), controlPoint2: NSPoint(x: 3.2, y: 15.4))
            corners.line(to: NSPoint(x: 8, y: 15.4))
            corners.move(to: NSPoint(x: 17, y: 8.5))
            corners.line(to: NSPoint(x: 17, y: 6))
            corners.curve(to: NSPoint(x: 13.8, y: 2.6),
                          controlPoint1: NSPoint(x: 17, y: 3.9), controlPoint2: NSPoint(x: 15.8, y: 2.6))
            corners.line(to: NSPoint(x: 11, y: 2.6))
            corners.stroke()

            if playing == true {
                for x in [7.0, 10.1] {
                    NSBezierPath(roundedRect: NSRect(x: x, y: 5.6, width: 1.9, height: 6.8),
                                 xRadius: 0.75, yRadius: 0.75).fill()
                }
            } else if playing == false {
                let triangle = NSBezierPath()
                triangle.move(to: NSPoint(x: 7, y: 5.3))
                triangle.line(to: NSPoint(x: 13, y: 9))
                triangle.line(to: NSPoint(x: 7, y: 12.7))
                triangle.close()
                triangle.fill()
            } else {
                NSBezierPath(ovalIn: NSRect(x: 8.3, y: 7.8, width: 2.4, height: 2.4)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
