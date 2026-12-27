// Draws Resources/AppIcon.icns. Run from the repository root: swift Scripts/icon.swift
import AppKit

func draw(_ side: CGFloat) -> Data {
  let image = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side), bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
  let u = side / 1024
  func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x * u, y: y * u, width: w * u, height: h * u), xRadius: r * u, yRadius: r * u)
  }
  // The margin around the tile matches other macOS icons.
  NSGradient(colors: [NSColor(red: 0.44, green: 0.42, blue: 0.98, alpha: 1), NSColor(red: 0.18, green: 0.2, blue: 0.66, alpha: 1)])!
    .draw(in: rounded(100, 100, 824, 824, 185), angle: -70)
  // Three stacked pages, the front one with lines of text.
  NSColor.white.withAlphaComponent(0.32).setFill()
  rounded(332, 420, 360, 390, 44).fill()
  NSColor.white.withAlphaComponent(0.58).setFill()
  rounded(296, 350, 432, 400, 48).fill()
  NSColor.white.setFill()
  rounded(256, 250, 512, 430, 54).fill()
  NSColor(red: 0.26, green: 0.29, blue: 0.76, alpha: 0.28).setFill()
  rounded(316, 580, 392, 34, 17).fill()
  rounded(316, 506, 300, 34, 17).fill()
  // The found line.
  NSColor(red: 1, green: 0.78, blue: 0.2, alpha: 1).setFill()
  rounded(316, 420, 240, 46, 23).fill()
  // A search ring over the found line.
  let ink = NSColor(red: 0.16, green: 0.17, blue: 0.52, alpha: 1)
  ink.setStroke()
  let ring = NSBezierPath(ovalIn: NSRect(x: 500 * u, y: 300 * u, width: 220 * u, height: 220 * u))
  ring.lineWidth = 42 * u
  ring.stroke()
  let handle = NSBezierPath()
  handle.move(to: NSPoint(x: 694 * u, y: 326 * u))
  handle.line(to: NSPoint(x: 786 * u, y: 234 * u))
  handle.lineWidth = 56 * u
  handle.lineCapStyle = .round
  handle.stroke()
  NSGraphicsContext.restoreGraphicsState()
  return image.representation(using: .png, properties: [:])!
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
  try draw(CGFloat(size)).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
  try draw(CGFloat(size * 2)).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try tool.run()
tool.waitUntilExit()
exit(tool.terminationStatus)
