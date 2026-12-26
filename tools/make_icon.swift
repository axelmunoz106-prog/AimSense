import AppKit
import CoreGraphics

// Dibuja el icono de AimSense (1024×1024) para no depender de un PNG binario en
// el repo. Uso: swift tools/make_icon.swift <ruta-de-salida.png>

let out = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
let S: CGFloat = 1024

func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: a)
}

let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

let center = CGPoint(x: 512, y: 512)

// fondo
ctx.setFillColor(c(0.03, 0.03, 0.04))
ctx.fill(CGRect(x: 0, y: 0, width: S, height: S))

// resplandor rojo
let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                      colors: [c(0.60, 0.02, 0.02, 0.9), c(0.03, 0.03, 0.04, 0)] as CFArray,
                      locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 560, y: 470), startRadius: 30,
                       endCenter: center, endRadius: 700, options: [.drawsAfterEndLocation])

// líneas de velocidad
for i in 0..<48 {
    let a = CGFloat(i) * (2 * .pi / 48) + 0.07
    let r0: CGFloat = 290 + CGFloat((i * 37) % 130)
    let r1: CGFloat = 780
    let dx = cos(a), dy = sin(a)
    let w: CGFloat = 18 + CGFloat((i * 7) % 16)
    ctx.setFillColor(c(0.80, 0.02, 0.02, 0.30 + CGFloat((i * 13) % 4) * 0.10))
    ctx.beginPath()
    ctx.move(to: CGPoint(x: center.x + dx * r0, y: center.y + dy * r0))
    ctx.addLine(to: CGPoint(x: center.x + dx * r1 + dy * w, y: center.y + dy * r1 - dx * w))
    ctx.addLine(to: CGPoint(x: center.x + dx * r1 - dy * w, y: center.y + dy * r1 + dx * w))
    ctx.closePath()
    ctx.fillPath()
}

// pelo: picos rojos
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 28, color: c(0.9, 0.06, 0.02, 0.85))
ctx.setFillColor(c(0.86, 0.05, 0.03))
for i in 0..<18 {
    let a = CGFloat.pi * (0.14 + 0.72 * CGFloat(i) / 17)
    let len = 470 + CGFloat((i * 53) % 110)
    let tip = CGPoint(x: center.x + cos(a) * len, y: center.y + sin(a) * len)
    let b1 = CGPoint(x: center.x + cos(a + 0.42) * 180, y: center.y + sin(a + 0.42) * 180)
    let b2 = CGPoint(x: center.x + cos(a - 0.42) * 180, y: center.y + sin(a - 0.42) * 180)
    ctx.beginPath()
    ctx.move(to: b1)
    ctx.addLine(to: tip)
    ctx.addLine(to: b2)
    ctx.closePath()
    ctx.fillPath()
}
ctx.restoreGState()

// media cara (mandíbula)
ctx.setFillColor(c(0.72, 0.04, 0.03))
ctx.beginPath()
ctx.move(to: CGPoint(x: 300, y: 420))
ctx.addLine(to: CGPoint(x: 380, y: 200))
ctx.addLine(to: CGPoint(x: 560, y: 120))
ctx.addLine(to: CGPoint(x: 600, y: 330))
ctx.addLine(to: CGPoint(x: 470, y: 380))
ctx.closePath()
ctx.fillPath()

// ojo
ctx.setFillColor(c(0.97, 0.96, 0.93))
ctx.beginPath()
ctx.move(to: CGPoint(x: 468, y: 432))
ctx.addLine(to: CGPoint(x: 620, y: 474))
ctx.addLine(to: CGPoint(x: 792, y: 452))
ctx.addLine(to: CGPoint(x: 634, y: 388))
ctx.addLine(to: CGPoint(x: 498, y: 392))
ctx.closePath()
ctx.fillPath()

ctx.setFillColor(c(1.0, 0.80, 0.10))
ctx.fillEllipse(in: CGRect(x: 604, y: 398, width: 78, height: 78))
ctx.setFillColor(c(0.05, 0.02, 0.02))
ctx.fillEllipse(in: CGRect(x: 631, y: 416, width: 30, height: 30))

// ceja
ctx.setFillColor(c(0.03, 0.03, 0.04))
ctx.beginPath()
ctx.move(to: CGPoint(x: 424, y: 476))
ctx.addLine(to: CGPoint(x: 800, y: 548))
ctx.addLine(to: CGPoint(x: 812, y: 524))
ctx.addLine(to: CGPoint(x: 428, y: 452))
ctx.closePath()
ctx.fillPath()

// rayos amarillos
func bolt(_ pts: [CGPoint], width: CGFloat, color: CGColor) {
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 26, color: color)
    ctx.setStrokeColor(color)
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: pts[0])
    for p in pts.dropFirst() { ctx.addLine(to: p) }
    ctx.strokePath()
    ctx.restoreGState()
}

let yellow = c(1.0, 0.82, 0.10)
bolt([CGPoint(x: 40, y: 250), CGPoint(x: 170, y: 330), CGPoint(x: 130, y: 380), CGPoint(x: 270, y: 450),
      CGPoint(x: 220, y: 500), CGPoint(x: 350, y: 560)], width: 22, color: yellow)
bolt([CGPoint(x: 990, y: 220), CGPoint(x: 870, y: 310), CGPoint(x: 915, y: 360), CGPoint(x: 790, y: 430),
      CGPoint(x: 840, y: 470), CGPoint(x: 720, y: 540)], width: 22, color: yellow)

// mira
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 24, color: c(1.0, 0.15, 0.05))
ctx.setStrokeColor(c(1.0, 0.16, 0.08))
ctx.setLineWidth(12)
ctx.strokeEllipse(in: CGRect(x: center.x - 150, y: center.y - 150, width: 300, height: 300))
ctx.setLineWidth(7)
ctx.move(to: CGPoint(x: 132, y: center.y))
ctx.addLine(to: CGPoint(x: 892, y: center.y))
ctx.move(to: CGPoint(x: center.x, y: 132))
ctx.addLine(to: CGPoint(x: center.x, y: 892))
ctx.strokePath()
ctx.restoreGState()

// estrella central
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 18, color: c(1, 0.3, 0.1))
ctx.setFillColor(c(1.0, 0.96, 0.80))
ctx.beginPath()
for i in 0..<8 {
    let r: CGFloat = i % 2 == 0 ? 56 : 16
    let a = CGFloat(i) * .pi / 4
    let p = CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r)
    if i == 0 { ctx.move(to: p) } else { ctx.addLine(to: p) }
}
ctx.closePath()
ctx.fillPath()
ctx.restoreGState()

// viñeta oscura
let vig = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                     colors: [c(0, 0, 0, 0), c(0, 0, 0, 0.55)] as CFArray, locations: [0.55, 1])!
ctx.drawRadialGradient(vig, startCenter: center, startRadius: 260, endCenter: center, endRadius: 760,
                       options: [.drawsAfterEndLocation])

// guardar
let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
guard let data = rep.representation(using: .png, properties: [:]) else {
    fputs("no se pudo codificar el PNG\n", stderr)
    exit(1)
}
let url = URL(fileURLWithPath: out)
try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                         withIntermediateDirectories: true)
try! data.write(to: url)
print("icono escrito en \(out)")
