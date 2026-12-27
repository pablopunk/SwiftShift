#!/usr/bin/env swift
// Generates the menu bar template icons (vector PDFs) from the SVG geometry in
// assets/menubar/*.svg. Run from the repo root:
//   swift scripts/generate-menubar-icons.swift
// Geometry is the 48×48 SVG viewBox, minus a `crop` margin on each side, scaled uniformly
// to an 18×18 pt canvas: the square ends up ~16 pt, like other menu bar app icons.
import CoreGraphics
import Foundation

let viewBox: CGFloat = 48
let crop: CGFloat = 3
let pointSize: CGFloat = 18
let strokeWidth: CGFloat = 3
let assets = "Nudge/Assets.xcassets"

// Chevron "M15 25V15h10" (SVG coordinates, y down).
let chevron: CGPath = {
  let p = CGMutablePath()
  p.move(to: CGPoint(x: 15, y: 25))
  p.addLine(to: CGPoint(x: 15, y: 15))
  p.addLine(to: CGPoint(x: 25, y: 15))
  return p
}()

func roundedRect(_ x: CGFloat, _ size: CGFloat, radius: CGFloat) -> CGPath {
  CGPath(roundedRect: CGRect(x: x, y: x, width: size, height: size),
         cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func stroked(_ path: CGPath) -> CGPath {
  path.copy(strokingWithWidth: strokeWidth, lineCap: .round, lineJoin: .round, miterLimit: 10)
}

// Outlined: stroked rect (x=7, 34×34, rx=7) + stroked chevron.
let outlined: CGPath = {
  let p = CGMutablePath()
  p.addPath(stroked(roundedRect(7, 34, radius: 7)))
  p.addPath(stroked(chevron))
  return p
}()

// Negative: filled rect (x=5.5, 37×37, rx=8.5) with the stroked chevron cut out.
let negative = roundedRect(5.5, 37, radius: 8.5).subtracting(stroked(chevron))

func writePDF(_ path: CGPath, to file: String) {
  var box = CGRect(x: 0, y: 0, width: pointSize, height: pointSize)
  let url = URL(fileURLWithPath: file) as CFURL
  guard let ctx = CGContext(url, mediaBox: &box, nil) else { fatalError("cannot create \(file)") }
  ctx.beginPDFPage(nil)
  // Flip SVG's y-down space into PDF's y-up space and scale the cropped 42 → 18.
  let s = pointSize / (viewBox - 2 * crop)
  ctx.translateBy(x: 0, y: pointSize)
  ctx.scaleBy(x: s, y: -s)
  ctx.translateBy(x: -crop, y: -crop)
  ctx.setFillColor(CGColor(gray: 0, alpha: 1))
  ctx.addPath(path)
  ctx.fillPath(using: .winding)
  ctx.endPDFPage()
  ctx.closePDF()
  print("wrote \(file)")
}

writePDF(negative, to: "\(assets)/MenuBarIcon.imageset/MenuBarIcon.pdf")
writePDF(outlined, to: "\(assets)/MenuBarIconOutlined.imageset/MenuBarIconOutlined.pdf")
