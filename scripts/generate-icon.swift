#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Renders a crisp, simplified 1024x1024 macOS squircle sunburst icon for DiskAtlas.
// Features 2 chunky rings, max 2 splits per section, true rounded annular corners, and borderless uniform gaps.
let outputPNG = CommandLine.arguments.dropFirst().first ?? "AppIcon1024.png"
let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}

let s = CGFloat(size)
let pad = s * 0.085
let rect = CGRect(x: pad, y: pad, width: s - 2 * pad, height: s - 2 * pad)
let cornerRadius = rect.width * 0.225
let bgPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()

// Dark studio slate gradient background
let bgColors = [
    CGColor(red: 0.175, green: 0.190, blue: 0.228, alpha: 1.0),
    CGColor(red: 0.095, green: 0.103, blue: 0.128, alpha: 1.0),
] as CFArray
let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0])!
ctx.drawLinearGradient(
    gradient,
    start: CGPoint(x: s / 2, y: s - pad),
    end: CGPoint(x: s / 2, y: pad),
    options: []
)

func hsvColor(h: CGFloat, sat: CGFloat, val: CGFloat, alpha: CGFloat = 1.0) -> CGColor {
    NSColor(hue: h, saturation: sat, brightness: val, alpha: alpha).cgColor
}

let center = CGPoint(x: s * 0.5, y: s * 0.5)

/// Exact C1-continuous rounded annular sector with parallel gap channels (no borders).
func roundedSectorPath(
    r0: CGFloat,
    r1: CGFloat,
    a0Deg: CGFloat,
    a1Deg: CGFloat,
    halfGap: CGFloat,
    cornerRadius crIn: CGFloat
) -> CGPath {
    let a0 = a0Deg * .pi / 180.0
    let a1 = a1Deg * .pi / 180.0
    let maxCrRadial = (r1 - r0) * 0.45
    let cr = min(crIn, maxCrRadial)

    let rOuterCenter = r1 - cr
    let rInnerCenter = r0 + cr

    let dOut = asin(min(0.99, (halfGap + cr) / rOuterCenter))
    let dIn = asin(min(0.99, (halfGap + cr) / rInnerCenter))

    let thetaOS = a0 + dOut
    let thetaOE = a1 - dOut
    let thetaIE = a1 - dIn
    let thetaIS = a0 + dIn

    func pt(_ r: CGFloat, _ ang: CGFloat) -> CGPoint {
        CGPoint(x: center.x + r * cos(ang), y: center.y + r * sin(ang))
    }

    let cOS = pt(rOuterCenter, thetaOS)
    let cOE = pt(rOuterCenter, thetaOE)
    let cIE = pt(rInnerCenter, thetaIE)
    let cIS = pt(rInnerCenter, thetaIS)

    let p = CGMutablePath()
    // 1. Outer-start fillet (tangent to start channel edge -> tangent to outer arc)
    p.addArc(center: cOS, radius: cr, startAngle: a0 - .pi / 2, endAngle: thetaOS, clockwise: false)
    // 2. Outer arc
    if thetaOE > thetaOS {
        p.addArc(center: center, radius: r1, startAngle: thetaOS, endAngle: thetaOE, clockwise: false)
    }
    // 3. Outer-end fillet (tangent to outer arc -> tangent to end channel edge)
    p.addArc(center: cOE, radius: cr, startAngle: thetaOE, endAngle: a1 + .pi / 2, clockwise: false)
    // 4. Inner-end fillet (tangent to end channel edge -> tangent to inner arc)
    p.addArc(center: cIE, radius: cr, startAngle: a1 + .pi / 2, endAngle: thetaIE + .pi, clockwise: false)
    // 5. Inner arc (reverse)
    if thetaIE > thetaIS {
        p.addArc(center: center, radius: r0, startAngle: thetaIE, endAngle: thetaIS, clockwise: true)
    }
    // 6. Inner-start fillet (tangent to inner arc -> tangent to start channel edge)
    p.addArc(center: cIS, radius: cr, startAngle: thetaIS + .pi, endAngle: a0 - .pi / 2, clockwise: false)
    p.closeSubpath()
    return p
}

func drawRoundedSector(r0: CGFloat, r1: CGFloat, a0Deg: CGFloat, a1Deg: CGFloat, color: CGColor) {
    let path = roundedSectorPath(r0: r0, r1: r1, a0Deg: a0Deg, a1Deg: a1Deg, halfGap: 10, cornerRadius: 24)
    ctx.addPath(path)
    ctx.setFillColor(color)
    ctx.fillPath()
}

// Two chunky, borderless rings separated by a crisp 20px radial channel
let r0: CGFloat = 104
let r1: CGFloat = 224
let r2: CGFloat = 244
let r3: CGFloat = 364

// Inner ring: 3 large, bold sections with a signature open notch at bottom-right
drawRoundedSector(r0: r0, r1: r1, a0Deg: 105, a1Deg: 295, color: hsvColor(h: 0.37, sat: 0.78, val: 0.94))
drawRoundedSector(r0: r0, r1: r1, a0Deg: 35, a1Deg: 105, color: hsvColor(h: 0.75, sat: 0.74, val: 0.96))
drawRoundedSector(r0: r0, r1: r1, a0Deg: -28, a1Deg: 35, color: hsvColor(h: 0.91, sat: 0.74, val: 0.98))

// Outer ring: MAX 2 bold splits per inner section, aligned cleanly to parent radial channels
drawRoundedSector(r0: r2, r1: r3, a0Deg: 105, a1Deg: 196, color: hsvColor(h: 0.54, sat: 0.66, val: 0.98))
drawRoundedSector(r0: r2, r1: r3, a0Deg: 196, a1Deg: 282, color: hsvColor(h: 0.11, sat: 0.68, val: 0.99))

drawRoundedSector(r0: r2, r1: r3, a0Deg: 35, a1Deg: 69, color: hsvColor(h: 0.80, sat: 0.58, val: 1.0))
drawRoundedSector(r0: r2, r1: r3, a0Deg: 69, a1Deg: 98, color: hsvColor(h: 0.70, sat: 0.58, val: 1.0))

drawRoundedSector(r0: r2, r1: r3, a0Deg: -28, a1Deg: 22, color: hsvColor(h: 0.94, sat: 0.58, val: 1.0))

// Subtle glossy rim around macOS squircle
ctx.restoreGState()
ctx.addPath(bgPath)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
ctx.setLineWidth(4)
ctx.strokePath()

guard let cgImg = ctx.makeImage() else { exit(1) }
let rep = NSBitmapImageRep(cgImage: cgImg)
guard let pngData = rep.representation(using: .png, properties: [:]) else { exit(1) }
try pngData.write(to: URL(fileURLWithPath: outputPNG))
