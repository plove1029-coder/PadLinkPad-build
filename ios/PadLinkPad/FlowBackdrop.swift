import SwiftUI
import UIKit
import CoreImage
import QuartzCore

struct FlowBackdrop: View {
    let art: UIImage?
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var layers: [ArtField] = []
    @State private var emptied: UUID?

    var body: some View {
        ZStack {
            Color(white: 0.35)
            meshOrArt
            shade
        }
        .onAppear { refresh(art, soft: false) }
        .onChange(of: art) { new in refresh(new) }
    }

    @ViewBuilder private var meshOrArt: some View {
        if #available(iOS 18, *), !layers.isEmpty {
            ForEach(layers) { f in
                MeshFlow(field: f, moving: playing && !reduceMotion && scenePhase == .active)
                    .modifier(FadeOver(soft: f.soft))
            }
        } else if let art {
            Image(uiImage: art).resizable().scaledToFill().blur(radius: 60).opacity(0.45)
        }
    }

    private var shade: some View {
        let mesh = !layers.isEmpty
        return LinearGradient(colors: [.black.opacity(mesh ? 0 : 0.1), .black.opacity(mesh ? 0.32 : 0.5)], startPoint: .top, endPoint: .bottom)
    }

    private func refresh(_ art: UIImage?, soft: Bool = true) {
        guard #available(iOS 18, *) else { return }
        guard let art else { return clearSoon(soft) }
        emptied = nil
        guard var next = ArtField(art) else { layers = []; return }
        if let last = layers.last, last.looksLike(next) { return }
        next.soft = soft && !reduceMotion && !layers.isEmpty
        guard next.soft else { layers = [next]; return }
        layers.append(next)
        let id = next.id
        DispatchQueue.main.asyncAfter(deadline: .now() + FadeOver.time + 0.1) {
            if let i = layers.firstIndex(where: { $0.id == id }), i > 0 { layers.removeFirst(i) }
        }
    }

    private func clearSoon(_ soft: Bool) {
        guard soft, !layers.isEmpty else { layers = []; return }
        let mark = UUID()
        emptied = mark
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            guard emptied == mark else { return }
            emptied = nil
            layers = []
        }
    }
}

private struct FadeOver: ViewModifier {
    static let time: Double = 1.2
    let soft: Bool
    @State private var on = false

    func body(content: Content) -> some View {
        content
            .opacity(on || !soft ? 1 : 0)
            .onAppear { withAnimation(.easeInOut(duration: Self.time)) { on = true } }
    }
}

struct ArtField: Identifiable {
    let id = UUID()
    var soft = false
    private static let n = 48
    private let px: [SIMD3<Float>]

    fileprivate static func shrink(_ img: UIImage, _ n: Int) -> [SIMD3<Float>]? {
        guard let cg = img.cgImage else { return nil }
        var raw = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = raw.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }
        var p = [SIMD3<Float>](repeating: .zero, count: n * n)
        for i in 0..<(n * n) {
            p[i] = SIMD3<Float>(Float(raw[i * 4]), Float(raw[i * 4 + 1]), Float(raw[i * 4 + 2])) / 255
        }
        return p
    }

    fileprivate static func soften(_ src: [SIMD3<Float>], _ n: Int, _ radii: [Int]) -> [SIMD3<Float>] {
        var p = src
        for r in radii {
            p = blur(p, r, step: 1, line: n, n: n)
            p = blur(p, r, step: n, line: 1, n: n)
        }
        return p
    }

    init?(_ img: UIImage) {
        let n = Self.n
        guard let small = Self.shrink(img, n) else { return nil }
        var p = Self.soften(small, n, [5, 5, 4])
        for i in 0..<(n * n) {
            let c = p[i]
            let light: Float = c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722
            let gray = SIMD3<Float>(repeating: light)
            let deep: SIMD3<Float> = (c - gray) * Float(1.92)
            let dim: SIMD3<Float> = (gray + deep) * Float(0.45)
            let toned: SIMD3<Float> = dim + SIMD3<Float>(repeating: 0.082)
            p[i] = toned.clamped(lowerBound: .zero, upperBound: SIMD3<Float>(repeating: 1))
        }
        px = p
    }

    func looksLike(_ other: ArtField) -> Bool {
        let limit: Float = 6.0 / 255
        for i in px.indices {
            let d: SIMD3<Float> = px[i] - other.px[i]
            if abs(d.x) > limit || abs(d.y) > limit || abs(d.z) > limit { return false }
        }
        return true
    }

    private static func blur(_ src: [SIMD3<Float>], _ r: Int, step: Int, line: Int, n: Int) -> [SIMD3<Float>] {
        var out = src
        let count = Float(2 * r + 1)
        for l in 0..<n {
            let base = l * line
            var sum = SIMD3<Float>.zero
            for k in -r...r { sum += src[base + min(max(k, 0), n - 1) * step] }
            for i in 0..<n {
                out[base + i * step] = sum / count
                sum += src[base + min(i + r + 1, n - 1) * step]
                sum -= src[base + max(i - r, 0) * step]
            }
        }
        return out
    }

    func color(_ x: Double, _ y: Double) -> Color {
        func fold(_ v: Double) -> Double {
            let m = abs(v).truncatingRemainder(dividingBy: 2)
            return (m > 1 ? 2 - m : m) * Double(Self.n - 1)
        }
        let fx = fold(x), fy = fold(y)
        let x0 = Int(fx), y0 = Int(fy)
        let x1 = min(x0 + 1, Self.n - 1), y1 = min(y0 + 1, Self.n - 1)
        let u = Float(fx - Double(x0)), v = Float(fy - Double(y0))
        func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ k: Float) -> SIMD3<Float> { a + (b - a) * k }
        let top = mix(px[y0 * Self.n + x0], px[y0 * Self.n + x1], u)
        let bottom = mix(px[y1 * Self.n + x0], px[y1 * Self.n + x1], u)
        let c = mix(top, bottom, v)
        return Color(.sRGB, red: Double(c.x), green: Double(c.y), blue: Double(c.z), opacity: 1)
    }
}

struct ArtistField: Identifiable {
    let id = UUID()
    let dark: UIImage
    let light: UIImage
    let base: UIColor

    init?(_ img: UIImage) {
        let n = 96, half = 48, edge = 24
        guard let small = ArtField.shrink(img, n) else { return nil }
        let p = ArtField.soften(small, n, [5, 5, 5])
        var deep: [SIMD3<Float>] = [], pale: [SIMD3<Float>] = []
        var sum = SIMD3<Float>.zero
        for y in 0..<half {
            for x in 0..<half {
                let c = p[(edge + y) * n + edge + x]
                let d = Self.readable(Self.tone(c, chroma: 1, lift: 0.2))
                deep.append(d)
                pale.append(Self.tone(c, chroma: 0.6, lift: 0.7))
                sum += d
            }
        }
        guard let a = Self.picture(deep, half), let b = Self.picture(pale, half) else { return nil }
        dark = a
        light = b
        let mean: SIMD3<Float> = sum / Float(half * half)
        base = UIColor(red: CGFloat(mean.x), green: CGFloat(mean.y), blue: CGFloat(mean.z), alpha: 1)
    }

    private static func tone(_ c: SIMD3<Float>, chroma: Float, lift: Float) -> SIMD3<Float> {
        let light: Float = c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722
        let hue: SIMD3<Float> = (c - SIMD3<Float>(repeating: light)) * chroma
        let flat: Float = light * 0.29 + lift
        let out: SIMD3<Float> = hue + SIMD3<Float>(repeating: flat)
        return out.clamped(lowerBound: .zero, upperBound: SIMD3<Float>(repeating: 1))
    }

    private static func readable(_ c: SIMD3<Float>) -> SIMD3<Float> {
        func linear(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4) }
        let r: Float = 0.2126 * linear(c.x)
        let g: Float = 0.7152 * linear(c.y)
        let b: Float = 0.0722 * linear(c.z)
        let light: Float = r + g + b
        let limit: Float = 0.183
        return light <= limit ? c : c * powf(limit / light, 1 / 2.2)
    }

    private static func picture(_ p: [SIMD3<Float>], _ n: Int) -> UIImage? {
        var raw = [UInt8](repeating: 255, count: n * n * 4)
        for i in 0..<(n * n) {
            raw[i * 4] = UInt8((p[i].x * 255).rounded())
            raw[i * 4 + 1] = UInt8((p[i].y * 255).rounded())
            raw[i * 4 + 2] = UInt8((p[i].z * 255).rounded())
        }
        let made: CGImage? = raw.withUnsafeMutableBytes { buf in
            CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        return made.map { UIImage(cgImage: $0) }
    }
}

struct ArtistBackdrop: View {
    let field: ArtistField
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            let win = window(g.size)
            let long = max(win.width, win.height)
            Image(uiImage: scheme == .dark ? field.dark : field.light)
                .resizable()
                .interpolation(.high)
                .frame(width: long, height: long)
                .position(x: g.size.width - win.width / 2, y: win.height / 2 - g.frame(in: .global).minY)
        }
        .clipped()
        .modifier(FadeOver(soft: !reduceMotion))
        .id(field.id)
        .accessibilityHidden(true)
    }

    private func window(_ own: CGSize) -> CGSize {
        let all = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        let size = (all.first { $0.isKeyWindow } ?? all.first)?.bounds.size ?? own
        return CGSize(width: max(size.width, own.width), height: max(size.height, own.height))
    }
}

final class ArtistScroll: ObservableObject {
    @Published var y: CGFloat = 0
    @Published var width: CGFloat = 0
    var top: CGFloat = 0
}

struct ArtistWide: Identifiable {
    let id = UUID()
    let plate: UIImage
    let haze: UIImage?
    let fill: UIColor
    let scroll: ArtistScroll

    init?(_ img: UIImage, fill: UIColor, scroll: ArtistScroll) {
        guard let cg = img.cgImage else { return nil }
        let photo = CIImage(cgImage: cg)
        let w = photo.extent.width, h = photo.extent.height
        guard w > 1, h > 1 else { return nil }
        let mirror = photo.transformed(by: CGAffineTransform(scaleX: 1, y: -1))
        let whole = CGRect(x: 0, y: -h * 0.3, width: w, height: h * 1.3)
        let square = h > w * 0.75
        let long = square ? photo.clampedToExtent().cropped(to: CGRect(x: 0, y: -h, width: w, height: h * 2)) : photo.composited(over: mirror)
        let pt: Double = Double(w) / (square ? 390 : 1086)
        let soft = long.clampedToExtent().applyingGaussianBlur(sigma: pt * 10)
        func ramp(_ a: CGFloat, _ b: CGFloat) -> CIImage? {
            CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: 0, y: h * (1 - a)), "inputPoint1": CIVector(x: 0, y: h * (1 - b)),
                "inputColor0": CIColor(red: 0, green: 0, blue: 0), "inputColor1": CIColor(red: 1, green: 1, blue: 1),
            ])?.outputImage?.cropped(to: whole)
        }
        func blend(_ top: CIImage, over under: CIImage, _ mask: CIImage) -> CIImage {
            top.applyingFilter("CIBlendWithMask", parameters: ["inputBackgroundImage": under, "inputMaskImage": mask])
        }
        guard let blurIn = ramp(0.6, 1), let fadeIn = ramp(0.5, 1.3) else { return nil }
        let flat = CIImage(color: CIColor(color: fill)).cropped(to: whole)
        let out = blend(flat, over: blend(soft.cropped(to: whole), over: long.cropped(to: whole), blurIn), fadeIn)
        let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        guard let made = ctx.createCGImage(out, from: whole, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
        plate = UIImage(cgImage: made)
        let small = CGAffineTransform(scaleX: 0.125, y: 0.125)
        let hazy = CIImage(cgImage: made).clampedToExtent().applyingGaussianBlur(sigma: pt * 30).transformed(by: small)
        let box = CGRect(x: 0, y: 0, width: CGFloat(made.width) / 8, height: CGFloat(made.height) / 8).integral
        haze = ctx.createCGImage(hazy, from: box, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)).map { UIImage(cgImage: $0) }
        self.fill = fill
        self.scroll = scroll
    }

    static func fill(_ hex: String?) -> UIColor {
        guard let hex, hex.count == 6, let v = UInt32(hex, radix: 16) else { return UIColor(white: 0.15, alpha: 1) }
        let r = CGFloat((v >> 16) & 0xff) / 255, g = CGFloat((v >> 8) & 0xff) / 255, b = CGFloat(v & 0xff) / 255
        func linear(_ x: CGFloat) -> CGFloat { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        let light: CGFloat = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        let k: CGFloat = light > 0.13 ? pow(0.13 / light, 1 / 2.2) : 1
        return UIColor(red: r * k, green: g * k, blue: b * k, alpha: 1)
    }
}

struct ArtistWideBackdrop: View {
    let wide: ArtistWide
    @ObservedObject private var scroll: ArtistScroll
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(wide: ArtistWide) {
        self.wide = wide
        scroll = wide.scroll
    }

    var body: some View {
        GeometryReader { g in
            let w = scroll.width > 0 ? min(scroll.width, g.size.width) : g.size.width
            let h = w * wide.plate.size.height / max(wide.plate.size.width, 1)
            let side = g.size.width > w + 1
            let photo: CGFloat = max(h / 1.3, 1)
            let pull: CGFloat = max(0, -scroll.y) / photo
            let gone: CGFloat = scroll.y / photo - 0.3
            let left: CGFloat = min(1, max(0, 1 - gone / 0.6))
            let hazy: CGFloat = min(1, max(0, gone / 0.3))
            let lift: CGFloat = max(0, scroll.y) * -0.4
            ZStack(alignment: .topTrailing) {
                Color(wide.fill)
                ZStack {
                    sheet(wide.plate, w, h, side)
                    if let haze = wide.haze, hazy > 0 { sheet(haze, w, h, side).opacity(Double(hazy)) }
                }
                .opacity(Double(left))
                .scaleEffect(1 + pull, anchor: UnitPoint(x: side ? 0.75 : 0.5, y: 0))
                .offset(y: lift)
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topTrailing)
        }
        .clipped()
        .modifier(FadeOver(soft: !reduceMotion))
        .id(wide.id)
        .accessibilityHidden(true)
    }

    private func sheet(_ img: UIImage, _ w: CGFloat, _ h: CGFloat, _ side: Bool) -> some View {
        HStack(spacing: 0) {
            if side { Image(uiImage: img).resizable().scaleEffect(x: -1).frame(width: w, height: h) }
            Image(uiImage: img).resizable().frame(width: w, height: h)
        }
    }
}

@available(iOS 18, *)
private struct MeshFlow: View {
    let field: ArtField
    let moving: Bool
    @State private var held = Double.random(in: 0..<28)
    @State private var since = Date()

    private static let side = 5
    private static let grid: [SIMD2<Float>] = (0..<(side * side)).map {
        SIMD2<Float>(Float($0 % side) / Float(side - 1), Float($0 / side) / Float(side - 1))
    }

    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { tl in
                let t = moving ? held + max(0, tl.date.timeIntervalSince(since)) : held
                let p = moving ? BeatMeter.shared.pulse(at: CACurrentMediaTime()) : 0
                MeshGradient(width: Self.side, height: Self.side, points: Self.grid, colors: colors(t, g.size))
                    .scaleEffect(1 + 0.12 * p)
                    .brightness(0.08 * p)
            }
        }
        .onAppear { since = Date() }
        .onChange(of: moving) { _, now in
            if now { since = Date() } else { held += Date().timeIntervalSince(since) }
        }
    }

    private func colors(_ t: Double, _ size: CGSize) -> [Color] {
        let long = Double(max(size.width, size.height, 1))
        let w = Double(size.width) / long, h = Double(size.height) / long
        let turn = t / 28 * 2 * Double.pi
        let swirl = 1.5 + sin(t * 0.2)
        return Self.grid.map { q in
            let u = (Double(q.x) - 0.5) * w, v = (Double(q.y) - 0.5) * h
            let a = turn + swirl * (u * u + v * v).squareRoot()
            let x = u * cos(a) - v * sin(a), y = u * sin(a) + v * cos(a)
            return field.color(x / 1.5 + 0.5, y / 1.5 + 0.5)
        }
    }
}
