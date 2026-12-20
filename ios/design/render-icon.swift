// Renders the Dex app icon (the web app's two stacked cards, the front one shiny) in the Todo/Shell icon style:
// swift design/render-icon.swift <out.png> [light|dark|tinted|splash]
import AppKit
import SwiftUI

extension Color {
    init(_ hex: UInt32, _ a: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: a)
    }
}

enum Variant: String { case light, dark, tinted, splash }

/// A four-pointed sparkle, the "shiny" mark on the front card.
struct Sparkle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY), w = r.width / 2, h = r.height / 2, k: CGFloat = 0.18
        p.move(to: CGPoint(x: c.x, y: c.y - h))
        p.addQuadCurve(to: CGPoint(x: c.x + w, y: c.y), control: CGPoint(x: c.x + w * k, y: c.y - h * k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + h), control: CGPoint(x: c.x + w * k, y: c.y + h * k))
        p.addQuadCurve(to: CGPoint(x: c.x - w, y: c.y), control: CGPoint(x: c.x - w * k, y: c.y + h * k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - h), control: CGPoint(x: c.x - w * k, y: c.y - h * k))
        return p
    }
}

struct Icon: View {
    let variant: Variant

    private var glyph: AnyShapeStyle {
        switch variant {
        case .dark, .splash: AnyShapeStyle(LinearGradient(colors: [.white, Color(0xD8C8FF), Color(0x9270FF)], startPoint: .top, endPoint: .bottom))
        case .light: AnyShapeStyle(LinearGradient(colors: [Color(0x7C5CFF), Color(0x5B3FE0), Color(0x3B24A8)], startPoint: .top, endPoint: .bottom))
        case .tinted: AnyShapeStyle(Color.white)
        }
    }

    private var cutout: Color {
        switch variant {
        case .dark, .splash: Color(0x140E38)
        case .light: Color(0xF1EEFC)
        case .tinted: .black
        }
    }

    private var glow: Color {
        switch variant {
        case .dark, .splash: Color(0x9270FF, 0.95)
        case .light: Color(0x7C5CFF, 0.35)
        case .tinted: .clear
        }
    }

    var body: some View {
        ZStack {
            switch variant {
            case .dark, .splash:
                LinearGradient(colors: [Color(0x261A63), Color(0x110C30), Color(0x06051A)], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Color(0x4B33B8, 0.7), .clear], center: UnitPoint(x: 0.28, y: 0.22), startRadius: 0, endRadius: 760)
            case .light:
                LinearGradient(colors: [Color(0xFFFFFF), Color(0xF1EEFC), Color(0xDCD4FA)], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Color(0xC4B5FD, 0.55), .clear], center: UnitPoint(x: 0.75, y: 0.85), startRadius: 0, endRadius: 700)
            case .tinted:
                Color.black
            }
            // The card behind, tilted away.
            RoundedRectangle(cornerRadius: 44, style: .continuous)
                .fill(glyph)
                .opacity(0.5)
                .frame(width: 400, height: 560)
                .rotationEffect(.degrees(-14))
                .offset(x: -96, y: 6)
            // The card in front, with its art window and a sparkle.
            ZStack {
                RoundedRectangle(cornerRadius: 44, style: .continuous).fill(glyph)
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(cutout)
                    .frame(width: 304, height: 236)
                    .offset(y: -86)
                Sparkle().fill(glyph).frame(width: 150, height: 150).offset(y: -86)
                Capsule().fill(cutout).frame(width: 220, height: 30).offset(x: -42, y: 112)
                Capsule().fill(cutout).frame(width: 140, height: 30).offset(x: -82, y: 172)
            }
            .frame(width: 400, height: 560)
            .compositingGroup()
            .shadow(color: glow, radius: 34)
            .rotationEffect(.degrees(8))
            .offset(x: 70, y: 14)
        }
        .frame(width: 1024, height: 1024)
        .clipped()
    }
}

let args = CommandLine.arguments
let variant = Variant(rawValue: args.count > 2 ? args[2] : "light") ?? .light
if variant == .splash {
    // The launch screen shows the icon as iOS would: rounded, on a transparent canvas.
    MainActor.assumeIsolated {
        let view = Icon(variant: .splash).clipShape(RoundedRectangle(cornerRadius: 1024 * 0.2237, style: .continuous))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        try! NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[1]))
    }
    exit(0)
}
MainActor.assumeIsolated {
    let renderer = ImageRenderer(content: Icon(variant: variant))
    renderer.scale = 1
    guard let cg = renderer.cgImage else { fatalError("render failed") }
    // App Store icons must be opaque; redraw without an alpha channel.
    let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[1]))
}
