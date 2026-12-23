import Foundation
import UserNotifications

enum AppExpiry {
    static let warnHours: Double = 18

    static let date: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
        else { return nil }
        return plist["ExpirationDate"] as? Date
    }()

    static var left: String? {
        guard let hours = date.map({ $0.timeIntervalSinceNow / 3600 }), hours > 0 else { return nil }
        return hours >= 24 ? "\(Int(hours / 24))일 남음" : hours >= 1 ? "\(Int(hours))시간 남음" : "1시간도 안 남음"
    }

    static var notice: String? {
        guard let exp = date else { return nil }
        let hours = exp.timeIntervalSinceNow / 3600
        guard hours < warnHours else { return nil }
        return hours >= 1 ? "앱 기한이 \(Int(hours))시간 남았어요. SideStore에서 갱신하세요" : "앱 기한이 곧 끝나요. SideStore에서 갱신하세요"
    }

    static func scheduleReminder() {
        guard let exp = date else { return }
        let id = "padlink.expiry"
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        let fire = exp.addingTimeInterval(-warnHours * 3600)
        guard fire > Date() else { return }
        let c = UNMutableNotificationContent()
        c.title = "PadLink"
        c.body = "앱 사용 기한이 \(Int(warnHours))시간 남았어요. SideStore를 열고 갱신(Refresh)해 주세요. 지나면 앱이 열리지 않아요."
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        center.add(UNNotificationRequest(identifier: id, content: c,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)),
                   withCompletionHandler: nil)
        log("앱 기한 \(exp), 알림 예약 \(fire)")
    }
}
