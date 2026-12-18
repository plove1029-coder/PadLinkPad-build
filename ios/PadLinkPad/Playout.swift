import Foundation

final class Playout {
    private let lock = NSLock()
    private var recent: [Int64] = []
    private var d: Int64 = 20_000

    var delayUs: Int64 { lock.lock(); defer { lock.unlock() }; return d }

    func reset() { lock.lock(); recent = []; d = 20_000; lock.unlock() }

    func frameArrived(lateUs: Int64) {
        lock.lock(); defer { lock.unlock() }
        recent.append(lateUs)
        if recent.count > 120 { recent.removeFirst() }
        let s = recent.sorted()
        let target = min(max(s[Int(Double(s.count - 1) * 0.9)] + 4_000, 5_000), 150_000)
        d = target > d ? target : max(target, d - 500)
    }
}
