// Renders the dori-dock launcher icon: a bold white lowercase "dd" in the
// system font, centered on system blue #007AFF.
//
// Run once from phone/app on macOS after changing the design:
//   swift assets/icon/generate_icons.swift
//
// Writes the 1024px source image next to this script, every iOS AppIcon size
// listed in Contents.json (square and opaque; iOS applies its own corner mask),
// Android legacy ic_launcher PNGs (rounded square), and the Android adaptive
// icon with its background, foreground and monochrome layers.
import AppKit
import CoreText
import Foundation
import UniformTypeIdentifiers

let fileManager = FileManager.default
guard fileManager.fileExists(atPath: "pubspec.yaml") else {
  FileHandle.standardError.write("Run this script from phone/app.\n".data(using: .utf8)!)
  exit(1)
}

let blue = CGColor(srgbRed: 0, green: 122.0 / 255.0, blue: 1, alpha: 1)
let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

let monogramInkShareOfWidth: CGFloat = 0.56

func makeContext(_ px: Int, opaque: Bool) -> CGContext {
  let alpha = opaque
    ? CGImageAlphaInfo.noneSkipLast.rawValue
    : CGImageAlphaInfo.premultipliedLast.rawValue
  let context = CGContext(
    data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
    space: sRGB, bitmapInfo: alpha)!
  context.setShouldAntialias(true)
  context.interpolationQuality = .high
  return context
}

func monogramLine(size: CGFloat) -> CTLine {
  let font = NSFont.systemFont(ofSize: size, weight: .bold) as CTFont
  let attributes: [NSAttributedString.Key: Any] = [
    NSAttributedString.Key(kCTFontAttributeName as String): font,
    NSAttributedString.Key(kCTForegroundColorAttributeName as String): white,
  ]
  return CTLineCreateWithAttributedString(
    NSAttributedString(string: "dd", attributes: attributes))
}

/// Draws "dd" so its ink, not its line box, is centered and spans [inkWidth].
func drawMonogram(_ context: CGContext, center: CGPoint, inkWidth: CGFloat) {
  let probe = CTLineGetImageBounds(monogramLine(size: 100), context)
  let line = monogramLine(size: 100 * inkWidth / probe.width)
  let ink = CTLineGetImageBounds(line, context)
  context.textPosition = CGPoint(x: center.x - ink.midX, y: center.y - ink.midY)
  CTLineDraw(line, context)
}

func writePNG(_ context: CGContext, to path: String) {
  let url = URL(fileURLWithPath: path)
  try! fileManager.createDirectory(
    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  let destination = CGImageDestinationCreateWithURL(
    url as CFURL, UTType.png.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(destination, context.makeImage()!, nil)
  guard CGImageDestinationFinalize(destination) else {
    fatalError("Could not write \(path)")
  }
  print("wrote \(path)")
}

func renderSquare(_ px: Int) -> CGContext {
  let context = makeContext(px, opaque: true)
  let side = CGFloat(px)
  context.setFillColor(blue)
  context.fill(CGRect(x: 0, y: 0, width: side, height: side))
  drawMonogram(
    context, center: CGPoint(x: side / 2, y: side / 2),
    inkWidth: side * monogramInkShareOfWidth)
  return context
}

writePNG(renderSquare(1024), to: "assets/icon/dori_dock_icon.png")

let iosDir = "ios/Runner/Assets.xcassets/AppIcon.appiconset"
let contents = try! JSONSerialization.jsonObject(
  with: Data(contentsOf: URL(fileURLWithPath: "\(iosDir)/Contents.json"))) as! [String: Any]
var writtenIOS = Set<String>()
for image in contents["images"] as! [[String: Any]] {
  let filename = image["filename"] as! String
  guard writtenIOS.insert(filename).inserted else { continue }
  let points = Double((image["size"] as! String).split(separator: "x")[0])!
  let scale = Double((image["scale"] as! String).dropLast())!
  writePNG(renderSquare(Int((points * scale).rounded())), to: "\(iosDir)/\(filename)")
}

let androidRes = "android/app/src/main/res"
let densities: [(String, CGFloat)] = [
  ("mdpi", 1), ("hdpi", 1.5), ("xhdpi", 2), ("xxhdpi", 3), ("xxxhdpi", 4),
]
for (density, scale) in densities {
  let dir = "\(androidRes)/mipmap-\(density)"

  // Legacy 48dp icon: a rounded square inside the 2dp keyline margin.
  let legacyPx = Int(48 * scale)
  let legacy = makeContext(legacyPx, opaque: false)
  let margin = 2 * scale
  let tile = CGRect(
    x: margin, y: margin, width: CGFloat(legacyPx) - 2 * margin,
    height: CGFloat(legacyPx) - 2 * margin)
  legacy.addPath(
    CGPath(roundedRect: tile, cornerWidth: 8 * scale, cornerHeight: 8 * scale, transform: nil))
  legacy.setFillColor(blue)
  legacy.fillPath()
  drawMonogram(legacy, center: CGPoint(x: tile.midX, y: tile.midY), inkWidth: tile.width * monogramInkShareOfWidth)
  writePNG(legacy, to: "\(dir)/ic_launcher.png")

  // Adaptive 108dp layers; the launcher masks them. The ink stays inside the
  // 66dp safe zone.
  let layerPx = Int(108 * scale)
  let background = makeContext(layerPx, opaque: true)
  background.setFillColor(blue)
  background.fill(CGRect(x: 0, y: 0, width: layerPx, height: layerPx))
  writePNG(background, to: "\(dir)/ic_launcher_background.png")

  let foreground = makeContext(layerPx, opaque: false)
  let layerSide = CGFloat(layerPx)
  drawMonogram(
    foreground, center: CGPoint(x: layerSide / 2, y: layerSide / 2),
    inkWidth: 66 * scale * monogramInkShareOfWidth * 1.25)
  writePNG(foreground, to: "\(dir)/ic_launcher_foreground.png")
}

let adaptiveXML = """
  <?xml version="1.0" encoding="utf-8"?>
  <adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
      <background android:drawable="@mipmap/ic_launcher_background" />
      <foreground android:drawable="@mipmap/ic_launcher_foreground" />
      <monochrome android:drawable="@mipmap/ic_launcher_foreground" />
  </adaptive-icon>

  """
let adaptivePath = "\(androidRes)/mipmap-anydpi-v26/ic_launcher.xml"
try! fileManager.createDirectory(
  atPath: "\(androidRes)/mipmap-anydpi-v26", withIntermediateDirectories: true)
try! adaptiveXML.write(toFile: adaptivePath, atomically: true, encoding: .utf8)
print("wrote \(adaptivePath)")
