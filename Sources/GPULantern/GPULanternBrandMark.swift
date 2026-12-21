import AppKit
import CoreGraphics
import SwiftUI

/// Deterministic black-and-white geometric brand mark for GPU Lantern.
///
/// Built in a normalized 16 × 16 pt bottom-left coordinate space in a crisp,
/// macOS SF-Symbol–proportioned 3-tier rounded GPU chassis silhouette:
/// - Rounded outer GPU rack outline (`stroke 1.35 pt`)
/// - Two crisp horizontal bay dividers (`stroke 1.15 pt`) forming 3 GPU tiers
/// - Stepped horizontal load bars on the left (high / mid / low utilization)
/// - Lantern indicator dots on the right (two active solid dots + one idle ring)
///
/// `scripts/GenerateAppIcon.swift` shares these exact coordinates so `AppIcon.icns`,
/// the floating panel header glyph, and the 16 pt menu bar template icon share
/// one unified geometry.
public enum GPULanternBrandMark {
    public struct Spec {
        static let grid: CGFloat = 16.0
        static let frame = CGRect(x: 1.20, y: 2.25, width: 13.60, height: 11.50)
        static let cornerRadius: CGFloat = 2.35
        static let outerStrokeWidth: CGFloat = 1.35
        static let dividerStrokeWidth: CGFloat = 1.15
        static let dividerYs: [CGFloat] = [6.08, 9.92]

        struct Bay {
            let centerY: CGFloat
            let barWidth: CGFloat
            let activeDot: Bool
        }

        static let barOriginX: CGFloat = 3.10
        static let barHeight: CGFloat = 1.12
        static let dotCenterX: CGFloat = 12.10
        static let activeDotRadius: CGFloat = 0.86
        static let idleDotRadius: CGFloat = 0.74
        static let idleDotStrokeWidth: CGFloat = 0.88

        static let bays: [Bay] = [
            Bay(centerY: 11.83, barWidth: 5.20, activeDot: true),
            Bay(centerY: 8.00,  barWidth: 3.55, activeDot: true),
            Bay(centerY: 4.17,  barWidth: 1.95, activeDot: false),
        ]
    }

    public static func draw(in context: CGContext, rect: CGRect, color: CGColor, flipped: Bool = false) {
        let size = min(rect.width, rect.height)
        let origin = CGPoint(x: rect.midX - size / 2, y: rect.midY - size / 2)
        let u = size / Spec.grid

        func mapRect(_ r: CGRect) -> CGRect {
            if flipped {
                return CGRect(
                    x: origin.x + r.minX * u,
                    y: origin.y + (Spec.grid - r.maxY) * u,
                    width: r.width * u,
                    height: r.height * u
                )
            }
            return CGRect(
                x: origin.x + r.minX * u,
                y: origin.y + r.minY * u,
                width: r.width * u,
                height: r.height * u
            )
        }

        func mapPoint(_ p: CGPoint) -> CGPoint {
            CGPoint(
                x: origin.x + p.x * u,
                y: origin.y + (flipped ? Spec.grid - p.y : p.y) * u
            )
        }

        context.saveGState()
        context.setShouldAntialias(true)
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        // 1. Rounded outer GPU chassis outline
        context.setLineWidth(Spec.outerStrokeWidth * u)
        let outerRect = mapRect(Spec.frame)
        let r = Spec.cornerRadius * u
        context.addPath(CGPath(roundedRect: outerRect, cornerWidth: r, cornerHeight: r, transform: nil))
        context.strokePath()

        // 2. Two crisp horizontal bay dividers (3 GPU tiers)
        context.setLineWidth(Spec.dividerStrokeWidth * u)
        for y in Spec.dividerYs {
            context.move(to: mapPoint(CGPoint(x: Spec.frame.minX + 0.3, y: y)))
            context.addLine(to: mapPoint(CGPoint(x: Spec.frame.maxX - 0.3, y: y)))
        }
        context.strokePath()

        // 3. Stepped left load bars + right active/idle lantern indicator dots
        for bay in Spec.bays {
            let bar = CGRect(
                x: Spec.barOriginX,
                y: bay.centerY - Spec.barHeight / 2,
                width: bay.barWidth,
                height: Spec.barHeight
            )
            let mappedBar = mapRect(bar)
            let capR = mappedBar.height / 2
            context.addPath(CGPath(roundedRect: mappedBar, cornerWidth: capR, cornerHeight: capR, transform: nil))
            context.fillPath()

            let dotCenter = mapPoint(CGPoint(x: Spec.dotCenterX, y: bay.centerY))
            if bay.activeDot {
                let dr = Spec.activeDotRadius * u
                context.fillEllipse(in: CGRect(x: dotCenter.x - dr, y: dotCenter.y - dr, width: dr * 2, height: dr * 2))
            } else {
                let dr = Spec.idleDotRadius * u
                context.setLineWidth(Spec.idleDotStrokeWidth * u)
                context.strokeEllipse(in: CGRect(x: dotCenter.x - dr, y: dotCenter.y - dr, width: dr * 2, height: dr * 2))
            }
        }

        context.restoreGState()
    }

    /// Filled vector `CGPath` (stroked outlines expanded to filled geometry) so
    /// SwiftUI `Shape.fill(.primary)` and geometry tests share exact coordinates.
    public static func path(in rect: CGRect, flipped: Bool = false) -> CGPath {
        let size = min(rect.width, rect.height)
        let origin = CGPoint(x: rect.midX - size / 2, y: rect.midY - size / 2)
        let u = size / Spec.grid

        func mapRect(_ r: CGRect) -> CGRect {
            if flipped {
                return CGRect(
                    x: origin.x + r.minX * u,
                    y: origin.y + (Spec.grid - r.maxY) * u,
                    width: r.width * u,
                    height: r.height * u
                )
            }
            return CGRect(
                x: origin.x + r.minX * u,
                y: origin.y + r.minY * u,
                width: r.width * u,
                height: r.height * u
            )
        }

        func mapPoint(_ p: CGPoint) -> CGPoint {
            CGPoint(
                x: origin.x + p.x * u,
                y: origin.y + (flipped ? Spec.grid - p.y : p.y) * u
            )
        }

        let combined = CGMutablePath()

        let outerRect = mapRect(Spec.frame)
        let r = Spec.cornerRadius * u
        let outerPath = CGPath(roundedRect: outerRect, cornerWidth: r, cornerHeight: r, transform: nil)
        combined.addPath(outerPath.copy(
            strokingWithWidth: Spec.outerStrokeWidth * u,
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 4
        ))

        let dividers = CGMutablePath()
        for y in Spec.dividerYs {
            dividers.move(to: mapPoint(CGPoint(x: Spec.frame.minX + 0.3, y: y)))
            dividers.addLine(to: mapPoint(CGPoint(x: Spec.frame.maxX - 0.3, y: y)))
        }
        combined.addPath(dividers.copy(
            strokingWithWidth: Spec.dividerStrokeWidth * u,
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 4
        ))

        for bay in Spec.bays {
            let bar = CGRect(
                x: Spec.barOriginX,
                y: bay.centerY - Spec.barHeight / 2,
                width: bay.barWidth,
                height: Spec.barHeight
            )
            let mappedBar = mapRect(bar)
            let capR = mappedBar.height / 2
            combined.addPath(CGPath(roundedRect: mappedBar, cornerWidth: capR, cornerHeight: capR, transform: nil))

            let dotCenter = mapPoint(CGPoint(x: Spec.dotCenterX, y: bay.centerY))
            if bay.activeDot {
                let dr = Spec.activeDotRadius * u
                combined.addEllipse(in: CGRect(x: dotCenter.x - dr, y: dotCenter.y - dr, width: dr * 2, height: dr * 2))
            } else {
                let dr = Spec.idleDotRadius * u
                let ring = CGPath(ellipseIn: CGRect(x: dotCenter.x - dr, y: dotCenter.y - dr, width: dr * 2, height: dr * 2), transform: nil)
                combined.addPath(ring.copy(
                    strokingWithWidth: Spec.idleDotStrokeWidth * u,
                    lineCap: .round,
                    lineJoin: .round,
                    miterLimit: 4
                ))
            }
        }

        return combined
    }

    @MainActor
    public static func templateImage(
        size: CGFloat = 16,
        accessibilityDescription: String? = "GPU Lantern"
    ) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: context, rect: rect, color: CGColor(gray: 0, alpha: 1), flipped: false)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }

    @MainActor
    public static func appIconPreviewImage(size: CGFloat = 128) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let scale = min(rect.width, rect.height) / 1024.0
            context.saveGState()
            context.scaleBy(x: scale, y: scale)

            let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
            let cornerRadius: CGFloat = 185
            let tile = CGPath(roundedRect: tileRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
            context.setFillColor(CGColor(gray: 0.06, alpha: 1))
            context.addPath(tile)
            context.fillPath()

            let rim = CGPath(
                roundedRect: tileRect.insetBy(dx: 3, dy: 3),
                cornerWidth: cornerRadius - 3, cornerHeight: cornerRadius - 3, transform: nil
            )
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.12))
            context.setLineWidth(6)
            context.addPath(rim)
            context.strokePath()

            let markSide: CGFloat = 560
            let markRect = CGRect(
                x: (1024 - markSide) / 2,
                y: (1024 - markSide) / 2,
                width: markSide,
                height: markSide
            )
            draw(in: context, rect: markRect, color: CGColor(gray: 0.98, alpha: 1), flipped: false)
            context.restoreGState()
            return true
        }
    }
}

struct GPULanternMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(GPULanternBrandMark.path(in: rect, flipped: true))
    }
}

struct GPULanternBrandGlyph: View {
    var size: CGFloat = 18

    var body: some View {
        GPULanternMarkShape()
            .fill(.primary)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
