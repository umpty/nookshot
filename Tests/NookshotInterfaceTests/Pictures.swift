import AppKit
import CoreGraphics
import Foundation
import NookshotCore
import NookshotInterface
import Testing

/// Made pictures, and views drawn into files without a screen.
@MainActor
enum Pictures {
  static func canvas(_ size: CGSize, scale: CGFloat, opaque: Bool = false) throws -> CGContext {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    // SAFETY: the context allocates its own buffer.
    let context = try #require(
      unsafe CGContext(
        data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
        bitsPerComponent: 8, bytesPerRow: 0,
        space: space,
        bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue))
    context.scaleBy(x: scale, y: scale)
    return context
  }

  /// Something that looks like a desktop with a few windows and text.
  static func desktop(size: CGSize, scale: CGFloat) throws -> Bitmap {
    let context = try canvas(size, scale: scale)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    NSColor(srgbRed: 0.36, green: 0.52, blue: 0.6, alpha: 1).setFill()
    NSRect(origin: .zero, size: size).fill()
    let windows = [
      (
        NSRect(
          x: size.width * 0.08, y: size.height * 0.2, width: size.width * 0.5,
          height: size.height * 0.6), NSColor.white
      ),
      (
        NSRect(
          x: size.width * 0.45, y: size.height * 0.1, width: size.width * 0.45,
          height: size.height * 0.5), .darkGray
      ),
    ]
    for (frame, color) in windows {
      color.setFill()
      NSBezierPath(roundedRect: frame, xRadius: 10, yRadius: 10).fill()
      let text = color == .white ? NSColor.black : .white
      for line in 0..<8 {
        ("Line \(line) of a letter about nothing" as NSString).draw(
          at: NSPoint(x: frame.minX + 16, y: frame.maxY - 40 - CGFloat(line) * 22),
          withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: text])
      }
    }
    return Bitmap(image: try #require(context.makeImage()), scale: scale)
  }

  /// Draws `view` with its layers as it would look on a display. Writes it to the directory in `NOOKSHOT_PICTURES`, if any.
  @discardableResult
  static func draw(
    _ view: NSView, named name: String, appearance: NSAppearance.Name = .aqua, padding: CGFloat = 0,
    scale: CGFloat = 2
  ) throws
    -> Bitmap
  {
    if view.frame.isEmpty { view.setFrameSize(view.fittingSize) }
    let window = NSWindow(
      contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: appearance)
    let holder = NSView(frame: NSRect(origin: .zero, size: view.frame.size))
    window.contentView = holder
    holder.addSubview(view)
    view.setFrameOrigin(.zero)
    holder.layoutSubtreeIfNeeded()
    // SwiftUI and hidden layers follow in the next turn of the run loop.
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    view.displayIfNeeded()
    let size = CGSize(
      width: view.frame.width + 2 * padding, height: view.frame.height + 2 * padding)
    let context = try canvas(size, scale: scale)
    let isDark = appearance == .darkAqua
    context.setFillColor(gray: isDark ? 0.25 : 0.8, alpha: 1)
    context.fill(CGRect(origin: .zero, size: size))
    context.translateBy(x: padding, y: padding)
    if let layer = view.layer, layer.isGeometryFlipped {
      context.translateBy(x: 0, y: view.frame.height)
      context.scaleBy(x: 1, y: -1)
      window.effectiveAppearance.performAsCurrentDrawingAppearance { layer.render(in: context) }
    } else {
      let representation = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: representation)
      context.draw(try #require(representation.cgImage), in: view.bounds)
    }
    let result = Bitmap(image: try #require(context.makeImage()), scale: scale)
    if let folder = ProcessInfo.processInfo.environment["NOOKSHOT_PICTURES"] {
      try result.encoded(as: .png).write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }
    return result
  }

  /// `view` as a display of `scale` shows it, with nothing behind it.
  static func render(_ view: NSView, scale: CGFloat, appearance: NSAppearance.Name = .aqua) throws
    -> CGImage
  {
    if view.host == nil {
      if view.frame.isEmpty { view.setFrameSize(view.fittingSize) }
      let window = NSWindow(
        contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
      window.isReleasedWhenClosed = false
      window.contentView = NSView(frame: NSRect(origin: .zero, size: view.frame.size))
      window.contentView?.addSubview(view)
      view.setFrameOrigin(.zero)
    }
    let window = try #require(view.host)
    window.appearance = NSAppearance(named: appearance)
    window.contentView?.layoutSubtreeIfNeeded()
    // SwiftUI and hidden layers follow in the next turn of the run loop.
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    let size = view.bounds.size
    let representation = try #require(
      // SAFETY: without planes the representation allocates its own.
      unsafe NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
        pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?
        .retagging(with: .sRGB))
    representation.size = size
    window.effectiveAppearance.performAsCurrentDrawingAppearance {
      view.cacheDisplay(in: view.bounds, to: representation)
    }
    return try #require(representation.cgImage)
  }

  /// Draws the content of a window that is never shown, as it would look on a display.
  @discardableResult
  static func drawWindow(_ window: NSWindow, named name: String, appearance: NSAppearance.Name)
    throws -> Bitmap
  {
    window.appearance = NSAppearance(named: appearance)
    let view = try #require(window.contentView?.above)
    view.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    view.displayIfNeeded()
    let scale: CGFloat = 2
    let context = try canvas(view.bounds.size, scale: scale)
    let representation = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: representation)
    context.draw(try #require(representation.cgImage), in: view.bounds)
    let result = Bitmap(image: try #require(context.makeImage()), scale: scale)
    if let folder = ProcessInfo.processInfo.environment["NOOKSHOT_PICTURES"] {
      try result.encoded(as: .png).write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }
    return result
  }

  /// The share of values that differ by more than a few steps. Looks at every seventeenth, which is no multiple of a row.
  static func difference(_ first: Bitmap, _ second: Bitmap) throws -> Double {
    guard first.pixels == second.pixels else { return 1 }
    func bytes(_ bitmap: Bitmap) throws -> [UInt8] {
      let context = try canvas(bitmap.pixels, scale: 1)
      context.draw(bitmap.image, in: CGRect(origin: .zero, size: bitmap.pixels))
      return Array(try #require(context.makeImage()?.dataProvider?.data) as Data)
    }
    let (left, right) = (try bytes(first), try bytes(second))
    var different = 0
    let places = stride(from: 0, to: left.count, by: 17)
    for place in places where abs(Int(left[place]) - Int(right[place])) > 24 { different += 1 }
    return Double(different) / Double(left.count / 17)
  }
}
