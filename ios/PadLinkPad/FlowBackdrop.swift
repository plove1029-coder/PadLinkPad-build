import SwiftUI
import UIKit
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

    init?(_ img: UIImage) {
        let n = Self.n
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
        for r in [5, 5, 4] {
            p = Self.blur(p, r, step: 1, line: n)
            p = Self.blur(p, r, step: n, line: 1)
        }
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

    private static func blur(_ src: [SIMD3<Float>], _ r: Int, step: Int, line: Int) -> [SIMD3<Float>] {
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
