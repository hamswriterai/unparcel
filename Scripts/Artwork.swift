// Draw both the app icon and the empty-state illustration from the same paths.
// Coordinates are in a 1024 × 1024 design space, measured from the top left.
import AppKit

func color(_ hex: Int, _ opacity: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: opacity)
}

func polygon(_ points: [(CGFloat, CGFloat)]) -> NSBezierPath {
    let path = NSBezierPath()
    for (i, pair) in points.enumerated() {
        let p = NSPoint(x: pair.0, y: pair.1)
        if i == 0 { path.move(to: p) } else { path.line(to: p) }
    }
    path.close()
    return path
}

func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: radius, yRadius: radius)
}

func fill(_ shape: NSBezierPath, _ hex: Int, _ opacity: CGFloat = 1) {
    color(hex, opacity).setFill()
    shape.fill()
}

func gradient(_ shape: NSBezierPath, _ colors: [Int], _ angle: CGFloat = 90) {
    NSGradient(colors: colors.map { color($0) })!.draw(in: shape, angle: angle)
}

func saved(_ body: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    body()
    NSGraphicsContext.restoreGraphicsState()
}

func shadow(_ hex: Int, _ alpha: CGFloat, _ blur: CGFloat, _ dy: CGFloat) {
    let cast = NSShadow()
    cast.shadowColor = color(hex, alpha)
    cast.shadowBlurRadius = blur
    cast.shadowOffset = NSSize(width: 0, height: -dy)
    cast.set()
}

func rotate(_ deg: CGFloat, at x: CGFloat, _ y: CGFloat, _ body: () -> Void) {
    saved {
        let transform = NSAffineTransform()
        transform.translateX(by: x, yBy: y)
        transform.rotate(byDegrees: deg)
        transform.concat()
        body()
    }
}

func glint(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ tint: Int) {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: x, y: y-size))
    for (dx, dy) in [(1, 0), (0, 1), (-1, 0), (0, -1)] {
        path.curve(to: NSPoint(x: x+CGFloat(dx)*size, y: y+CGFloat(dy)*size),
                   controlPoint1: NSPoint(x: x, y: y), controlPoint2: NSPoint(x: x, y: y))
    }
    fill(path, tint)
}

func parcel(icon: Bool) {
    if !icon {
        saved {
            shadow(0x233274, 0.20, 34, 16)
            fill(NSBezierPath(ovalIn: NSRect(x: 226, y: 776, width: 572, height: 62)), 0x5f6eb0, 0.12)
        }
        glint(198, 267, 53, 0x6d8afe)
        glint(833, 221, 42, 0xffae33)
        glint(878, 297, 26, 0x6d8afe)
    }
    // Back flaps and dark inner lining.
    gradient(polygon([(193,410),(242,283),(500,244),(512,340)]), [0xffbd4c,0xe8871d])
    gradient(polygon([(512,340),(568,232),(829,286),(831,410)]), [0xffdc80,0xffab37])
    gradient(polygon([(193,410),(512,305),(831,410),(512,577)]), [0x963721,0xd56828])
    // A letter with a folded corner.
    rotate(13, at: 473, 117) {
        shadow(0x263372, 0.25, 14, 10)
        let page = polygon([(0,0),(183,0),(269,86),(269,375),(0,375)])
        gradient(page, [0xffffff,0xcfdbff])
        fill(polygon([(183,0),(183,86),(269,86)]), 0x9ebcff)
        for i in 0..<4 {
            fill(rect(37, 129+CGFloat(i)*42, i == 3 ? 102 : 190, 17, 8), 0x718fe6)
        }
    }
    // A small landscape print.
    rotate(-14, at: 244, 220) {
        saved {
            shadow(0x512912, 0.25, 14, 6)
            fill(rect(0, 0, 302, 310, 24), 0xffffff)
        }
        let art = rect(19, 19, 264, 248, 12)
        gradient(art, [0x71dfff,0x3994fb])
        saved {
            art.addClip()
            fill(rect(63, 55, 61, 61, 31), 0xfff0a5)
            fill(polygon([(55,244),(216,71),(300,167),(300,304),(50,304)]), 0x3170c6)
            gradient(polygon([(0,214),(90,127),(234,260),(310,249),(310,310),(0,310)]), [0x54e6cb,0x03a9ab])
        }
    }
    // Box and narrow rim highlights.
    gradient(polygon([(193,410),(512,522),(512,871),(200,743)]), [0xffbe45,0xff9620], 53)
    gradient(polygon([(512,522),(831,410),(824,743),(512,871)]), [0xf9901b,0xd75b10], 50)
    fill(polygon([(193,410),(512,522),(512,706),(200,598)]), 0xa63910, 0.17)
    fill(polygon([(512,522),(831,410),(828,603),(512,693)]), 0x8d2b0f, 0.21)
    // Tape with a torn lower edge.
    fill(polygon([(610,496),(699,462),(697,801),(679,794),(661,814),(644,805),(625,826),(610,820)]), 0xffbf53, 0.82)
    let left = polygon([(193,407),(512,517),(411,674),(85,545)])
    let right = polygon([(512,517),(831,407),(939,545),(613,674)])
    gradient(left, [0xffe292,0xffbd45], 58)
    gradient(right, [0xffd268,0xff9d1f], 72)
    fill(polygon([(193,407),(512,517),(507,526),(187,415)]), 0xffedaf)
    fill(polygon([(512,517),(831,407),(837,415),(517,526)]), 0xffe489)
    fill(polygon([(85,545),(411,674),(411,685),(85,555)]), 0xf7971a)
    fill(polygon([(613,674),(939,545),(939,555),(613,685)]), 0xe17a0c)
    // Small handling mark on the left face.
    let transform = NSAffineTransform()
    transform.transformStruct = .init(m11: 1, m12: 0.395, m21: 0, m22: 1, tX: 230, tY: 645)
    transform.concat()
    fill(rect(0, 0, 101, 68, 9), 0xffe59b)
    for x: CGFloat in [22, 56] {
        fill(polygon([(x,29),(x+12,12),(x+24,29),(x+16,29),(x+16,49),(x+8,49),(x+8,29)]), 0xbf6017)
    }
    fill(rect(20, 52, 62, 5, 2), 0xbf6017)
}

func render(icon: Bool, pixels: Int, path: String) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = context
    let cg = context.cgContext
    cg.translateBy(x: 0, y: CGFloat(pixels))
    let scale = CGFloat(pixels) / 1024
    cg.scaleBy(x: scale, y: -scale)
    if icon {
        let plate = rect(100, 100, 824, 824, 185)
        saved {
            shadow(0x101938, 0.32, 22, 14)
            fill(plate, 0x2656cb)
        }
        gradient(plate, [0x73c6ff,0x3e85fb,0x334bdb], 70)
        color(0xffffff, 0.3).setStroke()
        plate.lineWidth = 5
        plate.stroke()
        cg.translateBy(x: 77, y: 100)
        cg.scaleBy(x: 0.85, y: 0.85)
    }
    saved { parcel(icon: icon) }
    context.flushGraphics()
    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

try render(icon: false, pixels: 512, path: "build/Parcel.png")
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let suffix = scale == 1 ? "" : "@2x"
        try render(icon: true, pixels: size * scale,
                   path: "build/App.iconset/icon_\(size)x\(size)\(suffix).png")
    }
}
