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
        let a: String?
        let c: String?
        let u: String?
        let f: String?
        let b: String?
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

    static func footer(_ f: String?, durations: [String?]) -> [String] {
        guard let f, !f.isEmpty else { return [] }
        var lines = f.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let i = lines.firstIndex(where: { $0.hasPrefix("노래 ") && $0.contains("곡") }) {
            var line = String(lines[i].dropFirst(3))
            let secs = durations.compactMap { d -> Int? in
                guard let d else { return nil }
                let p = d.split(separator: ":").compactMap { Int($0) }
                return p.count == 2 ? p[0] * 60 + p[1] : p.count == 3 ? p[0] * 3600 + p[1] * 60 + p[2] : nil
            }
            if !secs.isEmpty, secs.count == durations.count, let comma = line.range(of: ", ") {
                let m = Int((Double(secs.reduce(0, +)) / 60).rounded())
                line = String(line[..<comma.lowerBound]) + ", " + (m >= 60 ? "\(m / 60)시간 \(m % 60)분" : "\(m)분")
            }
            lines[i] = line
        }
        return lines
    }

    static func opens(_ k: String) -> Bool { ["album", "playlist", "artist", "curator", "room", "other"].contains(k) }
}

@MainActor final class MusicWebStore: ObservableObject {
    static let shared = MusicWebStore()
    private var pages: [String: (page: MusicWeb.Page, at: Date)] = [:]
    @Published private(set) var recentAdded: LaptopMusic.Page?
    private var recentAsked = false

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
        if r.ok { home = r; homeAt = Date() }
        return r
    }

    func loadRecentAdded() async {
        guard !recentAsked else { return }
        recentAsked = true
        if let r = try? await LaptopMusic.shared.call("NAV \(LaptopMusic.b64("보관함\u{1f}최근 추가된 항목"))", LaptopMusic.Page.self), r.ok {
            recentAdded = r
        } else {
            recentAsked = false
        }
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


private struct MusicCloseKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
extension EnvironmentValues {
    var musicClose: (() -> Void)? {
        get { self[MusicCloseKey.self] }
        set { self[MusicCloseKey.self] = newValue }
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
}

struct MusicStack<C: View>: View {
    var active = false
    @ViewBuilder let content: () -> C
    @ObservedObject private var music = LaptopMusic.shared
    @State private var go: LaptopMusic.GoRequest?
    @State private var goOn = false

    private var linked: some View {
        content().musicCloseButton()
            .background(NavigationLink(destination: Group { if let g = go { MusicWebPage(url: g.url, title: g.title) } },
                                       isActive: $goOn) { EmptyView() }.hidden())
            .onAppear { take(music.goRequest) }
            .onChange(of: music.goRequest) { take($0) }
    }

    private func take(_ r: LaptopMusic.GoRequest?) {
        guard active, let r else { return }
        music.goRequest = nil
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
    @State private var pick: Pick = .home
    @State private var showPlayer = false
    @ObservedObject private var music = LaptopMusic.shared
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
        .task { await loadNav() }
        .onChange(of: music.goRequest) { r in if r != nil, case .nav = pick { pick = .home } }
        .onAppear { music.watch(true) }
        .onDisappear { music.watch(false) }
    }

    private func open(_ pane: String?) {
        MusicPlayer.startPane = pane
        showPlayer = true
    }

    private var legacy: some View {
        TabView(selection: $pick) {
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

    @MainActor private func loadNav() async {
        guard music.nav.isEmpty else { return }
        if let r = try? await music.call("LIB", LaptopMusic.Nav.self), r.ok { music.nav = r.items ?? [] }
    }
}

@available(iOS 18.0, *)
private struct MusicTabsModern: View {
    @Binding var pick: MusicRoot.Pick
    let open: (String?) -> Void
    @ObservedObject private var music = LaptopMusic.shared
    @ObservedObject private var thumbs = NavThumbs.shared
    @Environment(\.horizontalSizeClass) private var size
    @AppStorage("musicTabCustomization") private var custom: TabViewCustomization
    private var wide: Bool { size == .regular }
    private var libItems: [LaptopMusic.NavItem] { music.nav.filter { $0.g == "보관함" } }
    private var lists: [LaptopMusic.NavItem] { music.nav.filter { $0.g == "플레이리스트" } }

    var body: some View {
        TabView(selection: $pick) {
            Tab("홈", systemImage: "house.fill", value: MusicRoot.Pick.home) {
                MusicStack(active: pick == .home) { MusicHomeTab() }
            }
            .customizationID("music.home")
            Tab("새로운 음악", systemImage: "square.grid.2x2.fill", value: MusicRoot.Pick.new) {
                MusicStack(active: pick == .new) { MusicWebPage(url: "/kr/new", title: "새로운 음악", root: true) }
            }
            .customizationID("music.new")
            Tab("라디오", systemImage: "dot.radiowaves.left.and.right", value: MusicRoot.Pick.radio) {
                MusicStack(active: pick == .radio) { MusicWebPage(url: "/kr/radio", title: "라디오", root: true) }
            }
            .customizationID("music.radio")
            if !wide {
                Tab("보관함", systemImage: "music.note.square.stack.fill", value: MusicRoot.Pick.library) {
                    MusicStack(active: pick == .library) { MusicLibraryTab() }
                }
                .customizationID("music.library")
            }
            Tab("검색", systemImage: "magnifyingglass", value: MusicRoot.Pick.search, role: .search) {
                MusicStack(active: pick == .search) { MusicBrowser() }
            }
            .customizationID("music.search")
            if wide {
                TabSection("보관함") {
                    ForEach(libItems, id: \.self) { n in
                        Tab(n.t, systemImage: MusicBrowser.navSymbol(n), value: MusicRoot.Pick.nav(n.g, n.t)) {
                            MusicStack { MusicPageView(source: .nav(n.g, n.t), title: n.t) }
                        }
                        .customizationID("music.nav.\(n.t)")
                        .defaultVisibility(.hidden, for: .tabBar)
                    }
                }
                .customizationID("music.section.library")
                TabSection("플레이리스트") {
                    ForEach(lists, id: \.self) { n in
                        Tab(value: MusicRoot.Pick.nav(n.g, n.t)) {
                            MusicStack { MusicPageView(source: .nav(n.g, n.t), title: n.t) }
                        } label: {
                            Label {
                                Text(n.t)
                            } icon: {
                                if let i = thumbs.icon(n) { Image(uiImage: i) } else { Image(systemName: MusicBrowser.navSymbol(n)) }
                            }
                        }
                        .customizationID("music.list.\(n.t)")
                        .defaultVisibility(.hidden, for: .tabBar)
                    }
                }
                .customizationID("music.section.lists")
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewCustomization($custom)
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
    private var playing: Bool { state == "playing" }

    var body: some View {
        if size == .regular && placement != .inline { pad } else { phone }
    }

    private var inline: Bool { placement == .inline }

    private var phone: some View {
        HStack(spacing: 0) {
            HStack(spacing: inline ? 8 : 9) {
                ZStack {
                    Color.secondary.opacity(0.15)
                    if let img = music.art, !music.loadingPlay {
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
                        Text("재생 중 아님").font(Self.appFont(.subheadline, .semibold)).foregroundStyle(.secondary).lineLimit(1)
                    } else if music.loadingPlay {
                        Text("로드 중…").font(Self.appFont(.subheadline, .semibold)).lineLimit(1)
                    } else {
                        MarqueeText(text: music.now?.title ?? "", font: Self.appFont(.subheadline, .semibold))
                        Text(music.now?.artistName ?? "").font(Self.appFont(.caption1, .regular)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
            .onTapGesture { open(nil) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("크게 열어요")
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

    private func idleRow(art: CGFloat) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: art * 0.16, style: .continuous).fill(Color.secondary.opacity(0.15))
                .overlay(Image(systemName: "music.note").foregroundStyle(.secondary))
                .frame(width: art, height: art)
                .accessibilityHidden(true)
            Text("재생 중 아님").font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    private func key(_ symbol: String, _ label: String, size: Font = .body, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(size).foregroundStyle(on ? Color.accentColor : Color.primary)
                .frame(width: 40, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var pad: some View {
        HStack(spacing: 4) {
            key("shuffle", "임의 재생", on: music.shuffle) { music.toggleShuffle() }
            key("backward.fill", "이전 곡", size: .title3) { music.key("prev") }
            key(playing ? "pause.fill" : "play.fill", playing ? "일시정지" : "재생", size: .title2) { music.key("toggle") }
            key("forward.fill", "다음 곡", size: .title3) { music.key("next") }
            key(music.repeatMode == "one" ? "repeat.1" : "repeat", "반복", on: music.repeatMode != "off") { music.cycleRepeat() }
            Group {
                if hasTrack {
                    HStack(spacing: 10) {
                        ZStack {
                            Color.secondary.opacity(0.15)
                            if let img = music.art, !music.loadingPlay { Image(uiImage: img).resizable().scaledToFill() }
                        }
                        .frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            if music.loadingPlay {
                                Text("로드 중…").font(.subheadline).lineLimit(1)
                            } else {
                                MarqueeText(text: music.now?.title ?? "", font: .subheadline)
                                Text(music.now?.artistName ?? "").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { open(nil) }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("크게 열어요")
                } else {
                    idleRow(art: 36)
                }
            }
            .padding(.leading, 12)
            .frame(maxWidth: .infinity)
            key("ellipsis", "더 보기") { open(nil) }
            key("quote.bubble", "가사") { open("lyrics") }
            key("list.bullet", "재생 대기") { open("queue") }
        }
        .padding(.horizontal, 10)
    }
}
#endif


struct MusicHomeTab: View {
    @ObservedObject private var music = LaptopMusic.shared
    @ObservedObject private var store = MusicWebStore.shared
    @Environment(\.horizontalSizeClass) private var size
    @State private var width: CGFloat = UIScreen.main.bounds.width
    @State private var problem = ""
    @State private var loading = false
    private var wide: Bool { size == .regular }

    private var recent: [LaptopMusic.Item] {
        var seen = Set<String>()
        return music.history.reversed().filter { seen.insert("\($0.t)\u{1f}\($0.s)").inserted }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let p = store.home, let sections = p.sections, !sections.isEmpty {
                    ForEach(Array(sections.enumerated()), id: \.offset) { _, s in
                        MusicShelf(section: s, width: width)
                    }
                } else if loading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                } else {
                    if !problem.isEmpty {
                        MusicProblemRow(text: problem, busy: loading) { Task { await load(fresh: true) } }
                            .padding(.horizontal, MusicMetrics.lead(wide))
                            .padding(.top, 20)
                    }
                    historyShelf
                }
                Color.clear.frame(height: 24)
            }
            .background(GeometryReader { g in
                Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { width = $0 }
            })
        }
        .navigationTitle("홈")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(MusicToast())
        .onAppear { music.loadHistory() }
        .task { await load() }
        .refreshable { await load(fresh: true) }
    }

    @ViewBuilder private var historyShelf: some View {
        if !recent.isEmpty {
            MusicShelfTitle(title: "최근 재생한 음악")
            MusicHScroll {
                ForEach(recent) { it in
                    Button { music.playHistory(it) } label: {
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
        guard !loading else { return }
        loading = store.home == nil
        problem = ""
        defer { loading = false }
        do {
            var p = try await store.loadHome(fresh: fresh)
            if !p.ok { problem = p.note ?? "노트북 Apple Music 홈을 못 읽었어요"; return }
            var tries = 0
            while p.pending == true, tries < 10 {
                tries += 1
                try await Task.sleep(nanoseconds: 3_000_000_000)
                p = try await store.loadHome(fresh: false, again: true)
            }
        } catch is CancellationError {
        } catch {
            if store.home == nil { problem = "노트북에 닿지 않아요. 같은 Wi-Fi인지 봐 주세요" }
        }
    }
}


struct MusicLibraryTab: View {
    @ObservedObject private var music = LaptopMusic.shared
    @ObservedObject private var store = MusicWebStore.shared
    @State private var target: LaptopMusic.Item?
    @State private var go = false

    private func row(_ t: String, _ symbol: String) -> some View {
        HStack(spacing: 20) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.primary).frame(width: 30).accessibilityHidden(true)
            Text(t).font(.body)
        }
        .frame(minHeight: 40)
    }

    var body: some View {
        List {
            Section {
                NavigationLink(destination: MusicPlaylistList()) { row("플레이리스트", "music.note.list") }
                ForEach(music.nav.filter { $0.g == "보관함" }, id: \.self) { n in
                    NavigationLink(destination: MusicPageView(source: .nav(n.g, n.t), title: n.t)) { row(n.t, MusicBrowser.navSymbol(n)) }
                }
            }
            if let p = store.recentAdded, let items = p.items, !items.isEmpty {
                Section {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 20) {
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
                } header: {
                    Text("최근 추가된 항목").font(.title2.weight(.bold)).foregroundColor(.primary).textCase(nil)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("보관함")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(MusicToast())
        .task { await store.loadRecentAdded() }
    }

    @ViewBuilder private func openDestination(_ p: LaptopMusic.Page) -> some View {
        if let t = target { MusicPageView(source: .open(p.ctx ?? "", t), title: t.t) }
    }
}

struct MusicPlaylistList: View {
    @ObservedObject private var music = LaptopMusic.shared
    var body: some View {
        List {
            ForEach(music.nav.filter { $0.g == "플레이리스트" }, id: \.self) { n in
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
        .navigationBarTitleDisplayMode(.inline)
        .modifier(MusicToast())
    }
}


enum MusicMetrics {
    static func lead(_ wide: Bool) -> CGFloat { MusicRowInsets.lead(wide) }
    static func card(_ wide: Bool) -> CGFloat { wide ? 189 : 139 }
    static func gap(_ wide: Bool) -> CGFloat { wide ? 20 : 12 }
    static func column(_ wide: Bool, _ width: CGFloat) -> CGFloat {
        wide ? max(280, (width - lead(true) * 2 - gap(true) * 2) / 3 - 20) : (width - 40) * 0.83
    }
}

struct MusicShelfTitle: View {
    let title: String
    var more: String? = nil
    @Environment(\.horizontalSizeClass) private var size

    private var label: some View {
        HStack(spacing: 4) {
            Text(title).font(.title2.weight(.bold)).foregroundColor(.primary)
            if more != nil {
                Image(systemName: "chevron.right").font(.title3.weight(.semibold)).foregroundColor(.secondary).accessibilityHidden(true)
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
        .padding(.top, 24)
        .padding(.bottom, 10)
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
    @ViewBuilder let art: () -> Art

    var body: some View {
        VStack(alignment: round ? .center : .leading, spacing: 2) {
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
                Text(sub).font(.footnote).foregroundColor(.secondary).lineLimit(1)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Color(.tertiarySystemFill)
                .aspectRatio(1, contentMode: .fit)
                .overlay { if let a = art, let url = URL(string: a) { CoverImage(url: url) } }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(.bottom, 6)
                .accessibilityHidden(true)
            HStack(spacing: 4) {
                Text(title).font(.footnote).lineLimit(1)
                if explicit { MusicRow.badge(10.3) }
            }
            Text(sub).font(.footnote).foregroundColor(.secondary).lineLimit(1)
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
    @ViewBuilder let label: () -> L

    var body: some View {
        Group {
            if let u = item.u, MusicWeb.opens(item.k) {
                NavigationLink(destination: MusicWebPage(url: u, title: item.title)) { label() }
            } else {
                Button {
                    if let u = item.u { LaptopMusic.shared.playLink(u) }
                    else if let x = item.x { LaptopMusic.shared.homePlay(x) }
                } label: { label() }
                    .accessibilityHint("노트북에서 재생해요")
            }
        }
        .buttonStyle(.plain)
        .contextMenu { MusicWebMenu(item: item) }
    }
}

struct MusicWebMenu: View {
    let item: MusicWeb.Item
    var body: some View {
        if let u = item.u {
            let music = LaptopMusic.shared
            if item.k == "song" {
                Button { music.playLink(u) } label: { Label("재생", systemImage: "play") }
                Button { music.playLink(u, how: "next") } label: { Label("바로 다음에 재생", systemImage: "text.line.first.and.arrowtriangle.forward") }
                Button { music.playLink(u, how: "last") } label: { Label("이 다음에 재생", systemImage: "text.line.last.and.arrowtriangle.forward") }
            } else if item.k == "album" || item.k == "playlist" {
                Button { music.playLink(u) } label: { Label("재생", systemImage: "play") }
                Button { music.playLink(u, how: "shuffle") } label: { Label("임의 재생", systemImage: "shuffle") }
            }
        }
    }
}


struct MusicShelf: View {
    let section: MusicWeb.Section
    let width: CGFloat
    var numbered = false
    var albumArtist: String? = nil
    @Environment(\.horizontalSizeClass) private var size
    private var wide: Bool { size == .regular }
    private var lead: CGFloat { MusicMetrics.lead(wide) }
    private var items: [MusicWeb.Item] { section.items }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let t = section.t, !t.isEmpty { MusicShelfTitle(title: t, more: section.more) }
            else if !(numbered && section.k == "list") { Color.clear.frame(height: 14) }
            content
        }
    }

    @ViewBuilder private var content: some View {
        if section.g == true && ["square", "tile", "wide"].contains(section.k) { grid } else { shelf }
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
                        if !it.sub.isEmpty { Text(it.sub).font(.footnote).foregroundColor(.secondary).lineLimit(1) }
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
        case "track": columns(rows: max(section.r ?? 4, 1)) { trackRow($0, last: $1) }
        case "episode": columns(rows: max(section.r ?? 2, 1)) { episodeRow($0, last: $1) }
        case "live": live
        case "brick": MusicBrickGrid(items: items).padding(.horizontal, lead)
        case "list": list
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
        let w: CGFloat = wide ? 225 : min(225, (width - 40) * 0.66)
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
        let w = MusicMetrics.card(wide)
        return MusicWebTap(item: it) {
            MusicCardLabel(title: it.title, sub: it.sub, explicit: it.e == true, round: it.k == "artist", width: w, ratio: ratio) {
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

    private func trackRow(_ it: MusicWeb.Item, last: Bool) -> some View {
        let art: CGFloat = wide ? 46 : 42
        return HStack(spacing: 0) {
            MusicWebTap(item: it) {
                HStack(spacing: 12) {
                    MusicWebArt(item: it, w: art, h: art)
                        .frame(width: art, height: art)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(it.title).font(.callout).lineLimit(1)
                            if it.e == true { MusicRow.explicitBadge }
                        }
                        Text(it.sub).font(.footnote).foregroundColor(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            Menu { MusicWebMenu(item: it) } label: { MusicTrailing.dots }
                .tint(.primary)
                .accessibilityLabel("\(it.title) 더 보기")
        }
        .frame(height: art + 10)
        .overlay(alignment: .bottom) {
            if !last { Divider().padding(.leading, art + 12) }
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
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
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

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                HStack(spacing: 0) {
                    MusicWebTap(item: it) {
                        HStack(spacing: numbered ? 10 : 12) {
                            if numbered {
                                Text(it.n.map { "\($0)" } ?? "\(i + 1)").font(.callout.monospacedDigit()).foregroundColor(.secondary)
                                    .lineLimit(1).fixedSize()
                                    .frame(width: 18)
                                    .overlay(alignment: .leading) { if it.pop == true { MusicRow.popDot } }
                            } else {
                                MusicWebArt(item: it, w: 48, h: 48).frame(width: 48, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                    .accessibilityHidden(true)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(it.title).font(.callout).lineLimit(1)
                                    if it.e == true { MusicRow.badge(numbered ? 10.3 : 11.3) }
                                }
                                if !it.sub.isEmpty && !(numbered && it.sub == albumArtist) {
                                    Text(it.sub).font(.footnote).foregroundColor(.secondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            if let d = it.dur, wide { Text(d).font(.subheadline).foregroundColor(.secondary) }
                        }
                        .frame(minHeight: numbered ? (it.sub.isEmpty || it.sub == albumArtist ? 44 : 57.3) : 56)
                        .contentShape(Rectangle())
                    }
                    Menu { MusicWebMenu(item: it) } label: { MusicTrailing.dotsBox(height: 40) }.tint(.primary)
                }
                .overlay(alignment: .bottom) {
                    Divider().padding(.leading, i == items.count - 1 && numbered && !wide ? 0 : numbered ? 28 : 60)
                        .padding(.trailing, wide ? 0 : 10)
                }
            }
        }
        .padding(.leading, lead)
        .padding(.trailing, wide ? 14 : 10)
    }
}

struct MusicBrickGrid: View {
    let items: [MusicWeb.Item]
    @Environment(\.horizontalSizeClass) private var size
    @State private var target: MusicWeb.Item?
    @State private var go = false

    var body: some View {
        let wide = size == .regular
        let cols = wide ? [GridItem(.adaptive(minimum: 220), spacing: 20)] : [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        LazyVGrid(columns: cols, spacing: wide ? 20 : 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                Button { target = it; go = it.u != nil } label: {
                    (MusicWeb.color(it.c) ?? Color(.tertiarySystemFill))
                        .aspectRatio(1.79, contentMode: .fit)
                        .overlay {
                            GeometryReader { g in
                                if let url = MusicWeb.art(it.a, g.size.width, g.size.height) { CoverImage(url: url) }
                            }
                        }
                        .overlay(alignment: .bottomLeading) {
                            Text(it.title).font(.title3.weight(.semibold)).foregroundColor(.white).lineLimit(2)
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
    var body: some View {
        Group {
            if !items.isEmpty {
                MusicBrickGrid(items: items)
            } else if !problem.isEmpty {
                MusicProblemRow(text: problem) { Task { await load() } }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            }
        }
        .task { await load() }
    }

    @MainActor private func load() async {
        problem = ""
        do {
            let p = try await MusicWebStore.shared.page("/kr/search")
            if p.ok { items = p.sections?.first { $0.k == "brick" }?.items ?? [] } else { problem = p.note ?? "카테고리를 못 받았어요" }
        } catch {
            problem = "노트북에 닿지 않아요"
        }
    }
}

struct MusicWebPage: View {
    let url: String
    let title: String
    var root = false
    @State private var page: MusicWeb.Page?
    @State private var problem = ""
    @State private var loading = false
    @State private var width: CGFloat = UIScreen.main.bounds.width
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let h = page?.head {
                    MusicHeader(kind: h.k, title: h.t, sub: h.s ?? "", meta: h.m ?? "",
                                cover: MusicWeb.art(h.a, 600, 600), playable: h.u != nil && h.k != "artist" && h.k != "curator",
                                canShuffle: h.k != "station", badge: h.b,
                                ink: scheme == .dark && size != .regular ? MusicWeb.deep(h.c) : nil,
                                play: { if let u = h.u { LaptopMusic.shared.playLink(u) } },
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
                ForEach(Array((page?.sections ?? []).enumerated()), id: \.offset) { _, s in
                    MusicShelf(section: s, width: width, numbered: page?.head?.k == "album", albumArtist: page?.head?.s)
                    if s.k == "list", page?.head?.k == "album" {
                        let lines = MusicWeb.footer(page?.head?.f, durations: s.items.map { $0.dur })
                        if !lines.isEmpty {
                            VStack(alignment: .leading, spacing: -1.3) { ForEach(lines, id: \.self) { Text($0) } }
                                .font(.footnote).foregroundColor(.secondary)
                                .padding(.horizontal, MusicMetrics.lead(size == .regular))
                                .padding(.top, 19.7)
                                .padding(.bottom, 14)
                        }
                    }
                }
                Color.clear.frame(height: 24)
            }
            .background(GeometryReader { g in
                Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { width = $0 }
            })
        }
        .background(tint.ignoresSafeArea())
        .navigationTitle(root ? title : (page?.head == nil ? (page?.title ?? title) : ""))
        .navigationBarTitleDisplayMode(.inline)
        .modifier(MusicToast())
        .task { await load() }
    }

    @ViewBuilder private var tint: some View {
        if scheme == .dark, size != .regular, ["album", "playlist"].contains(page?.head?.k ?? ""),
           let top = MusicWeb.deepTop(page?.head?.c), let low = MusicWeb.deep(page?.head?.c) {
            LinearGradient(colors: [top, top, low], startPoint: .top, endPoint: .bottom)
        } else if let c = MusicWeb.color(page?.head?.c) {
            LinearGradient(colors: [c.opacity(0.55), c.opacity(0.25)], startPoint: .top, endPoint: .bottom)
        } else {
            Color.clear
        }
    }

    @MainActor private func load(fresh: Bool = false) async {
        guard !loading, page == nil || fresh else { return }
        loading = true
        problem = ""
        defer { loading = false }
        do {
            let p = try await MusicWebStore.shared.page(url, fresh: fresh)
            if p.ok { page = p } else { problem = p.note ?? "못 열었어요" }
        } catch {
            problem = "노트북에 닿지 않아요. 같은 Wi-Fi인지 봐 주세요"
        }
    }
}


struct MusicHeader: View {
    let kind: String
    let title: String
    let sub: String
    let meta: String
    let cover: URL?
    var playable = true
    var canShuffle = true
    var badge: String? = nil
    var ink: Color? = nil
    var add: (() async -> Bool)? = nil
    let play: () -> Void
    let shuffle: () -> Void
    @Environment(\.horizontalSizeClass) private var size
    @State private var adding = false
    @State private var added = false

    private var art: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.tertiarySystemFill))
            if let cover {
                CoverImage(url: cover)
            } else {
                Image(systemName: kind == "album" ? "square.stack" : "music.note.list").font(.system(size: 56)).foregroundStyle(.secondary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: kind == "artist" ? 150 : 10, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
        .accessibilityHidden(true)
    }

    var body: some View {
        if size == .regular { pad } else { phone }
    }

    private var pad: some View {
        HStack(alignment: .center, spacing: 34) {
            art.frame(width: 300, height: 300)
            VStack(alignment: .leading, spacing: 2) {
                Spacer(minLength: 0)
                Text(title).font(.title.weight(.bold)).lineLimit(2)
                if !sub.isEmpty { Text(sub).font(.title).foregroundStyle(kind == "album" ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)).lineLimit(1) }
                if !meta.isEmpty || badgeText != nil { metaLine.font(.subheadline).foregroundColor(.secondary).lineLimit(2).padding(.top, 4) }
                Spacer(minLength: 0)
                if playable {
                    HStack(spacing: 14) {
                        if canShuffle {
                            Button(action: shuffle) {
                                Image(systemName: "shuffle").font(.title3.weight(.semibold)).foregroundColor(.primary)
                                    .frame(width: 48, height: 48).contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .glass(Circle(), interactive: true)
                            .accessibilityLabel("임의 재생")
                        }
                        Button(action: play) {
                            Label("재생", systemImage: "play.fill").font(.headline).foregroundColor(.black)
                                .frame(width: 160, height: 48)
                                .background(Color.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.bottom, 16)
                }
            }
            .frame(height: 300)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, MusicMetrics.lead(true))
        .padding(.top, 20)
        .padding(.bottom, 24)
    }

    private var badgeText: Text? {
        switch badge {
        case "atmos": return Text("Dolby Atmos")
        case "hires": return Text(Image(systemName: "waveform")) + Text(" Hi-Res 무손실")
        case "lossless": return Text(Image(systemName: "waveform")) + Text(" 무손실")
        default: return nil
        }
    }

    private var metaLine: Text {
        var t = Text(meta)
        if let b = badgeText { t = meta.isEmpty ? b : t + Text(" · ") + b }
        return t
    }

    private var phone: some View {
        let w = min(UIScreen.main.bounds.width * 0.652, 300)
        return VStack(spacing: 0) {
            art.frame(width: w, height: w)
            Text(title).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                .padding(.top, 21)
            if !sub.isEmpty {
                Text(sub).font(.title3).foregroundColor(kind == "album" ? .primary : .secondary).multilineTextAlignment(.center)
                    .padding(.top, 3)
            }
            if !meta.isEmpty || badgeText != nil {
                metaLine.font(.caption.weight(.semibold)).foregroundColor(.primary.opacity(0.78))
                    .multilineTextAlignment(.center).lineLimit(kind == "album" ? 1 : 3)
                    .padding(.top, 6)
            }
            if playable {
                HStack(spacing: 14.7) {
                    if canShuffle {
                        Button(action: shuffle) {
                            Image(systemName: "shuffle").font(.subheadline.weight(.semibold)).foregroundColor(.primary)
                                .frame(width: 47, height: 47).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .glass(Circle(), interactive: true)
                        .accessibilityLabel("임의 재생")
                    } else if add != nil {
                        Color.clear.frame(width: 47, height: 47).accessibilityHidden(true)
                    }
                    Button(action: play) {
                        HStack(spacing: 7) {
                            Image(systemName: "play.fill").font(.subheadline.weight(.bold))
                            Text("재생").font(.body.weight(.bold))
                        }
                        .foregroundColor(ink ?? .black)
                        .frame(width: 159, height: 47)
                        .background(Color.white, in: Capsule())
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
                            .frame(width: 47, height: 47).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .glass(Circle(), interactive: true)
                        .disabled(adding || added)
                        .accessibilityLabel(added ? "보관함에 있음" : "보관함에 추가")
                    } else if canShuffle {
                        Color.clear.frame(width: 47, height: 47).accessibilityHidden(true)
                    }
                }
                .padding(.top, 12)
            }
            Divider().padding(.top, 23.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, -7)
    }
}
