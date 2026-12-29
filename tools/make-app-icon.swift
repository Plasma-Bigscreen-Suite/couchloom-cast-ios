// Draws the placeholder app icon: the two strands of the Android app's launcher icon on its dark
// background. Run on a Mac:
//
//   swift tools/make-app-icon.swift App/Assets.xcassets/AppIcon.appiconset/icon.png
import CoreGraphics
import Foundation
import ImageIO

let size = 1024
// No alpha channel: the App Store refuses an icon with one.
let context = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!

func color(_ rgb: UInt32) -> CGColor {
    CGColor(
        srgbRed: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255,
        blue: CGFloat(rgb & 0xFF) / 255,
        alpha: 1)
}

func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

context.setFillColor(color(0x0C1118))
context.fill(CGRect(x: 0, y: 0, width: size, height: size))

// The drawing is 48 by 42 units, y down, centred.
let scale: CGFloat = 15
context.translateBy(x: (CGFloat(size) - 48 * scale) / 2, y: (CGFloat(size) + 42 * scale) / 2)
context.scaleBy(x: scale, y: -scale)
context.setLineWidth(5.7)
context.setLineCap(.round)
context.setLineJoin(.round)

context.setStrokeColor(color(0x8AF0D3))
context.move(to: point(40, 13))
context.addQuadCurve(to: point(31, 7), control: point(37, 7))
context.addCurve(to: point(10, 25), control1: point(20, 7), control2: point(19, 25))
context.addCurve(to: point(3, 18), control1: point(5, 25), control2: point(3, 22))
context.addCurve(to: point(15, 7), control1: point(3, 12), control2: point(8, 7))
context.strokePath()

context.setStrokeColor(color(0xBAB5FF))
context.move(to: point(8, 29))
context.addQuadCurve(to: point(17, 35), control: point(11, 35))
context.addCurve(to: point(38, 17), control1: point(28, 35), control2: point(29, 17))
context.addCurve(to: point(45, 24), control1: point(43, 17), control2: point(45, 20))
context.addCurve(to: point(33, 35), control1: point(45, 30), control2: point(40, 35))
context.strokePath()

let file = URL(fileURLWithPath: CommandLine.arguments[1])
let destination = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(destination, context.makeImage()!, nil)
precondition(CGImageDestinationFinalize(destination))
