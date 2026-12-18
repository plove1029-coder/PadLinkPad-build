import CoreMotion
import UIKit

enum PhoneOrientation {
    private static let motion = CMMotionManager()
    private static var systemSawWide = false

    private static let observer: NSObject? = {
        _ = dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices", RTLD_NOW)
        return (NSClassFromString("FBSOrientationObserver") as? NSObject.Type)?.init()
    }()

    private static func system() -> Int {
        let sel = NSSelectorFromString("activeInterfaceOrientation")
        guard let o = observer, o.responds(to: sel) else { return 0 }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Int
        return unsafeBitCast(o.method(for: sel), to: Getter.self)(o, sel)
    }

    static func read(_ done: @escaping (_ wide: Bool?, _ why: String) -> Void) {
        let s = system()
        if s == 3 || s == 4 { systemSawWide = true }
        if systemSawWide, s != 0 { done(s >= 3, "화면 \(s)"); return }
        guard motion.isAccelerometerAvailable else { done(nil, "화면 \(s), 센서 없음"); return }
        motion.accelerometerUpdateInterval = 0.05
        motion.startAccelerometerUpdates()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            let a = motion.accelerometerData?.acceleration
            motion.stopAccelerometerUpdates()
            guard let g = a, abs(g.z) < 0.85 else { done(nil, "화면 \(s), 눕힘"); return }
            done(abs(g.x) > abs(g.y), String(format: "화면 %d, 기울기 x %.2f y %.2f z %.2f", s, g.x, g.y, g.z))
        }
    }

    static var model: String {
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
