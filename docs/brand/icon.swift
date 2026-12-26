import SwiftUI
import AppKit

// Kothon app icon: dark squircle, glossy gradient speech bubble, white monoline "ক".
struct Bubble: Shape {
    func path(in r: CGRect) -> Path {
        // circle + a soft tail at bottom-left
        let c = CGPoint(x: r.midX, y: r.midY - r.height * 0.04)
        let rad = r.width * 0.40
        var p = Path(ellipseIn: CGRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2))
        var tail = Path()
        tail.move(to: CGPoint(x: c.x - rad * 0.62, y: c.y + rad * 0.55))
        tail.addQuadCurve(to: CGPoint(x: c.x - rad * 0.70, y: c.y + rad * 1.22), control: CGPoint(x: c.x - rad * 0.55, y: c.y + rad * 0.95))
        tail.addQuadCurve(to: CGPoint(x: c.x + rad * 0.05, y: c.y + rad * 0.92), control: CGPoint(x: c.x - rad * 0.30, y: c.y + rad * 1.10))
        tail.closeSubpath()
        p = p.union(tail)
        return p
    }
}

/// Monoline Bengali ক: top bar, a loop on the left that crosses the stem, stem on the right.
struct Ka: Shape {
    func path(in r: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var p = Path()
        p.move(to: pt(0.06, 0.08))                  // matra (top bar)
        p.addLine(to: pt(0.94, 0.08))
        p.move(to: pt(0.66, 0.08))                  // stem
        p.addLine(to: pt(0.66, 0.30))
        // loop: from the stem sweep left and around, cross the stem, end with a flick
        p.addCurve(to: pt(0.10, 0.55), control1: pt(0.66, 0.30), control2: pt(0.10, 0.22))
        p.addCurve(to: pt(0.48, 0.86), control1: pt(0.10, 0.80), control2: pt(0.30, 0.88))
        p.addCurve(to: pt(0.92, 0.62), control1: pt(0.70, 0.84), control2: pt(0.92, 0.80))
        p.move(to: pt(0.66, 0.30))
        p.addLine(to: pt(0.66, 0.98))
        return p
    }
}

/// Fine film grain, so surfaces don't look flat.
func grain(_ size: Int, seed: UInt64) -> Image {
    var rng = seed
    var px = [UInt8](repeating: 0, count: size * size * 4)
    for i in stride(from: 0, to: px.count, by: 4) {
        rng = rng &* 6364136223846793005 &+ 1442695040888963407
        let v = UInt8(truncatingIfNeeded: rng >> 56)
        px[i] = v; px[i+1] = v; px[i+2] = v; px[i+3] = 255
    }
    let ctx = CGContext(data: &px, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    return Image(decorative: ctx.makeImage()!, scale: 1)
}

let holo = MeshGradient(width: 3, height: 3, points: [
    [0, 0], [0.5, 0], [1, 0],
    [0, 0.5], [0.55, 0.45], [1, 0.5],
    [0, 1], [0.5, 1], [1, 1],
], colors: [
    Color(red: 1.00, green: 0.86, blue: 0.42), Color(red: 1.00, green: 0.56, blue: 0.40), Color(red: 1.00, green: 0.38, blue: 0.62),
    Color(red: 0.42, green: 0.92, blue: 0.80), Color(red: 1.00, green: 0.66, blue: 0.70), Color(red: 0.80, green: 0.36, blue: 0.98),
    Color(red: 0.20, green: 0.72, blue: 0.98), Color(red: 0.42, green: 0.40, blue: 1.00), Color(red: 0.50, green: 0.24, blue: 0.86),
])

let dir = CommandLine.arguments[2]
let bubbleImg = Image(nsImage: NSImage(contentsOfFile: dir + "/mask-bubble.png")!).resizable()
let lineImg = Image(nsImage: NSImage(contentsOfFile: dir + "/mask-line.png")!).resizable()

/// Edge highlight: the part of the mask not covered by a copy shifted by (dx, dy).
func rim(_ img: Image, _ dx: CGFloat, _ dy: CGFloat) -> some View {
    ZStack { img; img.offset(x: dx, y: dy).blendMode(.destinationOut) }.compositingGroup()
}

struct Icon: View {
    let S: CGFloat = 560 // size of the logo mark
    var body: some View {
        ZStack {
            // squircle with sound-wave rings + grain
            ZStack {
                RoundedRectangle(cornerRadius: 186, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.19, green: 0.18, blue: 0.24), Color(red: 0.05, green: 0.05, blue: 0.07)],
                                         startPoint: .top, endPoint: .bottom))
                ForEach(0..<6) { i in
                    Circle().stroke(Color.white.opacity(0.055 - Double(i) * 0.007), lineWidth: 2)
                        .frame(width: 620 + CGFloat(i) * 120, height: 620 + CGFloat(i) * 120)
                        .offset(y: -30)
                }
                grain(824, seed: 7).resizable().blendMode(.overlay).opacity(0.10)
            }
            .frame(width: 824, height: 824)
            .clipShape(RoundedRectangle(cornerRadius: 186, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 186, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom), lineWidth: 3)
                .frame(width: 824, height: 824))
            .shadow(color: .black.opacity(0.35), radius: 18, y: 10)

            // coloured glow
            holo.mask(bubbleImg).frame(width: S, height: S).blur(radius: 55).opacity(0.7).offset(y: 30)

            // the mark: exact shape, holographic fill, satin sheen, specular, depth, grain, rim light
            ZStack {
                holo
                LinearGradient(stops: [
                    .init(color: .white.opacity(0.0), location: 0.30), .init(color: .white.opacity(0.30), location: 0.42),
                    .init(color: .white.opacity(0.0), location: 0.55), .init(color: .white.opacity(0.18), location: 0.70),
                    .init(color: .white.opacity(0.0), location: 0.80),
                ], startPoint: .topLeading, endPoint: .bottomTrailing).blendMode(.softLight)
                RadialGradient(colors: [.white.opacity(0.70), .white.opacity(0)], center: UnitPoint(x: 0.28, y: 0.16), startRadius: 0, endRadius: 230)
                LinearGradient(colors: [.clear, Color(red: 0.15, green: 0.02, blue: 0.30).opacity(0.38)], startPoint: UnitPoint(x: 0.5, y: 0.40), endPoint: .bottom)
                grain(560, seed: 42).resizable().blendMode(.overlay).opacity(0.16)
            }
            .mask(bubbleImg)
            .overlay(Color.white.opacity(0.75).mask(rim(bubbleImg, 4, 6)))                 // top-left rim light
            .overlay(Color(red: 0.20, green: 0.05, blue: 0.40).opacity(0.45).mask(rim(bubbleImg, -3, -5))) // bottom edge shade
            .frame(width: S, height: S)
            .shadow(color: Color(red: 0.25, green: 0.05, blue: 0.40).opacity(0.6), radius: 24, y: 18)

            // the line: raised white with soft shadow and a top highlight
            ZStack {
                Color(red: 0.30, green: 0.08, blue: 0.40).opacity(0.55).mask(lineImg).offset(y: 7).blur(radius: 6)
                LinearGradient(colors: [.white, Color(red: 0.92, green: 0.89, blue: 1.0)], startPoint: .top, endPoint: .bottom).mask(lineImg)
                Color(red: 0.62, green: 0.55, blue: 0.92).opacity(0.45).mask(rim(lineImg, 0, -4))  // lower edge shade
            }
            .frame(width: S, height: S)
        }
        .frame(width: 1024, height: 1024)
    }
}

MainActor.assumeIsolated {
    let r = ImageRenderer(content: Icon())
    r.scale = 1
    let img = r.nsImage!
    let tiff = img.tiffRepresentation!
    let png = NSBitmapImageRep(data: tiff)!.representation(using: .png, properties: [:])!
    try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
