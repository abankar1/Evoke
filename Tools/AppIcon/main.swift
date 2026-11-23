// Draws the app icon: a white bell on warm orange, inside the arc of a timer. It's drawn by hand because SF Symbols
// can't be used in app icons. Usage: swift Tools/AppIcon/main.swift <output.png>
import AppKit
import CoreGraphics

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!

// Top-left origin, like the numbers below read.
context.translateBy(x: 0, y: CGFloat(size))
context.scaleBy(x: 1, y: -1)

let colors = [
    CGColor(srgbRed: 1.00, green: 0.62, blue: 0.20, alpha: 1),
    CGColor(srgbRed: 0.90, green: 0.27, blue: 0.16, alpha: 1),
] as CFArray
let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])!
context.drawLinearGradient(
    gradient, start: CGPoint(x: 200, y: 0), end: CGPoint(x: 824, y: 1024),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
let center = CGPoint(x: 512, y: 520)

// A timer's arc around the bell, open at the top right.
context.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.42))
context.setLineWidth(44)
context.setLineCap(.round)
context.addArc(center: center, radius: 392, startAngle: -.pi * 0.28, endAngle: -.pi * 0.62, clockwise: false)
context.strokePath()

// The hand of the timer, in the gap.
context.setStrokeColor(white)
context.setLineWidth(44)
let tip = CGPoint(x: center.x + 392 * cos(-.pi * 0.45), y: center.y + 392 * sin(-.pi * 0.45))
context.move(to: CGPoint(x: tip.x - 52, y: tip.y - 14))
context.addLine(to: CGPoint(x: tip.x + 52, y: tip.y + 14))
context.strokePath()

// The bell, at 82% about its own centre so it sits clear of the ring.
context.saveGState()
context.translateBy(x: 512, y: 506)
context.scaleBy(x: 0.82, y: 0.82)
context.translateBy(x: -512, y: -506)
context.setFillColor(white)
let bell = CGMutablePath()
bell.move(to: CGPoint(x: 512, y: 232))
bell.addCurve(to: CGPoint(x: 686, y: 432), control1: CGPoint(x: 616, y: 232), control2: CGPoint(x: 686, y: 318))
bell.addCurve(to: CGPoint(x: 768, y: 664), control1: CGPoint(x: 686, y: 556), control2: CGPoint(x: 722, y: 612))
bell.addCurve(to: CGPoint(x: 736, y: 716), control1: CGPoint(x: 792, y: 690), control2: CGPoint(x: 772, y: 716))
bell.addLine(to: CGPoint(x: 288, y: 716))
bell.addCurve(to: CGPoint(x: 256, y: 664), control1: CGPoint(x: 252, y: 716), control2: CGPoint(x: 232, y: 690))
bell.addCurve(to: CGPoint(x: 338, y: 432), control1: CGPoint(x: 302, y: 612), control2: CGPoint(x: 338, y: 556))
bell.addCurve(to: CGPoint(x: 512, y: 232), control1: CGPoint(x: 338, y: 318), control2: CGPoint(x: 408, y: 232))
bell.closeSubpath()
context.addPath(bell)
context.fillPath()

// The knob on top and the clapper below.
context.fillEllipse(in: CGRect(x: 476, y: 196, width: 72, height: 72))
context.addArc(center: CGPoint(x: 512, y: 746), radius: 70, startAngle: 0, endAngle: .pi, clockwise: false)
context.closePath()
context.fillPath()
context.restoreGState()

let image = context.makeImage()!
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
try data.write(to: output)
