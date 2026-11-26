// Ritar appikonen: fotot av torpet i en macOS-formad ruta med en väder-symbol.
// Körs för hand: swift Icon/make-icon.swift Icon/torpet.jpg <ut.png> (fotot ligger inte i repot)
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let photo = NSImage(contentsOfFile: args[1]) else {
    FileHandle.standardError.write("Användning: make-icon.swift <foto> <ut.png>\n".data(using: .utf8)!)
    exit(1)
}

let size: CGFloat = 1024
// Apples mall: innehållet 824×824 centrerat, hörnradie ungefär 185.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let radius: CGFloat = 185

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let shape = NSBezierPath(roundedRect: tile, xRadius: radius, yRadius: radius)

// Skugga under rutan.
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
shadow.shadowBlurRadius = 24
shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.set()
NSColor.black.setFill()
shape.fill()
NSGraphicsContext.restoreGraphicsState()

// Fotot, beskuret till rutan.
NSGraphicsContext.saveGraphicsState()
shape.addClip()
photo.draw(in: tile, from: .zero, operation: .copy, fraction: 1)

// Lite mörkare himmel upptill så att symbolen syns, och mjukt mörkare nedtill.
let top = NSGradient(colors: [NSColor(calibratedRed: 0.05, green: 0.2, blue: 0.55, alpha: 0.45), .clear])!
top.draw(in: CGRect(x: tile.minX, y: tile.midY, width: tile.width, height: tile.height / 2), angle: -90)
let bottom = NSGradient(colors: [NSColor.black.withAlphaComponent(0.25), .clear])!
bottom.draw(in: CGRect(x: tile.minX, y: tile.minY, width: tile.width, height: 160), angle: 90)
NSGraphicsContext.restoreGraphicsState()

// Väder-symbolen uppe till höger på himlen.
let config = NSImage.SymbolConfiguration(pointSize: 220, weight: .regular)
    .applying(.preferringMulticolor())
if let sym = NSImage(systemSymbolName: "cloud.sun.fill", accessibilityDescription: nil)?
    .withSymbolConfiguration(config) {
    let s = sym.size
    let rect = CGRect(x: tile.maxX - s.width - 55, y: tile.maxY - s.height - 45, width: s.width, height: s.height)
    NSGraphicsContext.saveGraphicsState()
    let glow = NSShadow()
    glow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    glow.shadowBlurRadius = 18
    glow.shadowOffset = NSSize(width: 0, height: -6)
    glow.set()
    sym.draw(in: rect)
    NSGraphicsContext.restoreGraphicsState()
}

// Tunn ljus kant.
NSColor.white.withAlphaComponent(0.25).setStroke()
let edge = NSBezierPath(roundedRect: tile.insetBy(dx: 1, dy: 1), xRadius: radius - 1, yRadius: radius - 1)
edge.lineWidth = 2
edge.stroke()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
