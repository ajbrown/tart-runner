// Rebuilds the app icon from menubar/icon/AppIcon.svg. Run from the repo root after editing the SVG:
//   swift scripts/make-icon.swift
// Writes AppIcon.icns (every macOS), Assets.car (the layered icon macOS 26 draws with its own
// glass, dark and tinted looks; needs Xcode's actool) and docs/assets/app-icon.png (README, website).
// All three are committed, so scripts/build-app.sh needs none of this.
import AppKit

let dir = "menubar/icon"
guard let art = NSImage(contentsOfFile: "\(dir)/AppIcon.svg") else { fatalError("can't read \(dir)/AppIcon.svg") }

// Apple's macOS icon grid, on a 1024 canvas: an 824 rounded square, centred, with a soft drop shadow.
func png(_ px: Int, bare: Bool = false) -> Data {
    let s = CGFloat(px) / 1024
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let full = CGRect(x: 0, y: 0, width: px, height: px)
    let tile = bare ? full : CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = CGPath(roundedRect: tile, cornerWidth: 185.4 * s, cornerHeight: 185.4 * s, transform: nil)
    if !bare {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 10 * s, color: CGColor(gray: 0, alpha: 0.3))
        ctx.addPath(shape); ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(shape); ctx.clip()
    }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    art.draw(in: tile)
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}
func write(_ data: Data, _ path: String) { try! data.write(to: URL(fileURLWithPath: path)) }

let set = NSTemporaryDirectory() + "AppIcon.iconset"
try? FileManager.default.removeItem(atPath: set)
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] {
    write(png(pt), "\(set)/icon_\(pt)x\(pt).png")
    write(png(pt * 2), "\(set)/icon_\(pt)x\(pt)@2x.png")
}
func run(_ tool: String, _ args: [String]) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.standardOutput = FileHandle.nullDevice
    try! p.run(); p.waitUntilExit()
    guard p.terminationStatus == 0 else { fatalError("\(tool) failed") }
}
run("/usr/bin/iconutil", ["-c", "icns", set, "-o", "\(dir)/AppIcon.icns"])
write(png(512), "docs/assets/app-icon.png")

// Layered icon: the same artwork without its background, which icon.json supplies as the fill.
let svg = try! String(contentsOfFile: "\(dir)/AppIcon.svg", encoding: .utf8)
let layer = svg.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.contains("id=\"background\"") }.joined(separator: "\n")
try! layer.write(toFile: "\(dir)/AppIcon.icon/Assets/tart.svg", atomically: true, encoding: .utf8)
let out = NSTemporaryDirectory() + "AppIcon.actool"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
run("/usr/bin/xcrun", ["actool", "\(FileManager.default.currentDirectoryPath)/\(dir)/AppIcon.icon",   // actool wants an absolute path
                       "--compile", out, "--app-icon", "AppIcon", "--platform", "macosx",
                       "--minimum-deployment-target", "13.0", "--output-partial-info-plist", "\(out)/partial.plist"])
try? FileManager.default.removeItem(atPath: "\(dir)/Assets.car")
try! FileManager.default.copyItem(atPath: "\(out)/Assets.car", toPath: "\(dir)/Assets.car")
print("wrote \(dir)/AppIcon.icns, \(dir)/Assets.car and docs/assets/app-icon.png")
