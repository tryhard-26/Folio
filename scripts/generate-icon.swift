#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("usage: generate-icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let fm = FileManager.default
let tempDir = fm.temporaryDirectory.appendingPathComponent("folio-icon-\(UUID().uuidString)")
let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset")
try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

func renderIcon(size: Int) -> NSImage {
    let s = CGFloat(size)
    let image = NSImage(size: NSSize(width: s, height: s))
    image.lockFocus()

    guard let ctx = NSGraphicsContext.current?.cgContext else {
        image.unlockFocus()
        return image
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS icon safe inset & squircle-like rounded rect
    let inset = s * 0.085
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let basePath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Solid calm charcoal background
    ctx.addPath(basePath)
    ctx.setFillColor(NSColor(srgbRed: 0.12, green: 0.13, blue: 0.15, alpha: 1.0).cgColor)
    ctx.fillPath()

    // Subtle 1px-scaled inner hairline border
    ctx.addPath(basePath)
    ctx.setStrokeColor(NSColor(white: 1.0, alpha: 0.10).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.strokePath()

    // Back folio sheet (recessed neutral slate)
    let backRect = CGRect(
        x: rect.minX + rect.width * 0.23,
        y: rect.minY + rect.height * 0.26,
        width: rect.width * 0.56,
        height: rect.height * 0.54
    )
    let backPath = CGPath(
        roundedRect: backRect,
        cornerWidth: rect.width * 0.055,
        cornerHeight: rect.width * 0.055,
        transform: nil
    )
    ctx.addPath(backPath)
    ctx.setFillColor(NSColor(srgbRed: 0.24, green: 0.26, blue: 0.30, alpha: 1.0).cgColor)
    ctx.fillPath()

    // Front folio frame (crisp off-white)
    let frontRect = CGRect(
        x: rect.minX + rect.width * 0.19,
        y: rect.minY + rect.height * 0.19,
        width: rect.width * 0.56,
        height: rect.height * 0.54
    )
    let frontPath = CGPath(
        roundedRect: frontRect,
        cornerWidth: rect.width * 0.055,
        cornerHeight: rect.width * 0.055,
        transform: nil
    )
    ctx.addPath(frontPath)
    ctx.setFillColor(NSColor(srgbRed: 0.94, green: 0.95, blue: 0.96, alpha: 1.0).cgColor)
    ctx.fillPath()

    // Inner aperture cut-out (single deliberate accent: calm slate-blue)
    let pad = frontRect.width * 0.14
    let innerRect = CGRect(
        x: frontRect.minX + pad,
        y: frontRect.minY + pad * 1.35,
        width: frontRect.width - pad * 2,
        height: frontRect.height - pad * 2.35
    )
    let innerPath = CGPath(
        roundedRect: innerRect,
        cornerWidth: rect.width * 0.025,
        cornerHeight: rect.width * 0.025,
        transform: nil
    )
    ctx.addPath(innerPath)
    ctx.setFillColor(NSColor(srgbRed: 0.18, green: 0.37, blue: 0.68, alpha: 1.0).cgColor)
    ctx.fillPath()

    image.unlockFocus()
    return image
}

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (filename, px) in sizes {
    let img = renderIcon(size: px)
    guard let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        fputs("failed to render \(filename)\n", stderr)
        exit(1)
    }
    try png.write(to: iconsetDir.appendingPathComponent(filename))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outputPath]
try proc.run()
proc.waitUntilExit()

try? fm.removeItem(at: tempDir)
exit(proc.terminationStatus)
