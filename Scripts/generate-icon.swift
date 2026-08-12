#!/usr/bin/env swift

import AppKit
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("usage: generate-icon.swift <AppIcon.iconset>\n", stderr)
    exit(2)
}

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

let variants: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1_024)
]

for variant in variants {
    try renderIcon(
        pixels: variant.pixels,
        to: outputDirectory.appendingPathComponent(variant.name)
    )
}

func renderIcon(pixels: Int, to url: URL) throws {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw IconError.renderingFailed
    }

    let size = CGFloat(pixels)
    let bounds = NSRect(x: 0, y: 0, width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.setShouldAntialias(true)
    context.cgContext.setAllowsAntialiasing(true)

    NSColor.clear.setFill()
    bounds.fill()

    let outer = NSBezierPath(
        roundedRect: bounds.insetBy(dx: size * 0.045, dy: size * 0.045),
        xRadius: size * 0.235,
        yRadius: size * 0.235
    )
    outer.addClip()
    NSGradient(colors: [
        NSColor(srgbRed: 0.035, green: 0.075, blue: 0.165, alpha: 1),
        NSColor(srgbRed: 0.155, green: 0.345, blue: 0.925, alpha: 1),
        NSColor(srgbRed: 0.440, green: 0.245, blue: 0.900, alpha: 1)
    ])?.draw(in: bounds, angle: -42)

    NSGradient(colors: [
        NSColor.white.withAlphaComponent(0.23),
        NSColor.white.withAlphaComponent(0)
    ])?.draw(
        in: NSBezierPath(ovalIn: NSRect(x: -size * 0.18, y: size * 0.45, width: size * 0.92, height: size * 0.78)),
        relativeCenterPosition: .zero
    )

    let panelRect = bounds.insetBy(dx: size * 0.155, dy: size * 0.185)
    let panel = NSBezierPath(
        roundedRect: panelRect,
        xRadius: size * 0.105,
        yRadius: size * 0.105
    )
    NSColor.white.withAlphaComponent(0.105).setFill()
    panel.fill()
    NSColor.white.withAlphaComponent(0.19).setStroke()
    panel.lineWidth = max(1, size * 0.012)
    panel.stroke()

    let grid = NSBezierPath()
    grid.lineWidth = max(0.5, size * 0.006)
    for index in 1...3 {
        let fraction = CGFloat(index) / 4
        grid.move(to: NSPoint(x: panelRect.minX, y: panelRect.minY + panelRect.height * fraction))
        grid.line(to: NSPoint(x: panelRect.maxX, y: panelRect.minY + panelRect.height * fraction))
        grid.move(to: NSPoint(x: panelRect.minX + panelRect.width * fraction, y: panelRect.minY))
        grid.line(to: NSPoint(x: panelRect.minX + panelRect.width * fraction, y: panelRect.maxY))
    }
    NSColor.white.withAlphaComponent(0.075).setStroke()
    grid.stroke()

    let points: [(CGFloat, CGFloat)] = [
        (0.205, 0.515),
        (0.315, 0.515),
        (0.375, 0.405),
        (0.445, 0.675),
        (0.515, 0.315),
        (0.590, 0.610),
        (0.655, 0.475),
        (0.795, 0.475)
    ]
    let waveform = NSBezierPath()
    waveform.lineCapStyle = .round
    waveform.lineJoinStyle = .round
    for (index, point) in points.enumerated() {
        let location = NSPoint(x: size * point.0, y: size * point.1)
        index == 0 ? waveform.move(to: location) : waveform.line(to: location)
    }

    waveform.lineWidth = max(2, size * 0.078)
    NSColor(srgbRed: 0.220, green: 0.720, blue: 1, alpha: 0.24).setStroke()
    waveform.stroke()
    waveform.lineWidth = max(1.5, size * 0.038)
    NSColor.white.withAlphaComponent(0.96).setStroke()
    waveform.stroke()

    for point in [points.first!, points.last!] {
        let diameter = max(2.5, size * 0.047)
        let rect = NSRect(
            x: size * point.0 - diameter / 2,
            y: size * point.1 - diameter / 2,
            width: diameter,
            height: diameter
        )
        NSColor.white.setFill()
        NSBezierPath(ovalIn: rect).fill()
    }

    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()

    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        throw IconError.renderingFailed
    }
    try data.write(to: url, options: .atomic)
}

enum IconError: Error {
    case renderingFailed
}
