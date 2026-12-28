import Network
import UIKit

enum AutoUpdate {
    private struct Reply: Decodable { let ver: String?; let path: String?; let sig: String? }
    private static let triedKey = "autoUpdateTried"

    @MainActor static func run() async {
        _ = wifi
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            await check()
            try? await Task.sleep(nanoseconds: 55_000_000_000)
        }
    }

    private static let wifi: NWPathMonitor = {
        let m = NWPathMonitor(requiredInterfaceType: .wifi)
        m.start(queue: .main)
        return m
    }()

    @MainActor private static func check() async {
        guard UIApplication.shared.applicationState == .active, LanClient.shared.ready, wifi.currentPath.status == .satisfied,
              let mine = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let data = try? await LanClient.shared.fetch("UPDATE \(mine)"),
              let r = try? JSONDecoder().decode(Reply.self, from: data),
              let ver = r.ver, let path = r.path, let sig = r.sig,
              let ipa = LanClient.shared.httpURL(path) else { return }
        let now = Date().timeIntervalSince1970
        let tried = (UserDefaults.standard.string(forKey: triedKey) ?? "").split(separator: " ")
        if tried.count == 2, tried[0] == ver, now - (Double(tried[1]) ?? 0) < 1800 { return }
        var c = URLComponents()
        c.scheme = "sidestore"
        c.host = "install"
        c.queryItems = [URLQueryItem(name: "url", value: ipa), URLQueryItem(name: "sig", value: sig)]
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = c.url else { return }
        UserDefaults.standard.set("\(ver) \(now)", forKey: triedKey)
        event("자동 업데이트: \(mine) → \(ver), SideStore에 넘김")
        guard await UIApplication.shared.open(url) else { return }
        _ = UIApplication.shared.beginBackgroundTask()
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        exit(0)
    }
}
