import CoreLocation
import UIKit
import UserNotifications

final class NearWaker: NSObject, CLLocationManagerDelegate {
    static let shared = NearWaker()
    static let uuid = UUID(uuidString: "6E1A00B0-5C3B-4F7A-9D2E-8B4C2A7F1D10")!
    private let manager = CLLocationManager()
    private let quietSeconds: TimeInterval = 10 * 60
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        manager.delegate = self
        monitorIfAllowed()
    }

    var status: CLAuthorizationStatus { manager.authorizationStatus }
    private var answered: (() -> Void)?

    func ask(always: Bool, answered: @escaping () -> Void) {
        self.answered = answered
        if always { manager.requestAlwaysAuthorization() } else { manager.requestWhenInUseAuthorization() }
    }

    private var monitoring = false
    private func monitorIfAllowed() {
        guard !monitoring, status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        monitoring = true
        let region = CLBeaconRegion(uuid: Self.uuid, identifier: "PadLink")
        region.notifyOnEntry = true
        region.notifyEntryStateOnDisplay = true
        manager.startMonitoring(for: region)
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let s: String
        switch m.authorizationStatus {
        case .authorizedAlways: s = "항상"
        case .authorizedWhenInUse: s = "앱 사용 중에만(가까이 가면 알림을 받으려면 설정 > PadLink > 위치 > 항상)"
        case .denied, .restricted: s = "거부(가까이 가면 알림 안 됨)"
        default: s = "아직 안 정함"
        }
        log("위치 권한: \(s)")
        monitorIfAllowed()
        if m.authorizationStatus != .notDetermined, let a = answered {
            answered = nil
            DispatchQueue.main.async { a() }
        }
    }

    func locationManager(_ m: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion) {
        guard state == .inside else { return }
        DispatchQueue.main.async { self.maybeNotify() }
    }

    func locationManager(_ m: CLLocationManager, didEnterRegion region: CLRegion) {
        DispatchQueue.main.async { self.maybeNotify() }
    }

    func locationManager(_ m: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        log("비컨 감시 실패: \(error.localizedDescription)")
    }

    private func maybeNotify() {
        if Link.shared?.connected == true { return }
        if UIApplication.shared.applicationState == .active { return }
        let key = "lastNearNotice"
        let last = UserDefaults.standard.double(forKey: key)
        let now = Date().timeIntervalSince1970
        guard now - last > quietSeconds else { return }
        UserDefaults.standard.set(now, forKey: key)

        let c = UNMutableNotificationContent()
        c.title = "PadLink"
        c.body = "노트북이 가까이 있어요. 눌러서 PadLink를 열면 바로 연결돼요."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "near", content: c, trigger: nil), withCompletionHandler: nil)
        log("가까이 감 — 알림 띄움")
    }
}
