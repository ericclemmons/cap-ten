import AppKit
let n = 1024.0
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.setFillColor(CGColor(srgbRed: 0.09, green: 0.05, blue: 0.05, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: n, height: n))
ctx.setFillColor(CGColor(srgbRed: 0.95, green: 0.18, blue: 0.14, alpha: 1))
for (count, radius, dot) in [(1, 0.0, 46.0), (6, 130.0, 42.0), (12, 250.0, 38.0), (20, 365.0, 32.0)] {
    for i in 0..<count {
        let a = Double(i) / Double(count) * 2 * .pi + .pi / 2
        ctx.fillEllipse(in: CGRect(x: n/2 + cos(a)*radius - dot, y: n/2 + sin(a)*radius - dot, width: dot*2, height: dot*2))
    }
}
try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
