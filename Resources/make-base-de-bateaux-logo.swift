import AppKit
import CoreGraphics

// À lancer depuis la racine : swift Resources/make-base-de-bateaux-logo.swift
// Régénère les assets Le Port et Resources/LePort.icns ; les SVG sont dans Resources/Logo.
// Le nom du script est conservé pour ne pas casser les commandes existantes.

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
let logoDirectory = root.appendingPathComponent("Resources/Logo")
let iconsetDirectory = root.appendingPathComponent(".build/LePort.iconset")
let fileManager = FileManager.default
try fileManager.createDirectory(at: logoDirectory, withIntermediateDirectories: true)
try fileManager.createDirectory(at: iconsetDirectory, withIntermediateDirectories: true)

func color(_ hex: String, alpha: CGFloat = 1) -> NSColor {
    let value = UInt32(hex, radix: 16)!
    return NSColor(
        calibratedRed: CGFloat((value >> 16) & 0xff) / 255,
        green: CGFloat((value >> 8) & 0xff) / 255,
        blue: CGFloat(value & 0xff) / 255,
        alpha: alpha
    )
}

func pngData(of image: NSImage) -> Data {
    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let png = bitmap.representation(using: .png, properties: [:]) else {
        fatalError("Rendu PNG impossible")
    }
    return png
}

func fill(_ path: NSBezierPath, _ hex: String, alpha: CGFloat = 1) {
    color(hex, alpha: alpha).setFill()
    path.fill()
}

func stroke(_ path: NSBezierPath, _ hex: String, width: CGFloat, alpha: CGFloat = 1) {
    color(hex, alpha: alpha).setStroke()
    path.lineWidth = width
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.stroke()
}

func oval(_ rect: NSRect) -> NSBezierPath {
    NSBezierPath(ovalIn: rect)
}

func hullPath() -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 704, y: 340))
    path.curve(to: NSPoint(x: 336, y: 300),
               controlPoint1: NSPoint(x: 594, y: 322),
               controlPoint2: NSPoint(x: 444, y: 312))
    path.line(to: NSPoint(x: 336, y: 760))
    path.curve(to: NSPoint(x: 574, y: 580),
               controlPoint1: NSPoint(x: 336, y: 700),
               controlPoint2: NSPoint(x: 464, y: 660))
    path.curve(to: NSPoint(x: 704, y: 340),
               controlPoint1: NSPoint(x: 664, y: 520),
               controlPoint2: NSPoint(x: 714, y: 440))
    path.close()
    return path
}

func axisPath() -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 336, y: 260))
    path.line(to: NSPoint(x: 336, y: 800))
    return path
}

func waterlinePath() -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 230, y: 510))
    path.line(to: NSPoint(x: 794, y: 510))
    return path
}

func hatchPath() -> NSBezierPath {
    let path = NSBezierPath()
    for x in [364.0, 404.0, 444.0, 484.0, 524.0, 564.0] {
        path.move(to: NSPoint(x: x, y: 800))
        path.line(to: NSPoint(x: x - 220, y: 580))
    }
    return path
}

func databaseBodyPath() -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 550, y: 535))
    path.line(to: NSPoint(x: 550, y: 705))
    path.curve(to: NSPoint(x: 680, y: 750),
               controlPoint1: NSPoint(x: 550, y: 730),
               controlPoint2: NSPoint(x: 609, y: 750))
    path.curve(to: NSPoint(x: 810, y: 705),
               controlPoint1: NSPoint(x: 752, y: 750),
               controlPoint2: NSPoint(x: 810, y: 730))
    path.line(to: NSPoint(x: 810, y: 535))
    path.close()
    return path
}

func databaseBodyOutlinePath() -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 550, y: 535))
    path.line(to: NSPoint(x: 550, y: 705))
    path.curve(to: NSPoint(x: 680, y: 750),
               controlPoint1: NSPoint(x: 550, y: 730),
               controlPoint2: NSPoint(x: 609, y: 750))
    path.curve(to: NSPoint(x: 810, y: 705),
               controlPoint1: NSPoint(x: 752, y: 750),
               controlPoint2: NSPoint(x: 810, y: 730))
    path.line(to: NSPoint(x: 810, y: 535))
    return path
}

func databaseBandPath(y: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 550, y: y))
    path.curve(to: NSPoint(x: 680, y: y + 45),
               controlPoint1: NSPoint(x: 550, y: y + 25),
               controlPoint2: NSPoint(x: 609, y: y + 45))
    path.curve(to: NSPoint(x: 810, y: y),
               controlPoint1: NSPoint(x: 752, y: y + 45),
               controlPoint2: NSPoint(x: 810, y: y + 25))
    return path
}

func makeDatabaseIcon() -> NSImage {
    let size = CGFloat(1024)
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    guard let context = NSGraphicsContext.current else { fatalError("Contexte graphique absent") }

    let background = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: size, height: size),
                                  xRadius: 228, yRadius: 228)
    context.saveGraphicsState()
    background.addClip()
    let linear = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [color("0B3945").cgColor, color("0E6E6B").cgColor, color("128C7B").cgColor] as CFArray,
        locations: [0, 0.55, 1]
    )!
    context.cgContext.drawLinearGradient(
        linear,
        start: CGPoint(x: 0, y: size),
        end: CGPoint(x: size, y: 0),
        options: []
    )
    let glow = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [color("55C9B4", alpha: 0.28).cgColor, color("55C9B4", alpha: 0).cgColor] as CFArray,
        locations: [0, 1]
    )!
    let glowCenter = CGPoint(x: size * 0.82, y: size * 0.88)
    context.cgContext.drawRadialGradient(
        glow,
        startCenter: glowCenter,
        startRadius: 0,
        endCenter: glowCenter,
        endRadius: size * 0.88,
        options: []
    )
    context.restoreGraphicsState()

    // Repère avec origine en haut à gauche, identique aux SVG.
    context.saveGraphicsState()
    context.cgContext.translateBy(x: 0, y: size)
    context.cgContext.scaleBy(x: 1, y: -1)

    let grid = NSBezierPath()
    for position in [256.0, 512.0, 768.0] {
        grid.move(to: NSPoint(x: position, y: 32))
        grid.line(to: NSPoint(x: position, y: 992))
        grid.move(to: NSPoint(x: 32, y: position))
        grid.line(to: NSPoint(x: 992, y: position))
    }
    stroke(grid, "FFFFFF", width: 2, alpha: 0.045)

    let viewfinder = NSBezierPath()
    viewfinder.move(to: NSPoint(x: 300, y: 176))
    viewfinder.line(to: NSPoint(x: 236, y: 176))
    viewfinder.curve(to: NSPoint(x: 176, y: 236),
                     controlPoint1: NSPoint(x: 206.7, y: 176),
                     controlPoint2: NSPoint(x: 176, y: 206.7))
    viewfinder.line(to: NSPoint(x: 176, y: 300))
    viewfinder.move(to: NSPoint(x: 724, y: 176))
    viewfinder.line(to: NSPoint(x: 788, y: 176))
    viewfinder.curve(to: NSPoint(x: 848, y: 236),
                     controlPoint1: NSPoint(x: 817.3, y: 176),
                     controlPoint2: NSPoint(x: 848, y: 206.7))
    viewfinder.line(to: NSPoint(x: 848, y: 300))
    viewfinder.move(to: NSPoint(x: 176, y: 724))
    viewfinder.line(to: NSPoint(x: 176, y: 788))
    viewfinder.curve(to: NSPoint(x: 236, y: 848),
                     controlPoint1: NSPoint(x: 176, y: 817.3),
                     controlPoint2: NSPoint(x: 206.7, y: 848))
    viewfinder.line(to: NSPoint(x: 300, y: 848))
    viewfinder.move(to: NSPoint(x: 848, y: 724))
    viewfinder.line(to: NSPoint(x: 848, y: 788))
    viewfinder.curve(to: NSPoint(x: 788, y: 848),
                     controlPoint1: NSPoint(x: 848, y: 817.3),
                     controlPoint2: NSPoint(x: 817.3, y: 848))
    viewfinder.line(to: NSPoint(x: 724, y: 848))
    stroke(viewfinder, "8CE8D5", width: 28)

    stroke(axisPath(), "8CE8D5", width: 20)
    stroke(waterlinePath(), "8CE8D5", width: 20)
    let hull = hullPath()
    fill(hull, "F7FCFA")

    context.saveGraphicsState()
    hull.addClip()
    NSBezierPath(rect: NSRect(x: 304, y: 540, width: 250, height: 260)).addClip()
    stroke(hatchPath(), "0A4B53", width: 14, alpha: 0.65)
    context.restoreGraphicsState()

    context.saveGraphicsState()
    hull.addClip()
    stroke(waterlinePath(), "0A4B53", width: 20)
    context.restoreGraphicsState()

    let axisCore = NSBezierPath()
    axisCore.move(to: NSPoint(x: 336, y: 300))
    axisCore.line(to: NSPoint(x: 336, y: 760))
    stroke(axisCore, "0A4B53", width: 20)
    fill(oval(NSRect(x: 319, y: 743, width: 34, height: 34)), "0A4B53")

    // Cylindre légèrement agrandi, superposé à la demi-coque.
    fill(oval(NSRect(x: 535, y: 734, width: 290, height: 48)), "062F38", alpha: 0.25)
    fill(databaseBodyPath(), "0A4B53")
    stroke(databaseBodyOutlinePath(), "8CE8D5", width: 14)

    let top = oval(NSRect(x: 550, y: 490, width: 260, height: 90))
    fill(top, "0E6E6B")
    stroke(top, "8CE8D5", width: 14)
    stroke(oval(NSRect(x: 594, y: 511, width: 172, height: 48)), "8CE8D5", width: 8, alpha: 0.55)
    stroke(databaseBandPath(y: 600), "8CE8D5", width: 12, alpha: 0.8)
    stroke(databaseBandPath(y: 660), "8CE8D5", width: 12, alpha: 0.8)

    context.restoreGraphicsState()

    let border = NSBezierPath(roundedRect: NSRect(x: 2, y: 2, width: 1020, height: 1020),
                              xRadius: 226, yRadius: 226)
    stroke(border, "FFFFFF", width: 4, alpha: 0.12)

    image.unlockFocus()
    return image
}

func resized(_ source: NSImage, to size: Int) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    source.draw(
        in: NSRect(x: 0, y: 0, width: size, height: size),
        from: .zero,
        operation: .sourceOver,
        fraction: 1,
        respectFlipped: true,
        hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)]
    )
    image.unlockFocus()
    return image
}

func makeDatabaseLogo(icon: NSImage) -> NSImage {
    let width = CGFloat(1240)
    let height = CGFloat(420)
    let image = NSImage(size: NSSize(width: width, height: height))
    image.lockFocus()
    let iconSize = CGFloat(1024 * 0.35)
    icon.draw(
        in: NSRect(x: 28, y: height - 30 - iconSize, width: iconSize, height: iconSize),
        from: .zero,
        operation: .sourceOver,
        fraction: 1,
        respectFlipped: true,
        hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)]
    )

    let titleFont = NSFont(name: "AvenirNext-DemiBold", size: 88)
        ?? NSFont.systemFont(ofSize: 88, weight: .semibold)
    let taglineFont = NSFont(name: "AvenirNext-DemiBold", size: 26)
        ?? NSFont.systemFont(ofSize: 26, weight: .semibold)
    let titleAttributes: [NSAttributedString.Key: Any] = [
        .font: titleFont,
        .foregroundColor: color("123F4A"),
        .kern: -2
    ]
    let taglineAttributes: [NSAttributedString.Key: Any] = [
        .font: taglineFont,
        .foregroundColor: color("0B746D"),
        .kern: 0.5
    ]
    ("Le Port" as NSString).draw(
        at: NSPoint(x: 430, y: height - 210 + titleFont.descender),
        withAttributes: titleAttributes
    )
    ("Base de données" as NSString).draw(
        at: NSPoint(x: 436, y: height - 278 + taglineFont.descender),
        withAttributes: taglineAttributes
    )
    image.unlockFocus()
    return image
}

let icon = makeDatabaseIcon()
let iconPNG = pngData(of: icon)
try iconPNG.write(to: logoDirectory.appendingPathComponent("le-port-icon-1024.png"))
try pngData(of: makeDatabaseLogo(icon: icon)).write(
    to: logoDirectory.appendingPathComponent("le-port-logo.png")
)

let iconSizes = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]
for (name, size) in iconSizes {
    let data = size == 1024 ? iconPNG : pngData(of: resized(icon, to: size))
    try data.write(to: iconsetDirectory.appendingPathComponent(name))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = [
    "-c", "icns",
    iconsetDirectory.path,
    "-o", root.appendingPathComponent("Resources/LePort.icns").path
]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else { fatalError("iconutil a échoué") }

print("Logo Le Port, PNG et icône régénérés dans \(root.path)")
