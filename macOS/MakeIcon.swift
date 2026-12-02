import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let designSize = CGFloat(1024)
var rendered: [Int: Data] = [:]
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        if rendered[pixels] == nil {
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            let factor = CGFloat(pixels) / designSize
            graphics.cgContext.scaleBy(x: factor, y: factor)
            let tile = NSBezierPath(roundedRect: NSRect(x: 75, y: 75, width: 874, height: 874), xRadius: 190, yRadius: 190)
            NSColor(srgbRed: 0.08, green: 0.34, blue: 0.29, alpha: 1).setFill()
            tile.fill()
            let spine = NSBezierPath(roundedRect: NSRect(x: 275, y: 254, width: 67, height: 504), xRadius: 31, yRadius: 31)
            NSColor(srgbRed: 0.61, green: 0.81, blue: 0.71, alpha: 1).setFill()
            spine.fill()
            let cover = NSBezierPath(roundedRect: NSRect(x: 369, y: 254, width: 381, height: 504), xRadius: 42, yRadius: 42)
            NSColor(srgbRed: 0.95, green: 0.93, blue: 0.81, alpha: 1).setFill()
            cover.fill()
            let arrow = NSBezierPath()
            arrow.move(to: NSPoint(x: 559, y: 630))
            arrow.line(to: NSPoint(x: 559, y: 391))
            arrow.move(to: NSPoint(x: 474, y: 475))
            arrow.line(to: NSPoint(x: 559, y: 391))
            arrow.line(to: NSPoint(x: 644, y: 475))
            arrow.lineWidth = 42
            arrow.lineCapStyle = .round
            arrow.lineJoinStyle = .round
            NSColor(srgbRed: 0.08, green: 0.34, blue: 0.29, alpha: 1).setStroke()
            arrow.stroke()
            NSGraphicsContext.restoreGraphicsState()
            rendered[pixels] = bitmap.representation(using: .png, properties: [:])!
        }
        let suffix = scale == 2 ? "@2x" : ""
        try rendered[pixels]!.write(to: folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
