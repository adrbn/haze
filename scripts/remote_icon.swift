// Builds the Haze Remote iPhone icon from the Mac icon's gradient plus a thin
// display outline.  swift scripts/remote_icon.swift
import AppKit

let src = NSImage(contentsOfFile: "Sources/Haze/Assets.xcassets/AppIcon.appiconset/icon_1024.png")!
let size = 1024.0
let inset = 96.0   // clears the Mac squircle's transparent corners
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
src.draw(in: NSRect(x: 0, y: 0, width: size, height: size),
         from: NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset),
         operation: .copy, fraction: 1)

NSColor.white.withAlphaComponent(0.92).setStroke()
let screen = NSBezierPath(roundedRect: NSRect(x: 262, y: 372, width: 500, height: 330), xRadius: 44, yRadius: 44)
screen.lineWidth = 30
screen.stroke()
let stand = NSBezierPath()
stand.move(to: NSPoint(x: 422, y: 300)); stand.line(to: NSPoint(x: 602, y: 300))
stand.lineWidth = 30
stand.lineCapStyle = .round
stand.stroke()

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: "Sources/HazeRemote/Assets.xcassets/AppIcon.appiconset/icon.png"))
