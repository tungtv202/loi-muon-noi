import AppKit
import Foundation

// The approved PNG is the source of truth. Export every macOS icon size with alpha.
let destination=URL(fileURLWithPath:CommandLine.arguments[1])
let root=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
let source=root.appendingPathComponent("design/branding/loi-icon-a.png")
guard let image=NSImage(contentsOf:source) else {
    fputs("Missing approved icon: \(source.path)\n",stderr); exit(1)
}
let set=destination.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at:set,withIntermediateDirectories:true)
for (points,scale) in [(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)] {
    let size=points*scale
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    let context=NSGraphicsContext(bitmapImageRep:rep)!
    context.imageInterpolation = .high
    NSGraphicsContext.current=context
    image.draw(in:NSRect(x:0,y:0,width:size,height:size),from:.zero,operation:.sourceOver,fraction:1)
    NSGraphicsContext.restoreGraphicsState()
    let data=rep.representation(using:.png,properties:[:])!
    let name="icon_\(points)x\(points)\(scale == 2 ? "@2x":"").png"
    try data.write(to:set.appendingPathComponent(name))
    if size == 1024 { try data.write(to:destination.appendingPathComponent("LoiLogo.png")) }
}
let process=Process(); process.executableURL=URL(fileURLWithPath:"/usr/bin/iconutil"); process.arguments=["--convert","icns","--output",destination.appendingPathComponent("AppIcon.icns").path,set.path]
try process.run(); process.waitUntilExit()
guard process.terminationStatus == 0 else { exit(1) }
try FileManager.default.removeItem(at:set)
