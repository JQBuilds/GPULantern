import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Deterministic vector build for GPU Lantern's minimalist black-and-white geometric AppIcon.
// Shares the exact 16x16 bottom-left normalized 3-tier geometry with
// `Sources/GPULantern/GPULanternBrandMark.swift`.
//
// Usage:
//   swift scripts/GenerateAppIcon.swift <output .icns or .iconset path> [--preview-dir <dir>]

guard CommandLine.arguments.count >= 2 else {
    fatalError("Usage: GenerateAppIcon.swift <output .icns or .iconset path> [--preview-dir <dir>]")
}
let targetPath = CommandLine.arguments[1]
let isICNS = targetPath.hasSuffix(".icns")
let outputURL = URL(filePath: targetPath, directoryHint: isICNS ? .notDirectory : .isDirectory)

var previewDir: URL?
if let idx = CommandLine.arguments.firstIndex(of: "--preview-dir"),
   CommandLine.arguments.indices.contains(idx + 1) {
    previewDir = URL(filePath: CommandLine.arguments[idx + 1], directoryHint: .isDirectory)
}

if isICNS {
    try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
} else {
    try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
}
if let previewDir {
    try FileManager.default.createDirectory(at: previewDir, withIntermediateDirectories: true)
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!

// Exact shared 16x16 bottom-left normalized geometry from GPULanternBrandMark.Spec.
let grid: CGFloat = 16.0
let chassisFrame = CGRect(x: 1.20, y: 2.25, width: 13.60, height: 11.50)
let chassisCornerRadius: CGFloat = 2.35
let outerStrokeWidth: CGFloat = 1.35
let dividerStrokeWidth: CGFloat = 1.15
let dividerYs: [CGFloat] = [6.08, 9.92]
let barOriginX: CGFloat = 3.10
let barHeight: CGFloat = 1.12
let dotCenterX: CGFloat = 12.10
let activeDotRadius: CGFloat = 0.86
let idleDotRadius: CGFloat = 0.74
let idleDotStrokeWidth: CGFloat = 0.88
let bays: [(centerY: CGFloat, barWidth: CGFloat, activeDot: Bool)] = [
    (11.83, 5.20, true),
    (8.00,  3.55, true),
    (4.17,  1.95, false),
]

func drawBrandMark(in context: CGContext, rect: CGRect, color: CGColor) {
    let size = min(rect.width, rect.height)
    let origin = CGPoint(x: rect.midX - size / 2, y: rect.midY - size / 2)
    let u = size / grid

    func mapRect(_ r: CGRect) -> CGRect {
        CGRect(
            x: origin.x + r.minX * u,
            y: origin.y + r.minY * u,
            width: r.width * u,
            height: r.height * u
        )
    }

    func mapPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + p.x * u, y: origin.y + p.y * u)
    }

    context.saveGState()
    context.setShouldAntialias(true)
    context.setStrokeColor(color)
    context.setFillColor(color)
    context.setLineCap(.round)
    context.setLineJoin(.round)

    // 1. Rounded outer GPU chassis outline
    context.setLineWidth(outerStrokeWidth * u)
    let outerRect = mapRect(chassisFrame)
    let r = chassisCornerRadius * u
    context.addPath(CGPath(roundedRect: outerRect, cornerWidth: r, cornerHeight: r, transform: nil))
    context.strokePath()

    // 2. Two horizontal bay dividers (3 GPU tiers)
    context.setLineWidth(dividerStrokeWidth * u)
    for y in dividerYs {
        context.move(to: mapPoint(CGPoint(x: chassisFrame.minX + 0.3, y: y)))
        context.addLine(to: mapPoint(CGPoint(x: chassisFrame.maxX - 0.3, y: y)))
    }
    context.strokePath()

    // 3. Stepped left load bars + right active/idle lantern indicator dots
    for bay in bays {
        let bar = CGRect(
            x: barOriginX,
            y: bay.centerY - barHeight / 2,
            width: bay.barWidth,
            height: barHeight
        )
        let mappedBar = mapRect(bar)
        let capR = mappedBar.height / 2
        context.addPath(CGPath(roundedRect: mappedBar, cornerWidth: capR, cornerHeight: capR, transform: nil))
        context.fillPath()

        let dotCenter = mapPoint(CGPoint(x: dotCenterX, y: bay.centerY))
        if bay.activeDot {
            let dr = activeDotRadius * u
            context.fillEllipse(in: CGRect(x: dotCenter.x - dr, y: dotCenter.y - dr, width: dr * 2, height: dr * 2))
        } else {
            let dr = idleDotRadius * u
            context.setLineWidth(idleDotStrokeWidth * u)
            context.strokeEllipse(in: CGRect(x: dotCenter.x - dr, y: dotCenter.y - dr, width: dr * 2, height: dr * 2))
        }
    }

    context.restoreGState()
}

func pngData(for image: CGImage) throws -> Data {
    let mutable = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(mutable as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    return mutable as Data
}

func renderAppIconImage(size: Int) -> CGImage {
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setShouldAntialias(true)
    let scale = CGFloat(size) / 1024
    context.scaleBy(x: scale, y: scale)

    // macOS squircle tile: flat obsidian black with subtle monochrome rim (no gradients).
    let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let cornerRadius: CGFloat = 185
    let tile = CGPath(roundedRect: tileRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    context.setFillColor(CGColor(gray: 0.06, alpha: 1))
    context.addPath(tile)
    context.fillPath()

    if size >= 64 {
        let rim = CGPath(
            roundedRect: tileRect.insetBy(dx: 3, dy: 3),
            cornerWidth: cornerRadius - 3, cornerHeight: cornerRadius - 3, transform: nil
        )
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.12))
        context.setLineWidth(6)
        context.addPath(rim)
        context.strokePath()
    }

    let markSide: CGFloat = 560
    let markRect = CGRect(
        x: (1024 - markSide) / 2,
        y: (1024 - markSide) / 2,
        width: markSide,
        height: markSide
    )
    drawBrandMark(in: context, rect: markRect, color: CGColor(gray: 0.98, alpha: 1))
    return context.makeImage()!
}

func renderMenuBarPreviewSheet(to url: URL) throws {
    let width = 640
    let height = 320
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setShouldAntialias(true)

    context.setFillColor(CGColor(gray: 0.92, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))

    // Left: App icon preview
    let iconRect = CGRect(x: 40, y: 40, width: 240, height: 240)
    context.saveGState()
    context.translateBy(x: iconRect.minX, y: iconRect.minY)
    context.scaleBy(x: iconRect.width / 1024, y: iconRect.height / 1024)
    let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tile = CGPath(roundedRect: tileRect, cornerWidth: 185, cornerHeight: 185, transform: nil)
    context.setFillColor(CGColor(gray: 0.06, alpha: 1))
    context.addPath(tile)
    context.fillPath()
    let markRect = CGRect(x: (1024 - 560) / 2, y: (1024 - 560) / 2, width: 560, height: 560)
    drawBrandMark(in: context, rect: markRect, color: CGColor(gray: 0.98, alpha: 1))
    context.restoreGState()

    // Right-top: Light menu bar strip (16pt@2x = 32px, plus 64px zoomed)
    context.setFillColor(CGColor(gray: 0.98, alpha: 1))
    context.fill(CGRect(x: 320, y: 175, width: 280, height: 105))
    drawBrandMark(in: context, rect: CGRect(x: 356, y: 211, width: 32, height: 32), color: CGColor(gray: 0.06, alpha: 1))
    drawBrandMark(in: context, rect: CGRect(x: 430, y: 195, width: 64, height: 64), color: CGColor(gray: 0.06, alpha: 1))

    // Right-bottom: Dark menu bar strip (16pt@2x = 32px, plus 64px zoomed)
    context.setFillColor(CGColor(gray: 0.11, alpha: 1))
    context.fill(CGRect(x: 320, y: 40, width: 280, height: 105))
    drawBrandMark(in: context, rect: CGRect(x: 356, y: 76, width: 32, height: 32), color: CGColor(gray: 0.97, alpha: 1))
    drawBrandMark(in: context, rect: CGRect(x: 430, y: 60, width: 64, height: 64), color: CGColor(gray: 0.97, alpha: 1))

    try pngData(for: context.makeImage()!).write(to: url, options: .atomic)
}

func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    var big = value.bigEndian
    withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
}

if isICNS {
    let icnsEntries: [(fourCC: String, size: Int)] = [
        ("icp4", 16),
        ("ic11", 32),
        ("icp5", 32),
        ("ic12", 64),
        ("ic07", 128),
        ("ic13", 256),
        ("ic08", 256),
        ("ic14", 512),
        ("ic09", 512),
        ("ic10", 1024),
    ]
    var body = Data()
    for entry in icnsEntries {
        let png = try pngData(for: renderAppIconImage(size: entry.size))
        body.append(contentsOf: entry.fourCC.utf8)
        appendUInt32BE(UInt32(8 + png.count), to: &body)
        body.append(png)
    }
    var icns = Data("icns".utf8)
    appendUInt32BE(UInt32(8 + body.count), to: &icns)
    icns.append(body)
    try icns.write(to: outputURL, options: .atomic)
} else {
    for side in [16, 32, 128, 256, 512] {
        try pngData(for: renderAppIconImage(size: side))
            .write(to: outputURL.appending(path: "icon_\(side)x\(side).png"), options: .atomic)
        try pngData(for: renderAppIconImage(size: side * 2))
            .write(to: outputURL.appending(path: "icon_\(side)x\(side)@2x.png"), options: .atomic)
    }
}

if let previewDir {
    try pngData(for: renderAppIconImage(size: 1024))
        .write(to: previewDir.appending(path: "GPULantern-icon-1024.png"), options: .atomic)
    try renderMenuBarPreviewSheet(to: previewDir.appending(path: "GPULantern-brand-sheet.png"))
}
