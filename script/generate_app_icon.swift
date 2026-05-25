#!/usr/bin/env swift

import AppKit
import Foundation

let fileManager = FileManager.default
let root = URL(fileURLWithPath: fileManager.currentDirectoryPath)
let resources = root.appendingPathComponent("Sources/SlaveAgent/Resources", isDirectory: true)
let iconset = resources.appendingPathComponent("AppIcon.iconset", isDirectory: true)
let marketingAssets = root.appendingPathComponent("marketing/assets", isDirectory: true)
let siteAssets = root.appendingPathComponent("marketing/site/assets", isDirectory: true)

try fileManager.createDirectory(at: iconset, withIntermediateDirectories: true)
try fileManager.createDirectory(at: marketingAssets, withIntermediateDirectories: true)
try fileManager.createDirectory(at: siteAssets, withIntermediateDirectories: true)

struct IconVariant {
    let filename: String
    let pixels: Int
}

let variants = [
    IconVariant(filename: "icon_16x16.png", pixels: 16),
    IconVariant(filename: "icon_16x16@2x.png", pixels: 32),
    IconVariant(filename: "icon_32x32.png", pixels: 32),
    IconVariant(filename: "icon_32x32@2x.png", pixels: 64),
    IconVariant(filename: "icon_128x128.png", pixels: 128),
    IconVariant(filename: "icon_128x128@2x.png", pixels: 256),
    IconVariant(filename: "icon_256x256.png", pixels: 256),
    IconVariant(filename: "icon_256x256@2x.png", pixels: 512),
    IconVariant(filename: "icon_512x512.png", pixels: 512),
    IconVariant(filename: "icon_512x512@2x.png", pixels: 1024)
]

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(calibratedRed: red / 255, green: green / 255, blue: blue / 255, alpha: alpha)
}

func roundedPath(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: height), xRadius: radius, yRadius: radius)
}

func fillRoundedBar(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, radius: CGFloat, color: NSColor) {
    color.setFill()
    roundedPath(x: x, y: y, width: width, height: height, radius: radius).fill()
}

func drawIcon(size: Int) -> NSImage {
    let side = CGFloat(size)
    let image = NSImage(size: NSSize(width: side, height: side))
    image.lockFocus()
    defer { image.unlockFocus() }

    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: side, height: side).fill()

    let corner = side * 0.215
    let background = roundedPath(x: side * 0.04, y: side * 0.04, width: side * 0.92, height: side * 0.92, radius: corner)
    background.addClip()

    NSGradient(
        colors: [
            color(14, 24, 39),
            color(19, 70, 82),
            color(25, 111, 91)
        ]
    )?.draw(in: background, angle: -32)

    color(255, 255, 255, 0.13).setStroke()
    background.lineWidth = max(1, side * 0.012)
    background.stroke()

    fillRoundedBar(
        x: side * 0.15,
        y: side * 0.19,
        width: side * 0.14,
        height: side * 0.62,
        radius: side * 0.07,
        color: color(61, 220, 166)
    )

    fillRoundedBar(
        x: side * 0.34,
        y: side * 0.22,
        width: side * 0.46,
        height: side * 0.08,
        radius: side * 0.04,
        color: color(190, 255, 226, 0.88)
    )

    fillRoundedBar(
        x: side * 0.44,
        y: side * 0.34,
        width: side * 0.36,
        height: side * 0.07,
        radius: side * 0.035,
        color: color(123, 211, 255, 0.78)
    )

    let font = NSFont(name: "PingFangSC-Semibold", size: side * 0.46)
        ?? NSFont.systemFont(ofSize: side * 0.46, weight: .heavy)
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color(248, 252, 255),
        .paragraphStyle: paragraph
    ]
    let text = "牛" as NSString
    let textSize = text.size(withAttributes: attributes)
    let textRect = NSRect(
        x: side * 0.08,
        y: side * 0.45 - textSize.height * 0.5,
        width: side * 0.84,
        height: textSize.height * 1.16
    )
    text.draw(in: textRect, withAttributes: attributes)

    return image
}

func writePNG(_ image: NSImage, to url: URL) throws {
    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let data = bitmap.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGeneration", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not render \(url.lastPathComponent)"])
    }
    try data.write(to: url)
}

for variant in variants {
    try writePNG(drawIcon(size: variant.pixels), to: iconset.appendingPathComponent(variant.filename))
}

let brandIcon = iconset.appendingPathComponent("icon_256x256@2x.png")
try fileManager.copyItemReplacingExisting(at: brandIcon, to: marketingAssets.appendingPathComponent("brand-icon.png"))
try fileManager.copyItemReplacingExisting(at: brandIcon, to: siteAssets.appendingPathComponent("brand-icon.png"))

let icnsPath = resources.appendingPathComponent("AppIcon.icns")
try? fileManager.removeItem(at: icnsPath)
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", "-o", icnsPath.path, iconset.path]
try process.run()
process.waitUntilExit()

if process.terminationStatus != 0 {
    throw NSError(domain: "IconGeneration", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "iconutil failed"])
}

print("Generated \(icnsPath.path)")

private extension FileManager {
    func copyItemReplacingExisting(at source: URL, to destination: URL) throws {
        if fileExists(atPath: destination.path) {
            try removeItem(at: destination)
        }
        try copyItem(at: source, to: destination)
    }
}
