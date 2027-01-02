import MediaPlayer
import SwiftUI

final class MusicLocal: ObservableObject {
    static let shared = MusicLocal()

    @Published private(set) var playlists: [MPMediaPlaylist] = []
    @Published private(set) var me: String? = UserDefaults.standard.string(forKey: "musicMe")
    private var loading = false

    @MainActor func learnName(from page: MusicWeb.Page) {
        let cards = (page.sections ?? []).flatMap { $0.items }
        func cut(_ s: String, _ tail: String) -> String? {
            guard s.hasSuffix(tail) else { return nil }
            let n = String(s.dropLast(tail.count)).trimmingCharacters(in: .whitespaces)
            return n.isEmpty ? nil : n
        }
        let name = cards.lazy.compactMap { cut($0.sub, "님의 Apple Music") }.first
            ?? cards.lazy.compactMap { cut($0.title, "의 스테이션") }.first
        guard let name else { return }
        keep(name)
    }

    @MainActor private func keep(_ name: String) {
        guard me != name else { return }
        me = name
        UserDefaults.standard.set(name, forKey: "musicMe")
        event("사이드바 프로필 이름을 받음")
    }

    static func key(_ s: String) -> String {
        s.replacingOccurrences(of: "[‘’`´']", with: "'", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces).lowercased()
    }

    private var readAt: Date?

    @MainActor func load() async {
        guard !loading, readAt == nil || readAt != MPMediaLibrary.default().lastModifiedDate else { return }
        loading = true
        defer { loading = false }
        let status: MPMediaLibraryAuthorizationStatus = await withCheckedContinuation { c in
            if MPMediaLibrary.authorizationStatus() == .notDetermined {
                MPMediaLibrary.requestAuthorization { c.resume(returning: $0) }
            } else {
                c.resume(returning: MPMediaLibrary.authorizationStatus())
            }
        }
        guard status == .authorized else { event("기기 보관함: 권한 없음(\(status.rawValue))"); return }
        let modified = MPMediaLibrary.default().lastModifiedDate
        let found: [MPMediaPlaylist] = await Task.detached {
            (MPMediaQuery.playlists().collections as? [MPMediaPlaylist]) ?? []
        }.value
        var count: [String: Int] = [:]
        for p in found {
            let a = p.authorDisplayName ?? ""
            if !a.isEmpty, a != "Apple Music" { count[a, default: 0] += 1 }
        }
        let name = count.max { $0.value < $1.value }?.key
        var order: [String: Int] = [:]
        for (i, p) in found.enumerated() {
            let k = Self.key(p.name ?? "")
            if order[k] == nil { order[k] = i }
        }
        ranks = order
        playlists = found
        if let name { keep(name) }
        event("기기 보관함: 플레이리스트 \(found.count)개, 만든 이 이름 \(name == nil ? "없음" : "있음")")
        readAt = modified
    }

    struct SongPart: Hashable {
        let who: String
        let album: String
    }
    @Published private(set) var songs: [String: [SongPart]] = [:]
    private var songsAt: Date?
    private var songsLoading = false

    @MainActor func loadSongs() async {
        await load()
        guard !songsLoading, MPMediaLibrary.authorizationStatus() == .authorized else { return }
        let modified = MPMediaLibrary.default().lastModifiedDate
        guard songsAt == nil || songsAt != modified else { return }
        songsLoading = true
        defer { songsLoading = false }
        let found: [String: [SongPart]] = await Task.detached { () -> [String: [SongPart]] in
            var out: [String: [SongPart]] = [:]
            let all: [MPMediaItem] = MPMediaQuery.songs().items ?? []
            for m in all {
                guard let t = m.title, let who = m.artist, let album = m.albumTitle, !who.isEmpty, !album.isEmpty else { continue }
                let part = SongPart(who: who, album: album)
                let k = MusicLocal.key(t)
                var same: [SongPart] = out[k] ?? []
                if !same.contains(part) { same.append(part) }
                out[k] = same
            }
            return out
        }.value
        parts = [:]
        songs = found
        songsAt = modified
    }

    func songPart(_ x: LaptopMusic.Item) -> SongPart? {
        guard !songs.isEmpty else { return nil }
        let k = "\(x.t)\u{1f}\(x.s)"
        if let known = parts[k] { return known.part }
        let p = split(x)
        parts[k] = Known(part: p)
        return p
    }
    private struct Known { let part: SongPart? }
    private var parts: [String: Known] = [:]

    private func split(_ x: LaptopMusic.Item) -> SongPart? {
        guard let same = songs[Self.key(x.t)] else { return nil }
        let line = Self.flat(x.s) + " "
        var best: [SongPart] = []
        var longest = 0
        for p in same {
            let head = Self.flat("\(p.who) \(p.album)") + " "
            guard line.hasPrefix(head), head.count >= longest else { continue }
            if head.count > longest { best = [] }
            longest = head.count
            best.append(p)
        }
        return best.count == 1 ? best[0] : nil
    }

    private static func flat(_ s: String) -> String {
        key(s.replacingOccurrences(of: "[\u{a0}\u{202f}]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: " · ", with: " ")
            .replacingOccurrences(of: " & ", with: ", "))
    }

    func playlist(_ name: String) -> MPMediaPlaylist? {
        let k = Self.key(name)
        return playlists.first { Self.key($0.name ?? "") == k }
    }

    func rank(_ name: String) -> Int? { ranks[Self.key(name)] }
    private var ranks: [String: Int] = [:]

    static func rows(of list: MPMediaPlaylist) async -> [LaptopMusic.Item] {
        let songs = list.items
        return await Task.detached { () -> [LaptopMusic.Item] in
            songs.prefix(30).enumerated().map { (i, m) -> LaptopMusic.Item in
                let who = (m.artist ?? "").replacingOccurrences(of: " & ", with: ", ")
                let sub = [who, m.albumTitle ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                return LaptopMusic.Item(i: i, t: m.title ?? "", s: sub, k: "song", d: nil, a: nil, n: nil, g: nil, e: m.isExplicitItem ? true : nil, u: nil)
            }
        }.value
    }

    static func rows(ofAlbum title: String, by who: String, whole: Bool) async -> [LaptopMusic.Item]? {
        guard MPMediaLibrary.authorizationStatus() == .authorized else { return nil }
        return await Task.detached { () -> [LaptopMusic.Item]? in
            guard let album = findAlbum(title, by: who) else { return nil }
            let songs: [MPMediaItem] = album.items.filter { $0.mediaType.contains(.music) }
                .sorted { $0.albumTrackNumber < $1.albumTrackNumber }
            let numbers: [Int] = songs.map { $0.albumTrackNumber }
            guard let first = songs.first, numbers.allSatisfy({ $0 > 0 }), Set(numbers).count == numbers.count,
                  songs.allSatisfy({ $0.discNumber <= 1 }) else { return nil }
            if whole, first.albumTrackCount != songs.count { return nil }
            let owner = first.albumArtist ?? ""
            return songs.enumerated().map { (i, m) -> LaptopMusic.Item in
                let artist = m.artist ?? ""
                let sub = artist == owner ? "" : artist
                return LaptopMusic.Item(i: i, t: m.title ?? "", s: sub, k: "song", d: clock(m.playbackDuration), a: nil,
                                        n: m.albumTrackNumber, g: nil, e: m.isExplicitItem ? true : nil, u: nil)
            }
        }.value
    }

    private static func findAlbum(_ title: String, by who: String) -> MPMediaItemCollection? {
        let query = MPMediaQuery.albums()
        query.addFilterPredicate(MPMediaPropertyPredicate(value: title, forProperty: MPMediaItemPropertyAlbumTitle))
        let singer = firstArtist(who)
        let hits: [MPMediaItemCollection] = (query.collections ?? []).filter { c in
            guard let m = c.representativeItem else { return false }
            return firstArtist(m.albumArtist ?? m.artist ?? "") == singer
        }
        return hits.count == 1 ? hits.first : nil
    }

    private static func year(_ m: MPMediaItem) -> Int? {
        if let d = m.releaseDate { return Calendar(identifier: .gregorian).component(.year, from: d) }
        guard let n = m.value(forProperty: "year") as? NSNumber, n.intValue > 0 else { return nil }
        return n.intValue
    }

    static func meta(ofAlbum title: String, by who: String) async -> String? {
        guard MPMediaLibrary.authorizationStatus() == .authorized else { return nil }
        return await Task.detached { () -> String? in
            guard let m = findAlbum(title, by: who)?.representativeItem, let genre = m.genre, !genre.isEmpty else { return nil }
            guard let y = year(m) else { return genre }
            return "\(genre) · \(y)년"
        }.value
    }

    static func years(of albums: [LaptopMusic.Item], by who: String) async -> [Int: Int] {
        guard MPMediaLibrary.authorizationStatus() == .authorized else { return [:] }
        return await Task.detached { () -> [Int: Int] in
            var out: [Int: Int] = [:]
            for x in albums {
                if let m = findAlbum(x.t, by: who)?.representativeItem, let y = year(m) { out[x.i] = y }
            }
            return out
        }.value
    }

    private static func clock(_ time: TimeInterval) -> String? {
        let secs = Int(time)
        guard secs > 0 else { return nil }
        return secs >= 3600 ? String(format: "%d:%02d:%02d", secs / 3600, secs / 60 % 60, secs % 60)
            : String(format: "%d:%02d", secs / 60, secs % 60)
    }

    static func same(_ a: LaptopMusic.Item, _ b: LaptopMusic.Item) -> Bool {
        key(a.t) == key(b.t) && firstArtist(a.s) == firstArtist(b.s)
    }

    static func enrich(_ items: [LaptopMusic.Item], with list: MPMediaPlaylist, pixels: CGFloat = 96) async -> [LaptopMusic.Item] {
        let songs = list.items
        return await Task.detached { () -> [LaptopMusic.Item] in
            let titles: [String] = songs.map { key($0.title ?? "") }
            var places: [String: [Int]] = [:]
            for (i, t) in titles.enumerated() { places[t, default: []].append(i) }
            return items.enumerated().map { (idx, x) -> LaptopMusic.Item in
                let t = key(x.t)
                let same: [Int] = places[t] ?? []
                var at: Int? = same.first
                if same.contains(idx) {
                    at = idx
                } else if same.count > 1 {
                    let who = firstArtist(x.s)
                    at = same.first { firstArtist(songs[$0].artist ?? "") == who }
                }
                guard let at else { return x }
                let m = songs[at]
                var y = x
                if let d = clock(m.playbackDuration) { y.d = d }
                if let img = m.artwork?.image(at: CGSize(width: pixels, height: pixels)),
                   let jpg = img.jpegData(compressionQuality: 0.8) {
                    y.a = "data:image/jpeg;base64," + jpg.base64EncodedString()
                }
                return y
            }
        }.value
    }

    private static func firstArtist(_ s: String) -> String {
        let head = s.components(separatedBy: " · ")[0]
        return key(head.components(separatedBy: CharacterSet(charactersIn: ",&"))[0])
    }
}

final class MusicTint: ObservableObject {
    static let shared = MusicTint()
    @Published var sidebar: Color?
    @Published var artist: ArtistField?
    @Published var wide: ArtistWide?
}

struct SidebarExtend: ViewModifier {
    let on: Bool
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), on { content.backgroundExtensionEffect() } else { content }
        #else
        content
        #endif
    }
}
