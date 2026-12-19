import AppKit

@main struct Icon {
    @MainActor static func main() throws {
        let dir = URL(fileURLWithPath: CommandLine.arguments[1])
        for size in [16,32,128,256,512] {
            for scale in [1,2] {
                let n = size * scale
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                let context = NSGraphicsContext.current!.cgContext
                context.scaleBy(x: CGFloat(n)/1024, y: CGFloat(n)/1024)
                let shape = NSBezierPath(roundedRect: NSRect(x: 70,y: 70,width: 884,height: 884), xRadius: 198, yRadius: 198)
                NSGradient(starting: NSColor(white: 0.26, alpha: 1), ending: NSColor(white: 0.055, alpha: 1))!.draw(in: shape, angle: -70)
                let image = NSImage(systemSymbolName: "touchid",accessibilityDescription: nil)!
                    .withSymbolConfiguration(.init(pointSize: 520, weight: .medium))!
                    .withSymbolConfiguration(.init(paletteColors: [NSColor(red: 1,green: 0.44,blue: 0.18,alpha: 1)]))!
                image.draw(in: NSRect(x: 192,y: 192,width: 640,height: 640))
                NSGraphicsContext.restoreGraphicsState()
                let file = "icon_\(size)x\(size)" + (scale == 1 ? "" : "@2x") + ".png"
                try rep.representation(using: .png,properties: [:])!.write(to: dir.appendingPathComponent(file))
            }
        }
    }
}
