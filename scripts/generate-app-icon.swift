#!/usr/bin/env swift
// Generates the Icon Composer layers in assets/AppIcon.icon/Assets from the
// design in assets/Nudge-Black-Sapphire.svg. Run from the repo root:
//   swift scripts/generate-app-icon.swift
// The SVG's rounded square (x=4…124 in a 128 viewBox) maps edge to edge onto the
// 1024 px canvas: macOS applies its own icon mask, so the layers are full-bleed.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let canvas = 1024
let scale = CGFloat(canvas) / 120
try! FileManager.default.createDirectory(atPath: "assets/AppIcon.icon/Assets", withIntermediateDirectories: true)
func px(_ v: CGFloat) -> CGFloat { (v - 4) * scale }
func rgb(_ hex: UInt32) -> CGColor {
  CGColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
          blue: CGFloat(hex & 0xff) / 255, alpha: 1)
}

func render(_ name: String, _ draw: (CGContext) -> Void) {
  let ctx = CGContext(data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  // SVG space: y down.
  ctx.translateBy(x: 0, y: CGFloat(canvas))
  ctx.scaleBy(x: 1, y: -1)
  draw(ctx)
  let url = URL(fileURLWithPath: "assets/AppIcon.icon/Assets/\(name)") as CFURL
  let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
  guard CGImageDestinationFinalize(dest) else { fatalError("cannot write \(name)") }
  print("wrote \(name)")
}

// Sapphire gradient, top-left → bottom-right: #354d78 → #192b4d → #0a1225.
render("background.png") { ctx in
  let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                            colors: [rgb(0x354d78), rgb(0x192b4d), rgb(0x0a1225)] as CFArray,
                            locations: [0, 0.5, 1])!
  ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: canvas, y: canvas), options: [])
}

// Corner mark "M37 78V36h42", stroke 10, round caps and joins, #f4f7ff.
render("mark.png") { ctx in
  ctx.move(to: CGPoint(x: px(37), y: px(78)))
  ctx.addLine(to: CGPoint(x: px(37), y: px(36)))
  ctx.addLine(to: CGPoint(x: px(79), y: px(36)))
  ctx.setStrokeColor(rgb(0xf4f7ff))
  ctx.setLineWidth(10 * scale)
  ctx.setLineCap(.round)
  ctx.setLineJoin(.round)
  ctx.strokePath()
}
