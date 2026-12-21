import AppKit

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

// Draw the same small alpine scene for the welcome card and the Dock.
func landscape(_ frame: CGRect, radius: CGFloat) {
    NSGraphicsContext.saveGraphicsState()
    let path = NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius)
    path.addClip()
    let transform = NSAffineTransform()
    transform.translateX(by: frame.minX, yBy: frame.minY)
    transform.scaleX(by: frame.width / 100, yBy: frame.height / 100)
    transform.concat()
    NSGradient(colors: [0xffbd94, 0xff949f, 0x8a83f8, 0x4158d7].map(color))!
        .draw(in: CGRect(x: 0, y: 25, width: 100, height: 75), angle: 82)
    color(0xfff4d2).setFill()
    let diameter: CGFloat = 18
    NSBezierPath(ovalIn: CGRect(x: 59, y: 58, width: diameter, height: diameter * frame.width / frame.height)).fill()
    func ridge(_ points: [(CGFloat, CGFloat)], _ bottom: Int, _ top: Int) {
        let ridge = NSBezierPath()
        ridge.move(to: .zero)
        for point in points { ridge.line(to: NSPoint(x: point.0, y: point.1)) }
        ridge.line(to: NSPoint(x: 100, y: 0))
        ridge.close()
        NSGradient(starting: color(bottom), ending: color(top))!.draw(in: ridge, angle: 68)
    }
    ridge([(0,44),(20,64),(35,49),(42,55),(70,32),(89,51),(100,46)], 0x5e4bd4, 0xb59bff)
    ridge([(0,29),(26,52),(34,46),(47,33),(55,35),(89,61),(100,51)], 0x3731b4, 0x8271f8)
    ridge([(0,37),(11,41),(32,32),(48,25),(65,18),(89,27),(100,28)], 0x13165f, 0x4242c8)
    ridge([(0,11),(21,19),(46,18),(69,25),(81,34),(100,41)], 0x0b1040, 0x222690)
    NSGraphicsContext.restoreGraphicsState()
    NSColor.white.withAlphaComponent(0.35).setStroke()
    path.lineWidth = frame.width / 157
    path.stroke()
}

func draw(size: Int, welcome: Bool, file: String) throws {
    let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: pixels)
    let scale = NSAffineTransform()
    scale.scale(by: CGFloat(size) / 1024)
    scale.concat()
    if welcome {
        for angle: CGFloat in [-15, 12, 0] {
            NSGraphicsContext.saveGraphicsState()
            let rotation = NSAffineTransform()
            rotation.translateX(by: 512, yBy: angle == 0 ? 474 : 540)
            rotation.rotate(byDegrees: angle)
            rotation.concat()
            let rect = CGRect(x: -359, y: -260, width: 718, height: 520)
            let card = NSBezierPath(roundedRect: rect, xRadius: 79, yRadius: 79)
            let shadow = NSShadow()
            shadow.shadowColor = .black.withAlphaComponent(0.48)
            shadow.shadowBlurRadius = CGFloat(size) * 0.04
            shadow.shadowOffset = NSSize(width: 0, height: -CGFloat(size) * 0.025)
            shadow.set()
            color(angle < 0 ? 0x7656c9 : 0x5e9dda).setFill()
            card.fill()
            NSShadow().set()
            if angle == 0 { landscape(rect, radius: 79) }
            NSGraphicsContext.restoreGraphicsState()
        }
    } else {
        landscape(CGRect(x: 100, y: 100, width: 824, height: 824), radius: 186)
    }
    NSGraphicsContext.restoreGraphicsState()
    try pixels.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
}

try draw(size: 512, welcome: true, file: "Resources/Landscape.png")
for size in [16, 32, 128, 256, 512] {
    let stem = ".build/Viewer.iconset/icon_\(size)x\(size)"
    try draw(size: size, welcome: false, file: stem + ".png")
    try draw(size: size * 2, welcome: false, file: stem + "@2x.png")
}
