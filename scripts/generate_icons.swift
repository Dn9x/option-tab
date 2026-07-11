import AppKit
import CoreGraphics
import Foundation

let buildDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath + "/.build"
let iconsetDir = buildDir + "/OptionTab.iconset"

try? FileManager.default.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true, attributes: nil)

func drawAppIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()

    let ctx = NSGraphicsContext.current!.cgContext
    let rect = CGRect(x: 0, y: 0, width: size, height: size)
    let cornerRadius = size * 0.22

    // Rounded background with a subtle gradient-ish solid color.
    let path = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    ctx.addPath(path)
    ctx.clip()

    NSColor.controlAccentColor.setFill()
    ctx.fill(rect)

    // Slightly lighter inner highlight stripe.
    let highlightRect = CGRect(x: 0, y: size * 0.65, width: size, height: size * 0.35)
    NSColor.white.withAlphaComponent(0.12).setFill()
    ctx.fill(highlightRect)

    // Draw the Option symbol centered.
    let fontSize = size * 0.55
    let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.white
    ]
    let text = "⌥" as NSString
    let textSize = text.size(withAttributes: attrs)
    let point = CGPoint(
        x: (size - textSize.width) / 2,
        y: (size - textSize.height) / 2 - size * 0.03
    )
    text.draw(at: point, withAttributes: attrs)

    image.unlockFocus()
    return image
}

func drawStatusBarIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()

    let font = NSFont.systemFont(ofSize: size * 0.85, weight: .medium)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.black
    ]
    let text = "⌥" as NSString
    let textSize = text.size(withAttributes: attrs)
    let point = CGPoint(
        x: (size - textSize.width) / 2,
        y: (size - textSize.height) / 2
    )
    text.draw(at: point, withAttributes: attrs)

    image.unlockFocus()
    image.isTemplate = true
    return image
}

func savePNG(_ image: NSImage, to path: String) {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let data = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to generate PNG for \(path)")
    }
    try! data.write(to: URL(fileURLWithPath: path))
}

let iconSizes: [(pointSize: Int, scale: Int)] = [
    (16, 1), (16, 2),
    (32, 1), (32, 2),
    (128, 1), (128, 2),
    (256, 1), (256, 2),
    (512, 1), (512, 2)
]

for (pointSize, scale) in iconSizes {
    let pixelSize = pointSize * scale
    let image = drawAppIcon(size: CGFloat(pixelSize))
    let filename = "icon_\(pointSize)x\(pointSize)\(scale == 2 ? "@2x" : "").png"
    savePNG(image, to: iconsetDir + "/" + filename)
}

let statusBarIcon = drawStatusBarIcon(size: 18)
savePNG(statusBarIcon, to: buildDir + "/status-bar-icon.png")

print("Generated icons in \(buildDir)")
