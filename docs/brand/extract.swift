import AppKit
// Splits the source logo (black bubble, white line on white) into two exact alpha masks.
let src = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))!
let W = src.pixelsWide, H = src.pixelsHigh
var lum = [Float](repeating: 1, count: W * H)
for y in 0..<H { for x in 0..<W {
    let c = src.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
    lum[y * W + x] = Float(0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent)
}}
let dark = lum.map { $0 < 0.5 }
func dilate(_ m: [Bool], _ r: Int) -> [Bool] {
    var t = [Bool](repeating: false, count: W * H), o = t
    for y in 0..<H { for x in 0..<W where m[y*W+x] { for dx in max(0,x-r)...min(W-1,x+r) { t[y*W+dx] = true } } }
    for y in 0..<H { for x in 0..<W where t[y*W+x] { for dy in max(0,y-r)...min(H-1,y+r) { o[dy*W+x] = true } } }
    return o
}
// Outside = flood from the border through pixels not covered by the sealed (dilated) bubble.
let sealed = dilate(dark, 16)
var outside = [Bool](repeating: false, count: W * H)
var stack: [Int] = []
for x in 0..<W { stack.append(x); stack.append((H-1)*W+x) }
for y in 0..<H { stack.append(y*W); stack.append(y*W+W-1) }
while let i = stack.popLast() {
    if outside[i] || sealed[i] { continue }
    outside[i] = true
    let x = i % W, y = i / W
    if x > 0 { stack.append(i-1) }; if x < W-1 { stack.append(i+1) }
    if y > 0 { stack.append(i-W) }; if y < H-1 { stack.append(i+W) }
}
let outside2 = dilate(outside, 16)
var lineRegion = (0..<W*H).map { !outside2[$0] && !dark[$0] }
// keep only the largest connected piece (the line)
var label = [Int](repeating: -1, count: W * H); var sizes: [Int] = []
for s in 0..<W*H where lineRegion[s] && label[s] < 0 {
    let id = sizes.count; var n = 0; stack = [s]
    while let i = stack.popLast() {
        if !lineRegion[i] || label[i] >= 0 { continue }
        label[i] = id; n += 1
        let x = i % W, y = i / W
        if x > 0 { stack.append(i-1) }; if x < W-1 { stack.append(i+1) }
        if y > 0 { stack.append(i-W) }; if y < H-1 { stack.append(i+W) }
    }
    sizes.append(n)
}
let best = sizes.indices.max { sizes[$0] < sizes[$1] }!
print("line pieces:", sizes.sorted(by: >).prefix(4))
lineRegion = label.map { $0 == best }
let lineAA = dilate(lineRegion, 2)
// bounding box of the whole mark
var minX = W, minY = H, maxX = 0, maxY = 0
for y in 0..<H { for x in 0..<W where dark[y*W+x] { minX = min(minX,x); maxX = max(maxX,x); minY = min(minY,y); maxY = max(maxY,y) } }
let side = max(maxX-minX, maxY-minY) + 8
let ox = (minX + maxX) / 2 - side / 2, oy = (minY + maxY) / 2 - side / 2
print("bbox", minX, minY, maxX, maxY, "side", side)
func save(_ name: String, _ alpha: (Int) -> Float) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: side * 4, bitsPerPixel: 32)!
    let p = rep.bitmapData!
    for y in 0..<side { for x in 0..<side {
        let sx = ox + x, sy = oy + y
        let a = (sx >= 0 && sy >= 0 && sx < W && sy < H) ? alpha(sy * W + sx) : 0
        let v = UInt8(max(0, min(1, a)) * 255)
        let o = (y * side + x) * 4
        p[o] = v; p[o+1] = v; p[o+2] = v; p[o+3] = v // premultiplied white
    }}
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2] + "/" + name))
}
save("mask-bubble.png") { 1 - lum[$0] }
save("mask-line.png") { lineAA[$0] ? lum[$0] : 0 }
