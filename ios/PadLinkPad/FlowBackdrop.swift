import SwiftUI
import UIKit
import QuartzCore

struct FlowBackdrop: View {
    let art: UIImage?
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var colors: [Color] = []

    var body: some View {
        ZStack {
            Color(white: 0.35)
            meshOrArt
        }
        .onAppear { refresh(art) }
        .onChange(of: art) { new in refresh(new) }
    }

    @ViewBuilder private var meshOrArt: some View {
        if #available(iOS 18, *) {
            if colors.count == 9 {
                MeshFlow(colors: colors, moving: playing && !reduceMotion && scenePhase == .active)
            } else if let art {
                Image(uiImage: art).resizable().scaledToFill().blur(radius: 60).opacity(0.45)
            }
        } else if let art {
            Image(uiImage: art).resizable().scaledToFill().blur(radius: 60).opacity(0.45)
        }
    }

    private func refresh(_ art: UIImage?) {
        guard #available(iOS 18, *), let art else { colors = []; return }
        let next = Self.palette(art)
        if reduceMotion { colors = next } else { withAnimation(.easeInOut(duration: 1.2)) { colors = next } }
    }

    static func palette(_ img: UIImage) -> [Color] {
        let n = 24, cells = 3, step = n / cells
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let cg = img.cgImage else { return [] }
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return [] }
        var out: [Color] = []
        for cy in 0..<cells {
            for cx in 0..<cells {
                var r = 0.0, g = 0.0, b = 0.0
                for y in (cy * step)..<((cy + 1) * step) {
                    for x in (cx * step)..<((cx + 1) * step) {
                        let i = (y * n + x) * 4
                        r += Double(px[i]); g += Double(px[i + 1]); b += Double(px[i + 2])
                    }
                }
                let count = Double(step * step) * 255
                out.append(tune(UIColor(red: r / count, green: g / count, blue: b / count, alpha: 1)))
            }
        }
        return out
    }

    private static func tune(_ c: UIColor) -> Color {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return Color(hue: Double(h), saturation: min(1, Double(s) * 1.25), brightness: 0.29 + 0.17 * Double(v))
    }
}

@available(iOS 18, *)
private struct MeshFlow: View {
    let colors: [Color]
    let moving: Bool
    @State private var held: Double = 0
    @State private var since = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { tl in
            let t = moving ? held + max(0, tl.date.timeIntervalSince(since)) : held
            let p = moving ? BeatMeter.shared.pulse(at: CACurrentMediaTime()) : 0
            MeshGradient(width: 3, height: 3, points: Self.points(t), colors: Self.flowed(colors, t))
                .scaleEffect(1 + 0.12 * p)
                .brightness(0.08 * p)
        }
        .onAppear { since = Date() }
        .onChange(of: moving) { now in
            if now { since = Date() } else { held += Date().timeIntervalSince(since) }
        }
    }

    private static func flowed(_ c: [Color], _ t: Double) -> [Color] {
        let ring = [0, 1, 2, 5, 8, 7, 6, 3]
        let s = (t / 3.5).truncatingRemainder(dividingBy: 8)
        let k = Int(s), f = s - Double(k)
        func at(_ j: Int) -> Color { c[ring[(j + k) % 8]].mix(with: c[ring[(j + k + 1) % 8]], by: f) }
        var out = c
        for j in 0..<8 { out[ring[j]] = at(j) }
        out[4] = c[4].mix(with: at(4), by: 0.5)
        return out
    }

    private static func points(_ t: Double) -> [SIMD2<Float>] {
        func w(_ amp: Double, _ speed: Double, _ phase: Double) -> Float { Float(amp * sin(t * speed + phase)) }
        let top = SIMD2<Float>(0.5 + w(0.22, 0.45, 0), 0)
        let left = SIMD2<Float>(0, 0.5 + w(0.22, 0.39, 1.3))
        let mid = SIMD2<Float>(0.5 + w(0.3, 0.35, 2.1), 0.5 + w(0.3, 0.43, 0.7))
        let right = SIMD2<Float>(1, 0.5 + w(0.22, 0.49, 4))
        let bottom = SIMD2<Float>(0.5 + w(0.22, 0.37, 2.6), 1)
        return [SIMD2<Float>(0, 0), top, SIMD2<Float>(1, 0),
                left, mid, right,
                SIMD2<Float>(0, 1), bottom, SIMD2<Float>(1, 1)]
    }
}
