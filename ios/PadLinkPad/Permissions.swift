import CoreBluetooth
import CoreLocation
import Photos
import UIKit
import UserNotifications

final class Permissions {
    static let shared = Permissions()

    private(set) var done = false
    private var started = false
    private var waiters: [() -> Void] = []

    private var current: (() -> Void)?
    private var pendingNext: (() -> Void)?
    private var promptSeen = false
    private var stepID = 0

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.promptSeen = true
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.promptSeen, let n = self.pendingNext else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { n() }
        }
    }

    func run() {
        guard !started else { return }
        started = true
        var steps: [(@escaping () -> Void) -> Void] = [askBluetooth, askNotifications, askLocationWhenInUse, askLocationAlways, askPhotos]
        func go() {
            guard !steps.isEmpty else { finish(); return }
            let s = steps.removeFirst()
            stepID += 1
            let id = stepID
            promptSeen = false
            var answered = false
            let next = { [weak self] in
                guard let self, !answered, self.stepID == id else { return }
                answered = true
                self.pendingNext = nil
                self.current = nil
                go()
            }
            pendingNext = next
            s(next)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, !self.promptSeen else { return }
                next()
            }
        }
        go()
    }

    func skipAll() {
        guard !started else { return }
        started = true
        askBluetooth { self.askPhotos { self.askNotifications { self.finish() } } }
    }

    func whenDone(_ f: @escaping () -> Void) {
        DispatchQueue.main.async {
            if self.done { f() } else { self.waiters.append(f) }
        }
    }

    func waitUntilDone() async {
        await withCheckedContinuation { c in whenDone { c.resume() } }
    }

    private func finish() {
        done = true
        log("권한 차례 끝")
        let w = waiters
        waiters = []
        w.forEach { $0() }
    }


    private func askBluetooth(_ next: @escaping () -> Void) {
        guard CBManager.authorization == .notDetermined else { next(); return }
        log("권한 묻기: 블루투스")
        current = next
        Link.shared?.startBluetooth()
    }

    func bluetoothAnswered() {
        guard CBManager.authorization != .notDetermined, let c = current else { return }
        c()
    }

    private func askNotifications(_ next: @escaping () -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { s in
            DispatchQueue.main.async {
                guard s.authorizationStatus == .notDetermined else { next(); return }
                log("권한 묻기: 알림")
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in
                    log("알림 권한: \(ok ? "허용" : "거부")")
                    DispatchQueue.main.async { next() }
                }
            }
        }
    }

    private func askLocationWhenInUse(_ next: @escaping () -> Void) {
        guard NearWaker.shared.status == .notDetermined else { next(); return }
        log("권한 묻기: 위치(사용 중)")
        NearWaker.shared.ask(always: false, answered: next)
    }

    private func askLocationAlways(_ next: @escaping () -> Void) {
        let key = "askedLocationAlways"
        guard NearWaker.shared.status == .authorizedWhenInUse, !UserDefaults.standard.bool(forKey: key) else { next(); return }
        UserDefaults.standard.set(true, forKey: key)
        log("권한 묻기: 위치(항상)")
        NearWaker.shared.ask(always: true, answered: next)
    }

    private func askPhotos(_ next: @escaping () -> Void) {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined else { next(); return }
        log("권한 묻기: 사진")
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { s in
            log("사진 권한: \(s == .authorized ? "모든 사진" : s == .limited ? "선택한 사진만" : "거부")")
            DispatchQueue.main.async { next() }
        }
    }
}
