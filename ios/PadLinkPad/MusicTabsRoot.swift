import Combine
import SwiftUI
import UIKit


enum MusicWeb {
    struct Item: Decodable, Hashable {
        let t: String?
        var s: String?
        var h: String?
        var d: String?
        var a: String?
        var c: String?
        var w: Double?
        let k: String
        var u: String?
        var e: Bool?
        var pop: Bool?
        var n: Int?
        var dur: String?
        var cp: String?
        var x: String?
        var title: String { t ?? "" }
        var sub: String { s ?? "" }
    }
    struct Section: Decodable {
        let t: String?
        let more: String?
        let k: String
        let r: Int?
        let g: Bool?
        let items: [Item]
    }
    struct Head: Decodable {
        let k: String
        let t: String
        let s: String?
        let m: String?
        let d: String?
        let a: String?
        let c: String?
        let u: String?
        let f: String?
        let b: String?
        let l: [Who]?
        let p: String?
        let pc: String?
        let np: Bool?
    }
    struct Who: Decodable, Hashable {
        let t: String
        let u: String
    }
    struct Page: Decodable {
        let ok: Bool
        let title: String?
        let url: String?
        let head: Head?
        let sections: [Section]?
        let note: String?
        var pending: Bool?
    }

    static func art(_ tpl: String?, _ w: CGFloat, _ h: CGFloat) -> URL? {
        guard let tpl, !tpl.isEmpty else { return nil }
        let scale = UIScreen.main.scale
        let s = tpl.replacingOccurrences(of: "{w}", with: "\(Int(w * scale))")
            .replacingOccurrences(of: "{h}", with: "\(Int(h * scale))")
            .replacingOccurrences(of: "{c}", with: "bb")
            .replacingOccurrences(of: "{f}", with: "jpg")
        return URL(string: s)
    }

    static func color(_ hex: String?) -> Color? {
        guard let hex, hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
        return Color(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }

    static func deep(_ hex: String?) -> Color? {
        guard let c = color(hex) else { return nil }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(hue: Double(h), saturation: Double(min(s * 3.3, 0.6)), brightness: 0.18)
    }

    static func deepTop(_ hex: String?) -> Color? {
        guard let c = color(hex) else { return nil }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(hue: Double(h), saturation: Double(min(s * 3.3, 0.6) * 0.75), brightness: 0.235)
    }

    static func deepShades(_ hex: String?) -> (top: Color, list: UIColor)? {
        guard let c = color(hex) else { return nil }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let sat = min(s * 3.3, 0.6)
        return (Color(hue: Double(h), saturation: Double(sat * 0.68), brightness: 0.255),
                UIColor(hue: h, saturation: sat * 0.81, brightness: 0.216, alpha: 1))
    }

    static func padDeep(_ hex: String?) -> Color? {
        guard let c = color(hex) else { return nil }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(hue: Double(h), saturation: Double(min(s * 3.3, 0.6)), brightness: 0.15)
    }

    static func averageHex(_ img: UIImage) -> String? {
        guard let cg = img.cgImage else { return nil }
        let n = 16
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }
        var sum = [0, 0, 0]
        for i in 0..<(n * n) { for k in 0..<3 { sum[k] += Int(px[i * 4 + k]) } }
        return String(format: "%02x%02x%02x", sum[0] / (n * n), sum[1] / (n * n), sum[2] / (n * n))
    }

    static func lift(_ base: UIColor, _ add: CGFloat) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        base.getRed(&r, green: &g, blue: &b, alpha: &a)
        let d = add / 255
        return Color(red: Double(min(r + d, 1)), green: Double(min(g + d, 1)), blue: Double(min(b + d, 1)))
    }

    static func metaDots(_ m: String) -> String {
        m.replacingOccurrences(of: "\\s*[·∙•]\\s*", with: " · ", options: .regularExpression)
            .replacingOccurrences(of: "(^| · )((?:19|20)[0-9]{2})(?= · |$)", with: "$1$2년", options: .regularExpression)
    }

    static func total(_ durations: [String?]) -> String? {
        let secs = durations.compactMap { d -> Int? in
            guard let d else { return nil }
            let p = d.split(separator: ":").compactMap { Int($0) }
            return p.count == 2 ? p[0] * 60 + p[1] : p.count == 3 ? p[0] * 3600 + p[1] * 60 + p[2] : nil
        }
        guard !secs.isEmpty, secs.count == durations.count else { return nil }
        let m = Int((Double(secs.reduce(0, +)) / 60).rounded())
        return m >= 60 ? "\(m / 60)시간 \(m % 60)분" : "\(m)분"
    }

    static func footer(_ f: String?, durations: [String?]) -> [String] {
        guard let f, !f.isEmpty else { return [] }
        var lines = f.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let i = lines.firstIndex(where: { $0.hasPrefix("노래 ") && $0.contains("곡") }) {
            var line = String(lines[i].dropFirst(3))
            if let sum = total(durations), let comma = line.range(of: ", ") {
                line = (line.range(of: "^[0-9]+곡", options: .regularExpression)?.upperBound == comma.lowerBound ? "\(durations.count)곡" : String(line[..<comma.lowerBound])) + ", " + sum
            }
            lines[i] = line
        }
        return lines
    }

    static func opens(_ k: String) -> Bool { ["album", "playlist", "artist", "curator", "room", "other"].contains(k) }

    static func albumURL(_ song: String) -> String? {
        guard var c = URLComponents(string: song), c.path.contains("/album/"),
              c.queryItems?.contains(where: { $0.name == "i" }) == true else { return nil }
        c.query = nil
        return c.string
    }
}

@MainActor final class MusicWebStore: ObservableObject {
    static let shared = MusicWebStore()
    private var pages: [String: (page: MusicWeb.Page, at: Date)] = [:]
    @Published private(set) var recentAdded: LaptopMusic.Page?
    @Published private(set) var recentBusy = false

    func page(_ url: String, fresh: Bool = false) async throws -> MusicWeb.Page {
        if !fresh, let p = pages[url], Date().timeIntervalSince(p.at) < 600 { return p.page }
        let r = try await LaptopMusic.shared.call("WEB \(LaptopMusic.b64(url))", MusicWeb.Page.self)
        if r.ok { pages[url] = (r, Date()) }
        return r
    }

    @Published private(set) var home: MusicWeb.Page?
    private var homeAt = Date.distantPast

    func loadHome(fresh: Bool = false, again: Bool = false) async throws -> MusicWeb.Page {
        if !fresh, !again, let h = home, h.pending != true, Date().timeIntervalSince(homeAt) < 600 { return h }
        let r = try await LaptopMusic.shared.call(fresh ? "HOME fresh" : "HOME", MusicWeb.Page.self)
        if r.ok { home = r; homeAt = Date(); MusicLocal.shared.learnName(from: r) }
        return r
    }

    func loadRecentAdded() async {
        guard recentAdded == nil, !recentBusy else { return }
        recentBusy = true
        defer { recentBusy = false }
        var n = 0
        repeat {
            if let r = try? await LaptopMusic.shared.call("NAV \(LaptopMusic.b64("보관함\u{1f}최근 추가된 항목"))", LaptopMusic.Page.self), r.ok {
                recentAdded = r
                return
            }
            n += 1
        } while await MusicRetry.wait(n)
    }

    @Published private(set) var navBusy = false
    @Published private(set) var navProblem = ""

    func loadNav() async {
        guard LaptopMusic.shared.nav.isEmpty, !navBusy else { return }
        navBusy = true
        navProblem = ""
        defer { navBusy = false }
        var why = ""
        var n = 0
        repeat {
            do {
                let r = try await LaptopMusic.shared.call("LIB", LaptopMusic.Nav.self)
                if r.ok {
                    LaptopMusic.shared.nav = r.items ?? []
                    return
                }
                why = r.note ?? "보관함을 불러올 수 없어요"
            } catch {
                why = "노트북에 연결할 수 없어요. 같은 Wi-Fi인지 확인해 주세요"
            }
            n += 1
        } while await MusicRetry.wait(n)
        if !Task.isCancelled, LaptopMusic.shared.nav.isEmpty { navProblem = why }
    }
}

enum MusicRetry {
    private static let waits: [UInt64] = [3, 6, 12, 25, 45]

    static func wait(_ n: Int) async -> Bool {
        guard waits.indices.contains(n - 1) else { return false }
        try? await Task.sleep(nanoseconds: waits[n - 1] * 1_000_000_000)
        return !Task.isCancelled
    }
}

@MainActor final class NavThumbs: ObservableObject {
    static let shared = NavThumbs()
    @Published private(set) var images: [String: UIImage] = [:]
    private var asked: Set<String> = []

    func icon(_ n: LaptopMusic.NavItem) -> UIImage? {
        guard let a = n.a, let url = URL(string: a) else { return nil }
        if let i = images[a] { return i }
        if !asked.contains(a) {
            asked.insert(a)
            Task { await load(a, url) }
        }
        return nil
    }

    private func load(_ key: String, _ url: URL) async {
        guard let res = try? await URLSession.shared.data(from: url), let img = UIImage(data: res.0) else { return }
        let size = CGSize(width: 28, height: 28)
        let out = UIGraphicsImageRenderer(size: size).image { _ in
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 5).addClip()
            img.draw(in: CGRect(origin: .zero, size: size))
        }
        images[key] = out.withRenderingMode(.alwaysOriginal)
    }
}

@MainActor enum SideMark {
    static let blue = UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor(red: 63 / 255, green: 142 / 255, blue: 247 / 255, alpha: 1) : .systemBlue
    }
    private static var made: [String: UIImage] = [:]

    static func icon(_ symbol: String, dark: Bool) -> UIImage? {
        let key = symbol + (dark ? "|d" : "|l")
        if let i = made[key] { return i }
        let look = UIImage.SymbolConfiguration(textStyle: .body, scale: .large)
        let color = blue.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        let i = UIImage(systemName: symbol, withConfiguration: look)?.withTintColor(color, renderingMode: .alwaysOriginal)
        made[key] = i
        return i
    }
}


private struct MusicCloseKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
extension EnvironmentValues {
    var musicClose: (() -> Void)? {
        get { self[MusicCloseKey.self] }
        set { self[MusicCloseKey.self] = newValue }
    }
}

private struct MusicAlbumBaseKey: EnvironmentKey { static let defaultValue: UIColor? = nil }
extension EnvironmentValues {
    var musicAlbumBase: UIColor? {
        get { self[MusicAlbumBaseKey.self] }
        set { self[MusicAlbumBaseKey.self] = newValue }
    }
}

private struct MusicArtistBaseKey: EnvironmentKey { static let defaultValue: UIColor? = nil }
extension EnvironmentValues {
    var musicArtistBase: UIColor? {
        get { self[MusicArtistBaseKey.self] }
        set { self[MusicArtistBaseKey.self] = newValue }
    }
}

private struct MusicCloseButton: ViewModifier {
    @Environment(\.musicClose) private var close
    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if let close {
                    Button(action: close) { Image(systemName: "xmark") }
                        .accessibilityLabel("닫기")
                }
            }
        }
    }
}

extension View {
    func musicCloseButton() -> some View { modifier(MusicCloseButton()) }

    @ViewBuilder func musicTabTitle(_ on: Bool = true, title: String = "") -> some View {
        if on, !title.isEmpty, #available(iOS 26.0, *) {
            self.navigationBarTitleDisplayMode(.inline)
                .toolbar(.hidden, for: .navigationBar)
        } else if on, #available(iOS 17.0, *) { self.toolbarTitleDisplayMode(.inlineLarge) }
        else { self.navigationBarTitleDisplayMode(.inline) }
    }
}

extension View {
    @ViewBuilder func musicPageTitle(wideBig: Bool, phoneBig: Bool) -> some View {
        if phoneBig { self.navigationBarTitleDisplayMode(.large) } else { self.musicTabTitle(wideBig) }
    }
}

struct MusicTabHeading: View {
    let title: String
    var on = true
    var lead: CGFloat = 20
    @Environment(\.musicClose) private var close

    var body: some View {
        if on, #available(iOS 26.0, *) {
            TitleRow(title: title, symbol: "xmark", name: "닫기", action: close)
                .padding(.horizontal, lead)
                .padding(.top, 6)
                .padding(.bottom, 4)
        }
    }
}

struct TitleRow: View {
    let title: String
    let symbol: String
    let name: String
    let action: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.largeTitle.weight(.bold)).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let action {
                Button(action: action) {
                    Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(.primary)
                        .frame(width: 44, height: 44).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glass(Circle(), interactive: true)
                .accessibilityLabel(name)
            }
        }
    }
}

private struct PopWhenAsked: UIViewRepresentable {
    static let asked = Notification.Name("music.popToRoot")

    static func again(type: Bool) {
        NotificationCenter.default.post(name: asked, object: nil, userInfo: ["type": type])
    }

    final class Probe: UIView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            NotificationCenter.default.addObserver(self, selector: #selector(pop), name: PopWhenAsked.asked, object: nil)
        }
        required init?(coder: NSCoder) { fatalError() }

        @objc private func pop(_ note: Notification) {
            var r: UIResponder? = self
            while let x = r {
                if let nav = (x as? UIViewController)?.navigationController {
                    guard nav.view.window != nil else { return }
                    if nav.viewControllers.count > 1 {
                        nav.popToRootViewController(animated: true)
                    } else if nav.transitionCoordinator == nil {
                        let away = toTop(nav)
                        guard note.userInfo?["type"] as? Bool == true else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + (away ? 0.4 : 0)) {
                            NotificationCenter.default.post(name: MusicBrowser.typeAsked, object: nil)
                        }
                    }
                    return
                }
                r = x.next
            }
        }

        private func toTop(_ nav: UINavigationController) -> Bool {
            guard let page = nav.topViewController?.view else { return false }
            var line: [UIView] = [page]
            while !line.isEmpty {
                let v = line.removeFirst()
                if let s = v as? UIScrollView, s.bounds.height > page.bounds.height / 2 {
                    let top = -s.adjustedContentInset.top
                    guard s.contentOffset.y > top + 1 else { return false }
                    s.setContentOffset(CGPoint(x: s.contentOffset.x, y: top), animated: !UIAccessibility.isReduceMotionEnabled)
                    return true
                }
                line += v.subviews
            }
            return false
        }
    }

    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ v: Probe, context: Context) {}
}

struct MusicStack<C: View>: View {
    var active = false
    @ViewBuilder let content: () -> C
    @ObservedObject private var shell = MusicShell.shared
    @State private var go: LaptopMusic.GoRequest?
    @State private var goOn = false

    private var linked: some View {
        content().musicCloseButton()
            .background(NavigationLink(destination: Group { if let g = go { MusicWebPage(url: g.url, title: g.title, focus: g.song).id(g.id) } },
                                       isActive: $goOn) { EmptyView() }.hidden())
            .background(PopWhenAsked().accessibilityHidden(true))
            .onAppear { take(shell.goRequest) }
            .onChange(of: shell.goRequest) { take($0) }
    }

    private func take(_ r: LaptopMusic.GoRequest?) {
        guard active, let r else { return }
        shell.goRequest = nil
        go = r
        goOn = true
    }

    var body: some View {
        if #available(iOS 16.0, *) {
            NavigationStack { linked }
        } else {
            NavigationView { linked }.navigationViewStyle(.stack)
        }
    }
}

struct MusicRoot: View {
    enum Pick: Hashable { case home, new, radio, library, search, nav(String, String) }
    var startWithPlayer = false
    @State private var pick: Pick = .home
    @State private var started = false
    @State private var showPlayer = false
    private let music = LaptopMusic.shared
    @ObservedObject private var shell = MusicShell.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if #available(iOS 18.0, *) {
                MusicTabsModern(pick: $pick, open: open)
            } else {
                legacy
            }
        }
        .environment(\.musicClose, { dismiss() })
        .musicPlayer($showPlayer)
        .task { await MusicWebStore.shared.loadNav() }
        .task { await MusicWebStore.shared.loadRecentAdded() }
        .onChange(of: shell.goRequest) { r in if r != nil, case .nav = pick { pick = .home } }
        .onAppear {
            music.watch(true)
            music.loadModes()
            if startWithPlayer, !started {
                started = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { open(nil) }
            }
        }
        .onDisappear { music.watch(false) }
    }

    private func open(_ pane: String?) {
        MusicPlayer.startPane = pane
        showPlayer = true
    }

    private var legacy: some View {
        TabView(selection: Binding(get: { pick }, set: { new in
            if new == pick { PopWhenAsked.again(type: PadLinkPadApp.isPhone && new == .search) } else { pick = new }
        })) {
            MusicStack(active: pick == .home) { MusicHomeTab() }
                .tabItem { Label("홈", systemImage: "house.fill") }.tag(Pick.home)
            MusicStack(active: pick == .new) { MusicWebPage(url: "/kr/new", title: "새로운 음악", root: true) }
                .tabItem { Label("새로운 음악", systemImage: "square.grid.2x2.fill") }.tag(Pick.new)
            MusicStack(active: pick == .radio) { MusicWebPage(url: "/kr/radio", title: "라디오", root: true) }
                .tabItem { Label("라디오", systemImage: "dot.radiowaves.left.and.right") }.tag(Pick.radio)
            MusicStack(active: pick == .library) { MusicLibraryTab() }
                .tabItem { Label("보관함", systemImage: "square.stack.fill") }.tag(Pick.library)
            MusicStack(active: pick == .search) { MusicBrowser() }
                .tabItem { Label("검색", systemImage: "magnifyingglass") }.tag(Pick.search)
        }
    }

}

@available(iOS 18.0, *)
private struct BarPlaceReader: View {
    let live: Bool
    @Binding var folded: Bool
    @Environment(\.tabBarPlacement) private var now
    private static var since = Date()
    private static var flips = 0
    private static var told = false

    private func note(_ p: TabBarPlacement?) {
        guard live, let p, p == .topBar || p == .sidebar, folded != (p == .topBar) else { return }
        folded = p == .topBar
    }

    private static func count() {
        guard !told else { return }
        if Date().timeIntervalSince(since) > 10 { since = Date(); flips = 0 }
        flips += 1
        if flips == 40 { told = true; event("음악 막대: 자리 값이 10초 안에 40번 바뀜") }
    }

    var body: some View {
        Color.clear.accessibilityHidden(true)
            .onAppear { note(now) }
            .onChange(of: now) { _, new in
                Self.count()
                note(new)
            }
    }
}

@available(iOS 18.0, *)
@MainActor private enum BarTitle {
    private static var names: [ObjectIdentifier: String] = [:]

    private static func find(_ c: UIViewController?) -> UITabBarController? {
        guard let c else { return nil }
        if let t = c as? UITabBarController { return t }
        for k in c.children { if let t = find(k) { return t } }
        return find(c.presentedViewController)
    }

    static func settle(folded: Bool, want: [String: String]) async {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        guard let bar = windows.compactMap({ find($0.rootViewController) }).first else {
            event("음악 막대: 탭 막대를 못 찾음")
            return
        }
        var seen: [String] = []
        for g in bar.tabs.compactMap({ $0 as? UITabGroup }) {
            let id = ObjectIdentifier(g), was = g.title
            if want[was] != nil { names[id] = was }
            if let name = names[id], let to = want[name], to != was {
                g.title = to
                seen.append("「\(was)」→「\(to)」 직접 바꿈")
            } else {
                seen.append("「\(was)」")
            }
        }
        event("음악 막대: \(folded ? "접음" : "폄"), 묶음 글 \(seen.joined(separator: "·"))")
        if folded { await paint(bar, want.filter { $0.key != $0.value }) }
    }

    private static func paint(_ bar: UITabBarController, _ names: [String: String]) async {
        guard !names.isEmpty else { return }
        let start = Date()
        var count = 0, last = 0, cutUntil = 0
        var chain = ""
        while Date().timeIntervalSince(start) < 1.5, !Task.isCancelled {
            for l in labels(bar.view.window) {
                guard let text = l.text else { continue }
                let mine = painted.object(forKey: l) as? [String] ?? []
                let group: String = mine.count == 2 && mine[1] == text ? mine[0] : text
                guard let to = names[group], to != text else { continue }
                painted.setObject([group, to] as NSArray, forKey: l)
                l.text = to
                widen(l)
                count += 1
                last = Int(Date().timeIntervalSince(start) * 1000)
            }
            let cut = labels(bar.view.window).filter { l in
                (painted.object(forKey: l) as? [String])?.last == l.text && l.intrinsicContentSize.width > l.bounds.width + 1
            }
            if !cut.isEmpty {
                cutUntil = Int(Date().timeIntervalSince(start) * 1000)
                cut.forEach { widen($0) }
                if chain.isEmpty, let l = cut.first { chain = parents(l) }
            }
            try? await Task.sleep(nanoseconds: 16_000_000)
        }
        event("음악 막대: 글자 \(count)번 바꿈, 마지막 \(last)ms" + (cutUntil > 0 ? ", \(cutUntil)ms까지 잘림(\(chain))" : ""))
    }

    private static func widen(_ l: UILabel) {
        l.invalidateIntrinsicContentSize()
        var up: UIView? = l.superview
        for _ in 0..<12 {
            guard let v = up, !(v is UIWindow) else { return }
            v.invalidateIntrinsicContentSize()
            v.setNeedsLayout()
            if let list = v as? UICollectionView { list.collectionViewLayout.invalidateLayout() }
            up = v.superview
        }
    }

    private static func parents(_ l: UILabel) -> String {
        var names: [String] = []
        var up: UIView? = l.superview
        while let v = up, names.count < 7 {
            names.append("\(type(of: v)) \(Int(v.bounds.width))")
            up = v.superview
        }
        return "글 \(Int(l.intrinsicContentSize.width))/\(Int(l.bounds.width)) < " + names.joined(separator: " < ")
    }

    private static let painted = NSMapTable<UILabel, NSArray>.weakToStrongObjects()

    private static func labels(_ window: UIWindow?) -> [UILabel] {
        guard let window else { return [] }
        var found: [UILabel] = []
        func walk(_ v: UIView) {
            guard !(v is UINavigationBar) else { return }
            let r = v.convert(v.bounds, to: nil)
            if r.minY > 130 { return }
            if let l = v as? UILabel, r.midY < 110, r.midX > window.bounds.width / 4 { found.append(l) }
            for k in v.subviews { walk(k) }
        }
        walk(window)
        return found
    }
}

@available(iOS 18.0, *)
private struct MusicTabsModern: View {
    @Binding var pick: MusicRoot.Pick
    let open: (String?) -> Void
    @ObservedObject private var shell = MusicShell.shared
    @ObservedObject private var thumbs = NavThumbs.shared
    @ObservedObject private var local = MusicLocal.shared
    @ObservedObject private var tint = MusicTint.shared
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.colorScheme) private var scheme
    @AppStorage("musicTabCustomization") private var custom: TabViewCustomization
    private var wide: Bool { size == .regular }
    @State private var folded = false
    @State private var last: [String: String] = [:]
    private func sectionName(_ group: String) -> String { folded ? last[group] ?? group : group }
    private var barNames: [String: String] {
        ["보관함": sectionName("보관함"), "플레이리스트": sectionName("플레이리스트")]
    }
    private func place(_ p: MusicRoot.Pick) -> some View { BarPlaceReader(live: pick == p, folded: $folded) }
    private var libItems: [LaptopMusic.NavItem] { shell.nav.filter { $0.g == "보관함" } }
    private var lists: [LaptopMusic.NavItem] { MusicListOrder.sorted(shell.nav, local) }

    private var picking: Binding<MusicRoot.Pick> {
        Binding(get: { pick }, set: { new in
            if new == pick { PopWhenAsked.again(type: !wide && new == .search) } else { pick = new }
        })
    }

    @ViewBuilder private func mark(_ symbol: String, _ p: MusicRoot.Pick) -> some View {
        if wide, !folded, pick != p, let i = SideMark.icon(symbol, dark: scheme == .dark) {
            Image(uiImage: i)
        } else {
            Image(systemName: symbol)
        }
    }

    private func side(_ title: String, _ symbol: String, _ p: MusicRoot.Pick) -> some View {
        Label { Text(title) } icon: { mark(symbol, p) }
    }

    var body: some View {
        let _ = MotionMeter.shared.drew("뼈대")
        TabView(selection: picking) {
            if wide {
                Tab(value: MusicRoot.Pick.search, role: .search) {
                    MusicStack(active: pick == .search) { MusicBrowser() }.background(place(.search))
                } label: { side("검색", "magnifyingglass", .search) }
                .customizationID("music.search")
            }
            Tab(value: MusicRoot.Pick.home) {
                MusicStack(active: pick == .home) { MusicHomeTab() }.background(place(.home))
            } label: { side("홈", wide ? "house" : "house.fill", .home) }
            .customizationID("music.home")
            Tab(value: MusicRoot.Pick.new) {
                MusicStack(active: pick == .new) { MusicWebPage(url: "/kr/new", title: "새로운 음악", root: true) }.background(place(.new))
            } label: { side("새로운 음악", wide ? "square.grid.2x2" : "square.grid.2x2.fill", .new) }
            .customizationID("music.new")
            Tab(value: MusicRoot.Pick.radio) {
                MusicStack(active: pick == .radio) { MusicWebPage(url: "/kr/radio", title: "라디오", root: true) }.background(place(.radio))
            } label: { side("라디오", "dot.radiowaves.left.and.right", .radio) }
            .customizationID("music.radio")
            if !wide {
                Tab("보관함", systemImage: "music.note.square.stack.fill", value: MusicRoot.Pick.library) {
                    MusicStack(active: pick == .library) { MusicLibraryTab() }
                }
                .customizationID("music.library")
                Tab("검색", systemImage: "magnifyingglass", value: MusicRoot.Pick.search, role: .search) {
                    MusicStack(active: pick == .search) { MusicBrowser() }.background(place(.search))
                }
                .customizationID("music.search")
            }
            if wide {
                TabSection(sectionName("보관함")) {
                    ForEach(libItems, id: \.self) { n in
                        Tab(value: MusicRoot.Pick.nav(n.g, n.t)) {
                            MusicStack { MusicPageView(source: .nav(n.g, n.t), title: n.t) }.background(place(.nav(n.g, n.t)))
                        } label: { side(n.t, MusicBrowser.navSymbol(n), .nav(n.g, n.t)) }
                        .customizationID("music.nav.\(n.t)")
                        .defaultVisibility(.hidden, for: .tabBar)
                    }
                }
                .customizationID("music.section.library.v2")
                .defaultVisibility(.hidden, for: .tabBar)
                TabSection(sectionName("플레이리스트")) {
                    ForEach(lists, id: \.self) { n in
                        Tab(value: MusicRoot.Pick.nav(n.g, n.t)) {
                            MusicStack { MusicPageView(source: .nav(n.g, n.t), title: n.t) }.background(place(.nav(n.g, n.t)))
                        } label: {
                            Label {
                                Text(n.t)
                            } icon: {
                                if let i = thumbs.icon(n) { Image(uiImage: i) } else { mark(MusicBrowser.navSymbol(n), .nav(n.g, n.t)) }
                            }
                        }
                        .customizationID("music.list.\(n.t)")
                        .defaultVisibility(.hidden, for: .tabBar)
                    }
                }
                .customizationID("music.section.lists.v2")
                .defaultVisibility(.hidden, for: .tabBar)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tint(wide ? Color(uiColor: SideMark.blue) : nil)
        .tabViewCustomization($custom)
        .onChange(of: pick) { _, new in if case .nav(let g, let t) = new { last[g] = t } }
        .task(id: barNames) {
            guard !last.isEmpty else { return }
            await BarTitle.settle(folded: folded, want: barNames)
        }
        .tabViewSidebarBottomBar {
            if wide, let me = local.me {
                HStack(spacing: 12) {
                    Circle().fill(Color.black).frame(width: 32, height: 32)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
                        .accessibilityHidden(true)
                    Text(me).font(.body).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
        .background {
            ZStack {
                tint.sidebar ?? Color.clear
                if let f = tint.artist { ArtistBackdrop(field: f) }
                if let w = tint.wide { ArtistWideBackdrop(wide: w) }
            }
            .ignoresSafeArea()
        }
        .task(id: wide) {
            guard wide else { return }
            await MusicLocal.shared.load()
            if local.me == nil { _ = try? await MusicWebStore.shared.loadHome() }
        }
        .modifier(MusicAccessoryMod(open: open))
    }
}

private struct MusicAccessoryMod: ViewModifier {
    let open: (String?) -> Void
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .tabViewBottomAccessory { MusicAccessoryBar(open: open) }
                .tabBarMinimizeBehavior(.onScrollDown)
                .environment(\.musicAccessory, true)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

#if compiler(>=6.2)
@available(iOS 26.0, *)
private struct MusicAccessoryBar: View {
    let open: (String?) -> Void
    @ObservedObject private var music = LaptopMusic.shared
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Environment(\.horizontalSizeClass) private var size

    private var state: String { music.now?.state ?? "none" }
    private var hasTrack: Bool { state == "playing" || state == "paused" || music.loadingPlay }
    private var playing: Bool { music.shownPlays }

    var body: some View {
        if size == .regular && placement != .inline { pad.frame(height: 64).frame(maxWidth: 690) } else { phone }
    }

    private func idleRow(art: CGFloat) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: art * 0.16, style: .continuous).fill(Color.secondary.opacity(0.15))
                .overlay(Image(systemName: "music.note").foregroundStyle(.secondary))
                .frame(width: art, height: art)
                .accessibilityHidden(true)
            Text(idleText).font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    private var idleText: String { music.trouble.isEmpty ? "재생 중이 아님" : music.trouble }

    private func swipe<Title: View, Artist: View>(spacing: CGFloat = 1, @ViewBuilder title: @escaping (SongName) -> Title,
                                                  @ViewBuilder artist: @escaping (String) -> Artist) -> some View {
        TitleSwipe(now: SongName(title: music.shownTitle, artist: music.shownArtist), spacing: spacing,
                   beside: { music.neighbor($0) }, skip: { music.key($0 ? "next" : "prev") },
                   title: title,
                   artist: { artist(music.trouble.isEmpty ? $0.artist : music.trouble) },
                   over: { EmptyView() })
    }

    private func key(_ symbol: String, _ label: String, size: CGFloat, width: CGFloat = 40, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size)).foregroundStyle(on ? Color.accentColor : Color.primary)
                .frame(width: width, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var pad: some View {
        HStack(spacing: 4) {
            key("shuffle", "임의 재생", size: 15, on: music.shuffle) { music.toggleShuffle() }
            key("backward.fill", "이전 곡", size: 21) { music.key("prev") }
            key(playing ? "pause.fill" : "play.fill", playing ? "일시정지" : "재생", size: 34) { music.key("toggle") }
            key("forward.fill", "다음 곡", size: 21) { music.key("next") }
            key(music.repeatMode == "one" ? "repeat.1" : "repeat", "반복", size: 15, on: music.repeatMode != "off") { music.cycleRepeat() }
            Group {
                if hasTrack {
                    HStack(spacing: 8.5) {
                        ZStack {
                            Color.secondary.opacity(0.15)
                            if let img = music.shownArt { Image(uiImage: img).resizable().scaledToFill() }
                        }
                        .frame(width: 46, height: 46)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            if music.blankLoading {
                                Text("로드 중…").font(.subheadline).lineLimit(1)
                            } else {
                                swipe(spacing: 0) { song in
                                    MarqueeText(text: song.title, font: .subheadline).id(song.title)
                                } artist: { sub in
                                    Text(sub).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { open(nil) }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("플레이어를 열어요")
                    .accessibilityAction(named: Text("다음 곡")) { music.key("next") }
                    .accessibilityAction(named: Text("이전 곡")) { music.key("prev") }
                } else {
                    idleRow(art: 46)
                }
            }
            .padding(.leading, 5)
            .frame(maxWidth: .infinity)
            key("ellipsis", "더 보기", size: 20, width: 44) { open(nil) }
            key("quote.bubble", "가사", size: 20, width: 44) { open("lyrics") }
            key("list.bullet", "재생 대기", size: 20, width: 44) { open("queue") }
        }
        .padding(.leading, 13)
        .padding(.trailing, 19)
    }

    private var inline: Bool { placement == .inline }

    private var phone: some View {
        HStack(spacing: 0) {
            HStack(spacing: inline ? 8 : 9) {
                ZStack {
                    Color.secondary.opacity(0.15)
                    if let img = music.shownArt {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        Image(systemName: "music.note").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    if !hasTrack {
                        Text(idleText).font(Self.appFont(.subheadline, .semibold)).foregroundStyle(.secondary).lineLimit(1)
                    } else if music.blankLoading {
                        Text("로드 중…").font(Self.appFont(.subheadline, .semibold)).lineLimit(1)
                    } else {
                        swipe { song in
                            MarqueeText(text: song.title, font: Self.appFont(.subheadline, .semibold))
                                .id("\(inline)|\(song.title)")
                        } artist: { sub in
                            Text(sub).font(Self.appFont(.caption1, .regular)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
            .onTapGesture { open(nil) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("플레이어를 열어요")
            .accessibilityAction(named: Text("다음 곡")) { music.key("next") }
            .accessibilityAction(named: Text("이전 곡")) { music.key("prev") }
            Button { music.key("toggle") } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill").font(.title3)
                    .frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .padding(.leading, 6)
            .accessibilityLabel(playing ? "일시정지" : "재생")
            if !inline {
                Button { music.key("next") } label: {
                    Image(systemName: "forward.fill").font(.title3)
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .padding(.leading, 8)
                .accessibilityLabel("다음 곡")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .padding(.leading, inline ? 15 : 16)
        .padding(.trailing, inline ? 11 : 12)
    }

    static func appFont(_ style: UIFont.TextStyle, _ weight: UIFont.Weight) -> Font {
        let t = UITraitCollection(preferredContentSizeCategory: UIApplication.shared.preferredContentSizeCategory)
        let pt = UIFont.preferredFont(forTextStyle: style, compatibleWith: t).pointSize
        return Font(UIFont.systemFont(ofSize: pt, weight: weight))
    }
}
#endif


struct MusicHomeTab: View {
    private let music = LaptopMusic.shared
    @ObservedObject private var past = MusicPast.shared
    @ObservedObject private var store = MusicWebStore.shared
    @Environment(\.horizontalSizeClass) private var size
    @State private var width: CGFloat = UIScreen.main.bounds.width
    @State private var problem = ""
    @State private var loading = false
    @State private var retrying = false
    private var wide: Bool { size == .regular }

    private var recent: [LaptopMusic.Item] {
        var seen = Set<String>()
        return music.history.reversed().filter { seen.insert("\($0.t)\u{1f}\($0.s)").inserted }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                MusicTabHeading(title: "홈", on: !wide, lead: MusicMetrics.lead(wide))
                if let p = store.home, let sections = p.sections, !sections.isEmpty {
                    ForEach(Array(sections.enumerated()), id: \.offset) { _, s in
                        MusicShelf(section: s, width: width)
                    }
                } else if loading, !retrying {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                } else {
                    waitingRows
                    historyShelf
                }
                Color.clear.frame(height: 24)
            }
            .background(GeometryReader { g in
                Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { width = $0 }
            })
        }
        .navigationTitle("홈")
        .musicTabTitle(!wide, title: "홈")
        .modifier(MusicToast())
        .onAppear { music.loadHistory() }
        .task { await load() }
    }

    @ViewBuilder private var waitingRows: some View {
        if loading, problem.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 20)
        }
        if !problem.isEmpty {
            MusicProblemRow(text: problem, busy: loading) { Task { await load(fresh: true) } }
                .padding(.horizontal, MusicMetrics.lead(wide))
                .padding(.top, 20)
        }
    }

    @ViewBuilder private var historyShelf: some View {
        if !recent.isEmpty {
            MusicShelfTitle(title: "최근 재생한 음악")
            MusicHScroll {
                ForEach(recent) { it in
                    Button { music.playHistory(it, home: true) } label: {
                        MusicCardLabel(title: it.t, sub: it.s, explicit: it.e == true, round: false, width: MusicMetrics.card(wide)) {
                            ZStack {
                                Color(.tertiarySystemFill)
                                if let a = it.a, let url = URL(string: a) { CoverImage(url: url) }
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("노트북에서 재생해요")
                }
            }
        }
    }

    @MainActor private func load(fresh: Bool = false) async {
        while loading, !fresh, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard !loading, !Task.isCancelled else { return }
        loading = store.home == nil
        problem = ""
        defer { loading = false; retrying = false }
        var why = ""
        var n = 0
        repeat {
            do {
                var p = try await store.loadHome(fresh: fresh && n == 0)
                if p.ok {
                    problem = ""
                    var tries = 0
                    while p.pending == true, tries < 10 {
                        tries += 1
                        try await Task.sleep(nanoseconds: 3_000_000_000)
                        p = try await store.loadHome(fresh: false, again: true)
                    }
                    return
                }
                why = p.note ?? "노트북 Apple Music 홈을 불러올 수 없어요"
                problem = ""
            } catch is CancellationError {
                return
            } catch {
                why = "노트북에 연결할 수 없어요. 같은 Wi-Fi인지 확인해 주세요"
                if store.home == nil, !Task.isCancelled { problem = why }
            }
            guard store.home == nil, !Task.isCancelled else { return }
            retrying = true
            n += 1
        } while await MusicRetry.wait(n)
        if store.home == nil, !Task.isCancelled { problem = why }
    }
}


struct MusicLibraryTab: View {
    @ObservedObject private var shell = MusicShell.shared
    @ObservedObject private var store = MusicWebStore.shared
    @State private var target: LaptopMusic.Item?
    @State private var go = false
    @Environment(\.horizontalSizeClass) private var size

    private func row(_ t: String, _ symbol: String) -> some View {
        HStack(spacing: 16.3) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.primary).frame(width: 22).accessibilityHidden(true)
            Text(t).font(.body)
        }
        .frame(minHeight: phone ? 51.5 : 40)
    }

    private let phone = PadLinkPadApp.isPhone
    private var rowInsets: EdgeInsets? {
        guard phone else { return nil }
        let side = MusicRowInsets.lead(false)
        return EdgeInsets(top: 0, leading: side, bottom: 0, trailing: side)
    }
    private var shelves: [LaptopMusic.NavItem] {
        shell.nav.filter { $0.g == "보관함" && !(phone && $0.t == "최근 추가된 항목") }
    }

    @ViewBuilder private var shelfRows: some View {
        NavigationLink(destination: MusicPlaylistList()) { row("플레이리스트", "music.note.list") }
            .listRowInsets(rowInsets)
        ForEach(shelves, id: \.self) { n in
            NavigationLink(destination: MusicPageView(source: .nav(n.g, n.t), title: n.t)) { row(n.t, MusicBrowser.navSymbol(n)) }
                .listRowInsets(rowInsets)
        }
    }

    var body: some View {
        List {
            if size != .regular {
                MusicTabHeading(title: "보관함")
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }
            Section {
                shelfRows
                waitingRow
            }
            recentSection
        }
        .listStyle(.plain)
        .navigationTitle("보관함")
        .musicTabTitle(size != .regular, title: "보관함")
        .modifier(MusicToast())
        .task { await store.loadRecentAdded() }
        .task { await store.loadNav() }
    }

    private var waiting: Bool {
        if shell.nav.isEmpty && store.navBusy { return true }
        return store.recentAdded == nil && store.recentBusy
    }

    @ViewBuilder private var waitingRow: some View {
        if !store.navProblem.isEmpty, shell.nav.isEmpty, !store.navBusy {
            MusicProblemRow(text: store.navProblem) {
                Task { await store.loadNav() }
                Task { await store.loadRecentAdded() }
            }
        } else if waiting {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
                .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder private var recentSection: some View {
        if let p = store.recentAdded, let items = p.items, !items.isEmpty {
            Section {
                recentGrid(p, items)
            } header: {
                Text("최근 추가된 항목").font(.title2.weight(.bold)).foregroundColor(.primary).textCase(nil)
            }
        }
    }

    private func recentGrid(_ p: LaptopMusic.Page, _ items: [LaptopMusic.Item]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12.3), GridItem(.flexible(), spacing: 12.3)], spacing: 20) {
            ForEach(items) { it in
                Button { target = it; go = true } label: {
                    MusicGridCell(title: it.t, sub: it.s, explicit: it.e == true, art: it.a)
                }
                .buttonStyle(.plain)
            }
        }
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20))
        .background(NavigationLink(destination: openDestination(p), isActive: $go) { EmptyView() }.hidden())
    }

    @ViewBuilder private func openDestination(_ p: LaptopMusic.Page) -> some View {
        if let t = target { MusicPageView(source: .open(p.ctx ?? "", t), title: t.t) }
    }
}

enum MusicListOrder {
    static let everything = "모든 플레이리스트"

    private static func group(_ t: String) -> Int {
        guard let c = t.unicodeScalars.first else { return 3 }
        if (0xAC00...0xD7A3).contains(c.value) || (0x3131...0x318E).contains(c.value) { return 1 }
        return CharacterSet.letters.contains(c) ? 2 : 3
    }

    static func sorted(_ nav: [LaptopMusic.NavItem], _ local: MusicLocal) -> [LaptopMusic.NavItem] {
        let pinned = [everything, "즐겨찾는 노래"]
        let all: [LaptopMusic.NavItem] = nav.filter { $0.g == "플레이리스트" }
        var ranks: [String: Int] = [:]
        if !local.playlists.isEmpty { for n in all { ranks[n.t] = local.rank(n.t) } }
        return all.sorted { a, b in
            let pa = pinned.firstIndex(of: a.t) ?? 9, pb = pinned.firstIndex(of: b.t) ?? 9
            if pa != pb { return pa < pb }
            let ra = ranks[a.t] ?? Int.max, rb = ranks[b.t] ?? Int.max
            if ra != rb { return ra < rb }
            let ga = group(a.t), gb = group(b.t)
            if ga != gb { return ga < gb }
            return a.t.localizedCaseInsensitiveCompare(b.t) == .orderedAscending
        }
    }
}

struct MusicPlaylistList: View {
    @ObservedObject private var shell = MusicShell.shared
    @ObservedObject private var local = MusicLocal.shared
    private let phone = PadLinkPadApp.isPhone

    private var lists: [LaptopMusic.NavItem] {
        guard phone else { return shell.nav.filter { $0.g == "플레이리스트" } }
        return MusicListOrder.sorted(shell.nav, local).filter { $0.t != MusicListOrder.everything }
    }

    var body: some View {
        List {
            ForEach(lists, id: \.self) { n in
                NavigationLink(destination: MusicPageView(source: .nav(n.g, n.t), title: n.t)) {
                    HStack(spacing: 12) {
                        ZStack {
                            Color(.tertiarySystemFill)
                            if let a = n.a, let url = URL(string: a) {
                                CoverImage(url: url)
                            } else {
                                Image(systemName: MusicBrowser.navSymbol(n)).foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .accessibilityHidden(true)
                        Text(n.t).font(.body)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("플레이리스트")
        .musicPageTitle(wideBig: false, phoneBig: phone)
        .modifier(MusicToast())
        .task { if phone { await MusicLocal.shared.load() } }
    }
}


enum MusicMetrics {
    static func lead(_ wide: Bool) -> CGFloat { MusicRowInsets.lead(wide) }
    static func card(_ wide: Bool) -> CGFloat { wide ? 189 : 139.33 }
    static func gap(_ wide: Bool) -> CGFloat { wide ? 20 : 12.33 }
    static func column(_ wide: Bool, _ width: CGFloat) -> CGFloat {
        wide ? max(280, (width - lead(true) * 2 - gap(true) * 2) / 3 - 20) : (width - 40) * 0.83
    }
}

struct MusicShelfTitle: View {
    let title: String
    var more: String? = nil
    var compact = false
    var artist = false
    var rows = false
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.musicArtistBase) private var paint

    private var font: Font { artist || (compact && size != .regular) ? .title3 : .title2 }

    private var label: some View {
        HStack(spacing: 4) {
            Text(title).font(font.weight(.bold)).foregroundColor(.primary)
            if more != nil {
                Image(systemName: "chevron.right").font((artist ? Font.body : .title3).weight(.semibold))
                    .foregroundColor(paint.map { MusicWeb.lift($0, 134) } ?? .secondary).accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }

    var body: some View {
        Group {
            if let more, !more.isEmpty {
                NavigationLink(destination: MusicWebPage(url: more, title: title)) { label }.buttonStyle(.plain)
            } else {
                label
            }
        }
        .padding(.horizontal, MusicMetrics.lead(size == .regular))
        .padding(.top, artist ? (PadLinkPadApp.isPhone ? 29 : 32) : 24)
        .padding(.bottom, artist ? (rows ? 8.5 : 12.5) : 10)
    }
}

struct MusicHScroll<C: View>: View {
    @ViewBuilder let content: () -> C
    @Environment(\.horizontalSizeClass) private var size
    var body: some View {
        let wide = size == .regular
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: MusicMetrics.gap(wide)) { content() }
                .shelfLayout()
                .padding(.horizontal, MusicMetrics.lead(wide))
        }
        .shelfSnap()
    }
}

extension View {
    @ViewBuilder func shelfSnap() -> some View {
        if #available(iOS 17.0, *) { scrollTargetBehavior(.viewAligned) } else { self }
    }
    @ViewBuilder func shelfLayout() -> some View {
        if #available(iOS 17.0, *) { scrollTargetLayout() } else { self }
    }
}

struct MusicCardLabel<Art: View>: View {
    let title: String
    let sub: String
    var explicit = false
    var round = false
    let width: CGFloat
    var ratio: CGFloat = 1
    var gap: CGFloat = 2
    @ViewBuilder let art: () -> Art
    @Environment(\.musicArtistBase) private var paint

    var body: some View {
        VStack(alignment: round ? .center : .leading, spacing: gap) {
            art()
                .frame(width: width, height: width / ratio)
                .clipShape(RoundedRectangle(cornerRadius: round ? width / 2 : 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: round ? width / 2 : 6, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
                .padding(.bottom, 6)
                .accessibilityHidden(true)
            HStack(spacing: 4) {
                Text(title).font(.footnote).lineLimit(1)
                if explicit { MusicRow.badge(10.3) }
            }
            if !sub.isEmpty {
                Text(sub).font(.footnote).foregroundColor(paint.map { MusicWeb.lift($0, 134) } ?? .secondary).lineLimit(1)
            }
        }
        .frame(width: width, alignment: round ? .center : .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct MusicGridCell: View {
    let title: String
    let sub: String
    var explicit = false
    let art: String?
    @Environment(\.horizontalSizeClass) private var size
    private var wide: Bool { size == .regular }
    private var font: Font { wide ? .caption : .footnote }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Color(.tertiarySystemFill)
                .aspectRatio(1, contentMode: .fit)
                .overlay { if let a = art, let url = URL(string: a.replacingOccurrences(of: "/120x120", with: "/400x400")) { CoverImage(url: url) } }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(.bottom, wide ? 4.7 : 6)
                .accessibilityHidden(true)
            HStack(spacing: 4) {
                Text(title).font(font).lineLimit(1)
                if explicit { MusicRow.badge(10.3) }
            }
            if !wide || !sub.isEmpty {
                Text(sub).font(font).foregroundColor(.secondary).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct MusicWebArt: View {
    let item: MusicWeb.Item
    let w: CGFloat
    let h: CGFloat
    var body: some View {
        ZStack {
            MusicWeb.color(item.c) ?? Color(.tertiarySystemFill)
            if let url = MusicWeb.art(item.a, w, h) { CoverImage(url: url) }
        }
    }
}

struct MusicWebTap<L: View>: View {
    let item: MusicWeb.Item
    var cover: String? = nil
    var by: String? = nil
    @ViewBuilder let label: () -> L

    private func play(_ u: String) {
        let song = item.k == "song"
        let art = item.a.flatMap { MusicWeb.art($0, 48, 48) } ?? MusicWeb.art(cover, 600, 600)
        LaptopMusic.shared.playLink(u, title: song ? item.title : nil, artist: item.sub.isEmpty ? by ?? "" : item.sub, cover: art)
    }

    var body: some View {
        Group {
            if let u = item.u, MusicWeb.opens(item.k) {
                NavigationLink(destination: MusicWebPage(url: u, title: item.title)) { label() }
            } else {
                Button {
                    if let u = item.u { play(u) }
                    else if let x = item.x { LaptopMusic.shared.homePlay(x) }
                } label: { label() }
                    .accessibilityHint("노트북에서 재생해요")
            }
        }
        .buttonStyle(.plain)
        .contextMenu { MusicWebMenu(item: item) }
    }
}

struct MusicListMore: View {
    let url: String
    var share: () -> Void = {}
    var tracks: [MusicWeb.Item] = []
    var albumArtist: String? = nil
    private let music = LaptopMusic.shared
    @ObservedObject private var shell = MusicShell.shared
    @State private var credits = false

    private var lists: [LaptopMusic.NavItem] { shell.nav.filter { $0.g == "플레이리스트" } }

    @ViewBuilder private var top: some View {
        Button { Task { _ = await music.addLink(url) } } label: { Label("추가", systemImage: "plus.circle.fill") }
        Button { Task { await music.linkAct(url, "fav") } } label: { Label("즐겨찾기", systemImage: "star.fill") }
        Button(action: share) { Label("공유", systemImage: "square.and.arrow.up") }
    }

    var body: some View {
        Menu {
            if #available(iOS 16.0, *) { ControlGroup { top } } else { top }
            Section {
                Menu {
                    if lists.isEmpty { Text("플레이리스트를 불러오는 중") }
                    ForEach(lists, id: \.self) { n in
                        Button(n.t) { Task { await music.linkAct(url, "pl", n.t) } }
                    }
                } label: { Label("플레이리스트에 추가", systemImage: "text.badge.plus") }
            }
            Section {
                Button { music.playLink(url, how: "next") } label: { Label("바로 다음에 재생", systemImage: "text.line.first.and.arrowtriangle.forward") }
                Button { music.playLink(url, how: "last") } label: { QueueLastLabel() }
                Button { music.playLink(url, how: "station") } label: { Label("스테이션 생성", systemImage: "badge.plus.radiowaves.right") }
            }
            if !tracks.isEmpty {
                Section { Button { credits = true } label: { Label("크레딧 보기", systemImage: "info.circle") } }
            }
            Section {
                Button { Task { await music.linkAct(url, "less") } } label: { Label("제안 줄이기", systemImage: "hand.thumbsdown") }
            }
        } label: { Image(systemName: "ellipsis") }
        .accessibilityLabel("더 보기")
        .task { await music.ensureNav() }
        .sheet(isPresented: $credits) { MusicCredits(tracks: tracks, albumArtist: albumArtist) }
    }
}

struct MusicCredits: View {
    let tracks: [MusicWeb.Item]
    var albumArtist: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                ForEach(Array(tracks.enumerated()), id: \.offset) { i, it in
                    Section(header: Text("\(it.n ?? i + 1). \(it.title)").font(.headline).foregroundColor(.primary).textCase(nil)) {
                        let who = it.sub.isEmpty ? (albumArtist ?? "") : it.sub
                        if !who.isEmpty { row(who, "연주") }
                        if let c = it.cp, !c.isEmpty { row(c, "작곡 및 작사") }
                    }
                }
            }
            .navigationTitle("크레딧")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
        }
    }

    private func row(_ name: String, _ role: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.body)
            Text(role).font(.subheadline).foregroundColor(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct MusicWebMenu: View {
    let item: MusicWeb.Item
    var inAlbum = false
    var body: some View {
        if let u = item.u {
            let music = LaptopMusic.shared
            if ["song", "album", "playlist"].contains(item.k) {
                Button { music.playLink(u, how: "next") } label: { Label("바로 다음에 재생", systemImage: "text.line.first.and.arrowtriangle.forward") }
                Button { music.playLink(u, how: "last") } label: { QueueLastLabel() }
            }
            if item.k == "song", !inAlbum, let a = MusicWeb.albumURL(u) {
                Section {
                    Button { music.goRequest = LaptopMusic.GoRequest(url: a, title: "", song: item.title) } label: {
                        Label("앨범으로 이동", systemImage: "square.stack")
                    }
                }
            }
        }
    }
}


struct MusicShelf: View {
    let section: MusicWeb.Section
    let width: CGFloat
    var numbered = false
    var albumArtist: String? = nil
    var album: String? = nil
    var focus: String? = nil
    var cover: String? = nil
    var artist = false
    var years = false
    var titled = true
    @Environment(\.musicArtistBase) private var paint
    @Environment(\.horizontalSizeClass) private var size
    private var wide: Bool { size == .regular }
    private var lead: CGFloat { MusicMetrics.lead(wide) }
    private var items: [MusicWeb.Item] { section.items }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if titled, let t = section.t, !t.isEmpty { MusicShelfTitle(title: t, more: section.more, compact: numbered, artist: artist, rows: section.k == "track") }
            else if !(numbered && section.k == "list") { Color.clear.frame(height: 14) }
            content
        }
    }

    @ViewBuilder private var content: some View {
        if section.g == true && ["square", "tile", "wide"].contains(section.k) { grid } else { shelf }
    }

    private var cardWidth: CGFloat {
        let base = MusicMetrics.card(wide)
        guard artist else { return base }
        switch section.k {
        case "big": return wide ? 240 : base * 240 / 177
        case "tile": return wide ? 144 : base * 144 / 177
        default: return wide ? 177 : base
        }
    }

    private func subtitle(_ it: MusicWeb.Item) -> String {
        let s = it.sub
        guard years, it.k == "album", s.count == 4, s.allSatisfy(\.isNumber), s.hasPrefix("19") || s.hasPrefix("20") else { return s }
        return s + "년"
    }

    private var grid: some View {
        let cols = wide ? [GridItem(.adaptive(minimum: 170), spacing: 20)] : [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]
        return LazyVGrid(columns: cols, spacing: 20) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                MusicWebTap(item: it) {
                    VStack(alignment: it.k == "artist" ? .center : .leading, spacing: 2) {
                        Color(.tertiarySystemFill)
                            .aspectRatio(section.k == "wide" ? 16 / 9 : 1, contentMode: .fit)
                            .overlay { GeometryReader { g in MusicWebArt(item: it, w: g.size.width, h: g.size.height) } }
                            .clipShape(RoundedRectangle(cornerRadius: it.k == "artist" ? 999 : 6, style: .continuous))
                            .padding(.bottom, 6)
                            .accessibilityHidden(true)
                        HStack(spacing: 4) {
                            Text(it.title).font(.footnote).lineLimit(1)
                            if it.e == true { MusicRow.badge(10.3) }
                        }
                        if !it.sub.isEmpty { Text(subtitle(it)).font(.footnote).foregroundColor(.secondary).lineLimit(1) }
                    }
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.horizontal, lead)
    }

    @ViewBuilder private var shelf: some View {
        switch section.k {
        case "hero": MusicHScroll { ForEach(Array(items.enumerated()), id: \.offset) { _, it in hero(it) } }
        case "poster": MusicHScroll { ForEach(Array(items.enumerated()), id: \.offset) { i, it in poster(it, i) } }
        case "wide": MusicHScroll { ForEach(Array(items.enumerated()), id: \.offset) { _, it in card(it, ratio: 16 / 9) } }
        case "track" where artist && PadLinkPadApp.isPhone && section.more != nil: top
        case "track": columns(rows: max(section.r ?? 4, artist ? 3 : 1)) { trackRow($0, last: $1) }
        case "episode": columns(rows: max(section.r ?? 2, 1)) { episodeRow($0, last: $1) }
        case "live": live
        case "brick": MusicBrickGrid(items: items).padding(.horizontal, lead)
        case "list": MusicWebList(items: items, numbered: numbered, albumArtist: albumArtist, album: album, focus: focus, cover: cover)
        default: MusicHScroll { ForEach(Array(items.enumerated()), id: \.offset) { _, it in card(it, ratio: 1) } }
        }
    }

    private func hero(_ it: MusicWeb.Item) -> some View {
        let w = MusicMetrics.column(wide, width)
        return MusicWebTap(item: it) {
            VStack(alignment: .leading, spacing: 1) {
                Text(it.h ?? " ").font(.footnote).foregroundColor(.secondary).lineLimit(1)
                Text(it.title).font(.title3).lineLimit(1)
                Text(it.sub.isEmpty ? " " : it.sub).font(.title3).foregroundColor(.secondary).lineLimit(1)
                ZStack(alignment: .bottomLeading) {
                    MusicWebArt(item: it, w: w, h: w / 1.5)
                    if let d = it.d, !d.isEmpty {
                        LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                        Text(d).font(.subheadline).foregroundColor(.white).lineLimit(2).padding(16)
                    }
                }
                .frame(width: w, height: w / 1.5)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.top, 10)
            }
            .frame(width: w, alignment: .leading)
            .contentShape(Rectangle())
        }
    }

    private static let posterColors: [(Color, Color)] = [
        (Color(red: 0.96, green: 0.33, blue: 0.42), Color(red: 0.98, green: 0.55, blue: 0.45)),
        (Color(red: 0.95, green: 0.52, blue: 0.13), Color(red: 0.99, green: 0.74, blue: 0.29)),
        (Color(red: 0.45, green: 0.25, blue: 0.95), Color(red: 0.78, green: 0.33, blue: 0.85)),
        (Color(red: 0.93, green: 0.22, blue: 0.16), Color(red: 0.99, green: 0.62, blue: 0.20)),
        (Color(red: 0.13, green: 0.47, blue: 0.75), Color(red: 0.30, green: 0.78, blue: 0.80)),
    ]

    private func poster(_ it: MusicWeb.Item, _ i: Int) -> some View {
        let w: CGFloat = wide ? 225 : min(215, (width - 40) * 0.614)
        let h = w / 0.75
        let pair = Self.posterColors[i % Self.posterColors.count]
        return MusicWebTap(item: it) {
            ZStack(alignment: .bottomLeading) {
                if it.a != nil {
                    MusicWebArt(item: it, w: h, h: h).frame(width: w, height: h).clipped()
                } else {
                    LinearGradient(colors: [pair.0, pair.1], startPoint: .bottomLeading, endPoint: .topTrailing)
                }
                LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 2) {
                    if let hd = it.h, !hd.isEmpty {
                        Text(hd).font(.caption).foregroundColor(.white.opacity(0.7)).lineLimit(1)
                    }
                    if !it.title.isEmpty {
                        HStack(spacing: 4) {
                            Text(it.title).font(.subheadline.weight(.semibold)).foregroundColor(.white).lineLimit(1)
                            if it.e == true { MusicRow.explicitBadge }
                        }
                    }
                    if !it.sub.isEmpty {
                        Text(it.sub).font(.footnote).foregroundColor(.white.opacity(it.title.isEmpty ? 0.9 : 0.75))
                            .lineLimit(it.title.isEmpty ? 3 : 1)
                    }
                }
                .padding(14)
            }
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
    }

    private func card(_ it: MusicWeb.Item, ratio: CGFloat) -> some View {
        let w = cardWidth
        return MusicWebTap(item: it) {
            MusicCardLabel(title: it.title, sub: subtitle(it), explicit: it.e == true, round: it.k == "artist", width: w, ratio: ratio, gap: artist ? 1 : 2) {
                MusicWebArt(item: it, w: w, h: w / ratio)
            }
        }
    }

    private func columns<R: View>(rows: Int, @ViewBuilder row: @escaping (MusicWeb.Item, Bool) -> R) -> some View {
        let w = MusicMetrics.column(wide, width)
        let groups = stride(from: 0, to: items.count, by: rows).map { Array(items[$0..<min($0 + rows, items.count)]) }
        return MusicHScroll {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                VStack(spacing: 0) {
                    ForEach(Array(g.enumerated()), id: \.offset) { i, it in row(it, i == g.count - 1) }
                }
                .frame(width: w)
            }
        }
    }

    private var top: some View {
        let five = Array(items.prefix(5))
        return VStack(spacing: 0) {
            ForEach(Array(five.enumerated()), id: \.offset) { i, it in trackRow(it, last: i == five.count - 1) }
        }
        .padding(.horizontal, lead)
    }

    private func trackRow(_ it: MusicWeb.Item, last: Bool) -> some View {
        let art: CGFloat = wide ? 46 : 41
        return HStack(spacing: 0) {
            MusicWebTap(item: it) {
                HStack(spacing: wide ? 12 : 12.7) {
                    MusicWebArt(item: it, w: art, h: art)
                        .frame(width: art, height: art)
                        .overlay { if artist { CoverNow(item: it) } }
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: artist && wide ? 0 : 1) {
                        HStack(spacing: 4) {
                            Text(it.title).font(.callout).lineLimit(1)
                            if it.e == true { MusicRow.explicitBadge }
                        }
                        Text(it.sub).font(.footnote).foregroundColor(paint.map { MusicWeb.lift($0, 134) } ?? .secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            Menu { MusicWebMenu(item: it) } label: { MusicTrailing.dots }
                .tint(.primary)
                .accessibilityLabel("\(it.title) 더 보기")
        }
        .frame(height: wide ? art + (artist ? 8 : 10) : 49.33)
        .overlay(alignment: .bottom) {
            if !last {
                Group {
                    if let paint { Rectangle().fill(MusicWeb.lift(paint, 52)).frame(height: 0.5) } else { Divider() }
                }
                .padding(.leading, art + (wide ? 12 : 12.7))
            }
        }
    }

    private func episodeRow(_ it: MusicWeb.Item, last: Bool) -> some View {
        let art: CGFloat = wide ? 96 : 72
        return HStack(spacing: 0) {
            MusicWebTap(item: it) {
                HStack(spacing: 12) {
                    MusicWebArt(item: it, w: art, h: art)
                        .frame(width: art, height: art)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        if let h = it.h, !h.isEmpty { Text(h).font(.caption).foregroundColor(.secondary).lineLimit(1) }
                        Text(it.title).font(.body).lineLimit(2)
                        if !it.sub.isEmpty { Text(it.sub).font(.subheadline).foregroundColor(.secondary).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            Menu { MusicWebMenu(item: it) } label: { MusicTrailing.dots }.tint(.primary)
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) {
            if !last { Divider().padding(.leading, art + 12) }
        }
    }

    @ViewBuilder private var live: some View {
        if wide {
            MusicHScroll { ForEach(Array(items.enumerated()), id: \.offset) { _, it in tile(it).frame(width: 199, height: 199) } }
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12.33), count: 3), spacing: 12.33) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, it in tile(it).aspectRatio(1, contentMode: .fit) }
            }
            .padding(.horizontal, lead)
        }
    }

    private func tile(_ it: MusicWeb.Item) -> some View {
        MusicWebTap(item: it) {
            GeometryReader { g in
                MusicWebArt(item: it, w: g.size.width, h: g.size.width)
                    .clipShape(RoundedRectangle(cornerRadius: g.size.width * 0.17, style: .continuous))
            }
            .accessibilityLabel(it.title)
        }
    }

}

struct MusicWebList: View {
    let items: [MusicWeb.Item]
    var numbered = false
    var albumArtist: String? = nil
    var album: String? = nil
    var focus: String? = nil
    var cover: String? = nil
    @ObservedObject private var music = LaptopMusic.shared
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.musicAlbumBase) private var base
    private var wide: Bool { size == .regular }
    private var lead: CGFloat { MusicMetrics.lead(wide) }
    private var trail: CGFloat { wide ? 14 : 10 }
    private var phoneAlbum: Bool { numbered && !wide }

    private var playing: Int? {
        guard let now = music.now, let t = now.title, !t.isEmpty else { return nil }
        let a = now.albumName
        return items.firstIndex { $0.title == t && (!numbered || a.isEmpty || album == nil || a == album) }
    }

    private func gray(_ add: CGFloat, _ lit: Bool) -> Color {
        base.map { MusicWeb.lift($0, add + (lit ? 22 : 0)) } ?? .secondary
    }

    var body: some View {
        let cur = playing
        let litAt = focus.flatMap { f in items.firstIndex { $0.title == f } }
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                let hasSub = !it.sub.isEmpty && !(numbered && it.sub == albumArtist)
                let lit = litAt == i
                let shift = phoneAlbum && hasSub
                HStack(alignment: phoneAlbum ? .firstTextBaseline : .center, spacing: 0) {
                    MusicWebTap(item: it, cover: cover, by: albumArtist) {
                        HStack(alignment: phoneAlbum ? .firstTextBaseline : .center, spacing: numbered ? 10 : 12) {
                            if numbered {
                                Text(it.n.map { "\($0)" } ?? "\(i + 1)").font(.callout.monospacedDigit()).foregroundColor(gray(128, lit))
                                    .lineLimit(1).fixedSize()
                                    .opacity(cur == i ? 0 : 1)
                                    .frame(width: 18)
                                    .overlay { if cur == i { NowBars(moving: music.now?.state == "playing") } }
                                    .overlay(alignment: .leading) { if it.pop == true && cur != i { MusicRow.popDot(base == nil ? .secondary : gray(128, lit)) } }
                            } else {
                                MusicWebArt(item: it, w: 48, h: 48).frame(width: 48, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                    .accessibilityHidden(true)
                            }
                            VStack(alignment: .leading, spacing: phoneAlbum ? 2.7 : 2) {
                                HStack(spacing: phoneAlbum ? 4.3 : 6) {
                                    Text(it.title).font(.callout).lineLimit(phoneAlbum ? 2 : 1)
                                    if it.e == true { MusicRow.badge(numbered ? 10.3 : 11.3) }
                                }
                                if hasSub {
                                    Text(it.sub).font(.footnote).foregroundColor(gray(128, lit)).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            if let d = it.dur, wide { Text(d).font(.subheadline).foregroundColor(.secondary) }
                        }
                        .padding(.top, shift ? 4 : 0)
                        .padding(.vertical, phoneAlbum && !hasSub ? 7.3 : 0)
                        .frame(minHeight: numbered ? (hasSub ? 57.3 : phoneAlbum ? 49.3 : 44) : 56)
                        .contentShape(Rectangle())
                    }
                    Menu { MusicWebMenu(item: it, inAlbum: numbered) } label: {
                        Group {
                            if phoneAlbum { Text(Image(systemName: "ellipsis")) } else { Image(systemName: "ellipsis") }
                        }
                        .font(.body.weight(.semibold)).foregroundColor(base.map { MusicWeb.lift($0, 141 + (lit ? 22 : 0)) } ?? .primary)
                        .frame(width: 44, height: 40).contentShape(Rectangle())
                    }
                    .tint(.primary)
                }
                .background {
                    if lit {
                        (base.map { MusicWeb.lift($0, 22) } ?? Color.primary.opacity(0.08))
                            .padding(.leading, -lead).padding(.trailing, -trail)
                    }
                }
                .overlay(alignment: .bottom) {
                    let last = i == items.count - 1
                    if last || !(litAt == i || litAt == i + 1) {
                        Group {
                            if let base { Rectangle().fill(MusicWeb.lift(base, 33)).frame(height: 1) } else { Divider() }
                        }
                        .padding(.leading, last && numbered && !wide ? 0 : numbered ? 28 : 60)
                        .padding(.trailing, wide ? 0 : 10)
                    }
                }
            }
        }
        .padding(.leading, lead)
        .padding(.trailing, trail)
    }
}

struct MusicBrickGrid: View {
    let items: [MusicWeb.Item]
    @Environment(\.horizontalSizeClass) private var size
    @State private var target: MusicWeb.Item?
    @State private var go = false

    var body: some View {
        let wide = size == .regular
        let cols = wide ? [GridItem(.adaptive(minimum: 220), spacing: 20)] : [GridItem(.flexible(), spacing: 12.33), GridItem(.flexible(), spacing: 12.33)]
        LazyVGrid(columns: cols, spacing: wide ? 20 : 12.33) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                Button { target = it; go = it.u != nil } label: {
                    (MusicWeb.color(it.c) ?? Color(.tertiarySystemFill))
                        .aspectRatio(1.79, contentMode: .fit)
                        .overlay {
                            GeometryReader { g in
                                if let url = MusicWeb.art(it.a?.replacingOccurrences(of: "{h}bb.", with: "{h}sr."), g.size.width, g.size.height) { CoverImage(url: url) }
                            }
                        }
                        .overlay(alignment: .bottomLeading) {
                            Text(it.title).font(wide ? Font.headline : Font.title3.weight(.semibold)).foregroundColor(.white).lineLimit(2)
                                .padding(.horizontal, 14).padding(.bottom, 12)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(it.title)
                }
                .buttonStyle(.plain)
            }
        }
        .background(NavigationLink(destination: destination, isActive: $go) { EmptyView() }.hidden())
    }

    @ViewBuilder private var destination: some View {
        if let t = target, let u = t.u { MusicWebPage(url: u, title: t.title) }
    }
}

struct MusicCategoryGrid: View {
    @State private var items: [MusicWeb.Item] = []
    @State private var problem = ""
    @State private var again = false
    var body: some View {
        Group {
            if !items.isEmpty {
                MusicBrickGrid(items: items)
            } else if !problem.isEmpty {
                MusicProblemRow(text: problem, busy: again) { Task { again = true; await load(fresh: true); again = false } }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            }
        }
        .task { await load() }
    }

    @MainActor private func load(fresh: Bool = false) async {
        if !fresh { problem = "" }
        do {
            let p = try await MusicWebStore.shared.page("/kr/search", fresh: fresh)
            if p.ok { items = p.sections?.first { $0.k == "brick" }?.items ?? [] }
            if items.isEmpty { problem = p.note ?? "카테고리를 불러올 수 없어요" }
        } catch {
            if !Task.isCancelled { problem = "노트북에 연결할 수 없어요" }
        }
    }
}

struct MusicWebPage: View {
    let url: String
    let title: String
    var root = false
    var focus: String? = nil
    @State private var page: MusicWeb.Page?
    @State private var problem = ""
    @State private var loading = false
    @State private var width: CGFloat = UIScreen.main.bounds.width
    @State private var shareURL: URL?
    @State private var field: ArtistField?
    @State private var hero: ArtistWide?
    @State private var scrolled = ArtistScroll()
    @State private var inset: CGFloat = 0
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.colorScheme) private var scheme

    private var isArtist: Bool { page?.head?.k == "artist" }
    private var isWide: Bool {
        guard isArtist, let h = page?.head else { return false }
        if PadLinkPadApp.isPhone { return h.np != true && h.a != nil }
        return h.p != nil && size == .regular && width >= 600
    }
    private var wideFill: UIColor { ArtistWide.fill(PadLinkPadApp.isPhone ? page?.head?.c : page?.head?.pc) }
    private var wideHead: CGFloat { (PadLinkPadApp.isPhone ? width * 1.12 + 42 : width / 2 + 39) - inset }
    private var artistBase: UIColor? {
        if isWide { return wideFill }
        return isArtist && scheme == .dark ? field?.base : nil
    }
    private func ink(_ h: MusicWeb.Head) -> Color? {
        if h.k == "artist" { return artistBase.map { Color($0) } }
        if size == .regular { return padAlbum }
        return scheme == .dark ? MusicWeb.deep(h.c) : nil
    }
    private var padAlbum: Color? {
        guard scheme == .dark, size == .regular, ["album", "playlist"].contains(page?.head?.k ?? "") else { return nil }
        return MusicWeb.padDeep(page?.head?.c)
    }
    private var newest: MusicWeb.Item? {
        guard isArtist, let s = page?.sections, let first = s.first,
              first.k == "square", first.items.count == 1, first.items[0].h != nil else { return nil }
        if PadLinkPadApp.isPhone { return first.items[0] }
        return size == .regular && width >= 600 && s.count > 1 && s[1].k == "track" ? first.items[0] : nil
    }
    private var pulled: Int { newest == nil ? 0 : PadLinkPadApp.isPhone ? 1 : 2 }

    private var shades: (top: Color, list: UIColor, low: Color)? {
        guard scheme == .dark, size != .regular, ["album", "playlist"].contains(page?.head?.k ?? ""),
              let s = MusicWeb.deepShades(page?.head?.c), let low = MusicWeb.deep(page?.head?.c) else { return nil }
        return (s.top, s.list, low)
    }

    var body: some View {
        let sh = shades
        let sections = page?.sections ?? []
        let listAt = sections.firstIndex { $0.k == "list" }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                MusicTabHeading(title: title, on: root && size != .regular)
                if let h = page?.head {
                    let top = h.k == "artist" ? Self.topSong(sections) : nil
                    let playable = h.k == "artist" ? top != nil : h.u != nil && h.k != "curator"
                    MusicHeader(kind: h.k, title: h.t, sub: h.s ?? "", meta: h.m ?? "",
                                cover: MusicWeb.art(h.a, 600, 600), playable: playable,
                                canShuffle: h.k != "station", badge: h.b,
                                ink: ink(h),
                                add: (h.k == "album" || h.k == "playlist") && h.u != nil
                                    ? { () async -> Bool in await LaptopMusic.shared.addLink(h.u ?? "") } : nil,
                                people: h.l ?? [],
                                about: h.k == "artist" ? h.d ?? h.m : nil,
                                photo: h.np != true && !isWide,
                                tall: isWide ? wideHead : nil,
                                play: {
                                    if let top, let u = top.u {
                                        LaptopMusic.shared.playLink(u, title: top.t, artist: top.sub.isEmpty ? h.t : top.sub,
                                                                    cover: MusicWeb.art(top.a, 48, 48))
                                    } else if let u = h.u { LaptopMusic.shared.playLink(u) }
                                },
                                shuffle: { if let u = h.u { LaptopMusic.shared.playLink(u, how: "shuffle") } })
                }
                if loading && page == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                }
                if !problem.isEmpty {
                    MusicProblemRow(text: problem, busy: loading) { Task { await load(fresh: true) } }
                        .padding(.horizontal, MusicMetrics.lead(size == .regular))
                        .padding(.top, 20)
                }
                if let newest {
                    if PadLinkPadApp.isPhone {
                        ArtistNewest(title: sections[0].t ?? "", item: newest, width: width, card: true)
                            .padding(.top, 18)
                            .padding(.bottom, -9.5)
                    } else {
                        HStack(alignment: .top, spacing: 0) {
                            ArtistNewest(title: sections[0].t ?? "", item: newest, width: MusicMetrics.column(true, width))
                            MusicShelf(section: sections[1], width: width, artist: true, years: true)
                        }
                    }
                }
                ForEach(Array(sections.enumerated()).dropFirst(pulled), id: \.offset) { i, s in
                    MusicShelf(section: s, width: width, numbered: page?.head?.k == "album", albumArtist: page?.head?.s, album: page?.head?.t, focus: focus,
                               cover: page?.head?.a, artist: isArtist, years: url.contains("/artist/"), titled: !(seeAll && i == 0))
                        .background(sh != nil && listAt.map { i > $0 } == true ? sh?.low : nil)
                    if s.k == "list", page?.head?.k == "album" {
                        let lines = MusicWeb.footer(page?.head?.f, durations: s.items.map { $0.dur })
                        if !lines.isEmpty {
                            VStack(alignment: .leading, spacing: 1.7) { ForEach(lines, id: \.self) { Text($0) } }
                                .font(.footnote).foregroundColor(sh.map { MusicWeb.lift($0.list, 128) } ?? .secondary)
                                .padding(.horizontal, MusicMetrics.lead(size == .regular))
                                .padding(.top, 17)
                                .padding(.bottom, 14)
                        }
                    }
                }
                Color.clear.frame(height: 24)
                    .background(sh != nil && listAt.map { $0 < sections.count - 1 } == true ? sh?.low : nil)
            }
            .environment(\.musicAlbumBase, sh?.list)
            .environment(\.musicArtistBase, artistBase)
            .environment(\.colorScheme, isWide ? .dark : scheme)
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { width = g.size.width; scrolled.width = g.size.width }
                    .onChange(of: g.size.width) { width = $0; scrolled.width = $0 }
                    .onChange(of: g.frame(in: .global).minY) { if isWide { follow($0) } }
            })
        }
        .modifier(ArtistTopFade(on: isArtist && size == .regular))
        .background(GeometryReader { g in
            let area = [g.safeAreaInsets.top, g.frame(in: .global).minY]
            Color.clear
                .onAppear { inset = area[0]; scrolled.top = area[1] }
                .onChange(of: area) { inset = $0[0]; scrolled.top = $0[1] }
        })
        .background(tint.ignoresSafeArea().modifier(SidebarExtend(on: size == .regular && field != nil)))
        .background { if field != nil { tint.ignoresSafeArea() } }
        .onAppear { tintSidebar() }
        .onDisappear {
            if let field, MusicTint.shared.artist?.id == field.id { MusicTint.shared.artist = nil }
            if let hero, MusicTint.shared.wide?.id == hero.id { MusicTint.shared.wide = nil }
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if ["album", "playlist"].contains(page?.head?.k ?? ""), let u = page?.head?.u, let link = URL(string: u) {
                    Button { shareURL = link } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("공유")
                    MusicListMore(url: u, share: { shareURL = link },
                                  tracks: sections.first { $0.k == "list" }?.items ?? [], albumArtist: page?.head?.s)
                }
            }
        }
        .sheet(item: Binding(get: { shareURL.map { ShareItem(url: $0) } }, set: { if $0 == nil { shareURL = nil } })) { s in
            ShareSheet(items: [s.url])
        }
        .navigationTitle(root || seeAll ? title : (page?.head == nil ? (page?.title ?? title) : ""))
        .musicTabTitle(root && size != .regular, title: title)
        .modifier(MusicToast())
        .task { await load() }
        .task(id: "\(isWide)\(page?.head?.a ?? "")") { await paintArtist() }
        .task(id: isWide) { await paintWide() }
    }

    private var seeAll: Bool {
        guard url.contains("/artist/"), !title.isEmpty, let p = page, p.head == nil, let first = p.sections?.first?.t else { return false }
        return first == p.title
    }

    private func follow(_ y: CGFloat) {
        let now = min(max(scrolled.top - y, -400), width)
        if abs(now - scrolled.y) >= 0.5 { scrolled.y = now }
    }

    @MainActor private func paintWide() async {
        let phone = PadLinkPadApp.isPhone
        guard isWide, hero == nil,
              let u = MusicWeb.art(phone ? page?.head?.a : page?.head?.p, width, phone ? width : width / 2) else { return }
        let fill = wideFill, at = scrolled
        for attempt in 1...3 {
            if let res = try? await URLSession.shared.data(from: u), (res.1 as? HTTPURLResponse)?.statusCode == 200 {
                let bytes = res.0
                let made: ArtistWide? = await Task.detached(priority: .userInitiated) { () -> ArtistWide? in
                    guard let img = UIImage(data: bytes) else { return nil }
                    return ArtistWide(img, fill: fill, scroll: at)
                }.value
                guard !Task.isCancelled, made != nil else { return }
                hero = made
                tintSidebar()
                return
            }
            try? await Task.sleep(nanoseconds: UInt64(attempt) * 600_000_000)
            if Task.isCancelled { return }
        }
    }

    private static func topSong(_ sections: [MusicWeb.Section]) -> MusicWeb.Item? {
        sections.first { $0.k == "track" }?.items.first { $0.k == "song" && $0.u != nil }
    }

    @MainActor private func paintArtist() async {
        guard isArtist, !isWide, field == nil, let u = MusicWeb.art(page?.head?.a, 100, 100),
              let res = try? await URLSession.shared.data(from: u) else { return }
        let bytes = res.0
        let made: ArtistField? = await Task.detached(priority: .userInitiated) { () -> ArtistField? in
            guard let img = UIImage(data: bytes) else { return nil }
            return ArtistField(img)
        }.value
        guard !Task.isCancelled, made != nil else { return }
        field = made
        tintSidebar()
    }

    private func tintSidebar() {
        guard size == .regular else { return }
        if isWide {
            if let hero { MusicTint.shared.wide = hero; MusicTint.shared.artist = nil }
        } else if let field {
            MusicTint.shared.artist = field
            MusicTint.shared.wide = nil
        }
    }

    @ViewBuilder private var tint: some View {
        if let sh = shades {
            LinearGradient(stops: [.init(color: sh.top, location: 0), .init(color: sh.top, location: 0.17),
                                   .init(color: Color(sh.list), location: 0.48), .init(color: Color(sh.list), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        } else if isWide {
            ZStack {
                Color(wideFill)
                if let hero { ArtistWideBackdrop(wide: hero) }
            }
        } else if let c = padAlbum {
            c
        } else if isArtist {
            ZStack {
                if scheme == .dark {
                    MusicWeb.padDeep(page?.head?.c) ?? Color.clear
                } else if let c = MusicWeb.color(page?.head?.c) {
                    LinearGradient(colors: [c.opacity(0.45), c.opacity(0.2)], startPoint: .top, endPoint: .bottom)
                }
                if let field { ArtistBackdrop(field: field) }
            }
        } else if let c = MusicWeb.color(page?.head?.c) {
            LinearGradient(colors: [c.opacity(0.55), c.opacity(0.25)], startPoint: .top, endPoint: .bottom)
        } else {
            Color.clear
        }
    }

    @MainActor private func load(fresh: Bool = false) async {
        while loading, !fresh, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard !loading, page == nil || fresh, !Task.isCancelled else { return }
        loading = true
        problem = ""
        defer { loading = false }
        do {
            let p = try await MusicWebStore.shared.page(url, fresh: fresh)
            if p.ok { page = p } else { problem = p.note ?? "열 수 없어요" }
        } catch {
            if !Task.isCancelled { problem = "노트북에 연결할 수 없어요. 같은 Wi-Fi인지 확인해 주세요" }
        }
    }
}


private struct WaitingMark: ViewModifier {
    let on: Bool
    let color: Color
    func body(content: Content) -> some View {
        content.opacity(on ? 0 : 1).overlay { if on { ProgressView().tint(color) } }
    }
}

struct MusicPlayPair: View {
    let waiting: Bool?
    let play: () -> Void
    let shuffle: () -> Void

    var body: some View {
        HStack(spacing: 14.7) {
            key("재생", "play.fill", on: waiting == false, action: play)
            key("임의 재생", "shuffle", on: waiting == true, action: shuffle)
        }
    }

    private func key(_ name: String, _ symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6.3) {
                Image(systemName: symbol).font(.system(size: 17.7, weight: .bold))
                Text(name).font(.body.weight(.bold)).lineLimit(1)
            }
            .modifier(WaitingMark(on: on, color: .accentColor))
            .foregroundColor(.accentColor)
            .frame(maxWidth: .infinity)
            .frame(height: 47.7)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}

private struct ArtistTopFade: ViewModifier {
    let on: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if on {
            content.mask {
                VStack(spacing: 0) {
                    LinearGradient(stops: [.init(color: .clear, location: 0.25), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 32)
                    Color.black
                }
                .ignoresSafeArea()
            }
        } else {
            content
        }
    }
}

private struct ArtistNewest: View {
    let title: String
    let item: MusicWeb.Item
    let width: CGFloat
    var card = false
    @Environment(\.musicArtistBase) private var paint
    @State private var adding = false
    @State private var added = false

    private static let art: CGFloat = 153
    private var faint: Color { paint.map { MusicWeb.lift($0, 134) } ?? .secondary }

    var body: some View {
        if card { slab } else { column }
    }

    private var slab: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return HStack(spacing: 12) {
            MusicWebTap(item: item) {
                HStack(spacing: 12) {
                    MusicWebArt(item: item, w: 96, h: 96)
                        .frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.h ?? "").font(.footnote).lineLimit(1)
                        HStack(spacing: 4) {
                            Text(item.title).font(.footnote.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                            if item.e == true { MusicRow.badge(10.3) }
                        }
                        if !item.sub.isEmpty { Text(item.sub).font(.footnote).lineLimit(1) }
                    }
                    .foregroundColor(.primary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            if let u = item.u { plus(u) }
        }
        .padding(.vertical, 12)
        .padding(.leading, 12)
        .padding(.trailing, 20)
        .background(shape.fill(Color.primary.opacity(0.12)))
        .overlay(shape.strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.67).allowsHitTesting(false))
        .padding(.horizontal, MusicMetrics.lead(false))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: 0) {
            MusicShelfTitle(title: title, artist: true)
            HStack(spacing: 16) {
                MusicWebTap(item: item) {
                    MusicWebArt(item: item, w: Self.art, h: Self.art)
                        .frame(width: Self.art, height: Self.art)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .accessibilityLabel(item.title)
                }
                VStack(alignment: .leading, spacing: 8) {
                    MusicWebTap(item: item) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.h ?? "").font(.footnote).foregroundColor(faint).lineLimit(1)
                            HStack(spacing: 4) {
                                Text(item.title).font(.subheadline.weight(.semibold)).foregroundColor(.primary).lineLimit(3)
                                    .multilineTextAlignment(.leading)
                                if item.e == true { MusicRow.explicitBadge }
                            }
                            if !item.sub.isEmpty { Text(item.sub).font(.footnote).foregroundColor(faint).lineLimit(1) }
                        }
                        .contentShape(Rectangle())
                    }
                    if let u = item.u { plus(u) }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, MusicMetrics.lead(true))
        }
        .frame(width: width + MusicMetrics.gap(true), alignment: .leading)
    }

    private func plus(_ u: String) -> some View {
        Button {
            guard !adding, !added else { return }
            adding = true
            Task {
                let ok = await LaptopMusic.shared.addLink(u)
                await MainActor.run { adding = false; added = ok }
            }
        } label: {
            ZStack {
                if adding { ProgressView() }
                else { Image(systemName: added ? "checkmark" : "plus").font(.subheadline.weight(.semibold)).foregroundColor(.primary) }
            }
            .frame(width: 32, height: 32).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(PlusBack(card: card, on: paint != nil))
        .disabled(adding || added)
        .accessibilityLabel(added ? "보관함에 추가됨" : "보관함에 추가")
    }

    private struct PlusBack: ViewModifier {
        let card: Bool
        let on: Bool
        @ViewBuilder func body(content: Content) -> some View {
            if card { content.background(Circle().fill(Color.primary.opacity(0.21))) } else { content.modifier(RoundBack(on: on)) }
        }
    }
}

private struct ArtistAbout: View {
    let name: String
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            ScrollView {
                Text(text).font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
        }
        .navigationViewStyle(.stack)
    }
}

private struct ArtistPlay: View {
    let size: CGFloat
    let fill: Color
    let ink: Color
    let play: () -> Void
    @ObservedObject private var music = LaptopMusic.shared
    @State private var starting = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            play()
            starting = true
        } label: {
            ZStack {
                Circle().fill(fill)
                if starting {
                    ProgressView().tint(ink)
                } else {
                    Image(systemName: "play.fill").font(.system(size: size * 0.494))
                        .offset(x: size * 0.026)
                        .foregroundColor(ink)
                        .blendMode(scheme == .dark ? .destinationOut : .normal)
                }
            }
            .frame(width: size, height: size)
            .compositingGroup()
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("재생")
        .disabled(starting)
        .onChange(of: music.loadingPlay) { if !$0 { starting = false } }
    }
}

struct MusicHeader: View {
    let kind: String
    let title: String
    let sub: String
    let meta: String
    let cover: URL?
    var small: URL? = nil
    var holdMeta = false
    var playable = true
    var canShuffle = true
    var badge: String? = nil
    var ink: Color? = nil
    var add: (() async -> Bool)? = nil
    var opening = false
    var waiting: Bool? = nil
    var people: [MusicWeb.Who] = []
    var about: String? = nil
    var photo = true
    var tall: CGFloat? = nil
    var bleed = false
    let play: () -> Void
    let shuffle: () -> Void
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.musicAlbumBase) private var base
    @Environment(\.colorScheme) private var scheme
    private var playFill: Color { scheme == .dark ? .white : .primary }
    private var playInk: Color { scheme == .dark ? ink ?? .black : Color(.systemBackground) }
    @State private var telling = false
    @State private var adding = false
    @State private var added = false
    @State private var person: MusicWeb.Who?
    @State private var goPerson = false

    @ViewBuilder private func byline<T: View>(_ text: T) -> some View {
        if people.isEmpty {
            text
        } else {
            Group {
                if people.count == 1 {
                    Button { person = people[0]; goPerson = true } label: { text.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                } else {
                    Menu {
                        ForEach(people, id: \.self) { w in Button(w.t) { person = w; goPerson = true } }
                    } label: { text.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                }
            }
            .accessibilityHint("아티스트 열기")
            .background(NavigationLink(destination: personPage, isActive: $goPerson) { EmptyView() }.hidden())
        }
    }

    @ViewBuilder private var personPage: some View {
        if let w = person { MusicWebPage(url: w.u, title: w.t) }
    }

    private var art: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.tertiarySystemFill))
            if let cover {
                CoverImage(url: cover, small: small)
            } else {
                Image(systemName: kind == "album" ? "square.stack" : "music.note.list").font(.system(size: 56)).foregroundStyle(.secondary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: kind == "artist" ? 150 : 10, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
        .accessibilityHidden(true)
    }

    var body: some View {
        if plain { titleOnly } else if kind == "artist" { artist } else if size == .regular { pad } else { phone }
    }

    private var artist: some View {
        let phone = PadLinkPadApp.isPhone
        let wide = size == .regular || phone
        let round: CGFloat = wide ? 192 : min(192, UIScreen.main.bounds.width * 0.45)
        let side: CGFloat = wide ? 48 : 44
        let above: CGFloat = photo ? (wide ? 32 : 24) : 0
        return VStack(spacing: 0) {
            if photo { art.frame(width: round, height: round) }
            Text(title).font((wide ? Font.largeTitle : .title).weight(.bold)).multilineTextAlignment(.center)
                .padding(.top, above)
            if playable || about != nil {
                HStack(spacing: 24) {
                    if about != nil {
                        tell(side)
                    } else {
                        Image(systemName: "info").font(.system(size: 18, weight: .semibold)).foregroundColor(.primary.opacity(0.3))
                            .frame(width: side, height: side)
                            .modifier(RoundBack(on: ink != nil))
                            .accessibilityHidden(true)
                    }
                    if playable {
                        ArtistPlay(size: wide ? 72 : 64, fill: playFill, ink: playInk, play: play)
                        Color.clear.frame(width: side, height: side).accessibilityHidden(true)
                    }
                }
                .padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, MusicMetrics.lead(size == .regular))
        .padding(.top, wide ? (photo ? 32 : phone ? 23 : 21) : 14)
        .padding(.bottom, phone ? 6 : wide ? 3 : 0)
        .frame(minHeight: tall.map { max($0, 0) }, alignment: .bottom)
    }

    private func tell(_ side: CGFloat) -> some View {
        Button { telling = true } label: {
            Image(systemName: "info").font(.system(size: 18, weight: .semibold)).foregroundColor(.primary)
                .frame(width: side, height: side).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(RoundBack(on: ink != nil))
        .accessibilityLabel("소개")
        .sheet(isPresented: $telling) {
            ArtistAbout(name: title, text: about ?? "")
                .environment(\.colorScheme, UIScreen.main.traitCollection.userInterfaceStyle == .dark ? .dark : .light)
        }
    }

    private var plain: Bool { kind == "curator" && cover == nil }
    private var titleOnly: some View {
        VStack(alignment: .leading, spacing: 4) {
            TitleRow(title: title, symbol: "", name: "", action: nil)
            if !meta.isEmpty { Text(MusicWeb.metaDots(meta)).font(.subheadline).foregroundColor(.secondary) }
        }
        .padding(.horizontal, MusicMetrics.lead(size == .regular))
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var pad: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 34) {
                art.frame(width: 300, height: 300)
                VStack(alignment: .leading, spacing: -2) {
                    Spacer(minLength: 0)
                    Text(title).font(.title2.weight(.bold)).lineLimit(2)
                    if !sub.isEmpty { byline(Text(sub).font(.title2).foregroundStyle(kind == "album" && scheme != .dark ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)).lineLimit(1)) }
                    if showsMeta { metaLine.font(.subheadline).foregroundColor(.secondary).lineLimit(2).padding(.top, 6) }
                    Spacer(minLength: 0)
                    if playable {
                        HStack(spacing: 14) {
                            if canShuffle {
                                Button(action: shuffle) {
                                    Image(systemName: "shuffle").font(.system(size: 18, weight: .semibold)).foregroundColor(.primary)
                                        .modifier(WaitingMark(on: waiting == true, color: .primary))
                                        .frame(width: 48, height: 48).contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .modifier(RoundBack(on: ink != nil))
                                .accessibilityLabel("임의 재생")
                            }
                            Button(action: play) {
                                HStack(spacing: 7.5) {
                                    Image(systemName: "play.fill").font(.system(size: 14, weight: .bold))
                                    Text("재생").font(.headline)
                                }
                                .modifier(WaitingMark(on: waiting == false, color: playInk))
                                .foregroundColor(playInk)
                                .frame(width: 160, height: 48)
                                .background(playFill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: 300)
                Spacer(minLength: 0)
            }
            if kind == "playlist" {
                Rectangle().fill(Color.primary.opacity(0.15)).frame(height: 1).padding(.top, 40.5)
            }
        }
        .padding(.horizontal, MusicMetrics.lead(true))
        .padding(.top, 14)
        .padding(.bottom, kind == "playlist" ? 0 : 24)
    }

    private var badgeText: Text? {
        switch badge {
        case "atmos": return Text("Dolby Atmos")
        case "hires": return Text(Image(systemName: "waveform")) + Text(" Hi-Res 무손실")
        case "lossless": return Text(Image(systemName: "waveform")) + Text(" 무손실")
        default: return nil
        }
    }

    private var showsMeta: Bool { holdMeta || !meta.isEmpty || badgeText != nil }
    private var metaLine: Text {
        if meta.isEmpty && badgeText == nil { return Text(" ") }
        var t = Text(MusicWeb.metaDots(meta))
        if let b = badgeText { t = meta.isEmpty ? b : t + Text(" · ") + b }
        return t
    }

    @ViewBuilder private var phoneMeta: some View {
        let lossless = badge == "lossless" || badge == "hires"
        if lossless {
            HStack(spacing: 0) {
                if !meta.isEmpty { Text(MusicWeb.metaDots(meta) + " · ") }
                LosslessMark().stroke(style: StrokeStyle(lineWidth: 0.75, lineCap: .round))
                    .frame(width: 14.3, height: 7.7)
                    .accessibilityHidden(true)
                Text(badge == "hires" ? " Hi-Res 무손실" : " 무손실").padding(.leading, 0.7)
            }
            .lineLimit(1)
        } else {
            metaLine.lineLimit(kind == "album" ? 1 : 3)
        }
    }

    private var phone: some View {
        let w = min(UIScreen.main.bounds.width * 0.652, 300)
        return VStack(spacing: 0) {
            if !bleed { art.frame(width: w, height: w) }
            phoneWords
            if playable { phoneKeys.padding(.top, 12) }
            phoneLine.padding(.top, 23)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, bleed ? 0 : -7)
        .frame(minHeight: bleed ? UIScreen.main.bounds.width * 1.11 : nil, alignment: .bottom)
    }

    private var phoneWords: some View {
        VStack(spacing: 0) {
            Text(title).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                .padding(.top, 22)
            if !sub.isEmpty {
                byline(Text(sub).font(.title3).foregroundColor(kind == "album" ? .primary : .secondary).multilineTextAlignment(.center))
                    .padding(.top, 3)
            }
            if showsMeta {
                phoneMeta.font(.caption.weight(.semibold))
                    .foregroundColor(base.map { MusicWeb.lift($0, 151) } ?? .primary.opacity(0.78))
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)
            }
        }
    }

    private var phoneKeys: some View {
        let b: CGFloat = 47.7
        return HStack(spacing: 14.7) {
                    if canShuffle {
                        Button(action: shuffle) {
                            Image(systemName: "shuffle").font(.system(size: 18.9, weight: .semibold)).foregroundColor(.primary)
                                .modifier(WaitingMark(on: waiting == true, color: .primary))
                                .frame(width: b, height: b).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .modifier(RoundBack(on: base != nil))
                        .accessibilityLabel("임의 재생")
                    } else if add != nil {
                        Color.clear.frame(width: b, height: b).accessibilityHidden(true)
                    }
                    Button(action: play) {
                        HStack(spacing: 6.3) {
                            Image(systemName: "play.fill").font(.system(size: 17.7, weight: .bold))
                            Text("재생").font(.body.weight(.bold))
                        }
                        .modifier(WaitingMark(on: waiting == false, color: playInk))
                        .foregroundColor(playInk)
                        .frame(width: 160, height: b)
                        .background(playFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    if let add {
                        Button {
                            guard !adding, !added else { return }
                            adding = true
                            Task {
                                let ok = await add()
                                await MainActor.run { adding = false; added = ok }
                            }
                        } label: {
                            ZStack {
                                if adding { ProgressView() }
                                else { Image(systemName: added ? "checkmark" : "plus").font(.title3.weight(.medium)).foregroundColor(.primary) }
                            }
                            .frame(width: b, height: b).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .modifier(RoundBack(on: base != nil))
                        .disabled(adding || added || opening)
                        .accessibilityLabel(added ? "보관함에 있음" : "보관함에 추가")
                    } else if canShuffle {
                        Color.clear.frame(width: b, height: b).accessibilityHidden(true)
                    }
        }
    }

    @ViewBuilder private var phoneLine: some View {
        if let base { Rectangle().fill(MusicWeb.lift(base, 38)).frame(height: 1) } else { Divider() }
    }
}

struct RoundBack: ViewModifier {
    let on: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if on {
            content.background(Circle().fill(Color.white.opacity(0.092)))
        } else {
            content.glass(Circle(), interactive: true)
        }
    }
}

struct NowBars: View {
    var moving: Bool
    var dots = false
    @Environment(\.accessibilityReduceMotion) private var still
    private static let rest: [CGFloat] = [8.7, 4, 6, 6, 4.7]
    private static let flat: [CGFloat] = [2, 2, 2, 2, 2]
    private static let speed: [Double] = [7.1, 9.3, 6.2, 8.4, 10.6]

    private static func heights(_ t: Double) -> [CGFloat] {
        var h: [CGFloat] = []
        for i in 0..<5 {
            let wave: Double = sin(t * speed[i] + Double(i) * 1.7)
            h.append(CGFloat(6 + 3 * wave))
        }
        return h
    }

    private func bars(_ h: [CGFloat]) -> some View {
        HStack(alignment: .center, spacing: 1.33) {
            ForEach(0..<5, id: \.self) { i in Capsule().frame(width: 2, height: h[i]) }
        }
        .frame(width: 16, height: 9)
        .foregroundColor(.primary)
        .accessibilityLabel("지금 재생 중")
    }

    var body: some View {
        if moving && !still {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
                bars(Self.heights(tl.date.timeIntervalSinceReferenceDate))
            }
        } else {
            bars(dots && !moving ? Self.flat : Self.rest)
        }
    }
}

private struct CoverNow: View {
    let item: MusicWeb.Item
    @ObservedObject private var mark = NowMark.shared

    private var on: Bool {
        !mark.title.isEmpty && item.title == mark.title && (mark.album.isEmpty || item.sub.hasPrefix(mark.album))
    }

    var body: some View {
        if on {
            ZStack {
                Color.black.opacity(0.2)
                NowBars(moving: mark.plays, dots: true).environment(\.colorScheme, .dark)
            }
        }
    }
}

final class NowMark: ObservableObject {
    static let shared = NowMark()
    @Published private(set) var title = ""
    @Published private(set) var album = ""
    @Published private(set) var plays = false
    private var watch: AnyCancellable?

    private init() {
        read()
        watch = LaptopMusic.shared.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.read() }
    }

    private func read() {
        let m = LaptopMusic.shared
        let t = m.shownTitle
        let a = m.expected != nil ? "" : m.now?.albumName ?? ""
        let p = m.shownPlays
        if t != title { title = t }
        if a != album { album = a }
        if p != plays { plays = p }
    }

    func isOn(_ t: String, album name: String) -> Bool {
        !title.isEmpty && t == title && (album.isEmpty || name.isEmpty || album == name)
    }
}

struct LosslessMark: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let waves = 3
        let span = r.width * 0.62
        let step = (r.width - span) / CGFloat(waves - 1)
        let amp = r.height / 2
        for k in 0..<waves {
            let x0 = r.minX + CGFloat(k) * step
            for j in 0...24 {
                let t = CGFloat(j) / 24
                let pt = CGPoint(x: x0 + span * t, y: r.midY - amp * sin(t * 2 * .pi))
                if j == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
        }
        return p
    }
}
