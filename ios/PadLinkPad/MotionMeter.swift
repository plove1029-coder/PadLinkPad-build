import UIKit

final class MotionMeter: NSObject {
    static let shared = MotionMeter()

    private var link: CADisplayLink?
    private var name = ""
    private var start: CFTimeInterval = 0
    private var first: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var frames = 0
    private var missed = 0
    private var longest: CFTimeInterval = 0

    func watch(_ what: String) {
        finish()
        name = what
        start = CACurrentMediaTime()
        first = 0
        last = 0
        frames = 0
        missed = 0
        longest = 0
        draws = [:]
        let l = CADisplayLink(target: self, selector: #selector(step(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    private var draws: [String: Int] = [:]
    func drew(_ who: String) {
        if link != nil { draws[who, default: 0] += 1 }
    }

    @objc private func step(_ l: CADisplayLink) {
        if first == 0 {
            first = CACurrentMediaTime()
            last = first
            return
        }
        let now = l.timestamp
        let gap = now - last, one = max(l.targetTimestamp - l.timestamp, 1.0 / 120)
        frames += 1
        longest = max(longest, gap)
        missed += max(0, Int((gap / one).rounded()) - 1)
        last = now
        if now - first >= 0.6 { finish() }
    }

    private func finish() {
        guard let l = link else { return }
        l.invalidate()
        link = nil
        guard first > 0 else { return }
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let wait = Int(((first - start) * 1000).rounded()), stall = Int((longest * 1000).rounded())
        let again = draws.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: "·")
        event("움직임 \(name)(\(ver)): 첫 장까지 \(wait)ms, \(frames)장, 놓침 \(missed)장, 가장 긴 멈춤 \(stall)ms"
              + (again.isEmpty ? "" : ", 다시 그림 \(again)"))
    }
}
