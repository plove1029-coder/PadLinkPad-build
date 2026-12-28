import UIKit

final class MotionMeter: NSObject {
    static let shared = MotionMeter()

    private var link: CADisplayLink?
    private var name = ""
    private var start: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var frames = 0
    private var missed = 0
    private var longest: CFTimeInterval = 0

    func watch(_ what: String) {
        finish()
        name = what
        start = CACurrentMediaTime()
        last = 0
        frames = 0
        missed = 0
        longest = 0
        let l = CADisplayLink(target: self, selector: #selector(step(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func step(_ l: CADisplayLink) {
        let now = l.timestamp
        if last > 0 {
            let gap = now - last, one = max(l.targetTimestamp - l.timestamp, 1.0 / 120)
            frames += 1
            longest = max(longest, gap)
            missed += max(0, Int((gap / one).rounded()) - 1)
        }
        last = now
        if CACurrentMediaTime() - start >= 0.6 { finish() }
    }

    private func finish() {
        guard let l = link else { return }
        l.invalidate()
        link = nil
        guard frames > 0 else { return }
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        event("움직임 \(name)(\(ver)): \(frames)장, 놓침 \(missed)장, 가장 긴 멈춤 \(Int((longest * 1000).rounded()))ms")
    }
}
