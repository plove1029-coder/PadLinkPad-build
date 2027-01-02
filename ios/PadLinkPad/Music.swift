import AVKit
import CoreText
import MediaPlayer
import SwiftUI



final class MusicPanel: ObservableObject {
    static let shared = MusicPanel()
    @Published var queue: [LaptopMusic.Item] = []
    @Published var queueAuto: Bool?
    @Published var autoLater = false
    @Published var autoBusy = false
    @Published var queueNote = ""
    @Published var queueFail = ""
    @Published var queueLoading = false
    @Published var queueBusy: Int?
    @Published var historyBusy: Int?
    @Published var historyClearing = false
    @Published var lyrics: [String] = []
    @Published var lyricsNote = ""
    @Published var lyricsTimes: [Double] = []
    @Published var lyricsWords: [[[Double]]] = []
    @Published var noLyricsKey: String?
}

final class MusicPast: ObservableObject {
    static let shared = MusicPast()
    @Published var items: [LaptopMusic.Item] = []
}

final class MusicShell: ObservableObject {
    static let shared = MusicShell()
    @Published var nav: [LaptopMusic.NavItem] = []
    @Published var goRequest: LaptopMusic.GoRequest?
}

final class LaptopMusic: ObservableObject {
    static let shared = LaptopMusic()
    private let panel = MusicPanel.shared
    private let past = MusicPast.shared
    private let shell = MusicShell.shared

    struct GoRequest: Equatable { let id = UUID(); let url: String; let title: String; var song: String? = nil }
    var goRequest: GoRequest? { get { shell.goRequest } set { shell.goRequest = newValue } }

    struct QueueToast: Equatable { let id = UUID(); let next: Bool }
    @Published var queueToast: QueueToast?
    private func toastQueued(_ next: Bool) {
        DispatchQueue.main.async { self.queueSong = ""; self.cameFrom = nil }
        DispatchQueue.main.async { self.queueToast = QueueToast(next: next) }
    }

    struct Now: Decodable {
        var ok: Bool
        var running: Bool?
        var state: String?
        var title: String?
        var artist: String?
        var note: String?
        var pos: Double?
        var dur: Double?
        var lag: Double?
        var fresh: Bool?
        var srv: Double?
        var sleep: String?
        var sleepLeft: Double?
        var artistName: String { (artist ?? "").components(separatedBy: " — ").first ?? "" }
        var albumName: String { (artist ?? "").components(separatedBy: " — ").dropFirst().first ?? "" }

        static func looksSame(_ a: Now?, _ b: Now?) -> Bool {
            guard let a = a, let b = b else { return a == nil && b == nil }
            func minutes(_ n: Now) -> Int? { n.sleepLeft.map { Int(($0 / 60).rounded(.up)) } }
            guard a.ok == b.ok, a.running == b.running, a.state == b.state, a.note == b.note else { return false }
            guard a.title == b.title, a.artist == b.artist, a.dur == b.dur, a.lag == b.lag else { return false }
            guard a.sleep == b.sleep, minutes(a) == minutes(b) else { return false }
            return a.state == "playing" || a.pos == b.pos
        }
    }
    struct Item: Codable, Identifiable, Hashable {
        let i: Int
        let t: String
        var s: String
        let k: String
        var d: String?
        var a: String?
        let n: Int?
        let g: String?
        let e: Bool?
        var pop: Bool?
        var u: String?
        var x: String?
        var y: Int?
        var id: Int { i }
        var hint: String { LaptopMusic.b64("\(t)\u{1f}\(s)") }
    }
    struct Hints: Decodable {
        let ok: Bool
        let terms: [String]?
    }
    struct Page: Codable {
        let ok: Bool
        let ctx: String?
        let title: String?
        let all: Bool?
        let end: Bool?
        let items: [Item]?
        let note: String?
        let head: Head?
        var cover: String?
        var albums: [Item]?
        var actx: String?
    }
    struct Head: Codable {
        let k: String
        let t: String
        let s: String
        let m: String
    }
    struct PageArt: Decodable {
        struct Row: Decodable { let i: Int; let a: String }
        let ok: Bool
        let cover: String?
        let items: [Row]?
        let url: String?
    }
    struct NavItem: Decodable, Hashable {
        let t: String
        let g: String
        var a: String?
    }
    struct Nav: Decodable {
        let ok: Bool
        let items: [NavItem]?
        let note: String?
    }

    private(set) var now: Now? {
        willSet { if !Now.looksSame(now, newValue) { objectWillChange.send() } }
    }
    @Published private(set) var note = ""
    @Published private(set) var nowFails = 0
    var lost: Bool { now == nil && nowFails >= 3 }
    var trouble: String { !note.isEmpty ? note : lost ? "노트북에 연결할 수 없어요" : "" }
    @Published private(set) var loadingPlay = false
    @Published var failure: String?
    var nav: [NavItem] { get { shell.nav } set { shell.nav = newValue } }
    @Published private(set) var art: UIImage?
    private var artRaw: Data?
    private var artKey = ""
    private var artTryKey = ""
    private var artTries = 0
    private var nowAt = Date()
    private var seeking = false
    private var holdSince: Date?
    private var slew = 0.0

    func position(at d: Date) -> Double {
        guard let n = now, let dur = n.dur, dur > 0 else { return 0 }
        var p = n.pos ?? 0
        let since = d.timeIntervalSince(nowAt)
        let held = holdSince.map { d.timeIntervalSince($0) < 3 } ?? false
        if n.state == "playing" && !seeking && !held { p += since }
        p += slew * max(0, 1 - since)
        return min(max(p, 0), dur)
    }

    private func setNow(_ n: Now?, at: Date = Date(), jump: Bool = false) {
        var n = n
        let flowing = !jump && !seeking && holdSince == nil && now?.state == "playing" && n?.title == now?.title
        let shown = position(at: at)
        if seeking, n?.title == now?.title { n?.pos = now?.pos }
        if n?.state == "playing", n?.fresh == false {
            if flowing {
                n?.pos = shown
                slew = 0
            } else {
                if holdSince == nil { holdSince = Date() }
                slew = 0
                let late = Date().timeIntervalSince(holdSince ?? Date()) > 3
                if !refreshSoon {
                    refreshSoon = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + (late ? 1.2 : 0.4)) { [weak self] in
                        guard let self else { return }
                        self.refreshSoon = false
                        if self.needsNow { self.refresh() }
                    }
                }
            }
        } else {
            holdSince = nil
            if flowing, let m = n?.pos, n?.state == "playing" {
                let err = shown - m
                slew = abs(err) < 0.25 ? err : 0
            } else {
                slew = 0
            }
        }
        sleepEnd = Self.sleepDate(n?.sleepLeft, at)
        if jump { objectWillChange.send() }
        now = n
        nowAt = at
        updateNowPlaying()
    }
    private var refreshSoon = false
    private var lastRtt = 0

    private var seekSeq = 0

    func seek(_ sec: Double) {
        let target = max(0, sec.rounded(.down))
        objectWillChange.send()
        now?.pos = target
        nowAt = Date()
        slew = 0
        seeking = true
        seekSeq += 1
        let seq = seekSeq
        Task {
            let n = try? await call(String(format: "SEEK %.0f", target), Now.self)
            await MainActor.run {
                guard self.seekSeq == seq else { return }
                self.seeking = false
                if let n = n, n.ok {
                    self.setNow(n, jump: true)
                } else {
                    self.nowAt = Date()
                    self.show(n == nil ? "노트북에 연결할 수 없어요" : n?.note ?? "재생 위치를 옮길 수 없어요")
                }
            }
        }
    }

    struct Art: Decodable {
        let ok: Bool
        let key: String?
        let img: String?
    }


    struct Modes: Decodable {
        let ok: Bool
        let shuffle: Bool?
        let `repeat`: String?
        let note: String?
    }
    struct Lyrics: Decodable {
        let ok: Bool
        let key: String?
        let lines: [String]?
        let times: [Double]?
        let words: [[[Double]]]?
        let note: String?
    }

    @Published private(set) var shuffle = false
    @Published private(set) var repeatMode = "off"
    private(set) var lyrics: [String] { get { panel.lyrics } set { panel.lyrics = newValue } }
    private(set) var lyricsNote: String { get { panel.lyricsNote } set { panel.lyricsNote = newValue } }
    private(set) var lyricsTimes: [Double] { get { panel.lyricsTimes } set { panel.lyricsTimes = newValue } }
    private(set) var lyricsWords: [[[Double]]] { get { panel.lyricsWords } set { panel.lyricsWords = newValue } }
    private var lyricsKey = ""
    private var noLyricsKey: String? { get { panel.noLyricsKey } set { panel.noLyricsKey = newValue } }
    private var songKey: String { "\(now?.title ?? "")|\(now?.artist ?? "")" }
    var noLyrics: Bool { noLyricsKey == songKey }
    func forgetNoLyrics() {
        guard noLyricsKey != nil, noLyricsKey != songKey else { return }
        noLyricsKey = nil
        lyricsKey = ""
    }
    var lyricsOpen = false

    private var knownShuffle = false
    private var knownRepeat = "off"
    private var modesSeq = 0

    private func setModes(_ m: Modes?, latest: Bool, pressed: Bool) {
        if let m = m, m.ok {
            knownShuffle = m.shuffle ?? false
            knownRepeat = m.`repeat` ?? "off"
        } else if pressed {
            show(m?.note ?? "노트북에 연결할 수 없어요")
        }
        guard latest, pressed || m?.ok == true else { return }
        shuffle = knownShuffle
        repeatMode = knownRepeat
    }

    func loadModes(_ cmd: String = "MODES") {
        modesSeq += 1
        let seq = modesSeq
        Task {
            let m = try? await call(cmd, Modes.self)
            await MainActor.run { self.setModes(m, latest: self.modesSeq == seq, pressed: cmd != "MODES") }
        }
    }

    func toggleShuffle() {
        shuffle.toggle()
        queueSong = ""
        cameFrom = nil
        loadModes("SHUFFLE")
    }

    func cycleRepeat() {
        repeatMode = ["off": "all", "all": "one"][repeatMode] ?? "off"
        loadModes("REPEAT")
    }

    var lyricsToShare: LyricShare? {
        guard lyricsKey == songKey, !lyrics.isEmpty else { return nil }
        return LyricShare(lines: lyrics, title: now?.title ?? "", artist: now?.artistName ?? "")
    }

    private var lyricsTries = 0

    func loadLyrics(again: Bool = false) {
        let key = songKey
        guard key != lyricsKey else { return }
        if !again { lyricsTries = 0 }
        lyricsKey = key
        lyrics = []
        lyricsTimes = []
        lyricsWords = []
        lyricsNote = "가사를 불러오는 중…"
        Task {
            let l = try? await call("LYRICS", Lyrics.self)
            await MainActor.run {
                guard self.lyricsKey == key else { return }
                self.lyrics = l?.lines ?? []
                if let t = l?.times, t.count == self.lyrics.count {
                    self.lyricsTimes = t
                    if let w = l?.words, w.count == t.count { self.lyricsWords = w }
                }
                if l == nil, self.lyricsTries < 3 {
                    self.lyricsKey = ""
                    self.lyricsTries += 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                        if self.lyricsKey.isEmpty, self.songKey == key { self.loadLyrics(again: true) }
                    }
                    return
                }
                self.lyricsNote = self.lyrics.isEmpty ? (l?.note ?? "가사를 받지 못했어요") : ""
                if l == nil || l?.ok == false { self.lyricsKey = "" }
                else if self.lyrics.isEmpty { self.noLyricsKey = key }
                else if self.noLyricsKey == key { self.noLyricsKey = nil }
            }
        }
    }


    struct QueueReply: Decodable {
        let ok: Bool
        let items: [Item]?
        let note: String?
        let auto: Bool?
        let again: Bool?
        let later: Bool?
    }
    private var againTries = 0
    private var againSong = ""
    struct AutoReply: Decodable {
        let ok: Bool
        let auto: Bool?
        let note: String?
        let later: Bool?
    }
    private(set) var queueAuto: Bool? { get { panel.queueAuto } set { panel.queueAuto = newValue } }
    private(set) var autoLater: Bool { get { panel.autoLater } set { panel.autoLater = newValue } }
    private(set) var autoBusy: Bool { get { panel.autoBusy } set { panel.autoBusy = newValue } }
    private(set) var queue: [Item] { get { panel.queue } set { panel.queue = newValue } }
    private(set) var queueNote: String { get { panel.queueNote } set { panel.queueNote = newValue } }
    private(set) var queueFail: String { get { panel.queueFail } set { panel.queueFail = newValue } }
    private(set) var queueLoading: Bool { get { panel.queueLoading } set { panel.queueLoading = newValue } }
    private(set) var queueBusy: Int? { get { panel.queueBusy } set { panel.queueBusy = newValue } }
    private var queueSeq = 0

    private var queueSong = ""
    private var cameFrom: (song: String, forward: Bool, name: SongName)?

    func neighbor(_ forward: Bool) -> SongName? {
        guard expected == nil, !loadingPlay, let n = now, let title = n.title, !title.isEmpty else { return nil }
        if !forward, position(at: Date()) > 3 { return SongName(title: title, artist: n.artistName) }
        if let c = cameFrom, c.song == songKey, c.forward == forward { return c.name }
        guard forward, repeatMode != "one", queueSong == songKey, let q = queue.first, !q.t.isEmpty else { return nil }
        return SongName(title: q.t, artist: MusicResults.bare(q).components(separatedBy: " — ").first ?? "")
    }

    private var queueDebounce: Task<Void, Never>?

    func loadQueue(keepNote: Bool = false) {
        queueLoading = true
        if queue.isEmpty { queueNote = "" }
        if !keepNote { queueFail = "" }
        queueDebounce?.cancel()
        queueDebounce = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self.fetchQueue()
        }
    }

    private func fetchQueue() {
        queueSeq += 1
        let seq = queueSeq
        let song = songKey
        Task {
            let r = try? await call("QUEUE", QueueReply.self)
            await MainActor.run {
                guard self.queueSeq == seq else { return }
                self.queueLoading = false
                if let r = r, r.ok {
                    self.queueSong = self.songKey == song ? song : ""
                    self.queueAuto = r.auto
                    self.autoLater = r.later == true
                    self.queue = r.items ?? []
                    if self.againSong != self.songKey { self.againSong = self.songKey; self.againTries = 0 }
                    if r.again == true && self.againTries < 3 {
                        self.againTries += 1
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.loadQueue(keepNote: true) }
                    } else if r.again != true { self.againTries = 0 }
                    self.queueNote = self.queue.isEmpty ? (r.note ?? "대기 목록이 비어 있어요") : ""
                    if self.fetchFailed { self.failQueue("") }
                } else {
                    self.failQueue(r?.note)
                    self.fetchFailed = true
                }
            }
        }
    }

    private var fetchFailed = false
    private func failQueue(_ why: String?) {
        queueFail = why ?? "노트북에 연결할 수 없어요"
        fetchFailed = false
    }

    func toggleAuto() {
        guard !autoBusy else { return }
        autoBusy = true
        queueFail = ""
        Task {
            let r = try? await call("AUTOPLAY", AutoReply.self)
            await MainActor.run {
                self.autoBusy = false
                if r?.ok == true { self.queueAuto = r?.auto; self.autoLater = r?.later == true } else { self.failQueue(r?.note) }
            }
            refresh()
            await MainActor.run { self.loadQueue(keepNote: true) }
        }
    }

    func playQueue(_ item: Item) {
        guard queueBusy == nil else { return }
        queueBusy = item.i
        queueFail = ""
        Task {
            let r = try? await call("QPLAY \(item.i) \(item.hint)", Page.self)
            await MainActor.run {
                self.queueBusy = nil
                if r?.ok != true { self.failQueue(r?.note) }
            }
            refresh()
            await MainActor.run { self.loadQueue(keepNote: true) }
        }
    }

    private(set) var history: [Item] { get { past.items } set { if past.items != newValue { past.items = newValue } } }
    private(set) var historyBusy: Int? { get { panel.historyBusy } set { panel.historyBusy = newValue } }

    func loadHistory() {
        Task {
            let r = try? await call("HISTORY", QueueReply.self)
            await MainActor.run { if let r, r.ok { self.history = (r.items ?? []).reversed() } }
        }
    }

    private(set) var historyClearing: Bool { get { panel.historyClearing } set { panel.historyClearing = newValue } }

    func clearHistory() {
        guard !historyClearing else { return }
        historyClearing = true
        queueFail = ""
        Task {
            let r = try? await call("HCLEAR", AutoReply.self)
            await MainActor.run {
                self.historyClearing = false
                if r?.ok == true { self.history = [] } else { self.failQueue(r?.note) }
            }
        }
    }

    func playHistory(_ item: Item, home: Bool = false) {
        guard historyBusy == nil else { return }
        historyBusy = item.i
        queueFail = ""
        Task {
            let r = try? await call("HPLAY \(item.i) \(item.hint)", Page.self)
            await MainActor.run {
                self.historyBusy = nil
                if r?.ok != true {
                    if home { self.failure = r?.note ?? "노트북에 연결할 수 없어요" } else { self.failQueue(r?.note) }
                }
            }
            refresh()
            await MainActor.run { self.loadQueue(keepNote: true); self.loadHistory() }
        }
    }

    struct ActReply: Decodable {
        let ok: Bool
        let note: String?
        let fav: Bool?
        let link: String?
        let auto: Bool?
    }
    @Published private var favs: [String: Bool] = [:]
    var favorite: Bool { favs[now?.title ?? ""] ?? false }

    func act(_ what: String) async -> ActReply? {
        let (cmd, song): (String, String?) = await MainActor.run {
            (what == "fav" ? "fav \(self.favorite ? "off" : "on")" : what, self.now?.title)
        }
        let r = try? await call("ACT \(cmd)", ActReply.self)
        if what == "fav", let f = r?.fav, let t = song { await MainActor.run { self.favs[t] = f } }
        if what == "station" { refresh(); await MainActor.run { self.loadQueue(keepNote: true) } }
        return r
    }



    private var sleepEnd: Date?

    private static func sleepDate(_ left: Double?, _ at: Date) -> Date? {
        guard let left = left else { return nil }
        return at.addingTimeInterval(left)
    }

    var sleepNote: String? {
        if now?.sleep == "END" { return "노래 종료 시" }
        guard let end = sleepEnd else { return nil }
        let minutes = max(1, Int((end.timeIntervalSinceNow / 60).rounded(.up)))
        return minutes >= 60 ? "1시간 남음" : "\(minutes)분 남음"
    }

    struct SleepReply: Decodable { let ok: Bool; let sleep: String?; let sleepLeft: Double?; let note: String? }

    func setSleep(_ what: String) async -> String? {
        guard let r = try? await call("SLEEP \(what)", SleepReply.self) else { return "노트북에 연결할 수 없어요" }
        guard r.ok else { return r.note ?? "타이머를 설정할 수 없어요" }
        await MainActor.run {
            self.sleepEnd = Self.sleepDate(r.sleepLeft, Date())
            self.now?.sleep = r.sleep
            self.now?.sleepLeft = r.sleepLeft
        }
        return nil
    }


    private var nowPlayingOn = false
    private var commandsReady = false
    private var npPlaying: Bool?

    var nowIsRecent: Bool { nowPlayingOn || Date().timeIntervalSince(askedAt) < 6 }

    func nowPlaying(_ on: Bool) {
        guard on != nowPlayingOn else { return }
        let recent = nowIsRecent
        nowPlayingOn = on
        npPlaying = nil
        watch(on)
        if on, !recent, !nowBusy { refresh() }
        let c = MPRemoteCommandCenter.shared()
        if on && !commandsReady {
            commandsReady = true
            c.playCommand.addTarget { [weak self] _ in
                if self?.now?.state != "playing" { self?.key("toggle") }
                return .success
            }
            c.pauseCommand.addTarget { [weak self] _ in
                if self?.now?.state == "playing" { self?.key("toggle") }
                return .success
            }
            c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.key("toggle"); return .success }
            c.nextTrackCommand.addTarget { [weak self] _ in self?.key("next"); return .success }
            c.previousTrackCommand.addTarget { [weak self] _ in self?.key("prev"); return .success }
            c.changePlaybackPositionCommand.addTarget { [weak self] e in
                guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
                self?.seek(e.positionTime + (self?.now?.lag ?? 0))
                return .success
            }
        }
        for cmd in [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand, c.nextTrackCommand,
                    c.previousTrackCommand, c.changePlaybackPositionCommand] { cmd.isEnabled = on }
        npKey = ""
        if !on { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil } else if recent { updateNowPlaying() }
    }

    private var npKey = ""
    private var npZero = 0.0
    private var npAt = Date.distantPast

    private func updateNowPlaying() {
        guard nowPlayingOn else { return }
        let playing = now?.state == "playing"
        if playing != npPlaying { npPlaying = playing; Speaker.shared.musicPlaying(playing) }
        guard let n = now, n.state == "playing" || n.state == "paused", let title = n.title, !title.isEmpty else {
            if npKey != "없음" { npKey = "없음"; MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
            return
        }
        let t = Date()
        let elapsed = max(0, position(at: t) - (n.lag ?? 0))
        let cover = art.map { ObjectIdentifier($0).hashValue } ?? 0
        let key = "\(title)|\(n.artist ?? "")|\(n.dur ?? 0)|\(playing)|\(cover)"
        let zero = playing ? t.timeIntervalSinceReferenceDate - elapsed : elapsed
        if key == npKey, abs(zero - npZero) < 0.5, t.timeIntervalSince(npAt) < 30 { return }
        npKey = key; npZero = zero; npAt = t
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: n.artistName,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let d = n.dur, d > 0 { info[MPMediaItemPropertyPlaybackDuration] = d }
        if let album = (n.artist ?? "").components(separatedBy: " — ").dropFirst().first, !album.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if let img = art { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img } }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }


    private var timer: Timer?
    private var watchers = 0
    private var noteSeq = 0

    static func b64(_ s: String) -> String { Data(s.utf8).base64EncodedString() }

    func call<T: Decodable>(_ cmd: String, _ type: T.Type) async throws -> T {
        let d = try await LanClient.shared.fetch("MUSIC \(cmd)")
        return try JSONDecoder().decode(T.self, from: d)
    }

    private var needsNow: Bool { nowPlayingOn || UIApplication.shared.applicationState != .background }
    private var foreground: NSObjectProtocol?

    func watch(_ on: Bool) {
        if foreground == nil {
            foreground = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.timer != nil else { return }
                self.nextNow = .distantPast
                self.refresh()
            }
        }
        watchers = max(0, watchers + (on ? 1 : -1))
        if watchers > 0, timer == nil {
            nowFails = 0; nextNow = .distantPast
            refresh()
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
            timer?.tolerance = 0.2
        } else if watchers == 0 {
            timer?.invalidate()
            timer = nil
        }
    }

    private var nextNow = Date.distantPast
    private var nowBusy = false

    private var askedAt = Date.distantPast

    private func tick() {
        guard needsNow else { return }
        let playing = now?.state == "playing"
        let ending = playing && (now?.dur ?? 0) > 0 && position(at: Date()) >= (now?.dur ?? 0) - 0.5
        let asleep = !playing && UIApplication.shared.applicationState == .background && Date().timeIntervalSince(soundAt) > 20
        let gap = ending ? 1.0 : asleep ? 15.0 : lyricsOpen && playing ? 2.0 : 4.0
        guard !nowBusy, Date() >= nextNow, Date().timeIntervalSince(askedAt) >= gap - 0.3 else { return }
        refresh()
    }

    private var soundAt = Date.distantPast
    func soundBack() {
        soundAt = Date()
        guard nowPlayingOn, !nowBusy, now?.state != "playing" else { return }
        nextNow = .distantPast
        refresh()
    }

    func refresh() {
        guard Thread.isMainThread else { DispatchQueue.main.async { [weak self] in self?.refresh() }; return }
        nowBusy = true
        askedAt = Date()
        Task {
            let pred: String? = await MainActor.run {
                self.lyricsOpen && self.now?.state == "playing" && !self.seeking
                    ? String(format: "%.2f %d", self.position(at: Date()), self.lastRtt) : nil
            }
            let got = try? await LanClient.shared.fetchTimed("MUSIC " + (pred.map { "NOW \($0)" } ?? "NOW"))
            let n: Now? = got.flatMap { try? JSONDecoder().decode(Now.self, from: $0.data) }
            let t1 = Date()
            let rtt = got?.trip ?? 0
            let back = max(0, (rtt - (n?.srv ?? 0)) / 2)
            let missed = await MainActor.run { () -> Bool in
                self.nowBusy = false
                if n == nil {
                    self.nowFails += 1
                    self.nextNow = Date().addingTimeInterval(min(4 * pow(2, Double(self.nowFails)), 60))
                    if self.nowFails < 3, self.now != nil { return true }
                } else {
                    if self.nowFails != 0 { self.nowFails = 0 }
                    self.nextNow = .distantPast
                }
                self.lastRtt = Int(rtt * 1000)
                self.setNow(n, at: t1.addingTimeInterval(-back))
                return false
            }
            if missed { return }
            let key = "\(n?.title ?? "")|\(n?.artist ?? "")"
            let playing = n?.state == "playing" || n?.state == "paused"
            let need = await MainActor.run { () -> Bool in
                if !playing { self.art = nil; self.artKey = ""; self.artFor = ""; self.artTryKey = ""; return false }
                if key == self.artKey { return false }
                if key != self.artTryKey { self.artTryKey = key; self.artTries = 0 }
                guard self.artTries < 8 else { return false }
                self.artTries += 1
                self.artKey = key
                return true
            }
            if need {
                let a = try? await call("ART", Art.self)
                let raw: Data? = a?.key == key ? a?.img.flatMap { Data(base64Encoded: $0) } : nil
                let img: UIImage? = raw.flatMap { UIImage(data: $0) }.map { $0.preparingForDisplay() ?? $0 }
                await MainActor.run {
                    guard self.artKey == key else { return }
                    if img == nil || self.art == nil || raw != self.artRaw {
                        self.art = img
                        self.artRaw = img == nil ? nil : raw
                    }
                    self.artFor = img == nil ? "" : key
                    self.settle()
                    if img == nil {
                        self.artKey = ""
                        if self.artTries <= 2 { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.refresh() } }
                        if a == nil, self.artTryKey == key, self.artTries > 2 { self.artTries -= 1 }
                    }
                    self.updateNowPlaying()
                }
            }
        }
    }

    func openLink(_ url: URL) -> Bool {
        guard url.scheme == "padlink", url.host == "music",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return false }
        if let q = items.first(where: { $0.name == "q" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
            show("")
            let before = nowKey
            begin(nil, "", nil)
            let seq = playSeq
            Task {
                do {
                    let r = try await call("SAY \(Self.b64(q))", Page.self)
                    await MainActor.run { self.show(r.ok ? "" : r.note ?? "재생할 수 없어요") }
                } catch {
                    await MainActor.run { self.show("노트북에 연결할 수 없어요") }
                }
                refresh()
                await landed(from: before, seq)
            }
            return true
        }
        guard let raw = items.first(where: { $0.name == "u" })?.value,
              let start = raw.range(of: "https://music.apple.com")
        else { return false }
        let link = String(raw[start.lowerBound...].prefix { !$0.isWhitespace })
        let next = items.contains { $0.name == "next" && $0.value == "1" }
        show(next ? "대기 목록에 추가하는 중이에요" : "", keep: next)
        let before = nowKey
        if !next { begin(nil, "", nil) }
        let seq = playSeq
        Task {
            do {
                let r = try await call("LINK \(Self.b64(link))\(next ? " next" : "")", Page.self)
                await MainActor.run { self.show(r.ok ? "" : r.note ?? (next ? Self.cannotQueue : "재생할 수 없어요")) }
            } catch {
                await MainActor.run { self.show("노트북에 연결할 수 없어요") }
            }
            refresh()
            if !next { await landed(from: before, seq) }
        }
        return true
    }

    func key(_ k: String) {
        let left = songKey
        let name = SongName(title: now?.title ?? "", artist: now?.artistName ?? "")
        Task {
            do {
                let n = try await call("KEY \(k)", Now.self)
                await MainActor.run {
                    if n.ok {
                        self.setNow(n, jump: true)
                        if k == "next" || k == "prev", self.songKey != left, !name.title.isEmpty {
                            self.cameFrom = (self.songKey, k == "prev", name)
                        }
                        self.refresh()
                    } else { self.show(n.note ?? "지금은 조작할 수 없어요") }
                }
            } catch {
                await MainActor.run { self.show("노트북에 연결할 수 없어요") }
            }
        }
    }

    enum PlayHow: String { case now, next, last }

    func play(ctx: String, item: Item, how: PlayHow, by: String = "", cover: URL? = nil) {
        if how != .now { toastQueued(how == .next) }
        let cmd = "PLAY \(ctx) \(item.i) \(how.rawValue) \(item.hint)" + (item.u.map { " \(Self.b64($0))" } ?? "")
        let who = MusicResults.bare(item)
        request(cmd, loading: how == .now, fail: how == .now ? "재생할 수 없어요" : Self.cannotQueue,
                title: item.k == "song" ? item.t : nil, artist: who.isEmpty ? by : who, cover: item.a.flatMap { URL(string: $0) } ?? cover)
    }

    private static let cannotQueue = "대기 목록에 추가할 수 없어요"

    func playAll(ctx: String, shuffle: Bool, first: Item? = nil, by: String = "", cover: URL? = nil, done: (() -> Void)? = nil) {
        let f = shuffle ? nil : first
        request("ALL \(ctx) \(shuffle ? "shuffle" : "play")", loading: true, fail: "재생할 수 없어요",
                title: f?.t, artist: f.map { $0.s.isEmpty ? by : $0.s } ?? "", cover: f?.a.flatMap { URL(string: $0) } ?? cover, done: done)
    }

    func queueAll(ctx: String, next: Bool) {
        toastQueued(next)
        request("ALL \(ctx) \(next ? "next" : "last")", loading: false, fail: Self.cannotQueue)
    }

    func playLink(_ url: String, how: String = "now", title: String? = nil, artist: String = "", cover: URL? = nil) {
        let queued = how == "next" || how == "last"
        if queued { toastQueued(how == "next") }
        request("LINK \(Self.b64(url))\(how == "now" ? "" : " \(how)")", loading: how == "now" || how == "shuffle" || how == "station",
                fail: queued ? Self.cannotQueue : "재생할 수 없어요", title: how == "now" ? title : nil, artist: artist, cover: cover)
    }

    func homePlay(_ key: String) {
        request("HOMEPLAY \(key)", loading: true, fail: "재생할 수 없어요")
    }

    struct AddReply: Decodable { let ok: Bool; let added: Bool?; let note: String? }

    func addToLibrary(ctx: String) async -> Bool {
        do {
            let r = try await call("ADDLIB \(ctx)", AddReply.self)
            if !r.ok { await MainActor.run { failure = r.note ?? "보관함에 추가할 수 없어요" } }
            return r.ok && r.added == true
        } catch {
            await MainActor.run { failure = "노트북에 연결할 수 없어요" }
            return false
        }
    }

    @discardableResult func linkAct(_ url: String, _ how: String, _ extra: String? = nil) async -> Bool {
        do {
            let r = try await call("LINK \(Self.b64(url)) \(how)" + (extra.map { " \(Self.b64($0))" } ?? ""), AddReply.self)
            if !r.ok { await MainActor.run { failure = r.note ?? "지금은 할 수 없어요" } }
            return r.ok
        } catch {
            await MainActor.run { failure = "노트북에 연결할 수 없어요" }
            return false
        }
    }

    func ensureNav() async {
        guard nav.isEmpty, let r = try? await call("LIB", Nav.self), r.ok else { return }
        await MainActor.run { nav = r.items ?? [] }
    }

    func addLink(_ url: String) async -> Bool {
        do {
            let r = try await call("LINK \(Self.b64(url)) add", AddReply.self)
            if !r.ok { await MainActor.run { failure = r.note ?? "보관함에 추가할 수 없어요" } }
            return r.ok && r.added == true
        } catch {
            await MainActor.run { failure = "노트북에 연결할 수 없어요" }
            return false
        }
    }

    struct Expected {
        let title: String
        let artist: String
        var art: UIImage?
    }
    @Published private(set) var expected: Expected?
    private var playSeq = 0
    private var artFor = ""
    private var nowKey: String { "\(now?.title ?? "")|\(now?.artist ?? "")" }

    var shownTitle: String { expected?.title ?? now?.title ?? "" }
    var shownArtist: String { expected?.artist ?? now?.artistName ?? "" }
    var shownArt: UIImage? { expected != nil ? expected?.art : loadingPlay ? nil : art }
    var shownPlays: Bool { expected != nil || now?.state == "playing" }
    var blankLoading: Bool { loadingPlay && expected == nil }

    private func begin(_ title: String?, _ artist: String, _ cover: URL?) {
        playSeq += 1
        loadingPlay = true
        guard let title, !title.isEmpty else { expected = nil; return }
        let seq = playSeq
        let by = artist.components(separatedBy: " — ").first ?? artist
        let seen = cover.flatMap { CoverImage.seen($0) }
        expected = Expected(title: title, artist: by, art: seen)
        guard seen == nil, let cover else { return }
        Task {
            guard let res = try? await URLSession.shared.data(from: cover), let img = UIImage(data: res.0) else { return }
            await MainActor.run { if self.playSeq == seq { self.expected?.art = img } }
        }
    }

    private func landed(from before: String, _ seq: Int) async {
        let limit: Double = await MainActor.run { self.expected == nil ? 1.5 : 4 }
        let end = Date().addingTimeInterval(limit)
        while Date() < end {
            let done = await MainActor.run { () -> Bool in
                guard self.playSeq == seq else { return true }
                let mine = self.expected != nil && self.expected?.title == self.now?.title
                if self.now?.state == "playing", mine || self.nowKey != before { return true }
                if !self.nowBusy { self.refresh() }
                return false
            }
            if done { break }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        await MainActor.run {
            guard self.playSeq == seq else { return }
            self.loadingPlay = false
            self.settle()
        }
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        await MainActor.run { if self.playSeq == seq, self.expected != nil { self.expected = nil } }
    }

    private func settle() {
        if expected != nil, !loadingPlay, artFor == nowKey { expected = nil }
    }

    private func giveUp(_ seq: Int) {
        guard playSeq == seq else { return }
        expected = nil
        loadingPlay = false
    }

    private func request(_ cmd: String, loading: Bool, fail: String, title: String? = nil, artist: String = "", cover: URL? = nil,
                         done: (() -> Void)? = nil) {
        let before = nowKey
        if loading { begin(title, artist, cover) }
        let seq = playSeq
        Task {
            var why: String?
            do {
                let r = try await call(cmd, Page.self)
                if !r.ok { why = r.note ?? fail }
            } catch {
                why = "노트북에 연결할 수 없어요"
            }
            let failed = why
            await MainActor.run {
                self.failure = failed
                if loading, failed != nil { self.giveUp(seq) }
                done?()
            }
            refresh()
            if loading, failed == nil { await landed(from: before, seq) }
        }
    }

    func show(_ text: String, keep: Bool = false) {
        noteSeq += 1
        let seq = noteSeq
        note = text
        if keep { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.noteSeq == seq { self?.note = "" }
        }
    }
}


struct AppleMusicMark: View {
    var size: CGFloat = 24
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.98, green: 0.36, blue: 0.45), Color(red: 0.98, green: 0.14, blue: 0.23)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay(Image(systemName: "music.note").font(.system(size: size * 0.58, weight: .bold)).foregroundColor(.white))
    }
}

struct MusicCard: View {
    @ObservedObject var music = LaptopMusic.shared
    @ObservedObject private var shell = MusicShell.shared
    var enabled = true
    @State private var showPlayer = false
    @State private var showMusic = false
    @State private var musicWithPlayer = false
    @State private var showAbout = false

    private var state: String { music.now?.state ?? "none" }
    private var hasTrack: Bool { state == "playing" || state == "paused" || music.loadingPlay }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button { musicWithPlayer = false; showMusic = true } label: {
                    HStack(spacing: 0) {
                        Image("AppleMusicWordmark").resizable().scaledToFit().frame(height: 17)
                            .padding(.leading, 3)
                            .foregroundStyle(.primary)
                            .accessibilityLabel("Apple Music")
                        Spacer(minLength: 8)
                    }
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -14)
                InfoButton(name: "설명") { showAbout = true }
                    .alert("Apple Music", isPresented: $showAbout) {
                        Button("확인", role: .cancel) {}
                    } message: {
                        Text("노트북의 Apple Music을 여기서 재생할 수 있어요")
                    }
            }
            .cardRow()
            CardDivider()
            if hasTrack {
                NowPlayingRow(art: UI.icon, card: true) { musicWithPlayer = true; showMusic = true }.cardRow()
            } else {
                emptyRow.cardRow()
            }
            if !music.note.isEmpty {
                Text(music.note).font(.subheadline).foregroundStyle(.secondary).cardRow(afterTitle: true)
            }
        }
        .homeCard()
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .onAppear { music.watch(true) }
        .onDisappear { music.watch(false) }
        .musicPlayer($showPlayer)
        .fullScreenCover(isPresented: $showMusic) { MusicRoot(startWithPlayer: musicWithPlayer) }
        .onChange(of: shell.goRequest) { r in if r != nil, !showMusic { musicWithPlayer = false; showMusic = true } }
    }

    private var emptyRow: some View {
        let stuck = music.lost || (!enabled && music.now == nil && music.nowFails > 0)
        let waiting = music.now == nil && !stuck
        return HStack(spacing: UI.gap) {
            RowIcon(symbol: "music.note.list", busy: waiting)
            Text(stuck ? "노트북에 연결할 수 없어요" : waiting ? "불러오는 중이에요" : "재생 중이 아님").font(.body)
        }
        .accessibilityElement(children: .combine)
    }
}

struct NowPlayingRow: View {
    @ObservedObject var music = LaptopMusic.shared
    var art: CGFloat = 40
    var card = false
    let open: () -> Void

    private var playing: Bool { music.shownPlays }
    private var artist: String { !card && !music.trouble.isEmpty ? music.trouble : music.shownArtist }
    private var titleFont: Font { card ? .body : .subheadline.weight(.semibold) }

    private func key(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.title3)
            .frame(width: 36, height: card ? 44 : 36, alignment: card ? .trailing : .center)
            .contentShape(Rectangle())
    }

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    Color.secondary.opacity(0.15)
                    if let img = music.shownArt {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        Image(systemName: "music.note").foregroundStyle(.secondary)
                    }
                }
                .frame(width: art, height: art)
                .clipShape(RoundedRectangle(cornerRadius: art * 0.16, style: .continuous))
                .accessibilityHidden(true)
                if music.blankLoading {
                    Text("로드 중…").font(titleFont).lineLimit(1)
                } else {
                    VStack(alignment: .leading, spacing: card ? UI.line : 2) {
                        Text(music.shownTitle).font(titleFont).lineLimit(1)
                        if !artist.isEmpty {
                            Text(artist).font(card ? .subheadline : .caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 8)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("플레이어를 열어요")
            Button { music.key("toggle") } label: { key(playing ? "pause.fill" : "play.fill") }
                .padding(.vertical, card ? -14 : 0)
                .accessibilityLabel(playing ? "일시정지" : "재생")
            Button { music.key("next") } label: { key("forward.fill") }
                .padding(.vertical, card ? -14 : 0)
                .accessibilityLabel("다음 곡")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }
}


extension View {
    func musicPlayer(_ shown: Binding<Bool>) -> some View {
        background(PlayerPresenter(shown: shown))
    }

    @ViewBuilder func matchedArt(_ on: Bool, _ ns: Namespace.ID) -> some View {
        if on { matchedGeometryEffect(id: "art", in: ns) } else { self }
    }
}

extension UIFont {
    static func player(_ size: CGFloat, _ weight: UIFont.Weight, _ style: UIFont.TextStyle) -> UIFont {
        .systemFont(ofSize: max(size, UIFontMetrics(forTextStyle: style).scaledValue(for: size)), weight: weight)
    }
}

struct RiseIn: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 32)
            .onAppear {
                withAnimation(.spring(response: 0.55, dampingFraction: 0.92).delay(0.08)) { shown = true }
            }
    }
}

private struct RaiseToListen: ViewModifier {
    @ObservedObject private var speaker = Speaker.shared
    let wake: () -> Void

    init(wake: @escaping () -> Void) { self.wake = wake }

    func body(content: Content) -> some View {
        content
            .onAppear {
                SystemVolume.shared.onRaise = wake
                if !speaker.on { SystemVolume.shared.armButtons() }
            }
            .onChange(of: speaker.on) { on in if on { SystemVolume.shared.disarm() } else { SystemVolume.shared.armButtons() } }
            .onDisappear { SystemVolume.shared.disarm(); SystemVolume.shared.onRaise = nil }
    }
}

private struct ArtPlate: UIViewRepresentable {
    let image: UIImage?
    let on: Bool
    let laid: CGFloat
    let corner: CGFloat

    func makeUIView(context: Context) -> ArtPlateView { ArtPlateView() }
    func updateUIView(_ v: ArtPlateView, context: Context) { v.show(image, on: on, laid: laid, corner: corner) }
}

private final class ArtPlateView: UIView {
    private let plate = UIView()
    private let clip = UIView()
    private let picture = UIImageView()
    private let note = UIImageView(image: UIImage(systemName: "music.note"))
    private var on: Bool?
    private var laid: CGFloat = 0
    private var corner: CGFloat = 0

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        overrideUserInterfaceStyle = .dark
        clip.clipsToBounds = true
        clip.layer.cornerCurve = .continuous
        clip.backgroundColor = UIColor.white.withAlphaComponent(0.08)
        picture.contentMode = .scaleAspectFill
        note.contentMode = .center
        note.tintColor = .secondaryLabel
        plate.layer.shadowColor = UIColor.black.cgColor
        addSubview(plate)
        plate.addSubview(clip)
        clip.addSubview(note)
        clip.addSubview(picture)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("스토리보드로 만들지 않는다") }

    func show(_ image: UIImage?, on: Bool, laid: CGFloat, corner: CGFloat) {
        if picture.image !== image { picture.image = image }
        note.isHidden = image != nil
        if self.laid != laid || self.corner != corner {
            note.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: laid / 4)
            setNeedsLayout()
        }
        let was = self.on, old = self.laid
        self.on = on
        self.laid = laid
        self.corner = corner
        guard was != on else { return }
        let l = plate.layer
        let seen = l.presentation() ?? l
        let size = (seen.value(forKeyPath: "transform.scale.x") as? NSNumber)?.doubleValue ?? 1
        let dark = seen.shadowOpacity, wide = seen.shadowRadius, drop = seen.shadowOffset
        l.shadowOpacity = on ? 0.4 : 0.22
        l.shadowRadius = on ? 28 : 14
        l.shadowOffset = CGSize(width: 0, height: on ? 14 : 6)
        guard was != nil, old > 0, laid > 0, window != nil else { return }
        spring("transform.scale", from: size * Double(old / laid), to: 1.0, on)
        spring("shadowOpacity", from: dark, to: l.shadowOpacity, on)
        spring("shadowRadius", from: wide, to: l.shadowRadius, on)
        spring("shadowOffset", from: NSValue(cgSize: drop), to: NSValue(cgSize: l.shadowOffset), on)
    }

    private func spring(_ key: String, from: Any, to: Any, _ on: Bool) {
        let response = on ? 0.5 : 0.42, damping = on ? 0.6 : 1.0
        let a = CASpringAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        a.mass = 1
        a.stiffness = CGFloat(pow(2 * Double.pi / response, 2))
        a.damping = CGFloat(4 * Double.pi * damping / response)
        a.duration = a.settlingDuration
        plate.layer.add(a, forKey: key)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let box = CGRect(origin: .zero, size: bounds.size)
        plate.bounds = box
        plate.center = CGPoint(x: bounds.midX, y: bounds.midY)
        clip.frame = box
        clip.layer.cornerRadius = corner
        picture.frame = box
        note.frame = box
        plate.layer.shadowPath = UIBezierPath(roundedRect: box, cornerRadius: corner).cgPath
    }
}

struct MusicPlayer: View {
    @ObservedObject var music = LaptopMusic.shared
    @ObservedObject var panel = MusicPanel.shared
    @ObservedObject var past = MusicPast.shared
    @ObservedObject var speaker = Speaker.shared
    @State private var scrub: Double?
    @State private var showLyrics = false
    @State private var showQueue = false
    static var startPane: String?
    let close: (Bool) -> Void
    @State private var tapPlaying: Bool?
    @State private var tapSeq = 0
    @State private var controlsHidden = false
    @State private var hideToken = 0
    @State private var touchStart: CGPoint = .zero
    @State private var touchLowerHidden = false
    @Namespace private var artNS

    private var lyricsFlow: Bool { !music.lyricsTimes.isEmpty }
    private var lyricsStill: Bool { !music.lyrics.isEmpty && !lyricsFlow }

    private func scheduleHide() {
        hideToken += 1
        let k = hideToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            guard k == hideToken, lyricsOn, lyricsFlow, scrub == nil, shownPlaying, hideAllowed, !UIAccessibility.isVoiceOverRunning else { return }
            withAnimation(.easeInOut(duration: 0.45)) { controlsHidden = true }
        }
    }

    private func revealControls(schedule: Bool = true) {
        if controlsHidden { withAnimation(.easeInOut(duration: 0.4)) { controlsHidden = false } }
        if schedule { scheduleHide() } else { hideToken += 1 }
    }

    private var lyricTapAllowed: Bool { !touchLowerHidden }

    private var hideAllowed: Bool {
        let b = UIScreen.main.bounds.size
        return !(min(b.width, b.height) >= 700 && b.width > b.height)
    }

    private func lyricsTouch(_ height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                guard v.startLocation != touchStart else { return }
                touchStart = v.startLocation
                touchLowerHidden = lyricsOn && controlsHidden && v.startLocation.y > height * 0.5
            }
            .onEnded { v in
                guard lyricsOn else { return }
                let tap = abs(v.translation.width) < 10 && abs(v.translation.height) < 10
                if !controlsHidden { scheduleHide() }
                else if tap && v.startLocation.y > height * 0.5 { revealControls() }
            }
    }

    private var lyricsOn: Bool { showLyrics && !music.noLyrics }
    private var state: String { music.now?.state ?? "none" }
    private var playing: Bool { state == "playing" }
    private var shownPlaying: Bool { tapPlaying ?? playing }

    var body: some View {
        let _ = MotionMeter.shared.drew("플레이어")
        GeometryReader { geo in
            let tall = geo.size.height > 700
            let side = max(120, min(geo.size.width - 48, geo.size.height - (tall ? 400 : 333), 420))
            if geo.size.width >= 700 {
                padLayout(geo.size, geo.safeAreaInsets)
            } else {
            VStack(spacing: 0) {
                grabber(classicLook ? 36 : 60, height: classicLook ? 5 : 4, top: tall ? 7 : 22)
                if lyricsOn || showQueue {
                    miniHeader(phone: true).padding(.top, 22).frame(maxWidth: 420)
                }
                if lyricsOn {
                    lyricsView(big: false, gap: 70, fixedMask: true).frame(maxWidth: 420).modifier(RiseIn())
                } else if showQueue {
                    queueView.frame(maxWidth: 420).modifier(RiseIn())
                } else {
                    Spacer(minLength: 12)
                    liveArtwork(side, pausedScale: 0.73, matched: true).padding(.bottom, tall ? 22 : 8)
                    Spacer(minLength: 20)
                }
                if !(lyricsOn && controlsHidden) {
                    VStack(spacing: 0) {
                        if !lyricsOn && !showQueue {
                            titleBlock(Self.playerTitle(20.5, .semibold), Self.playerTitle(20.5, .regular), spacing: -1, bleed: 16, actions: true)
                                .padding(.bottom, tall ? 23 : 7)
                        }
                        progress
                        controls.padding(.top, tall ? 29 : -6)
                        volume.padding(.top, tall ? 44 : 4)
                        bottomBar.padding(.top, tall ? 18 : 0)
                    }
                    .frame(maxWidth: 420)
                    .padding(.top, lyricsOn || showQueue ? 12 : 0)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                Color.clear.frame(height: tall ? 10 : 9)
            }
            .padding(.horizontal, 32)
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .simultaneousGesture(lyricsTouch(geo.size.height), including: lyricsOn ? .all : .subviews)
            }
        }
        .animation(.spring(response: 0.29, dampingFraction: 1), value: lyricsOn)
        .animation(.spring(response: 0.29, dampingFraction: 1), value: showQueue)
        .background(backdrop.ignoresSafeArea())
        .background(PullToClose { close(false) })
        .environment(\.colorScheme, .dark)
        .autoHideHomeIndicator()
        .onAppear {
            music.watch(true)
            music.loadModes()
            switch Self.startPane {
            case "lyrics": showLyrics = true; music.loadLyrics()
            case "queue": showQueue = true; music.loadQueue()
            default: break
            }
            Self.startPane = nil
        }
        .onDisappear { music.watch(false) }
        .modifier(RaiseToListen(wake: wakeSpeaker))
        .onChange(of: playing) { p in
            if tapPlaying == p { tapPlaying = nil }
            if !p { revealControls(schedule: false) } else if lyricsOn { scheduleHide() }
        }
        .onChange(of: lyricsOn) { on in
            if on { scheduleHide() } else { hideToken += 1; controlsHidden = false }
        }
        .onChange(of: lyricsStill) { if $0 { revealControls(schedule: false) } }
        .onChange(of: lyricsFlow) { if $0, lyricsOn, !controlsHidden { scheduleHide() } }
        .onChange(of: music.now?.title) { _ in
            scrub = nil
            music.forgetNoLyrics()
            if showLyrics { music.loadLyrics() }
            if showQueue { music.loadQueue() }
        }
        .onChange(of: "\(music.shuffle)|\(music.repeatMode)") { _ in
            if showQueue { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { music.loadQueue(keepNote: true) } }
        }
    }

    private func grabber(_ width: CGFloat, height: CGFloat = 5, top: CGFloat = 10) -> some View {
        Capsule().fill(Color.white.opacity(0.35)).frame(width: width, height: height)
            .frame(width: max(120, width + 40), height: top + height, alignment: .bottom)
            .contentShape(Rectangle().inset(by: -10))
            .onTapGesture { close(true) }
            .accessibilityElement()
            .accessibilityLabel("플레이어 닫기")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { close(true) }
    }


    @ViewBuilder private func padLayout(_ size: CGSize, _ inset: EdgeInsets) -> some View {
        if size.height > size.width { padPortrait(size, inset) } else { padLandscape(size) }
    }

    private func padPortrait(_ size: CGSize, _ inset: EdgeInsets) -> some View {
        let open = lyricsOn || showQueue
        let screenH = size.height + inset.top + inset.bottom
        func y(_ fromTop: CGFloat) -> CGFloat { fromTop - inset.top }
        let w = max(300, min(size.width * 0.848, screenH - 498))
        let cx = size.width / 2
        let hide = lyricsOn && controlsHidden
        let top = y(84)
        let progressY = y(screenH - 286.4), playY = y(screenH - 202.4), volumeY = y(screenH - 118.7), barY = y(screenH - 52.4)
        let upperH = max(100, (hide ? barY + 22 : progressY - 12 - (open ? 12 : 14)) - top)
        return ZStack(alignment: .topLeading) {
            grabber(60, height: 4, top: 0).position(x: cx, y: y(45))
            Group {
                if open {
                    VStack(spacing: 0) {
                        miniHeader(matched: true)
                        Group {
                            if lyricsOn {
                                lyricsView(big: true, gap: 184, fixedMask: true)
                            } else {
                                VStack(spacing: 0) {
                                    sectionLine.padding(.top, 2)
                                    padQueue.padding(.top, 10)
                                }
                            }
                        }
                        .frame(maxHeight: .infinity)
                        .padding(.top, 12)
                        .transition(.opacity)
                        .modifier(RiseIn())
                    }
                } else {
                    VStack(spacing: 0) {
                        liveArtwork(w, pausedScale: 0.73, matched: true)
                        Spacer(minLength: 50)
                        titleBlock(Self.playerTitle(21, .semibold), Self.playerTitle(21, .regular), spacing: 1, bleed: 26, actions: true)
                    }
                }
            }
            .frame(width: w, height: upperH, alignment: .top)
            .position(x: cx, y: top + upperH / 2)
            if !hide {
                Group {
                    progress.frame(width: w, height: 44, alignment: .top).position(x: cx, y: progressY - 12 + 22)
                    padControls(w).position(x: cx, y: playY)
                    volume.frame(width: w, height: 24).position(x: cx, y: volumeY)
                    HStack(spacing: 70) {
                        lyricsButton
                        airplayButton(name: false)
                        queueButton(badge: false)
                    }
                    .frame(height: 44)
                    .position(x: cx, y: barY)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .simultaneousGesture(lyricsTouch(size.height), including: lyricsOn ? .all : .subviews)
    }

    private func padLandscape(_ size: CGSize) -> some View {
        let open = lyricsOn || showQueue
        let w = max(260,min(size.width * 0.401, size.height - 418))
        let lead = size.width * 0.038
        let panelX = lead + w + size.width * 0.0535
        let panelW = max(200, size.width * (1 - 0.053) - panelX)
        let barH: CGFloat = 55
        return ZStack(alignment: .topLeading) {
            padColumn(w)
                .frame(width: size.width, height: size.height)
                .offset(x: open ? lead + w / 2 - size.width / 2 : 0)
            if open {
                Group {
                    if lyricsOn { lyricsView(big: true, gap: 241, fixedMask: false) } else { padQueue }
                }
                .frame(width: panelW + (lyricsOn ? 36 : 0), height: max(100, size.height - 66 - barH - 10), alignment: .top)
                .offset(x: panelX - (lyricsOn ? 20 : 0), y: 66)
                .transition(.opacity.combined(with: .offset(x: 48)))
            }
            HStack(spacing: 11) {
                airplayButton(name: false)
                Spacer()
                lyricsButton
                queueButton(badge: false)
            }
            .padding(.leading, size.width * 0.031)
            .padding(.trailing, size.width * 0.036)
            .frame(width: size.width, height: 44)
            .offset(y: size.height - barH + 5)
            grabber(60, height: 4).padding(.top, 2).frame(width: size.width)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func padColumn(_ w: CGFloat, matched: Bool = false) -> some View {
        VStack(spacing: 0) {
            liveArtwork(w, pausedScale: 0.73, matched: matched)
            titleBlock(Self.playerTitle(21, .semibold), Self.playerTitle(21, .regular), spacing: 1, bleed: 26, actions: true)
                .padding(.top, 50)
            progress.padding(.top, 14)
            padControls(w).padding(.top, 9)
            volume.padding(.top, 24)
        }
        .frame(width: w)
        .padding(.top, 20)
    }

    private func padControls(_ cw: CGFloat) -> some View {
        let w = min(cw, 548)
        return ZStack {
            modeButton("shuffle", on: music.shuffle, label: "임의 재생") { music.toggleShuffle() }
                .accessibilityValue(music.shuffle ? "켬" : "끔")
                .offset(x: -w * 0.336)
            skipButton(prev: true).offset(x: -w * 0.1915)
            playButton(shownPlaying ? 50 : 43)
            skipButton(prev: false).offset(x: w * 0.1915)
            modeButton(music.repeatMode == "one" ? "repeat.1" : "repeat", on: music.repeatMode != "off", label: "반복") { music.cycleRepeat() }
                .accessibilityValue(["all": "전체 반복", "one": "한 곡 반복"][music.repeatMode] ?? "끔")
                .offset(x: w * 0.336)
        }
        .frame(width: w, height: 64)
        .foregroundStyle(.primary)
    }

    private var padQueue: some View {
        VStack(spacing: 0) {
            if !music.queueFail.isEmpty && (!queueBlank || music.repeatMode == "one") {
                queueFailLine(.leading).padding(.bottom, 10)
            }
            padQueueList
        }
    }

    private var padQueueList: some View {
        let (mine, auto) = queueParts
        let one = music.repeatMode == "one"
        let rows = !one && (!mine.isEmpty || !auto.isEmpty)
        let hasMine = !mine.isEmpty && !one
        let album = hasMine ? Self.albumOf(mine) : nil
        let title = hasMine && album == nil ? "대기 목록" : "계속 재생"
        let sub: String? = autoLaterNote ?? (hasMine ? album.map { "제공: \($0)" } : (rows && !auto.isEmpty ? "비슷한 음악 자동 재생 중" : nil))
        return GeometryReader { g in
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        if !music.history.isEmpty {
                            VStack(alignment: .leading, spacing: 0) {
                                historyHeader.opacity(pinned == .history ? 0 : 1)
                                queueRows(music.history, hist: true).padding(.bottom, 18)
                            }
                            .background(queueFrame(.history))
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            continueHeader(title: title, sub: sub).opacity(pinned == .queue ? 0 : 1)
                            if hasMine {
                                queueRows(mine).padding(.bottom, 11)
                            }
                            if hasMine && !auto.isEmpty {
                                sectionLine.padding(.bottom, 12)
                                VStack(alignment: .leading, spacing: 0) {
                                    autoHeader.opacity(pinned == .auto ? 0 : 1)
                                    queueRows(auto)
                                }
                                .background(queueFrame(.auto))
                            } else if one {
                                Label("1곡 반복 재생 중", systemImage: "repeat.1")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity).padding(.top, 34)
                            } else if auto.isEmpty {
                                queueMessage.frame(maxWidth: .infinity).padding(.top, rows ? 40 : g.size.height * 0.3)
                            } else {
                                queueRows(auto)
                            }
                        }
                        .padding(.bottom, 24)
                        .frame(minHeight: g.size.height, alignment: .top)
                        .background(queueFrame(.queue))
                        .id("now")
                    }
                }
                .coordinateSpace(name: "queue")
                .onPreferenceChange(QueueFrameKey.self) { f in
                    func passed(_ part: QueuePart) -> Bool {
                        guard let r = f[part] else { return false }
                        return r.minY < -0.5 && r.maxY > 60
                    }
                    let p: QueuePart? = passed(.auto) ? .auto : passed(.queue) ? .queue : passed(.history) ? .history : nil
                    if p != pinned { pinned = p }
                }
                .mask(LinearGradient(stops: Self.queueMask(top: pinned == nil ? 0 : pinned == .history ? 40 : 46, height: g.size.height),
                                     startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .top) {
                    Group {
                        if pinned == .history { historyHeader }
                        else if pinned == .queue { continueHeader(title: title, sub: sub) }
                        else if pinned == .auto { autoHeader }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {}
                }
                .onAppear {
                    music.loadHistory()
                    proxy.scrollTo("now", anchor: .top)
                }
                .onChange(of: music.history.count) { _ in proxy.scrollTo("now", anchor: .top) }
                .onChange(of: music.now?.title) { _ in music.loadHistory() }
            }
        }
    }

    @State private var pinned: QueuePart?

    private func queueFrame(_ part: QueuePart) -> some View {
        GeometryReader { g in
            Color.clear.preference(key: QueueFrameKey.self, value: [part: g.frame(in: .named("queue"))])
        }
    }

    private var autoHeader: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("자동 재생", systemImage: "infinity").font(.headline).accessibilityAddTraits(.isHeader)
            Text("비슷한 음악을 계속 재생합니다.").font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 10)
    }

    static var explicitBadge: some View {
        Text("19")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(Color.black.opacity(0.8))
            .frame(width: 13, height: 13)
            .background(Circle().fill(Color.white.opacity(0.55)))
            .fixedSize()
            .accessibilityLabel("청소년 이용불가")
    }

    private var sectionLine: some View {
        Rectangle().fill(Color.white.opacity(0.15)).frame(height: 0.5).accessibilityHidden(true)
    }

    static func albumOf(_ rows: [LaptopMusic.Item]) -> String? {
        guard rows.count >= 2 else { return nil }
        let names = Set(rows.map { item -> String in
            let parts = item.s.components(separatedBy: " — ")
            return parts.count > 1 ? parts.dropFirst().joined(separator: " — ") : ""
        })
        guard names.count == 1, let name = names.first, !name.isEmpty else { return nil }
        return name
    }

    static func queueMask(top head: CGFloat, height: CGFloat) -> [Gradient.Stop] {
        let h = max(height, 100)
        let top: [Gradient.Stop] = head > 0
            ? [Gradient.Stop(color: .clear, location: 0), Gradient.Stop(color: .clear, location: head / h), Gradient.Stop(color: .black, location: (head + 8) / h)]
            : [Gradient.Stop(color: .black, location: 0)]
        return top + [Gradient.Stop(color: .black, location: 0.94), Gradient.Stop(color: .clear, location: 1)]
    }

    private var historyHeader: some View {
        HStack {
            Text("기록").font(.headline).accessibilityAddTraits(.isHeader)
            Spacer()
            if music.historyClearing {
                ProgressView().accessibilityLabel("기록을 지우는 중이에요")
            } else {
                Button("지우기") { music.clearHistory() }
                    .font(.body).foregroundStyle(.secondary).buttonStyle(.plain)
            }
        }
        .frame(minHeight: 37)
    }

    private func continueHeader(title: String, sub: String?) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                if let sub { Text(sub).font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 12)
            queuePill("infinity", on: music.queueAuto == true, label: "자동 재생", busy: autoWaiting, width: 71) { music.toggleAuto() }
                .disabled(autoWaiting)
                .accessibilityValue(music.autoBusy ? "바꾸는 중이에요" : (music.queueAuto == true ? "켬" : "끔"))
        }
        .padding(.bottom, 10)
    }

    @ViewBuilder private var queueMessage: some View {
        if music.queueLoading && music.queue.isEmpty {
            HStack(spacing: 10) {
                ProgressView()
                Text("불러오는 중이에요").font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else if !music.queueFail.isEmpty && queueBlank {
            Text(music.queueFail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        } else if !music.queueNote.isEmpty && music.queueAuto != false {
            Text(music.queueNote).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        } else if music.queueAuto == true {
            PhraseText("대기 목록이 끝나면|비슷한 음악이 재생돼요").font(.subheadline).foregroundStyle(.secondary)
        } else {
            (Text("음악을 계속 재생하려면 ") + Text(Image(systemName: "infinity")) + Text(" 자동 재생을 켜세요"))
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }

    private var queueBlank: Bool {
        let (mine, auto) = queueParts
        return mine.isEmpty && auto.isEmpty
    }

    private func queueFailLine(_ side: Alignment) -> some View {
        Text(music.queueFail).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: side)
    }

    private var autoLaterNote: String? {
        guard music.autoLater, let on = music.queueAuto else { return nil }
        return on ? "이 곡이 끝나면 자동 재생이 켜져요" : "이 곡이 끝나면 자동 재생이 꺼져요"
    }

    private var autoWaiting: Bool { music.autoBusy || (music.queueLoading && music.queueAuto == nil) }

    private var queueParts: ([LaptopMusic.Item], [LaptopMusic.Item]) {
        let all = music.queue.filter { ($0.g ?? "") != "자동 재생" }
        let again = music.repeatMode == "all" ? all.firstIndex(where: { $0.t == music.now?.title }) : nil
        let mine = again.map { Array(all[..<$0]) } ?? all
        let auto = music.queue.filter { ($0.g ?? "") == "자동 재생" }
        return (mine, auto)
    }

    private func queueRows(_ rows: [LaptopMusic.Item], separators: Bool = true, hist: Bool = false) -> some View {
        let busy = hist ? music.historyBusy : music.queueBusy
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { n, item in
                Button { if hist { music.playHistory(item) } else { music.playQueue(item) } } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            Color.white.opacity(0.1)
                            if let a = item.a, let url = URL(string: a) { CoverImage(url: url) }
                            else { Image(systemName: "music.note").foregroundStyle(.secondary) }
                        }
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.t).font(.body).lineLimit(1)
                                if item.e == true { Self.explicitBadge }
                            }
                            let artist = item.s.components(separatedBy: " — ").first ?? item.s
                            if !artist.isEmpty {
                                Text(artist).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        if busy == item.i { ProgressView() }
                    }
                    .frame(height: 56)
                    .overlay(alignment: .bottom) {
                        if separators, n < rows.count - 1 {
                            Rectangle().fill(Color.white.opacity(0.15)).frame(height: 0.5).padding(.leading, 60)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(busy != nil)
                .accessibilityElement(children: .combine)
                .accessibilityValue(busy == item.i ? "재생하는 중이에요" : "")
            }
        }
    }

    private func togglePlay() {
        MotionMeter.shared.watch(shownPlaying ? "표지 멈춤" : "표지 재생")
        tapPlaying = !shownPlaying
        tapSeq += 1
        let seq = tapSeq
        music.key("toggle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { if tapSeq == seq { tapPlaying = nil } }
    }

    private func playButton(_ size: CGFloat = 44) -> some View {
        Button { togglePlay() } label: {
            Image(systemName: shownPlaying ? "pause.fill" : "play.fill").font(.system(size: size))
                .replaceSymbolEffect()
                .frame(width: 64, height: 64)
        }
        .buttonStyle(PlayerPress())
        .accessibilityLabel(shownPlaying ? "일시정지" : "재생")
        .keyboardShortcut(.space, modifiers: [])
        .background(volumeKeys)
    }

    private var volumeKeys: some View {
        ZStack {
            Button("") { SystemVolume.shared.set(SystemVolume.shared.level + 1.0 / 16) }.keyboardShortcut(.upArrow, modifiers: .command)
            Button("") { SystemVolume.shared.set(SystemVolume.shared.level - 1.0 / 16) }.keyboardShortcut(.downArrow, modifiers: .command)
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func skipButton(prev: Bool, size: CGFloat = 30) -> some View {
        Button { music.key(prev ? "prev" : "next") } label: {
            Image(systemName: prev ? "backward.fill" : "forward.fill").font(.system(size: size)).frame(width: 64, height: 64)
        }
        .buttonStyle(PlayerPress())
        .accessibilityLabel(prev ? "이전 곡" : "다음 곡")
        .keyboardShortcut(prev ? .leftArrow : .rightArrow, modifiers: .command)
    }

    private func liveArtwork(_ side: CGFloat, pausedScale: CGFloat, matched: Bool = false) -> some View {
        let laid = shownPlaying ? side : side * pausedScale
        return ArtPlate(image: music.art, on: shownPlaying, laid: laid, corner: 14 * laid / side)
            .matchedArt(matched, artNS)
            .frame(width: laid, height: laid)
            .accessibilityHidden(true)
            .frame(width: side, height: side)
    }


    private var queueView: some View {
        let (mine, auto) = queueParts
        let emptyOff = mine.isEmpty && auto.isEmpty && !music.queueLoading && music.queueAuto == false
        return VStack(spacing: 8) {
            queuePills.padding(.top, 14)
            if let note = autoLaterNote {
                Text(note).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
            if !music.queueFail.isEmpty && !emptyOff { queueFailLine(.center) }
            if emptyOff {
                GeometryReader { g in
                    queueMessage.frame(maxWidth: .infinity).position(x: g.size.width / 2, y: g.size.height * 0.3)
                }
            } else {
            GeometryReader { g in
            ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                if !music.history.isEmpty {
                    historyHeader.padding(.top, 12)
                    queueRows(music.history, separators: false, hist: true).padding(.bottom, 8)
                }
                VStack(alignment: .leading, spacing: 10) {
                    if music.queueLoading && music.queue.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("불러오는 중이에요").font(.subheadline).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    } else if !music.queueNote.isEmpty {
                        Text(music.queueNote).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if !mine.isEmpty { queueSection("다음 재생", nil, mine) }
                    if !auto.isEmpty { queueSection("계속 재생", "비슷한 음악 자동 재생 중", auto) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
                .frame(minHeight: g.size.height, alignment: .top)
                .id("now")
            }
            }
            .onAppear {
                music.loadHistory()
                proxy.scrollTo("now", anchor: .top)
            }
            .onChange(of: music.history.count) { _ in proxy.scrollTo("now", anchor: .top) }
            .onChange(of: music.now?.title) { _ in music.loadHistory() }
            }
            }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.94),
                                         .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var queuePills: some View {
        HStack(spacing: 13) {
            queuePill("shuffle", on: music.shuffle, label: "임의 재생") { music.toggleShuffle() }
                .accessibilityValue(music.shuffle ? "켬" : "끔")
            queuePill(music.repeatMode == "one" ? "repeat.1" : "repeat", on: music.repeatMode != "off", label: "반복") { music.cycleRepeat() }
                .accessibilityValue(["all": "전체 반복", "one": "한 곡 반복"][music.repeatMode] ?? "끔")
            queuePill("infinity", on: music.queueAuto == true, label: "자동 재생", busy: autoWaiting) { music.toggleAuto() }
                .disabled(autoWaiting)
                .accessibilityValue(music.autoBusy ? "바꾸는 중이에요" : (music.queueAuto == true ? "켬" : "끔"))
        }
        .frame(maxWidth: .infinity)
    }

    private func queuePill(_ symbol: String, on: Bool, label: String, busy: Bool = false, width: CGFloat? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                if busy { ProgressView().tint(on ? Color.gray : Color.white) }
                else { Self.cutout(Image(systemName: symbol).font(.system(size: 17, weight: .semibold)), on: on) }
            }
            .frame(minWidth: width, maxWidth: width ?? .infinity, minHeight: 37, maxHeight: 37)
            .background(Capsule().fill(on ? Color.white.opacity(0.85) : (width == nil ? Color.white.opacity(0.12) : Color.black.opacity(0.16))))
            .compositingGroup()
            .animation(.easeOut(duration: 0.25), value: on)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    @ViewBuilder static func cutout<V: View>(_ icon: V, on: Bool) -> some View {
        if on { icon.foregroundStyle(Color.black).blendMode(.destinationOut) }
        else { icon.foregroundStyle(Color.white) }
    }

    private func queueSection(_ title: String, _ sub: String?, _ rows: [LaptopMusic.Item]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                if let sub = sub { Text(sub).font(.subheadline).foregroundStyle(.secondary) }
            }
            .padding(.top, 6)
            queueRows(rows, separators: false)
        }
    }

    private func miniHeader(phone: Bool = false, matched: Bool = false) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Color.white.opacity(0.08)
                if let art = music.art {
                    Image(uiImage: art).resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note").foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .matchedArt(phone || matched, artNS)
            .frame(width: 72, height: 72)
            .accessibilityHidden(true)
            .zIndex(1)
            if phone {
                titleBlock(Font(UIFont.player(15, .semibold, .subheadline)), Font(UIFont.player(13, .regular, .footnote)),
                           spacing: -1, bleed: 12, actions: true).modifier(RiseIn())
            } else {
                titleBlock(Font(UIFont.player(17, .semibold, .headline)), Font(UIFont.player(15, .regular, .subheadline)),
                           spacing: 0, bleed: 12, actions: true).modifier(RiseIn())
            }
        }
    }

    private func lyricsView(big: Bool, gap: CGFloat, fixedMask: Bool) -> some View {
        Group {
            if !music.lyricsTimes.isEmpty {
                SyncedLyrics(lines: music.lyrics, times: music.lyricsTimes, words: music.lyricsWords, topGap: gap, big: big,
                             tapAllowed: { lyricTapAllowed })
            } else {
                ScrollView(showsIndicators: true) {
                    VStack(alignment: .leading, spacing: big ? 2 : 3) {
                        if music.lyrics.isEmpty {
                            Text(music.lyricsNote).font(.body).foregroundStyle(.secondary)
                        } else {
                            ForEach(Array(music.lyrics.enumerated()), id: \.offset) { _, line in
                                Text(line.isEmpty ? " " : line).font(Font(big ? UIFont.player(20, .bold, .title3) : UIFont.player(17, .bold, .body)))
                                    .foregroundStyle(Color.white.opacity(0.92))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityHidden(line.isEmpty)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, !fixedMask ? 5 : big ? 10 : 20)
                    .padding(.bottom, fixedMask ? 110 : 24)
                }
            }
        }
        .mask(lyricsMask(fixed: fixedMask, synced: !music.lyricsTimes.isEmpty)
                .padding(.horizontal, -24))
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private func lyricsMask(fixed: Bool, synced: Bool) -> some View {
        if !fixed {
            LinearGradient(stops: [.init(color: synced ? .clear : .black, location: 0), .init(color: .black, location: 0.06),
                                   .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        } else {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: synced ? 56 : 16)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 110)
            }
        }
    }

    private var bottomBar: some View {
        HStack {
            lyricsButton
            Spacer()
            airplayButton(name: true)
            Spacer()
            queueButton(badge: true)
        }
        .padding(.horizontal, narrowPhone ? 4 : 27)
    }

    private var narrowPhone: Bool { UIScreen.main.bounds.width < 340 }
    private var tallPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone && !narrowPhone }

    private var lyricsButton: some View {
        barButton(lyricsOn ? "quote.bubble.fill" : "quote.bubble", on: lyricsOn,
                  label: music.noLyrics ? "가사 없음" : lyricsOn ? "가사 닫기" : "가사") {
            MotionMeter.shared.watch(showLyrics ? "가사 닫기" : "가사 열기")
            showLyrics.toggle()
            if showLyrics { showQueue = false; music.loadLyrics() }
        }
        .disabled(music.noLyrics)
        .opacity(music.noLyrics ? 0.5 : 1)
    }

    private func airplayButton(name showName: Bool) -> some View {
        let port = speaker.trimPort
        let kind = speaker.outType
        let builtIn = kind == .builtInSpeaker
        return Group {
            if let kind, speaker.on, showName, !builtIn, !classicLook {
                outputPill(kind)
            } else if speaker.on {
                RoutePicker(tint: UIColor.white.withAlphaComponent(0.6), active: UIColor.white.withAlphaComponent(0.6)).frame(width: 44, height: 44)
                    .scaleEffect(tallPhone ? 1.11 : 1)
                    .accessibilityLabel("AirPlay")
            } else {
                Image(systemName: "airplayaudio").font(.system(size: tallPhone ? 21 : 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .foregroundStyle(Color.white.opacity(0.3))
                    .accessibilityLabel("AirPlay")
                    .accessibilityValue("「스피커로 사용」을 켜면 고를 수 있어요")
            }
        }
        .overlay(alignment: .bottom) {
            if showName && speaker.on && !builtIn && !port.isEmpty {
                Text(port.uppercased())
                    .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()
                    .offset(y: classicLook ? 9.5 : 14)
                    .accessibilityHidden(true)
            }
        }
    }

    private func outputPill(_ port: AVAudioSession.Port) -> some View {
        let kind: String
        switch port {
        case .headphones, .usbAudio: kind = "headphones"
        case .carAudio: kind = "car.fill"
        case .HDMI: kind = "tv"
        case .airPlay: kind = "hifispeaker.2.fill"
        default: kind = "hifispeaker.fill"
        }
        return HStack(spacing: 0) {
            Image(systemName: kind).frame(maxWidth: .infinity)
            Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1)
            Image(systemName: "shareplay").frame(maxWidth: .infinity)
        }
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(Color.white.opacity(0.62))
        .frame(width: 97, height: 32)
        .background(Capsule().fill(Color.white.opacity(0.1)))
        .accessibilityHidden(true)
        .overlay(RoutePicker(tint: .clear, active: .clear).accessibilityLabel("AirPlay").accessibilityValue(speaker.trimPort))
        .frame(height: 44)
    }

    private func queueButton(badge showBadge: Bool) -> some View {
            barButton("list.bullet", on: showQueue, label: showQueue ? "재생 대기 닫기" : "재생 대기") {
                MotionMeter.shared.watch(showQueue ? "목록 닫기" : "목록 열기")
                showQueue.toggle()
                if showQueue { showLyrics = false; music.loadQueue() }
            }
            .overlay(alignment: .topTrailing) {
                if showBadge, !showQueue, let badge = modeBadge {
                    Image(systemName: badge).font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.white.opacity(0.25)))
                        .offset(x: 8, y: -8)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityValue(!showBadge || modeBadge == nil ? "" : [music.shuffle ? "임의 재생 켬" : nil,
                                                         ["all": "전체 반복", "one": "한 곡 반복"][music.repeatMode]].compactMap { $0 }.joined(separator: ", "))
    }

    private var modeBadge: String? {
        if music.repeatMode == "one" { return "repeat.1" }
        if music.repeatMode == "all" { return "repeat" }
        return music.shuffle ? "shuffle" : nil
    }

    private func barButton(_ symbol: String, on: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Self.cutout(Image(systemName: symbol).font(.system(size: 19, weight: .medium)), on: on)
                .opacity(on ? 1 : 0.5)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.white.opacity(on ? 0.55 : 0)).frame(width: 38, height: 38))
                .compositingGroup()
                .animation(.easeOut(duration: 0.2), value: on)
                .playerHover()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func modeButton(_ symbol: String, on: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                .replaceSymbolEffect()
                .foregroundStyle(Color.white.opacity(on ? 1 : 0.25))
                .shadow(color: Color.white.opacity(on ? 0.45 : 0), radius: on ? 3 : 0)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .playerHover()
                .animation(.easeOut(duration: 0.35), value: on)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var backdrop: some View {
        FlowBackdrop(art: music.art, playing: playing)
    }

    private func titleBlock(_ titleFont: Font, _ artistFont: Font, spacing: CGFloat, bleed: CGFloat = 0, actions: Bool = false) -> some View {
        HStack(spacing: 5) {
            TitleSwipe(now: SongName(title: music.now?.title ?? "", artist: music.now?.artistName ?? ""), spacing: spacing, bleed: bleed,
                       beside: { music.neighbor($0) }, skip: { music.key($0 ? "next" : "prev") }) { song in
                MarqueeText(text: song.title, font: titleFont, bleed: bleed)
                    .id(song.title)
                    .accessibilityAction(named: Text("다음 곡")) { music.key("next") }
                    .accessibilityAction(named: Text("이전 곡")) { music.key("prev") }
            } artist: { song in
                MarqueeText(text: song.artist, font: artistFont, secondary: true, bleed: bleed)
                    .id("\(song.title)|\(song.artist)")
            } over: {
                if let who = music.now?.artistName, !who.isEmpty {
                    Menu { goButtons } label: { Text(who).font(artistFont).lineLimit(1).foregroundStyle(.clear).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .menuInOrder()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .disabled(actBusy != nil)
                        .accessibilityLabel(who)
                        .accessibilityHint("앨범이나 아티스트로 이동")
                }
            }
            if actions { titleActions.offset(x: 7) }
        }
    }

    private static func playerTitle(_ size: CGFloat, _ weight: UIFont.Weight) -> Font {
        Font(UIFont.player(size, weight, .title2))
    }

    @State private var actBusy: String?
    @State private var actNote = ""
    @State private var shareURL: URL?
    @State private var lyricShare: LyricShare?

    @ViewBuilder private var goButtons: some View {
        if let album = music.now?.albumName, !album.isEmpty {
            Button { act("album") } label: {
                Text("앨범으로 이동")
                Text(album)
                Image(systemName: "square.stack")
            }
        }
        if let who = music.now?.artistName, !who.isEmpty {
            Button { act("artist") } label: {
                Text("아티스트로 이동")
                Text(who)
                Image(systemName: "music.mic")
            }
        }
    }

    private var titleActions: some View {
        let fav = music.favorite
        return HStack(spacing: 5) {
            if !classicLook { Button { act("fav") } label: {
                ZStack {
                    if actBusy == "fav" { ProgressView() }
                    else { Image(systemName: fav ? "star.fill" : "star").font(.system(size: 21, weight: .regular)) }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlayerPress(circle: 40))
            .disabled(actBusy != nil)
            .accessibilityLabel(fav ? "즐겨찾기 끄기" : "즐겨찾기") }
            Menu {
                ControlGroup {
                    Button { act("add") } label: { Label("추가", systemImage: "plus.circle.fill") }
                    Button { act("fav") } label: { Label("즐겨찾기", systemImage: fav ? "star.fill" : "star") }
                    Button { act("link") } label: { Label("공유", systemImage: "square.and.arrow.up") }
                }
                Button { act("station") } label: { Label("스테이션 생성", systemImage: "dot.radiowaves.left.and.right") }
                goButtons
                if music.lyricsToShare != nil {
                    Button { lyricShare = music.lyricsToShare } label: { Label("가사 공유", systemImage: "quote.bubble") }
                }
                Button { act("less") } label: { Label("제안 줄이기", systemImage: "hand.thumbsdown") }
                sleepMenu
            } label: {
                ZStack {
                    if actBusy != nil && actBusy != "fav" { ProgressView() }
                    else { Image(systemName: "ellipsis").font(.system(size: 19, weight: .semibold)) }
                }
                .background(Circle().fill(Color.white.opacity(classicLook ? 0.15 : 0)).frame(width: 30, height: 30))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .playerHover()
            }
            .menuInOrder()
            .disabled(actBusy != nil)
            .accessibilityLabel("더 보기")
        }
        .foregroundStyle(.primary)
        .overlay(alignment: .bottomTrailing) {
            let why = actNote.isEmpty ? music.trouble : actNote
            if !why.isEmpty {
                Text(why).font(.footnote).foregroundStyle(.secondary).fixedSize().offset(y: 18).transition(.opacity)
            }
        }
        .sheet(item: Binding(get: { shareURL.map { ShareItem(url: $0) } }, set: { if $0 == nil { shareURL = nil } })) { s in
            ShareSheet(items: [s.url])
        }
        .sheet(item: $lyricShare) { LyricSharePicker(share: $0) }
    }

    private func act(_ what: String) {
        actBusy = what
        let song = music.now
        Task {
            let r = await music.act(what)
            await MainActor.run {
                actBusy = nil
                if what == "link", let s = r?.link, let u = URL(string: s) { shareURL = u; return }
                if what == "album" || what == "artist", r?.ok == true, let s = r?.link {
                    music.goRequest = LaptopMusic.GoRequest(url: s, title: what == "album" ? (song?.albumName ?? "") : (song?.artistName ?? ""),
                                                            song: what == "album" ? song?.title : nil)
                    close(true)
                    return
                }
                showActNote(r?.ok == true ? (r?.note ?? "") : (r?.note ?? "노트북에 연결할 수 없어요"))
            }
        }
    }

    private func showActNote(_ note: String) {
        withAnimation { actNote = note }
        if !note.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { withAnimation { if actNote == note { actNote = "" } } } }
    }

    @ViewBuilder private var sleepMenu: some View {
        if music.now?.sleep != nil {
            Menu {
                sleepRow("15분", "15")
                sleepRow("30분", "30")
                sleepRow("45분", "45")
                sleepRow("1시간", "60")
                sleepRow("노래 종료 시", "END")
                sleepRow("끔", "OFF")
            } label: {
                Label(music.sleepNote.map { "잠자기 타이머 · \($0)" } ?? "잠자기 타이머", systemImage: "moon.zzz")
            }
        }
    }

    private func sleepRow(_ name: String, _ what: String) -> some View {
        Toggle(name, isOn: Binding(
            get: { (music.now?.sleep ?? "") == (what == "OFF" ? "" : what) },
            set: { _ in setSleep(what) }))
    }

    private func setSleep(_ what: String) {
        actBusy = "sleep"
        Task {
            let why = await music.setSleep(what)
            await MainActor.run {
                actBusy = nil
                showActNote(why ?? "")
            }
        }
    }

    private var progress: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let dur = music.now?.dur ?? 0
            let pos = scrub ?? music.position(at: ctx.date)
            VStack(spacing: classicLook ? 1.5 : 3) {
                GeometryReader { g in
                    progressBar(dur > 0 ? pos / dur : 0, width: max(g.size.width, 1))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(progressDrag(max(g.size.width, 1), dur))
                }
                .frame(height: 24)
                progressTimes(pos, dur)
            }
            .animation(classicLook ? .easeOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.7), value: scrub == nil)
            .accessibilityElement()
            .accessibilityLabel("재생 위치")
            .accessibilityValue("\(Self.time(pos)), 전체 \(Self.time(dur))")
            .accessibilityAdjustableAction { d in
                guard dur > 0 else { return }
                music.seek(min(max(pos + (d == .increment ? 10 : -10), 0), dur))
            }
        }
    }

    @State private var scrubFrom: CGPoint?
    @State private var scrubSong: String?
    @State private var scrubBase: Double = 0
    @State private var scrubMoved = false

    private static let grabbedHeight: CGFloat = 17
    private static let grabbedOut: CGFloat = 14
    private static let grabbedDown: CGFloat = 4

    @ViewBuilder private func progressBar(_ part: Double, width: CGFloat) -> some View {
        let held = scrub != nil
        if classicLook {
            ThinSlider(fraction: part, knob: held ? 14 : 6)
        } else {
            let w: CGFloat = held ? width + Self.grabbedOut * 2 : width
            ZStack(alignment: .leading) {
                Color.white.opacity(0.2)
                Rectangle().fill(Color.white.opacity(held ? 1 : 0.6))
                    .frame(width: w * CGFloat(min(max(part, 0), 1)))
            }
            .clipShape(Capsule())
            .frame(width: w, height: held ? Self.grabbedHeight : 7)
        }
    }

    private func progressTimes(_ pos: Double, _ dur: Double) -> some View {
        let held = scrub != nil && !classicLook
        let size: CGFloat = UIFont.player(UIDevice.current.userInterfaceIdiom == .phone ? 10.5 : 12, .semibold, .caption1).pointSize
        let white: Double = classicLook ? 0.35 : held ? 0.85 : 0.25
        return HStack {
            Text(Self.time(pos))
            Spacer()
            Text("−" + Self.time(max(dur - pos, 0)))
        }
        .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
        .foregroundStyle(Color.white.opacity(white))
        .blendMode(classicLook ? .normal : .plusLighter)
        .padding(.horizontal, held ? -Self.grabbedOut : 0)
        .offset(y: held ? Self.grabbedDown : 0)
    }

    private func progressDrag(_ width: CGFloat, _ dur: Double) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: classicLook ? .local : .global)
            .onChanged { v in
                PullToClose.onBar = true
                if scrubFrom != v.startLocation {
                    scrubFrom = v.startLocation
                    scrubSong = music.now?.title
                    scrubBase = music.position(at: Date())
                    scrubMoved = false
                }
                guard dur > 0, scrubSong == music.now?.title else { return }
                if classicLook {
                    scrubMoved = true
                    scrub = Double(min(max(v.location.x / width, 0), 1)) * dur
                    return
                }
                let dx = v.translation.width
                if abs(dx) >= 2 { scrubMoved = true }
                let to = scrubBase + (scrubMoved ? Double(dx / (width + Self.grabbedOut * 2)) * dur : 0)
                scrub = min(max(to, 0), dur)
            }
            .onEnded { _ in letGo() }
    }

    private func letGo() {
        if let s = scrub, scrubMoved, scrubSong == music.now?.title { music.seek(s) }
        scrub = nil
        scrubFrom = nil
    }

    static func time(_ s: Double) -> String {
        let t = Int(s.rounded(.down))
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    private var controls: some View {
        HStack(spacing: narrowPhone ? 32 : 41.3) {
            skipButton(prev: true, size: narrowPhone ? 24 : 30)
            playButton(narrowPhone ? 38 : 44)
            skipButton(prev: false, size: narrowPhone ? 24 : 30)
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(.primary)
    }

    private var speakerFont: Font {
        narrowPhone ? .footnote : UIDevice.current.userInterfaceIdiom == .pad ? .subheadline : .body
    }

    @ViewBuilder private var volume: some View {
        let off = !speaker.on
        HStack(spacing: UIDevice.current.userInterfaceIdiom == .pad ? 10.5 : classicLook ? 16 : 11) {
            if off {
                Button { wakeSpeaker() } label: {
                    Image(systemName: "speaker.slash.fill").font(speakerFont).foregroundStyle(.secondary)
                        .padding(10).contentShape(Rectangle()).padding(-10)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("음소거 해제")
                .accessibilityHint("「스피커로 사용」을 켜요")
            } else {
                Image(systemName: "speaker.fill").font(speakerFont).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            VolumeBar(muted: off, wake: wakeSpeaker).frame(height: 24)
            Image(systemName: "speaker.wave.3.fill").font(speakerFont).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }

    private func wakeSpeaker() {
        guard !speaker.on else { return }
        event("스피커로 쓰기 켬: 소리 막대·볼륨 올림(음소거처럼 보이던 막대)")
        speaker.set(true)
    }
}


final class SystemVolume: ObservableObject {
    static let shared = SystemVolume()
    @Published var level = Double(AVAudioSession.sharedInstance().outputVolume)
    weak var host: MPVolumeView?
    weak var slider: UISlider?
    private var obs: NSKeyValueObservation?

    private static func findSlider(_ v: UIView?) -> UISlider? {
        guard let v else { return nil }
        if let s = v as? UISlider { return s }
        for sub in v.subviews { if let s = findSlider(sub) { return s } }
        return nil
    }

    private init() {
        obs = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] s, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                let v = Double(s.outputVolume)
                self.level = v
                if self.base >= 0 {
                    if v > self.base + 0.001 {
                        self.base = v
                        guard UIApplication.shared.applicationState != .background else { return }
                        event("볼륨 버튼 올림(꺼 있던 스피커로 쓰기를 켬)")
                        self.onRaise?()
                    } else if v < self.base { self.base = v }
                }
            }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.base >= 0 else { return }
            self.armButtons()
        }
    }

    func disarm() { base = -1 }

    private var owned: MPVolumeView?
    private var releaseWork: DispatchWorkItem?

    private func release() {
        releaseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.owned?.removeFromSuperview()
            self?.slider = nil
        }
        releaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func apply(_ v: Double) {
        if slider == nil { host?.layoutIfNeeded(); slider = Self.findSlider(host) }
        slider?.setValue(Float(v), animated: false)
        slider?.sendActions(for: .valueChanged)
    }

    private func attach() {
        if let h = host, h.window != nil { return }
        let win = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }.first { $0.isKeyWindow }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }.first
        guard let win else { return }
        let v = owned ?? MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 100, height: 30))
        v.alpha = 0.01
        v.isUserInteractionEnabled = false
        v.isAccessibilityElement = false
        if v.superview !== win { v.removeFromSuperview(); win.addSubview(v) }
        owned = v
        host = v
        slider = nil
    }

    func armButtons() {
        let s = AVAudioSession.sharedInstance()
        if s.category == .ambient || s.categoryOptions.contains(.mixWithOthers) { try? s.setActive(true) }
        base = Double(s.outputVolume)
        event(String(format: "볼륨 버튼 감시 켬(세션 %@, 지금 %.2f)", s.category.rawValue, s.outputVolume))
    }

    private var base = -1.0
    var onRaise: (() -> Void)?

    func prepare() {
        DispatchQueue.main.async { self.attach(); self.host?.layoutIfNeeded(); self.slider = Self.findSlider(self.host); self.release() }
    }

    func set(_ v: Double) {
        let c = min(max(v, 0), 1)
        level = c
        let fresh = host?.window == nil
        attach()
        release()
        if fresh { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self.map { $0.apply($0.level) } } }
        else { apply(c) }
    }

    func report() {
        let want = level
        let found = slider != nil
        let inWindow = host?.window != nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let real = Double(AVAudioSession.sharedInstance().outputVolume)
            event(String(format: "소리 크기 막대: 넣은 값 %.2f → 시스템 %.2f (막대 %@, 창에 %@)",
                         want, real, found ? "찾음" : "못 찾음", inWindow ? "붙음" : "안 붙음"))
        }
    }
}

private let classicLook = ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 16

struct ThinSlider: View {
    let fraction: Double
    let knob: CGFloat

    var body: some View {
        GeometryReader { g in
            let x = knob / 2 + max(g.size.width - knob, 0) * CGFloat(min(max(fraction, 0), 1))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.25)).frame(height: 3)
                Capsule().fill(Color.white.opacity(0.8)).frame(width: x, height: 3)
                Circle().fill(Color.white).frame(width: knob, height: knob).offset(x: x - knob / 2)
            }
            .frame(height: g.size.height)
        }
    }
}

struct VolumeBar: View {
    var muted = false
    var wake: (() -> Void)? = nil
    @ObservedObject private var vol = SystemVolume.shared
    @State private var dragging = false
    private var shown: Double { muted ? 0 : Double(vol.level) }

    var body: some View {
        GeometryReader { g in
            let w = max(g.size.width, 1)
            Group {
                if classicLook {
                    ThinSlider(fraction: shown, knob: 20)
                } else {
                    ZStack(alignment: .leading) {
                        Color.white.opacity(0.2)
                        Rectangle().fill(Color.white.opacity(dragging ? 1 : 0.6)).frame(width: w * CGFloat(shown))
                    }
                    .clipShape(Capsule())
                    .frame(height: dragging ? 10 : 7)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in PullToClose.onBar = true; dragging = true; if muted { wake?() }; vol.set(Double(v.location.x / w)) }
                .onEnded { _ in dragging = false; vol.report() })
        }
        .onAppear { vol.prepare() }
        .animation(.easeOut(duration: 0.15), value: dragging)
        .accessibilityElement()
        .accessibilityLabel("이 기기 볼륨")
        .accessibilityValue(muted ? "음소거" : "\(Int((vol.level * 100).rounded()))%")
        .accessibilityAdjustableAction { d in
            if muted { wake?() }
            vol.set(vol.level + (d == .increment ? 0.0625 : -0.0625))
        }
    }
}


extension View {
    func playerHover() -> some View {
        contentShape(.hoverEffect, Circle()).hoverEffect(.highlight)
    }
}

struct PlayerPress: ButtonStyle {
    var circle: CGFloat = 64

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .background(Circle().fill(Color.white.opacity(configuration.isPressed ? 0.14 : 0)).frame(width: circle, height: circle))
            .contentShape(Rectangle())
            .playerHover()
            .animation(configuration.isPressed ? .easeOut(duration: 0.08) : .easeOut(duration: 0.3), value: configuration.isPressed)
    }
}

struct MarqueeText: View {
    let text: String
    let font: Font
    var secondary = false
    var bleed: CGFloat = 0
    @State private var textW: CGFloat = 0
    @State private var boxW: CGFloat = 0
    @State private var shift: CGFloat = 0
    private let gap: CGFloat = 36
    private let fade: CGFloat = 18
    private var moving: Bool { boxW > 0 && textW > boxW + 1 }

    var body: some View {
        Text(" ").font(font).lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hidden()
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { boxW = g.size.width }
                    .onChange(of: g.size.width) { boxW = $0 }
            })
            .overlay(alignment: .leading) {
                HStack(spacing: gap) {
                    label.background(GeometryReader { g in
                        Color.clear
                            .onAppear { textW = g.size.width }
                            .onChange(of: g.size.width) { textW = $0 }
                    })
                    if moving { label }
                }
                .fixedSize()
                .offset(x: shift)
                .padding(.leading, bleed)
                .frame(width: boxW + bleed, alignment: .leading)
                .clipped()
                .mask(edgeMask)
                .offset(x: -bleed)
            }
            .task(id: "\(text)|\(Int(textW))|\(Int(boxW))") { await run() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .blendMode(secondary ? .plusLighter : .normal)
    }

    @ViewBuilder private var label: some View {
        if secondary { Text(text).font(font).lineLimit(1).foregroundStyle(Color.white.opacity(0.45)) }
        else { Text(text).font(font).lineLimit(1) }
    }

    private var edgeMask: some View {
        let total = max(boxW + bleed, 1)
        let a = moving ? bleed / total : 0
        let b = moving ? max(a, 1 - fade / total) : 1
        return LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: a),
                                      .init(color: .black, location: b), .init(color: moving ? .clear : .black, location: 1)],
                              startPoint: .leading, endPoint: .trailing)
    }

    @MainActor private func run() async {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { shift = 0 }
        guard moving else { return }
        let dist = textW + gap
        let secs = Double(dist / 30)
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if Task.isCancelled { return }
            withAnimation(.linear(duration: secs)) { shift = -dist }
            try? await Task.sleep(nanoseconds: UInt64(secs * 1_000_000_000))
            if Task.isCancelled { return }
            withTransaction(still) { shift = 0 }
        }
    }
}


private struct TrackNumber: View {
    let item: LaptopMusic.Item
    let album: String
    @ObservedObject private var mark = NowMark.shared

    var body: some View {
        let on = mark.isOn(item.t, album: album)
        Text(item.n.map(String.init) ?? "").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            .lineLimit(1).fixedSize()
            .opacity(on ? 0 : 1)
            .frame(width: 18)
            .overlay { if on { NowBars(moving: mark.plays) } }
            .overlay(alignment: .leading) { if item.pop == true && !on { MusicRow.popDot } }
    }
}

struct MusicRow: View {
    let item: LaptopMusic.Item
    var numbered = false
    var padList = false
    var tableWidth: CGFloat? = nil
    var part: MusicLocal.SongPart? = nil
    var album = ""
    var low = false

    private var artSize: CGFloat { padList || low || tableWidth != nil ? 48 : Self.art }
    private var titleWidth: CGFloat? {
        guard let w = tableWidth, part != nil else { return nil }
        return w * 0.345 - MusicRowInsets.lead(true) - artSize - 24
    }
    private var whoWidth: CGFloat { (tableWidth ?? 0) * 0.214 - 12 }
    private var lengthFont: Font {
        let base: Font = tableWidth == nil ? .footnote : .subheadline
        return base.monospacedDigit()
    }
    private var subText: String { padList || low ? (item.s.components(separatedBy: " · ").first ?? item.s) : item.s }

    private var symbol: String {
        switch item.k {
        case "song": return "music.note"
        case "album": return "square.stack"
        case "playlist": return "music.note.list"
        case "artist": return "person.crop.circle"
        default: return "ellipsis.circle"
        }
    }

    static let art: CGFloat = 56

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        HStack(spacing: numbered ? 10 : 12) {
            Group {
                if numbered {
                    TrackNumber(item: item, album: album)
                } else {
                    let cover = ZStack {
                        Color(.tertiarySystemFill)
                        if let a = item.a, let url = URL(string: a) {
                            CoverImage(url: url)
                        } else {
                            Image(systemName: symbol).font(.title3).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: artSize, height: artSize)
                    if item.k == "artist" {
                        cover.clipShape(Circle()).overlay(Circle().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                    } else {
                        cover.clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                    }
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.t).font(numbered || padList ? .callout : .subheadline).lineLimit(1)
                    if item.e == true { Self.badge(numbered ? 10.3 : 11.3) }
                }
                if part == nil, !subText.isEmpty {
                    Text(subText).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: titleWidth, alignment: .leading)
            .modifier(SeparatorStart(here: !padList))
            if let p = part {
                Text(p.who).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    .frame(width: whoWidth, alignment: .leading)
                Text(p.album).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer(minLength: 8)
            }
            if let d = item.d, !d.isEmpty, !low, !(numbered && sizeClass != .regular) {
                Text(d).font(lengthFont).foregroundStyle(.secondary)
            }
        }
        .modifier(SeparatorStart(here: padList))
        .accessibilityElement(children: .combine)
    }

    static var popDot: some View { popDot(.secondary) }
    static func popDot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 5.7, height: 5.7).offset(x: -11.2).accessibilityHidden(true)
    }

    static var explicitBadge: some View { badge(11.3) }

    static func badge(_ d: CGFloat) -> some View { ExplicitMark(d: d) }
}

private struct ExplicitMark: View {
    let d: CGFloat
    @Environment(\.musicArtistBase) private var paint

    private var digits: some View {
        Text("19").font(.system(size: d * 0.58, weight: .bold)).frame(width: d, height: d)
    }

    var body: some View {
        Group {
            if paint != nil {
                ZStack {
                    Circle().fill(Color.white)
                    digits.blendMode(.destinationOut)
                }
                .frame(width: d, height: d)
                .compositingGroup()
            } else {
                digits.foregroundStyle(Color(.systemBackground)).background(Circle().fill(Color.secondary))
            }
        }
        .fixedSize()
        .accessibilityElement()
        .accessibilityLabel("청소년 이용불가")
    }
}

struct SeparatorStart: ViewModifier {
    let here: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if here { content.separatorFromHere() } else { content }
    }
}

struct MusicRowInsets: ViewModifier {
    var vertical: CGFloat = 10
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.musicIndexed) private var indexed

    static func lead(_ wide: Bool) -> CGFloat { wide ? 34 : 20 }
    static func trail(_ wide: Bool) -> CGFloat { wide ? 26 : 10 }

    func body(content: Content) -> some View {
        let wide = size == .regular
        let trail = Self.trail(wide) + (indexed ? LetterIndex.width - 4 : 0)
        content.listRowInsets(EdgeInsets(top: vertical, leading: Self.lead(wide), bottom: vertical, trailing: trail))
    }
}

private struct MusicIndexedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var musicIndexed: Bool {
        get { self[MusicIndexedKey.self] }
        set { self[MusicIndexedKey.self] = newValue }
    }
}

struct LetterIndex: View {
    static let width: CGFloat = 18
    let letters: [String]
    let jump: (String) -> Void
    @State private var at: Int?

    var body: some View {
        GeometryReader { g in
            let step = min(14, g.size.height / CGFloat(max(letters.count, 1)))
            let top = (g.size.height - step * CGFloat(letters.count)) / 2
            VStack(spacing: 0) {
                ForEach(letters, id: \.self) { l in
                    Text(l).font(.system(size: min(11, step * 0.8), weight: .semibold)).foregroundColor(.accentColor)
                        .frame(width: Self.width, height: step)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("letters"))
                .onChanged { v in
                    let n = min(max(Int((v.location.y - top) / step), 0), letters.count - 1)
                    guard letters.indices.contains(n), n != at else { return }
                    at = n
                    UISelectionFeedbackGenerator().selectionChanged()
                    jump(letters[n])
                }
                .onEnded { _ in at = nil })
            .frame(width: Self.width, height: g.size.height)
        }
        .coordinateSpace(name: "letters")
        .frame(width: Self.width)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("가나다 찾기")
        .accessibilityValue(at.flatMap { letters.indices.contains($0) ? letters[$0] : nil } ?? "")
        .accessibilityAdjustableAction { way in
            let n = (at ?? -1) + (way == .increment ? 1 : -1)
            guard letters.indices.contains(n) else { return }
            at = n
            jump(letters[n])
        }
    }
}

struct MusicTrailing {
    static var dots: some View { dotsBox(height: 44) }
    static func dotsBox(height: CGFloat, color: Color = .primary) -> some View {
        Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundColor(color)
            .frame(width: 44, height: height).contentShape(Rectangle())
    }
    static var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 17, weight: .regular)).foregroundColor(.secondary)
            .frame(width: 44, height: 44, alignment: .trailing).padding(.trailing, 7)
            .accessibilityHidden(true)
    }
}

struct MusicProblemRow: View {
    let text: String
    var busy = false
    let retry: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).frame(minWidth: 28).accessibilityHidden(true)
            Text(text).font(.subheadline)
            Spacer(minLength: 8)
            if busy {
                ProgressView().accessibilityLabel("다시 하는 중")
            } else {
                Button("다시 시도", action: retry).buttonStyle(.bordered).controlSize(.small)
            }
        }
    }
}

struct MusicItems: View {
    let ctx: String
    let items: [LaptopMusic.Item]
    var numbered = false
    var onPick: ((LaptopMusic.Item) -> Void)? = nil
    var rowBackground: Color? = nil
    var hideLastLine = false
    var padList = false
    var tableWidth: CGFloat? = nil
    var hold: ((LaptopMusic.Item, LaptopMusic.PlayHow) -> Void)? = nil
    var waiting: Int? = nil
    var cover: URL? = nil
    var by = ""
    var album = ""
    var low = false
    private let music = LaptopMusic.shared
    @ObservedObject var local = MusicLocal.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var tight: Bool { padList || low || tableWidth != nil }
    private var lineInset: CGFloat {
        if sizeClass != .regular, numbered || low { return 10 }
        return tight ? 8 : 0
    }

    private func act(_ item: LaptopMusic.Item, _ how: LaptopMusic.PlayHow) {
        onPick?(item)
        if let hold { return hold(item, how) }
        if item.k == "station", let u = item.u { music.playLink(u) } else { music.play(ctx: ctx, item: item, how: how, by: by, cover: cover) }
    }

    var body: some View {
        let _ = MotionMeter.shared.drew("목록")
        ForEach(items) { item in
            if item.k == "song" {
                HStack(spacing: tableWidth == nil ? 12 : 0) {
                    Button { act(item,.now) } label: {
                        MusicRow(item: item, numbered: numbered && item.n != nil, padList: padList, tableWidth: tableWidth,
                                 part: tableWidth == nil ? nil : local.songPart(item), album: album, low: low).contentShape(Rectangle())
                    }
                        .buttonStyle(.plain)
                        .accessibilityHint("노트북에서 재생해요")
                    if waiting == item.i {
                        ProgressView().frame(width: 44, height: numbered ? 40 : 44)
                            .accessibilityLabel("재생 준비 중")
                    } else {
                        Menu { queueButtons(item) } label: {
                            MusicTrailing.dotsBox(height: numbered ? 40 : 44, color: padList ? Color.white.opacity(0.63) : .primary)
                        }
                        .buttonStyle(.borderless)
                        .tint(padList ? Color.white.opacity(0.63) : .primary)
                        .accessibilityLabel("\(item.t) 더 보기")
                    }
                }
                    .separatorEnd(inset: lineInset)
                    .modifier(MusicRowInsets(vertical: tight ? 4 : numbered && item.n != nil ? 8 : 10))
                    .listRowSeparatorTint(padList ? Color.white.opacity(0.15) : nil)
                    .listRowBackground(rowBackground)
                    .listRowSeparator(hideLastLine && item.id == items.last?.id ? .hidden : .automatic, edges: .bottom)
                    .listRowSeparator((numbered || tight) && item.id == items.first?.id ? .hidden : .automatic, edges: .top)
                    .swipeActions(edge: .trailing) {
                        Button { act(item,.last) } label: { Label("이 다음에 재생", systemImage: "text.line.last.and.arrowtriangle.forward") }
                            .tint(.orange)
                        Button { act(item,.next) } label: { Label("바로 다음에 재생", systemImage: "text.line.first.and.arrowtriangle.forward") }
                            .tint(.accentColor)
                    }
                    .contextMenu { queueButtons(item) }
            } else if item.k == "station" {
                Button { act(item,.now) } label: { MusicRow(item: item).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityHint("노트북에서 재생해요")
                    .modifier(MusicRowInsets())
            } else {
                ZStack {
                    NavigationLink(destination: MusicItemPage(ctx: ctx, item: item).onAppear { onPick?(item) }) { EmptyView() }.opacity(0)
                    HStack(spacing: 12) {
                        MusicRow(item: item)
                        MusicTrailing.chevron
                    }
                }
                .modifier(MusicRowInsets())
            }
        }
    }

    @ViewBuilder private func queueButtons(_ item: LaptopMusic.Item) -> some View {
        Button { act(item,.next) } label: { Label("바로 다음에 재생", systemImage: "text.line.first.and.arrowtriangle.forward") }
        Button { act(item,.last) } label: { QueueLastLabel() }
    }
}

struct MusicArtistRows: View {
    let ctx: String
    let items: [LaptopMusic.Item]

    private struct Line: Identifiable {
        let id: Int
        let head: String?
        let item: LaptopMusic.Item
    }
    static func headID(_ i: Int) -> Int { -1 - i }

    private var lines: [Line] {
        var out: [Line] = []
        var last: String?
        for x in items {
            if let h = x.x, h != last {
                out.append(Line(id: Self.headID(x.i), head: h, item: x))
                last = h
            }
            out.append(Line(id: x.i, head: nil, item: x))
        }
        return out
    }

    var body: some View {
        ForEach(lines) { line in
            if let h = line.head { head(h, first: line.item.i == items.first?.i) } else { row(line.item) }
        }
    }

    private func head(_ name: String, first: Bool) -> some View {
        Text(name).font(.headline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: first ? 8 : 18, leading: MusicRowInsets.lead(false), bottom: 4, trailing: MusicRowInsets.lead(false)))
    }

    private func row(_ item: LaptopMusic.Item) -> some View {
        ZStack {
            NavigationLink(destination: MusicItemPage(ctx: ctx, item: item)) { EmptyView() }.opacity(0)
            HStack(spacing: 12) {
                MusicRow(item: item, low: true)
                MusicTrailing.chevron
            }
        }
        .modifier(MusicRowInsets(vertical: 4))
    }
}

enum MusicResults {
    static let kinds = ["song": "노래", "album": "앨범", "playlist": "플레이리스트", "artist": "아티스트", "station": "스테이션"]
    static let top = "인기 검색 결과"
    static let order = [top, "아티스트", "앨범", "노래", "플레이리스트", "스테이션", "뮤직비디오"]

    static func bare(_ x: LaptopMusic.Item) -> String {
        let kind = kinds[x.k] ?? ""
        var s = x.s
        for sep in [" · ", "·"] where !kind.isEmpty && s.hasPrefix(kind + sep) { s.removeFirst(kind.count + sep.count) }
        return s == kind ? "" : s
    }

    static func dotted(_ s: String, year: Bool) -> String {
        var parts = s.components(separatedBy: " · ")
        if year, let last = parts.last, last.count == 4, last.allSatisfy(\.isNumber) { parts[parts.count - 1] = last + "년" }
        return parts.joined(separator: "·")
    }

    static func tabs(_ items: [LaptopMusic.Item]) -> [String] {
        var names: [String] = []
        for x in items { let g = x.g ?? ""; if !g.isEmpty, !names.contains(g) { names.append(g) } }
        if names.isEmpty { return [] }
        if !names.contains(top) { names.insert(top, at: 0) }
        return names.sorted { (order.firstIndex(of: $0) ?? 99, names.firstIndex(of: $0)!) < (order.firstIndex(of: $1) ?? 99, names.firstIndex(of: $1)!) }
    }

    static func rows(_ items: [LaptopMusic.Item], tab: String?) -> [LaptopMusic.Item] {
        let mixed = tab == nil || tab == top
        let pick = mixed ? items.filter { $0.g == top } + items.filter { $0.g != top } : items.filter { $0.g == tab }
        var seen = Set<String>()
        var out: [LaptopMusic.Item] = []
        for x in pick {
            let b = bare(x)
            guard seen.insert("\(x.k)\u{1f}\(x.t)\u{1f}\(b)").inserted else { continue }
            let kind = kinds[x.k] ?? ""
            let sub: String
            if mixed {
                sub = kind.isEmpty ? dotted(x.s, year: false) : (x.k == "artist" || x.k == "station" || b.isEmpty ? kind : "\(kind)·\(dotted(b, year: false))")
            } else {
                sub = x.k == "artist" || x.k == "station" ? "" : dotted(b, year: x.k == "album")
            }
            out.append(LaptopMusic.Item(i: x.i, t: x.t, s: sub, k: x.k, d: nil, a: x.a, n: nil, g: x.g, e: x.e, u: x.u))
        }
        return out
    }
}

struct MusicTabs: View {
    let tabs: [String]
    @Binding var pick: String?
    @Environment(\.horizontalSizeClass) private var size

    var body: some View {
        let lead = MusicRowInsets.lead(size == .regular)
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(tabs, id: \.self) { t in
                        let on = (pick ?? tabs.first) == t
                        Button { pick = t } label: {
                            Text(t).font(.subheadline)
                                .foregroundColor(on ? .white : .primary)
                                .padding(.horizontal, 16)
                                .frame(height: 36)
                                .background(Capsule().fill(on ? Color.accentColor : Color.clear))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, lead)
            }
            Divider().padding(.leading, lead)
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
        .listRowSeparator(.hidden)
    }
}

private struct MusicAccessoryKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var musicAccessory: Bool {
        get { self[MusicAccessoryKey.self] }
        set { self[MusicAccessoryKey.self] = newValue }
    }
}

struct MusicToast: ViewModifier {
    @ObservedObject var music = LaptopMusic.shared
    @Environment(\.musicAccessory) private var accessory
    @State private var showPlayer = false

    private var state: String { music.now?.state ?? "none" }
    private var hasTrack: Bool { state == "playing" || state == "paused" || music.loadingPlay }

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom) {
            if hasTrack && !accessory { miniBar.padding(.bottom, 8) }
        }
        .overlay(alignment: .bottom) {
            QueueToastView().padding(.bottom, 157).ignoresSafeArea(edges: .bottom)
        }
        .alert(music.failure ?? "", isPresented: Binding(get: { music.failure != nil }, set: { if !$0 { music.failure = nil } })) {
            Button("확인", role: .cancel) {}
        }
        .musicPlayer($showPlayer)
        .onAppear { music.watch(true) }
        .onDisappear { music.watch(false) }
    }

    private var miniBar: some View {
        NowPlayingRow(art: 36) { showPlayer = true }
        .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, 7)
        .glass(Capsule(), interactive: true)
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .padding(.horizontal, 20)
        .frame(maxWidth: 688)
    }
}

struct QueueLastLabel: View {
    @ObservedObject var music = LaptopMusic.shared
    var body: some View {
        let album = music.now?.albumName ?? ""
        Label {
            Text(album.isEmpty ? "이 다음에 재생" : "이 다음에 재생:")
            if !album.isEmpty { Text(album) }
        } icon: {
            Image(systemName: "text.line.last.and.arrowtriangle.forward")
        }
    }
}

struct QueueToastView: View {
    @ObservedObject var music = LaptopMusic.shared
    @Environment(\.colorScheme) private var scheme
    @State private var shown: LaptopMusic.QueueToast?

    var body: some View {
        Group {
            if let t = shown {
                HStack(spacing: 9.3) {
                    Image(systemName: t.next ? "text.line.first.and.arrowtriangle.forward" : "text.line.last.and.arrowtriangle.forward")
                        .font(.system(size: 16, weight: .semibold))
                    Text(t.next ? "바로 다음에 재생" : "대기 목록에 추가됨").font(.subheadline.weight(.semibold))
                }
                .foregroundColor(scheme == .dark ? .white : .primary)
                .padding(.leading, 9.7).padding(.trailing, 13.3)
                .frame(height: 54)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(scheme == .dark ? Color(white: 50 / 255).opacity(0.62) : Color(white: 0.94).opacity(0.95)))
                .transition(.opacity)
                .accessibilityElement(children: .combine)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: shown)
        .allowsHitTesting(false)
        .onChange(of: music.queueToast) { t in
            guard let t else { return }
            shown = t
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { if shown == t { shown = nil } }
        }
    }
}

struct MusicItemPage: View {
    let ctx: String
    let item: LaptopMusic.Item

    var body: some View {
        if let u = item.u { MusicWebPage(url: u, title: item.t) } else { MusicPageView(source: .open(ctx, item), title: item.t) }
    }
}

struct MusicHintRow: View {
    let term: String
    let typed: String

    private var words: Text {
        guard let r = term.range(of: typed, options: .caseInsensitive) else { return Text(term).foregroundColor(.primary) }
        return Text(term[..<r.lowerBound]).foregroundColor(.secondary) + Text(term[r]).foregroundColor(.primary)
            + Text(term[r.upperBound...]).foregroundColor(.secondary)
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundColor(.primary).accessibilityHidden(true)
            words.lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(.subheadline)
        .frame(minHeight: 32)
        .contentShape(Rectangle())
    }
}

struct RecentPick: Codable, Hashable {
    let t: String
    let s: String
    let k: String
    let a: String?
    let e: Bool?
    let q: String
    var u: String?

    init(_ item: LaptopMusic.Item, q: String) {
        t = item.t; s = MusicResults.bare(item); k = item.k; a = item.a; e = item.e; self.q = q; u = item.u
    }

    func item(kindOnly: Bool = false) -> LaptopMusic.Item {
        let kind = MusicResults.kinds[k] ?? ""
        let sub = kindOnly || k == "artist" || k == "station" || s.isEmpty ? kind : (kind.isEmpty ? s : "\(kind) · \(s.replacingOccurrences(of: " · ", with: "·").replacingOccurrences(of: "·", with: " · "))")
        return LaptopMusic.Item(i: -1, t: t, s: sub, k: k, d: nil, a: a, n: nil, g: nil, e: e, u: u)
    }
}

private struct MusicScopePicker: View {
    @Binding var lib: Bool
    @Namespace private var spot

    var body: some View {
        HStack(spacing: 0) {
            cell("Apple Music", false)
            cell("보관함", true)
        }
        .padding(3)
        .frame(height: 44)
        .glass(Capsule())
        .animation(UI.move, value: lib)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("찾을 곳")
    }

    private func cell(_ name: String, _ value: Bool) -> some View {
        let on = lib == value
        return Button { lib = value } label: {
            Text(name).font(.subheadline.weight(.semibold)).foregroundColor(.primary).lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if on { Capsule().fill(Color(.systemBackground)).matchedGeometryEffect(id: "on", in: spot) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct MusicBrowser: View {
    private let music = LaptopMusic.shared
    @ObservedObject private var shell = MusicShell.shared
    @State private var query = ""
    @State private var lib = false
    @State private var result: LaptopMusic.Page?
    @State private var loading = false
    @State private var problem = ""
    @State private var searchSeq = 0
    @State private var searched = ""
    @State private var asked = ""
    @State private var terms: [String] = []
    @State private var early: LaptopMusic.Page?
    @State private var earlyTerm = ""
    @State private var guessing: Task<Void, Never>?
    private var typed: String { query.trimmingCharacters(in: .whitespaces) }
    private var typing: Bool { !lib && !loading && !typed.isEmpty && (result == nil || typed != searched) }
    private var stale: Bool { !lib && loading && typed != searched }
    @State private var navLoading = false
    @AppStorage("musicRecentPicks") private var recentData = ""
    private var recent: [RecentPick] { (try? JSONDecoder().decode([RecentPick].self, from: Data(recentData.utf8))) ?? [] }
    @State private var pending: (pick: RecentPick, how: LaptopMusic.PlayHow)?
    @State private var openTarget: (ctx: String, item: LaptopMusic.Item)?
    @State private var opening = false
    @State private var askClear = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var wide: Bool { sizeClass == .regular }
    @State private var tab: String?
    @FocusState private var focused: Bool
    static let typeAsked = Notification.Name("music.search.type")
    @StateObject private var voice = VoiceSearch()
    @State private var spoken = ""

    private var scopeName: String { lib ? "보관함" : "Apple Music" }

    private var fieldHint: String {
        if voice.phase == .on { return "듣는 중" }
        return lib ? "보관함" : "아티스트, 노래, 가사 등"
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.body.weight(.medium)).foregroundColor(.primary).accessibilityHidden(true)
            ZStack(alignment: .leading) {
                if !query.isEmpty, query.trimmingCharacters(in: .whitespaces) == searched {
                    HStack(spacing: 0) {
                        Text(query).hidden()
                        Text("(\(scopeName))").foregroundColor(.secondary)
                    }
                    .lineLimit(1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                TextField(fieldHint, text: $query)
                    .submitLabel(.search)
                    .disableAutocorrection(true)
                    .textInputAutocapitalization(.never)
                    .focused($focused)
                    .onSubmit { search() }
            }
            .clipped()
            if voice.phase != .off {
                Button { voice.finish() } label: {
                    Group {
                        if voice.phase == .on { ListeningMic() } else { ProgressView() }
                    }
                    .frame(width: 32, height: wide ? 44 : 38, alignment: .trailing).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(voice.phase == .on ? "받아쓰기 중단" : "받아쓰기 준비 중")
            } else if query.isEmpty {
                Button { spoken = ""; focused = false; voice.start() } label: {
                    Image(systemName: "mic.fill").foregroundColor(.primary)
                        .frame(width: 32, height: wide ? 44 : 38, alignment: .trailing).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("받아쓰기")
            } else {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(Color(.systemBackground), Color.primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("지우기")
            }
        }
        .font(.body)
        .padding(.horizontal, 14)
        .frame(height: wide ? 44 : 38)
        .glass(Capsule())
    }

    private var closeButton: some View {
        Button { query = ""; focused = false } label: {
            Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundColor(.primary)
                .frame(width: 40, height: 40).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(Circle(), interactive: true)
        .accessibilityLabel("닫기")
    }

    @ViewBuilder private var scopePicker: some View {
        if wide {
            MusicScopePicker(lib: $lib)
        } else {
            Picker("찾을 곳", selection: $lib) {
                Text("Apple Music").tag(false)
                Text("보관함").tag(true)
            }
            .pickerStyle(.segmented)
        }
    }

    @ViewBuilder private func recentMenu(_ p: RecentPick) -> some View {
        Button { redo(p, .next) } label: { Label("바로 다음에 재생", systemImage: "text.line.first.and.arrowtriangle.forward") }
        Button { redo(p, .last) } label: { QueueLastLabel() }
    }

    private func recentCard(_ p: RecentPick) -> some View {
        let it = p.item(kindOnly: true)
        return Button { redo(p, .now) } label: {
            HStack(spacing: 12) {
                ZStack {
                    Color(.tertiarySystemFill)
                    if let a = it.a, let url = URL(string: a) { CoverImage(url: url) }
                }
                .frame(width: 42, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: p.k == "artist" ? 21 : 4, style: .continuous))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(it.t).font(.subheadline).lineLimit(1)
                        if it.e == true { MusicRow.explicitBadge }
                    }
                    Text(it.s).font(.footnote).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(width: 258, height: 65)
            .background(Color(.quaternarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu { if p.k == "song" { recentMenu(p) } }
        .accessibilityElement(children: .combine)
        .accessibilityHint(p.k == "song" ? "노트북에서 재생해요" : "열어요")
    }

    private func remember(_ item: LaptopMusic.Item, q: String) {
        let r = RecentPick(item, q: q)
        let list = [r] + recent.filter { !($0.k == r.k && $0.t == r.t && $0.s == r.s) }
        recentData = (try? JSONEncoder().encode(Array(list.prefix(10)))).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    private func redo(_ p: RecentPick, _ how: LaptopMusic.PlayHow) {
        if let u = p.u {
            remember(p.item(), q: p.q)
            if p.k == "song" || p.k == "station" {
                music.playLink(u, how: how.rawValue, title: p.k == "song" ? p.t : nil, artist: p.s, cover: p.a.flatMap { URL(string: $0) })
            } else { openTarget = ("", p.item()); opening = true }
            return
        }
        pending = (p, how)
        query = p.q
        if lib { lib = false } else { search() }
    }

    private static func exact(_ p: RecentPick, _ items: [LaptopMusic.Item]) -> LaptopMusic.Item? {
        items.first { $0.k == p.k && $0.t == p.t && $0.s.hasSuffix(p.s) }
    }

    private func resolvePending(_ r: LaptopMusic.Page) {
        guard let p = pending else { return }
        pending = nil
        let items = r.items ?? []
        guard let hit = Self.exact(p.pick, items)
                ?? items.first(where: { $0.k == p.pick.k && $0.t == p.pick.t }) else {
            music.failure = "검색 결과에 「\(p.pick.t)」이 없어요"
            return
        }
        remember(hit, q: p.pick.q)
        if hit.k == "song" || hit.k == "station" {
            music.play(ctx: r.ctx ?? "", item: hit, how: p.how)
        } else {
            openTarget = (r.ctx ?? "", hit)
            opening = true
        }
    }

    @ViewBuilder private var openDestination: some View {
        if let o = openTarget { MusicItemPage(ctx: o.ctx, item: o.item) }
    }

    private var groups: [String] {
        var seen: [String] = []
        for n in shell.nav where !seen.contains(n.g) { seen.append(n.g) }
        return seen
    }

    var body: some View {
        List {
            if !wide {
                MusicTabHeading(title: "검색").listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
            }
            Section {
                Group {
                    if wide {
                        HStack(spacing: 12) { searchField; scopePicker.frame(width: 240) }
                    } else {
                        VStack(spacing: 12) {
                            HStack(spacing: 10) {
                                searchField
                                if focused || !query.isEmpty { closeButton }
                            }
                            if result == nil { scopePicker }
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: wide ? 0 : 6, leading: wide ? 17 : 20, bottom: wide ? 12 : 6, trailing: wide ? 17 : 20))
                .listRowSeparator(.hidden)
                if let r = result, !typing, !stale, MusicResults.tabs(r.items ?? []).count > 1 {
                    MusicTabs(tabs: MusicResults.tabs(r.items ?? []), pick: $tab)
                }
            }
            if loading || (navLoading && lib && result == nil) {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .listRowSeparator(.hidden)
                    .accessibilityLabel(lib && result == nil && query.isEmpty ? "보관함 읽는 중" : "찾는 중")
            }
            if !problem.isEmpty {
                Section {
                    MusicProblemRow(text: problem, busy: loading || navLoading) {
                        if !query.isEmpty { search() } else if lib { Task { @MainActor in await loadNav(fresh: true) } }
                    }
                }
            }
            if result == nil, !lib, query.isEmpty, !loading, !recent.isEmpty, wide || focused {
                Section {
                    HStack {
                        Text("최근 검색한 항목").font(wide ? Font.title3.weight(.bold) : Font.headline).foregroundColor(.primary)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("지우기") { askClear = true }
                            .font(wide ? Font.body : Font.subheadline)
                            .foregroundColor(.red)
                            .buttonStyle(.plain)
                    }
                    .padding(.top, 10)
                    .padding(.trailing, wide ? MusicRowInsets.lead(true) - MusicRowInsets.trail(true) : 0)
                    .modifier(MusicRowInsets(vertical: 8))
                    .listRowSeparator(wide ? .hidden : .visible)
                    if wide {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 20) {
                                ForEach(recent, id: \.self) { p in recentCard(p) }
                            }
                            .padding(.horizontal, MusicRowInsets.lead(true))
                            .padding(.vertical, 4)
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                    } else {
                        ForEach(recent, id: \.self) { p in
                            HStack(spacing: 12) {
                                Button { redo(p, .now) } label: { MusicRow(item: p.item()).contentShape(Rectangle()) }
                                    .buttonStyle(.plain)
                                    .accessibilityHint(p.k == "song" ? "노트북에서 재생해요" : "열어요")
                                if p.k == "song" {
                                    Menu { recentMenu(p) } label: { MusicTrailing.dots }
                                        .buttonStyle(.borderless)
                                        .tint(.primary)
                                        .accessibilityLabel("\(p.t) 더 보기")
                                } else if p.k != "station" {
                                    MusicTrailing.chevron
                                }
                            }
                            .modifier(MusicRowInsets())
                        }
                    }
                }
            }
            if result == nil, !lib, query.isEmpty, !loading, wide || !focused {
                if wide {
                    Text("카테고리 둘러보기").font(.title3.weight(.bold)).foregroundColor(.primary)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 10)
                        .modifier(MusicRowInsets(vertical: 8))
                        .listRowSeparator(.hidden)
                }
                MusicCategoryGrid()
                    .listRowInsets(EdgeInsets(top: 8, leading: MusicRowInsets.lead(wide), bottom: 8, trailing: MusicRowInsets.lead(wide)))
                    .listRowSeparator(.hidden)
            }
            if typing {
                ForEach(terms.prefix(3), id: \.self) { t in
                    Button { pick(t) } label: { MusicHintRow(term: t, typed: typed) }
                        .buttonStyle(.plain)
                        .modifier(MusicRowInsets())
                }
                if let e = early {
                    let top = (e.items ?? []).filter { $0.g == MusicResults.top }
                    MusicItems(ctx: e.ctx ?? "", items: MusicResults.rows(Array(top.prefix(8)), tab: MusicResults.top)) {
                        guessing?.cancel()
                        remember($0, q: earlyTerm)
                    }
                    Button { pick(typed) } label: {
                        Text("모든 결과 보기").font(.subheadline).foregroundStyle(.tint)
                            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .modifier(MusicRowInsets())
                }
            } else if let r = result, !stale {
                if (r.items ?? []).isEmpty {
                    VStack(spacing: 4) {
                        Text("‘\(searched)’에 대한 결과 없음").font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                        PhraseText("철자를 확인하거나|새로운 검색을 시도하십시오.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                    .listRowSeparator(.hidden)
                }
                Section {
                    let tabs = MusicResults.tabs(r.items ?? [])
                    MusicItems(ctx: r.ctx ?? "", items: MusicResults.rows(r.items ?? [], tab: tabs.isEmpty ? nil : (tab ?? tabs.first))) { remember($0, q: searched) }
                }
            } else if lib {
                ForEach(groups, id: \.self) { g in
                    Section(header: Text(g)) {
                        ForEach(shell.nav.filter { $0.g == g }, id: \.self) { n in
                            NavigationLink(destination: MusicPageView(source: .nav(n.g, n.t), title: n.t)) {
                                HStack(spacing: 12) {
                                    if let a = n.a, let url = URL(string: a) {
                                        CoverImage(url: url).frame(width: 28, height: 28)
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                            .accessibilityHidden(true)
                                    } else {
                                        Image(systemName: Self.navSymbol(n)).font(.title3).foregroundStyle(.tint).frame(minWidth: 28)
                                            .accessibilityHidden(true)
                                    }
                                    Text(n.t).font(.subheadline)
                                }
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .background(NavigationLink(destination: openDestination, isActive: $opening) { EmptyView() }.hidden())
        .navigationTitle(wide ? "" : "검색")
        .musicTabTitle(!wide, title: "검색")
        .modifier(VoiceHook(voice: voice, hear: { spoken = $0; query = $0 }, done: { pick($0) }))
        .onReceive(NotificationCenter.default.publisher(for: Self.typeAsked)) { _ in if voice.phase == .off { focused = true } }
        .onChange(of: query) { q in
            if q != spoken { voice.stop() }
            guard q.isEmpty else { return suggest(q) }
            guessing?.cancel(); terms = []; early = nil
            searchSeq += 1
            pending = nil
            loading = false
            result = nil
            problem = ""
            if lib { Task { @MainActor in await loadNav() } }
        }
        .onChange(of: lib) { on in
            if !query.isEmpty { search() } else if on { Task { @MainActor in await loadNav() } }
        }
        .refreshable { if lib && result == nil { await loadNav(fresh: true) } }
        .alert("검색 내역을 지우겠습니까?", isPresented: $askClear) {
            Button("취소", role: .cancel) {}
            Button("검색 내역 지우기", role: .destructive) { recentData = "" }
        } message: {
            Text("검색 내역을 지우면 이 기기에서 검색 기록이 제거됩니다.")
        }
        .modifier(MusicToast())
    }

    static func navSymbol(_ n: LaptopMusic.NavItem) -> String {
        switch n.t {
        case "최근 추가된 항목": return "clock"
        case "아티스트": return "music.mic"
        case "앨범": return "square.stack"
        case "노래": return "music.note"
        case "뮤직비디오": return "music.note.tv"
        case "작곡가": return "music.quarternote.3"
        case "장르": return "guitars"
        case "모든 플레이리스트": return "square.grid.3x3"
        case "즐겨찾는 노래": return "star"
        case "플레이리스트": return "music.note.list"
        case "나만을 위한 추천": return "person.crop.square"
        case "TV 및 영화": return "tv"
        case "컴필레이션 앨범": return "person.2.crop.square.stack"
        case "다운로드됨": return "arrow.down.circle"
        default: return n.g == "플레이리스트" ? "music.note.list" : "music.note"
        }
    }

    @MainActor private func loadNav(fresh: Bool = false) async {
        guard fresh || music.nav.isEmpty, !navLoading else { return }
        problem = ""
        navLoading = true
        defer { navLoading = false }
        do {
            let r = try await music.call(fresh ? "LIB fresh" : "LIB", LaptopMusic.Nav.self)
            if r.ok { music.nav = r.items ?? [] } else { problem = r.note ?? "보관함을 불러올 수 없어요" }
        } catch {
            problem = "노트북에 연결할 수 없어요. 같은 Wi-Fi인지 확인해 주세요"
        }
    }

    private func pick(_ term: String) {
        query = term
        focused = false
        search()
    }

    private func suggest(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespaces)
        if loading {
            if q == asked { return }
            searchSeq += 1; loading = false; pending = nil
        }
        guessing?.cancel()
        guard !lib, !q.isEmpty, result == nil || q != searched else { return }
        problem = ""
        guessing = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            let finding: Task<LaptopMusic.Page?, Never>? = early != nil && earlyTerm == q ? nil : Task { await find(q) }
            let hints = await withTaskCancellationHandler {
                (try? await music.call("HINT \(LaptopMusic.b64(q))", LaptopMusic.Hints.self))?.terms ?? []
            } onCancel: { finding?.cancel() }
            guard !Task.isCancelled else { finding?.cancel(); return }
            terms = hints
            guard let job = finding else { return }
            var term = q
            var found = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            if !Task.isCancelled, let first = hints.first, first != q, found == nil || Self.strayed(q, first, found) {
                term = first
                found = await find(first)
            }
            guard !Task.isCancelled else { return }
            early = found
            earlyTerm = term
        }
    }

    private static func strayed(_ typed: String, _ first: String, _ page: LaptopMusic.Page?) -> Bool {
        func flat(_ s: String) -> String { s.lowercased().filter { !$0.isWhitespace } }
        let t = flat(typed)
        guard flat(first).hasPrefix(t), let items = page?.items, !items.isEmpty else { return false }
        return !items.prefix(3).contains { flat($0.t).contains(t) || flat($0.s).contains(t) }
    }

    private func find(_ term: String) async -> LaptopMusic.Page? {
        guard let r = try? await music.call("FIND \(LaptopMusic.b64(term))", LaptopMusic.Page.self), r.ok else { return nil }
        return r
    }

    private func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        if let p = pending, lib || q != p.pick.q.trimmingCharacters(in: .whitespaces) { pending = nil }
        guessing?.cancel()
        problem = ""
        asked = q
        loading = true
        searchSeq += 1
        let seq = searchSeq
        let inLib = lib
        Task {
            let old: RecentPick? = await MainActor.run { seq == searchSeq ? pending?.pick : nil }
            if !inLib, let found = try? await music.call("FIND \(LaptopMusic.b64(q))", LaptopMusic.Page.self), found.ok,
               old.map({ Self.exact($0, found.items ?? []) != nil }) ?? true {
                let ready: Bool = await MainActor.run {
                    guard seq == searchSeq else { return false }
                    let again = pending != nil
                    loading = false; result = found; tab = nil; searched = q
                    resolvePending(found)
                    return !again
                }
                if ready { _ = try? await music.call("SEARCH \(LaptopMusic.b64(q)) cat", LaptopMusic.Page.self) }
                return
            }
            do {
                let r = try await music.call("SEARCH \(LaptopMusic.b64(q)) \(inLib ? "lib" : "cat")", LaptopMusic.Page.self)
                await MainActor.run {
                    guard seq == searchSeq else { return }
                    loading = false
                    if r.ok { result = r; tab = nil; searched = q; resolvePending(r) } else { pending = nil; problem = r.note ?? "찾을 수 없어요" }
                }
            } catch {
                await MainActor.run {
                    guard seq == searchSeq else { return }
                    loading = false; pending = nil; problem = "노트북에 연결할 수 없어요. 같은 Wi-Fi인지 확인해 주세요"
                }
            }
        }
    }
}

final class MusicPageCache {
    static let shared = MusicPageCache()
    struct Memo: Codable {
        let page: LaptopMusic.Page
        let items: [LaptopMusic.Item]
        let cover: String?
        let coverHex: String?
        var url: String? = nil
        let at: Date
    }
    private static let most = 40
    private let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("music-pages.json")
    private var all: [String: Memo]?

    @MainActor func get(_ key: String) -> Memo? {
        if all == nil {
            all = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Memo].self, from: $0) } ?? [:]
        }
        return all?[key]
    }

    @MainActor func put(_ key: String, _ memo: Memo) {
        _ = get(key)
        all?[key] = memo
        if let now = all, now.count > Self.most, let old = now.min(by: { $0.value.at < $1.value.at }) { all?[old.key] = nil }
        guard let now = all else { return }
        let file = file
        line.async {
            guard let data = try? JSONEncoder().encode(now) else { return }
            try? data.write(to: file, options: .atomic)
        }
    }
    private let line = DispatchQueue(label: "music-pages", qos: .utility)
}

private struct WidthReader: ViewModifier {
    @Binding var width: CGFloat
    func body(content: Content) -> some View {
        content.background(GeometryReader { g in
            Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { width = $0 }
        })
    }
}

final class MixScroll: ObservableObject {
    @Published var y: CGFloat? = 101
}

private struct MixFollow: View {
    let on: Bool
    let scroll: MixScroll

    var body: some View {
        if on {
            GeometryReader { g in
                let y = g.frame(in: .global).minY
                Color.clear
                    .onAppear { scroll.y = y }
                    .onChange(of: y) { scroll.y = $0 }
            }
            .onDisappear { scroll.y = nil }
        }
    }
}

struct MixArt {
    let whole: UIImage
    let above: UIImage
    let below: UIImage

    init(_ img: UIImage) {
        whole = img
        above = Self.strip(img, top: true, part: 0.01)
        below = Self.strip(img, top: false, part: 0.01)
    }

    static func strip(_ img: UIImage, top: Bool, part: CGFloat) -> UIImage {
        guard let cg = img.cgImage else { return img }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let tall = max(1, (h * part).rounded())
        guard let cut = cg.cropping(to: CGRect(x: 0, y: top ? 0 : h - tall, width: w, height: tall)) else { return img }
        return UIImage(cgImage: cut)
    }
}

private struct MixBackdrop: View {
    let cover: URL?
    let fill: Color
    @ObservedObject var scroll: MixScroll
    @State private var art: MixArt?

    var body: some View {
        GeometryReader { g in
            if let y = scroll.y { picture(g.size.width, top: max(y - 21, -2 * g.size.width)) }
        }
        .clipped()
        .task(id: cover) { await load() }
        .accessibilityHidden(true)
    }

    private func picture(_ w: CGFloat, top: CGFloat) -> some View {
        let up = max(top, 0)
        return VStack(spacing: 0) {
            if let art {
                Image(uiImage: art.above).resizable().frame(width: w, height: up)
                Image(uiImage: art.whole).resizable().scaledToFill().frame(width: w, height: w).clipped()
                Image(uiImage: art.below).resizable().frame(width: w, height: 64)
            } else {
                Color.clear.frame(width: w, height: up + w + 64)
            }
        }
        .overlay(alignment: .bottom) { fade.frame(height: w * 0.72) }
        .offset(y: min(top, 0))
    }

    private var fade: some View {
        LinearGradient(stops: [.init(color: fill.opacity(0), location: 0), .init(color: fill.opacity(0.75), location: 0.5),
                               .init(color: fill, location: 0.85), .init(color: fill, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }

    private func load() async {
        guard let cover else { return }
        if art == nil, let img = CoverImage.seen(cover) { art = MixArt(img) }
        let big = URL(string: cover.absoluteString.replacingOccurrences(of: "/600x600", with: "/1200x1200")) ?? cover
        for u in big == cover ? [cover] : [big, cover] {
            if Task.isCancelled { return }
            guard let res = try? await URLSession.shared.data(from: u), let img = UIImage(data: res.0) else { continue }
            if !Task.isCancelled { art = MixArt(img) }
            return
        }
    }
}

struct MusicPageView: View {
    enum Source {
        case nav(String, String)
        case open(String, LaptopMusic.Item)

        var key: String {
            switch self {
            case .nav(let g, let t): return "\(g)\u{1f}\(t)"
            case .open(let ctx, let item): return "\(ctx) \(item.hint)"
            }
        }
    }
    let source: Source
    let title: String
    private let music = LaptopMusic.shared
    @State private var page: LaptopMusic.Page?
    @State private var items: [LaptopMusic.Item] = []
    @State private var fresh = false
    @State private var loading = false
    @State private var end = false
    @State private var problem = ""
    @State private var cover: URL?
    @State private var rowArt: [Int: String] = [:]
    @State private var gridTarget: LaptopMusic.Item?
    @State private var gridGo = false
    @State private var web: MusicWeb.Page?
    @State private var webURL: String?
    @State private var noWeb = false
    @State private var shareURL: URL?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.colorScheme) private var scheme
    private var wide: Bool { sizeClass == .regular }

    @State private var coverHex: String?
    @State private var localName: String?
    @State private var localAuthor: String?
    @State private var localShare: URL?
    @State private var localNote: String?
    @State private var held: (item: LaptopMusic.Item, how: LaptopMusic.PlayHow, tries: Int)?
    @State private var heldAll: Bool?
    private var early: Bool { !fresh && page?.ctx == nil && !items.isEmpty }
    private var deep: Color? {
        guard scheme == .dark else { return nil }
        if phoneMix { return mixFill }
        return wide ? MusicWeb.padDeep(web?.head?.c ?? coverHex) : MusicWeb.deep(web?.head?.c)
    }
    private var deepTop: Color? {
        guard scheme == .dark else { return nil }
        if phoneMix { return mixFill }
        return wide ? MusicWeb.padDeep(web?.head?.c ?? coverHex) : MusicWeb.deepTop(web?.head?.c)
    }
    private var padList: Bool { wide && page?.head?.k == "playlist" }


    private var phoneMix: Bool { !wide && page?.head?.k == "playlist" }
    private var mixFill: Color { MusicWeb.padDeep(coverHex ?? web?.head?.c) ?? Color(white: 0.11) }
    private var bleed: Bool {
        guard phoneMix, scheme == .dark else { return false }
        if #available(iOS 16.0, *) { return true }
        return false
    }
    @State private var mixScroll = MixScroll()

    private var shelf: String? {
        guard case .open(let packed, _) = source, let data = Data(base64Encoded: packed), let ctx = String(data: data, encoding: .utf8),
              !ctx.contains("\u{1e}") else { return nil }
        let parts = ctx.components(separatedBy: "\u{1f}")
        guard parts.count == 3, parts[0] == "N", ["보관함", "플레이리스트"].contains(parts[1]) else { return nil }
        return parts[2]
    }
    private var owned: Bool { nav != nil || shelf != nil }

    private var singer: LaptopMusic.Item? {
        guard !wide, case .open(_, let x) = source, x.k == "artist", shelf == "아티스트" else { return nil }
        return x
    }
    private var albums: [LaptopMusic.Item] { singer == nil ? [] : page?.albums ?? [] }
    @State private var years: [Int: Int] = [:]
    @State private var singerURL: String?
    @State private var singerSought = false
    @State private var goSinger = false
    @State private var localMeta: String?
    private var related: [MusicWeb.Section] { (web?.sections ?? []).filter { $0.k != "list" && !$0.items.isEmpty } }
    private var shownItems: [LaptopMusic.Item] {
        guard page?.head?.k == "album" else { return items }
        guard let list = web?.sections?.first(where: { $0.k == "list" }) else {
            let by = headArtist
            return by.isEmpty ? items : items.map { x in
                guard x.s == by else { return x }
                var y = x
                y.s = ""
                return y
            }
        }
        var subs: [Int: String] = [:]
        for (i, w) in list.items.enumerated() { subs[w.n ?? i + 1] = w.sub }
        let albumArtist = web?.head?.s ?? ""
        return items.map { x in
            guard let n = x.n, let w = subs[n] else { return x }
            var y = x
            y.s = w == albumArtist ? "" : w
            if let wi = list.items.first(where: { ($0.n ?? 0) == n }) { y.pop = wi.pop }
            return y
        }
    }

    private var footer: [String] {
        switch page?.head?.k ?? "" {
        case "album": return MusicWeb.footer(web?.head?.f, durations: end ? items.map { $0.d } : [])
        case "playlist":
            guard fresh, end, !items.isEmpty else { return [] }
            let count = "\(items.count)곡"
            return [MusicWeb.total(items.map { $0.d }).map { "\(count), \($0)" } ?? count]
        default: return []
        }
    }

    private var fullAlbum: String? {
        guard page?.head?.k == "album", fresh, end, let u = webURL,
              let list = web?.sections?.first(where: { $0.k == "list" }),
              list.items.filter({ $0.k == "song" }).count > items.count else { return nil }
        return u
    }

    private var nav: (g: String, t: String)? {
        if case .nav(let g, let t) = source { return (g, t) }
        return nil
    }
    private var allLists: Bool { nav?.g == "플레이리스트" && nav?.t == "모든 플레이리스트" }
    private var bigTitle: Bool { wide && (nav?.g == "보관함" || allLists) }
    private var barTitle: String {
        if page?.head != nil || singer != nil { return "" }
        return wide && allLists ? "플레이리스트" : title
    }
    private var phoneList: Bool { !wide && nav?.g == "보관함" }
    private var artistList: Bool { phoneList && nav?.t == "아티스트" && page?.head == nil }
    @State private var allWaiting: Bool?
    private var letters: [(t: String, id: Int)] {
        guard phoneList, items.first?.x != nil else { return [] }
        let n = gridMode ? gridCount : 1
        var out: [(t: String, id: Int)] = []
        for (k, it) in items.enumerated() {
            guard let x = it.x, x != out.last?.t else { continue }
            out.append((x, artistList ? MusicArtistRows.headID(it.i) : items[k / n * n].i))
        }
        return out
    }
    @State private var width: CGFloat = 0
    private var tableWidth: CGFloat? {
        wide && width >= 700 && nav?.g == "보관함" && nav?.t == "노래" ? width : nil
    }
    @ObservedObject private var local = MusicLocal.shared

    private var gridMode: Bool {
        if !albums.isEmpty { return true }
        guard page?.head == nil, !items.isEmpty else { return false }
        let bare = wide && (allLists || nav?.t == "최근 추가된 항목")
        return items.allSatisfy { x in
            guard (x.d ?? "").isEmpty, bare || !x.s.isEmpty else { return false }
            return !["song", "artist", "station"].contains(x.k)
        }
    }

    private var gridGap: CGFloat { wide ? 18 : singer != nil ? 12.3 : 16 }
    private var gridCount: Int {
        guard wide else { return 2 }
        guard width > 0 else { return 5 }
        return max(1, Int((width - 2 * MusicRowInsets.lead(true) + gridGap) / (170 + gridGap)))
    }
    private struct GridRow: Identifiable {
        let id: Int
        let cells: [LaptopMusic.Item]
        let blanks: Int
        let first: Bool
        let last: Bool
    }
    private var gridRows: [GridRow] {
        let n = gridCount
        let all: [LaptopMusic.Item] = albums.isEmpty ? items : albums
        var rows: [GridRow] = []
        var at = 0
        while at < all.count {
            let next = min(at + n, all.count)
            rows.append(GridRow(id: all[at].i, cells: Array(all[at..<next]), blanks: n - (next - at), first: at == 0, last: next == all.count))
            at = next
        }
        return rows
    }

    private func gridInsets(_ row: GridRow) -> EdgeInsets {
        let side: CGFloat = MusicRowInsets.lead(wide)
        let half: CGFloat = wide ? 9 : 10
        let top: CGFloat = row.first ? 8 : half
        let bottom: CGFloat = row.last ? 8 : half
        return EdgeInsets(top: top, leading: side, bottom: bottom, trailing: side)
    }

    private func gridLine(_ row: GridRow) -> some View {
        HStack(alignment: .top, spacing: gridGap) {
            ForEach(row.cells) { it in
                Button { gridTarget = it; gridGo = true } label: {
                    MusicGridCell(title: it.t, sub: gridSub(it), explicit: it.e == true, art: it.a)
                }
                .buttonStyle(.plain)
                .frame(minWidth: 0, maxWidth: .infinity)
            }
            ForEach(0..<row.blanks, id: \.self) { _ in
                Color.clear.frame(minWidth: 0, maxWidth: .infinity).frame(height: 1).accessibilityHidden(true)
            }
        }
        .listRowSeparator(.hidden)
        .listRowInsets(gridInsets(row))
    }

    private func gridSub(_ x: LaptopMusic.Item) -> String {
        if singer != nil { return (years[x.i] ?? x.y).map { "\($0)년" } ?? " " }
        guard wide, x.s.isEmpty, !allLists else { return x.s }
        return local.playlist(x.t)?.authorDisplayName ?? ""
    }

    @ViewBuilder private var gridDestination: some View {
        if let t = gridTarget { MusicPageView(source: .open((albums.isEmpty ? page?.ctx : page?.actx) ?? "", t), title: t.t) }
    }

    var body: some View {
        let marks = letters
        ScrollViewReader { proxy in
            list
                .environment(\.musicIndexed, !marks.isEmpty)
                .overlay(alignment: .trailing) { letterBar(marks, proxy) }
        }
    }

    @ViewBuilder private func letterBar(_ marks: [(t: String, id: Int)], _ proxy: ScrollViewProxy) -> some View {
        if marks.count > 1 {
            let names: [String] = marks.map { $0.t }
            LetterIndex(letters: names) { (l: String) in
                if let m = marks.first(where: { $0.t == l }) { proxy.scrollTo(m.id, anchor: .top) }
            }
            .padding(.vertical, 8)
        }
    }

    private func playWhole(_ p: LaptopMusic.Page, shuffle: Bool) {
        guard allWaiting == nil else { return }
        allWaiting = shuffle
        music.playAll(ctx: p.ctx ?? "", shuffle: shuffle, first: items.first { $0.k == "song" }, cover: cover) { allWaiting = nil }
    }

    private var rows: some View {
        List {
            topRows
            mainSection
            fullAlbumSection
            footerSection
            relatedSection
        }
    }

    @ViewBuilder private var topRows: some View {
            if phoneList, let p = page, p.head == nil, p.all == true {
                MusicPlayPair(waiting: allWaiting, play: { playWhole(p, shuffle: false) }, shuffle: { playWhole(p, shuffle: true) })
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: MusicRowInsets.lead(false), bottom: 12, trailing: MusicRowInsets.lead(false)))
            }
            if !problem.isEmpty {
                Section {
                    MusicProblemRow(text: problem, busy: loading) {
                        problem = ""
                        Task { if !fresh { await load() } else { await more() } }
                    }
                    .listRowBackground(deepTop.map { _ in Color.clear })
                }
            }
    }

    @ViewBuilder private var singerHead: some View {
        if let x = singer {
            VStack(spacing: 0) {
                singerPhoto(x)
                singerName(x).padding(.top, 8)
                MusicPlayPair(waiting: heldAll ?? allWaiting, play: { startAll(shuffle: false) }, shuffle: { startAll(shuffle: true) })
                    .accentColor(.primary)
                    .padding(.top, 17)
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 11, leading: MusicRowInsets.lead(false), bottom: 16, trailing: MusicRowInsets.lead(false)))
        }
    }

    private func singerPhoto(_ x: LaptopMusic.Item) -> some View {
        ZStack {
            Color(.tertiarySystemFill)
            if let u = Self.bigCover(x.a) {
                CoverImage(url: u, small: x.a.flatMap { URL(string: $0) })
            } else {
                Image(systemName: "music.mic").font(.title).foregroundStyle(.secondary)
            }
        }
        .frame(width: 88, height: 88)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func singerName(_ x: LaptopMusic.Item) -> some View {
        Button { goSinger = true } label: {
            HStack(spacing: 6) {
                Text(x.t).font(.title.weight(.bold)).foregroundColor(.primary).lineLimit(1).minimumScaleFactor(0.7)
                if singerURL != nil || !singerSought {
                    Image(systemName: "chevron.right").font(.body.weight(.semibold)).foregroundColor(.secondary)
                        .opacity(singerURL == nil ? 0 : 1)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(singerURL == nil)
        .accessibilityHint(singerURL == nil ? "" : "아티스트 열기")
        .background(NavigationLink(destination: singerPage, isActive: $goSinger) { EmptyView() }.hidden())
    }

    @ViewBuilder private var singerPage: some View {
        if let u = singerURL { MusicWebPage(url: u, title: title) }
    }

    private func findSinger() async {
        guard let x = singer, singerURL == nil else { return }
        let r = try? await music.call("FIND \(LaptopMusic.b64(x.t))", LaptopMusic.Page.self)
        guard !Task.isCancelled else { return }
        singerURL = (r?.items ?? []).first { $0.k == "artist" && $0.u != nil && MusicLocal.key($0.t) == MusicLocal.key(x.t) }?.u
        singerSought = true
    }

    private func findYears() async {
        guard let x = singer, !albums.isEmpty, years.isEmpty else { return }
        await MusicLocal.shared.load()
        years = await MusicLocal.years(of: albums, by: x.t)
    }

    private var mainSection: some View {
            Section {
                if let p = page, let h = p.head {
                    header(p, h)
                }
                singerHead
                openingRow
                itemRows
                moreRow
            }
    }

    @ViewBuilder private var openingRow: some View {
                if loading && items.isEmpty {
                    if wide {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                            .listRowSeparator(.hidden)
                            .listRowBackground(deepTop.map { _ in Color.clear })
                    } else {
                        HStack(spacing: 12) {
                            ProgressView().frame(minWidth: 28)
                            Text("노트북 Apple Music에서 여는 중").font(.subheadline)
                        }
                        .listRowSeparator(deepTop == nil ? .automatic : .hidden)
                        .listRowBackground(deepTop.map { _ in Color.clear })
                    }
                }
    }

    @ViewBuilder private var itemRows: some View {
                if gridMode {
                    ForEach(gridRows) { row in gridLine(row) }
                } else if artistList {
                    MusicArtistRows(ctx: page?.ctx ?? "", items: items)
                } else {
                    songRows
                }
    }

    private var songRows: some View {
        let ctx: String = page?.ctx ?? ""
        let album: String = page?.head?.t ?? ""
        let numbered: Bool = page?.head?.k == "album"
        let back: Color? = deepTop == nil ? nil : Color.clear
        let hideLast: Bool = !footer.isEmpty && end
        let keep: ((LaptopMusic.Item, LaptopMusic.PlayHow) -> Void)? = early ? { hold($0, $1) } : nil
        return MusicItems(ctx: ctx, items: shownItems, numbered: numbered, rowBackground: back, hideLastLine: hideLast, padList: padList,
                          tableWidth: tableWidth, hold: keep, waiting: held?.item.i, cover: cover, by: headArtist, album: album, low: phoneMix)
    }

    @ViewBuilder private var moreRow: some View {
                if (fresh || early && page?.head?.k != "album") && !end && problem.isEmpty && albums.isEmpty {
                    HStack(spacing: 12) {
                        ProgressView().frame(minWidth: 28)
                        Text("더 불러오는 중").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .onAppear { if !loading { Task { await more() } } }
                    .id("\(items.count) \(fresh)")
                    .listRowBackground(deepTop.map { _ in Color.clear })
                }
    }

    @ViewBuilder private var fullAlbumSection: some View {
            if let u = fullAlbum {
                Section {
                    NavigationLink(destination: MusicWebPage(url: u, title: page?.head?.t ?? title)) {
                        Text("전체 앨범 보기").foregroundColor(.accentColor)
                    }
                    .modifier(MusicRowInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(deepTop.map { _ in Color.clear })
                }
            }
    }

    @ViewBuilder private var footerSection: some View {
            if end, !footer.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 0) {
                        Divider()
                        VStack(alignment: .leading, spacing: -1.3) {
                            ForEach(footer, id: \.self) { Text($0) }
                        }
                        .font(.footnote).foregroundColor(.secondary)
                        .padding(.top, 17)
                        .padding(.bottom, 38)
                    }
                    .padding(.horizontal, MusicRowInsets.lead(wide))
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(deepTop.map { _ in Color.clear })
                }
            }
    }

    @ViewBuilder private var relatedSection: some View {
            if end, !related.isEmpty {
                Section {
                    ForEach(Array(related.enumerated()), id: \.offset) { _, s in
                        MusicShelf(section: s, width: UIScreen.main.bounds.width)
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                            .listRowBackground(deep)
                    }
                    Color.clear.frame(height: 120)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(deep)
                }
            }
    }

    private var dressed: some View {
        rows
        .listStyle(.plain)
        .background(NavigationLink(destination: gridDestination, isActive: $gridGo) { EmptyView() }.hidden())
        .hideListBackground(deepTop != nil)
        .background { if bleed { MixBackdrop(cover: cover, fill: mixFill, scroll: mixScroll).ignoresSafeArea() } }
        .background((deepTop ?? Color.clear).ignoresSafeArea().modifier(SidebarExtend(on: padList)))
        .background((deepTop ?? Color.clear).ignoresSafeArea())
        .sheet(item: Binding(get: { shareURL.map { ShareItem(url: $0) } }, set: { if $0 == nil { shareURL = nil } })) { s in
            ShareSheet(items: [s.url])
        }
    }

    @ViewBuilder private var barButtons: some View {
                if let p = page, p.head == nil, p.all == true, !phoneList, singer == nil {
                    Button { music.playAll(ctx: p.ctx ?? "", shuffle: false, first: items.first { $0.k == "song" }, cover: cover) } label: { Image(systemName: "play.fill") }
                        .accessibilityLabel("재생")
                    Button { music.playAll(ctx: p.ctx ?? "", shuffle: true) } label: { Image(systemName: "shuffle") }
                        .accessibilityLabel("임의 재생")
                }
                shareButtons
    }

    @ViewBuilder private var shareButtons: some View {
                if let u = webURL, let url = URL(string: u) {
                    Button { shareURL = url } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("공유")
                    if ["album", "playlist"].contains(page?.head?.k ?? "") {
                        MusicListMore(url: u, share: { shareURL = url },
                                      tracks: web?.sections?.first { $0.k == "list" }?.items ?? [], albumArtist: web?.head?.s)
                    }
                } else if webComing {
                    Button {} label: { Image(systemName: "square.and.arrow.up") }.disabled(true)
                        .accessibilityLabel("공유")
                    Button {} label: { Image(systemName: "ellipsis") }.disabled(true)
                        .accessibilityLabel("더 보기")
                } else if padList, let p = page {
                    padListButtons(p)
                }
    }

    @ViewBuilder private func padListButtons(_ p: LaptopMusic.Page) -> some View {
                    if let url = localShare {
                        Button { shareURL = url } label: { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("공유")
                    }
                    Menu {
                        Button { music.queueAll(ctx: p.ctx ?? "", next: true) } label: { Label("바로 다음에 재생", systemImage: "text.line.first.and.arrowtriangle.forward") }
                        Button { music.queueAll(ctx: p.ctx ?? "", next: false) } label: { Label("이 다음에 재생", systemImage: "text.line.last.and.arrowtriangle.forward") }
                    } label: { Image(systemName: "ellipsis") }
                    .disabled(p.ctx == nil)
                    .accessibilityLabel("더 보기")
    }

    private var tinted: some View {
        dressed
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) { barButtons }
        }
        .onAppear { if padList { MusicTint.shared.sidebar = deep } }
        .onChange(of: coverHex) { _ in if padList { MusicTint.shared.sidebar = deep } }
        .onChange(of: page?.ctx) { _ in if padList { MusicTint.shared.sidebar = deep } }
        .onDisappear {
            held = nil
            heldAll = nil
            if padList { MusicTint.shared.sidebar = nil }
        }
    }

    private var list: some View {
        tinted
        .modifier(WidthReader(width: $width))
        .navigationTitle(barTitle)
        .musicPageTitle(wideBig: bigTitle, phoneBig: phoneList)
        .modifier(MusicToast())
        .task { await load() }
    }

    private static func ahead(_ item: LaptopMusic.Item) -> LaptopMusic.Page? {
        let sub = item.s.components(separatedBy: " · ").first ?? ""
        guard (item.d ?? "").isEmpty, item.k == "playlist" || (["album", "other"].contains(item.k) && !sub.isEmpty) else { return nil }
        return LaptopMusic.Page(ok: true, ctx: nil, title: item.t, all: nil, end: nil, items: nil, note: nil,
                                head: LaptopMusic.Head(k: item.k == "playlist" ? "playlist" : "album", t: item.t, s: sub, m: ""))
    }

    private static func bigCover(_ a: String?) -> URL? {
        a.flatMap { URL(string: $0.replacingOccurrences(of: "/120x120", with: "/600x600")) }
    }

    private func load() async {
        while loading, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard !fresh, !Task.isCancelled else { return }
        loading = true
        problem = ""
        defer { loading = false }
        if wide, nav?.g == "보관함", nav?.t == "노래" { Task { await MusicLocal.shared.loadSongs() } }
        if page == nil, let old = await MusicPageCache.shared.get(source.key) {
            page = old.page
            items = old.items
            cover = old.cover.flatMap { URL(string: $0) }
            coverHex = old.coverHex
            if webURL == nil { webURL = old.url }
            Task { await applyLocal() }
        }
        if page == nil, case .open(_, let item) = source { page = Self.ahead(item); cover = Self.bigCover(item.a) }
        if web == nil, page?.head?.k == "album" { Task { await findWeb() } }
        if page == nil || items.isEmpty || cover == nil, let name = listName { preview(name) }
        if page?.ctx == nil, page?.head?.k == "album", items.isEmpty, case .open(_, let item) = source { previewAlbum(item) }
        if singer != nil { Task { await findSinger() } }
        let cmd: String
        switch source {
        case .nav(let g, let t): cmd = "NAV \(LaptopMusic.b64("\(g)\u{1f}\(t)")) later"
        case .open(let ctx, let item): cmd = "OPEN \(ctx) \(item.i) \(item.hint)"
        }
        do {
            let r = try await music.call(cmd, LaptopMusic.Page.self)
            if r.ok {
                let old = Dictionary(items.map { ("\($0.t)\u{1f}\($0.s)", $0) }, uniquingKeysWith: { a, _ in a })
                let shown = page?.ctx == nil ? items : []
                items = (r.items ?? []).map { x in
                    guard let o = old["\(x.t)\u{1f}\(x.s)"] ?? shown.first(where: { $0.i == x.i && $0.t == x.t }) else { return x }
                    var y = x
                    if y.a == nil { y.a = o.a }
                    if !shown.isEmpty, x.n != nil, let d = o.d { y.d = d }
                    return y
                }
                page = r
                if let c = r.cover, let u = URL(string: c) { cover = u }
                fresh = true
                end = r.end ?? false
                Task { await remember() }
                Task { await applyLocal() }
                if singer != nil { Task { await findYears() } }
                if phoneMix { Task { await paint() } }
                Task { playHeld() }
            } else { held = nil; heldAll = nil; problem = r.note ?? "열 수 없어요" }
        } catch {
            held = nil
            heldAll = nil
            if !Task.isCancelled { problem = "노트북에 연결할 수 없어요. 같은 Wi-Fi인지 확인해 주세요" }
        }
        if fresh, page?.head != nil {
            Task { await loadArt() }
        } else if fresh, case .nav("보관함", _) = source {
            Task {
                for _ in 0..<3 where !Task.isCancelled && items.prefix(60).contains(where: { $0.a == nil }) { await loadArt() }
            }
        }
    }

    private var listName: String? {
        switch source {
        case .nav("플레이리스트", let t): return allLists ? nil : t
        case .open(_, let x) where x.k == "playlist" || (x.k == "other" && x.s.isEmpty): return x.t
        default: return nil
        }
    }

    private func preview(_ name: String) {
        let art = MusicShell.shared.nav.first { $0.g == "플레이리스트" && $0.t == name }?.a
        if page == nil {
            guard let art else { return }
            page = LaptopMusic.Page(ok: true, ctx: nil, title: name, all: nil, end: nil, items: nil, note: nil,
                                    head: LaptopMusic.Head(k: "playlist", t: name, s: "", m: ""))
            cover = Self.bigCover(art)
        } else if cover == nil {
            cover = Self.bigCover(art)
        }
        guard page?.ctx == nil, page?.head?.k == "playlist" else { return }
        Task { await paint() }
        Task {
            await applyLocal()
            await MusicLocal.shared.load()
            guard !fresh, items.isEmpty, let p = MusicLocal.shared.playlist(name) else { return }
            let rows = await MusicLocal.rows(of: p)
            guard !fresh, items.isEmpty else { return }
            items = rows
            if wide { await applyLocal(); return }
            let done = await MusicLocal.enrich(rows, with: p, pixels: 144)
            if !fresh { items = done }
        }
    }

    private func previewAlbum(_ item: LaptopMusic.Item) {
        Task {
            await MusicLocal.shared.load()
            if !wide, shelf != nil { localMeta = await MusicLocal.meta(ofAlbum: item.t, by: item.s) }
            guard let rows = await MusicLocal.rows(ofAlbum: item.t, by: item.s, whole: item.k != "other") else { return }
            guard !fresh, items.isEmpty else { return }
            items = rows
        }
    }

    private func paint() async {
        guard coverHex == nil, wide || phoneMix, let u = cover, let res = try? await URLSession.shared.data(from: u), let img = UIImage(data: res.0) else { return }
        coverHex = MusicWeb.averageHex(wide ? img : MixArt.strip(img, top: false, part: 0.2))
    }

    private var headArtist: String { page?.head?.k == "album" ? page?.head?.s ?? "" : "" }

    private func playList(_ ctx: String, _ shuffle: Bool) {
        music.playAll(ctx: ctx, shuffle: shuffle, first: items.first { $0.k == "song" }, by: headArtist, cover: cover)
    }

    private func startAll(shuffle: Bool) {
        if let ctx = page?.ctx { return playList(ctx, shuffle) }
        held = nil
        heldAll = shuffle
        if fresh { playHeld() } else if !loading { Task { await load() } }
    }

    private func hold(_ x: LaptopMusic.Item, _ how: LaptopMusic.PlayHow) {
        heldAll = nil
        held = (x, how, 0)
        if fresh { playHeld() } else if !loading { Task { await load() } }
    }

    private func playHeld() {
        if fresh, let shuffle = heldAll {
            heldAll = nil
            if let ctx = page?.ctx, page?.all == true { playList(ctx, shuffle) } else { music.failure = "재생할 수 없어요" }
            return
        }
        guard fresh, let h = held, let ctx = page?.ctx else { return }
        let same = items.filter { x in
            if let n = h.item.n { return x.n == n && MusicLocal.key(x.t) == MusicLocal.key(h.item.t) }
            return MusicLocal.same(x, h.item)
        }
        if let hit = same.first(where: { $0.s == h.item.s }) ?? same.first(where: { $0.i == h.item.i }) ?? (same.count == 1 ? same[0] : nil) {
            held = nil
            music.play(ctx: ctx, item: hit, how: h.how, by: headArtist, cover: cover)
        } else if end || !problem.isEmpty || h.tries >= 5 {
            held = nil
            music.failure = "노트북 목록에서 「\(h.item.t)」을 찾을 수 없어요"
        } else {
            held = (h.item, h.how, h.tries + 1)
            Task { await more() }
        }
    }

    private func remember() async {
        guard fresh, let p = page else { return }
        let first = items.prefix(p.items?.count ?? 0).map { x -> LaptopMusic.Item in
            var y = x
            if y.a?.hasPrefix("data:") == true { y.a = nil }
            return y
        }
        let bare = LaptopMusic.Page(ok: true, ctx: p.ctx, title: p.title, all: p.all, end: p.end, items: nil, note: nil, head: p.head,
                                    albums: p.albums, actx: p.actx)
        let big = cover?.absoluteString
        await MusicPageCache.shared.put(source.key, .init(page: bare, items: first, cover: big?.hasPrefix("data:") == true ? nil : big, coverHex: coverHex, url: webURL, at: Date()))
    }

    private func loadArt() async {
        guard let ctx = page?.ctx else { return }
        guard let r = try? await music.call("PAGEART \(ctx)", LaptopMusic.PageArt.self), r.ok else {
            if webURL == nil { noWeb = true }
            return
        }
        if let c = r.cover { cover = URL(string: c) }
        await paint()
        for row in r.items ?? [] { rowArt[row.i] = row.a }
        items = items.map { var x = $0; if x.a == nil { x.a = rowArt[x.i] }; return x }
        if webURL == nil { webURL = r.url }
        noWeb = webURL == nil
        await remember()
        if web == nil, let u = webURL, let w = try? await MusicWebStore.shared.page(u), w.ok, web == nil { web = w }
    }

    private func findWeb() async {
        if webURL == nil, let h = page?.head {
            let q = LaptopMusic.b64("\(h.t) \(h.s)")
            guard let r = try? await music.call("FIND \(q)", LaptopMusic.Page.self), r.ok else { return }
            let hit = (r.items ?? []).first { Self.sameAlbum($0, h) }
            if webURL == nil, let u = hit?.u { webURL = u }
        }
        guard web == nil, let u = webURL else { return }
        if let w = try? await MusicWebStore.shared.page(u), w.ok, web == nil { web = w }
    }

    private static func sameAlbum(_ x: LaptopMusic.Item, _ h: LaptopMusic.Head) -> Bool {
        x.k == "album" && x.u != nil && sameAlbum(x.t, x.s, h)
    }

    private static func sameAlbum(_ title: String, _ by: String, _ h: LaptopMusic.Head) -> Bool {
        guard !h.s.isEmpty else { return false }
        func plain(_ s: String) -> String { s.lowercased().filter { !$0.isWhitespace } }
        let first = h.s.components(separatedBy: CharacterSet(charactersIn: ",&")).first ?? h.s
        let who = plain(first)
        return !who.isEmpty && plain(title) == plain(h.t) && plain(by).contains(who)
    }

    private var webComing: Bool { page?.head?.k == "album" && webURL == nil && !noWeb && problem.isEmpty }

    private func applyLocal() async {
        guard padList else { return }
        await MusicLocal.shared.load()
        guard let p = MusicLocal.shared.playlist(page?.head?.t ?? title) else { return }
        localName = p.name
        localAuthor = p.authorDisplayName.flatMap { $0.isEmpty ? nil : $0 }
        localNote = p.descriptionText?.components(separatedBy: .newlines).first { !$0.isEmpty }
        if let g = p.cloudGlobalID, !g.isEmpty { localShare = URL(string: "https://music.apple.com/kr/playlist/\(g)") }
        let done = await MusicLocal.enrich(items, with: p)
        var byID: [Int: LaptopMusic.Item] = [:]
        for x in done { byID[x.i] = x }
        items = items.map { x in
            guard let y = byID[x.i], y.t == x.t else { return x }
            var z = x
            if y.d != x.d { z.d = y.d }
            if let a = y.a, a.hasPrefix("data:") { z.a = a }
            return z
        }
    }

    private func more() async {
        guard let ctx = page?.ctx, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let r = try await music.call("MORE \(ctx)", LaptopMusic.Page.self)
            if r.ok {
                items += r.items ?? []
                end = r.end ?? true
                if page?.head?.k == "playlist" { Task { await loadArt(); await applyLocal() } }
                if held != nil { Task { playHeld() } }
            } else { held = nil; problem = r.note ?? "더 불러올 수 없어요" }
        } catch {
            held = nil
            problem = "노트북에 연결할 수 없어요"
        }
    }

    private func headMeta(_ h: LaptopMusic.Head) -> String {
        guard h.m.isEmpty, h.k == "album" || h.k == "playlist" else { return released(h.m, h) }
        if !wide, h.k == "album", shelf != nil, !fresh { return released(localMeta ?? "", h) }
        return released((h.k == "playlist" ? localNote : nil) ?? web?.head?.m ?? "", h)
    }

    private func released(_ meta: String, _ h: LaptopMusic.Head) -> String {
        guard h.k == "album", let w = web?.head, w.k == "album", Self.sameAlbum(w.t, w.s ?? "", h),
              let day = (w.f ?? "").components(separatedBy: "\n").first?.trimmingCharacters(in: .whitespaces),
              day.range(of: "^(19|20)[0-9]{2}년", options: .regularExpression) != nil else { return meta }
        return meta.replacingOccurrences(of: "(?:19|20)[0-9]{2}(?=년?\\s*(?:$|[·∙•]))", with: String(day.prefix(4)), options: .regularExpression)
    }
    private var smallCover: URL? {
        guard case .open(_, let x) = source, let a = x.a else { return nil }
        if let cell = URL(string: a.replacingOccurrences(of: "/120x120", with: "/400x400")), CoverImage.seen(cell) != nil { return cell }
        return URL(string: a)
    }

    @ViewBuilder private func header(_ p: LaptopMusic.Page, _ h: LaptopMusic.Head) -> some View {
        MusicHeader(kind: h.k, title: localName ?? h.t, sub: web?.head?.s ?? localAuthor ?? h.s, meta: headMeta(h), cover: cover, small: smallCover,
                    holdMeta: h.k == "album", playable: p.all == true || p.ctx == nil,
                    badge: web?.head?.b, ink: deep,
                    add: owned ? nil : { () async -> Bool in await music.addToLibrary(ctx: p.ctx ?? "") },
                    opening: p.ctx == nil, waiting: heldAll,
                    people: h.k == "album" ? web?.head?.l ?? [] : [],
                    bleed: bleed,
                    play: { startAll(shuffle: false) },
                    shuffle: { startAll(shuffle: true) })
            .background(MixFollow(on: bleed, scroll: mixScroll))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }
}


struct SyncedLyrics: View {
    @ObservedObject var music = LaptopMusic.shared
    let lines: [String]
    let times: [Double]
    let words: [[[Double]]]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tapped: Int?
    @State private var scrolling = false
    @State private var scrollToken = 0
    private static let bleed: CGFloat = 16
    @State private var clocked: Int?

    private func time(at d: Date) -> Double { music.position(at: d) - (music.now?.lag ?? 0) }
    private func line(at d: Date) -> Int {
        let t = time(at: d)
        var sung = times.lastIndex(where: { $0 <= t + Self.lead }) ?? -1
        if sung > 0, times[sung] > t, words.indices.contains(sung - 1),
           let last = words[sung - 1].last, last.count >= 4, t < last[1] { sung -= 1 }
        guard let k = tapped, times.indices.contains(k), sung < k, t >= times[k] - 2 else { return sung }
        return k
    }
    private var still: Bool { music.now?.state != "playing" }

    private func follow(_ proxy: ScrollViewProxy, _ c: Int, _ box: CGSize) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { proxy.scrollTo(c, anchor: anchor(c, box)) }
    }
    var topGap: CGFloat = 70
    private func anchor(_ c: Int, _ box: CGSize) -> UnitPoint {
        let h = lines.indices.contains(c) ? height(c, box.width) : 0
        return UnitPoint(x: 0, y: min(1, topGap / max(1, box.height - h)))
    }
    private func height(_ i: Int, _ width: CGFloat) -> CGFloat {
        let rows = lines[i].isEmpty ? 1 : LyricLayout.make(lines[i], font: uiFont, width: width).rows.count
        return CGFloat(max(rows, 1)) * uiFont.lineHeight
    }
    private var spacing: CGFloat { big ? 40 : 25 }
    private static let lead = 0.4
    @State private var wave: [Int: CGFloat] = [:]
    @State private var lastCur = -1
    @State private var open: Int?

    private func stagger(_ proxy: ScrollViewProxy, to c: Int, box: CGSize) {
        let w = box.width
        let d = height(c - 1, w) + spacing
        let first = max(0, c - 4), last = min(lines.count - 1, c + 10)
        guard first <= last else { follow(proxy, c, box); return }
        var tr = Transaction()
        tr.disablesAnimations = true
        withTransaction(tr) {
            proxy.scrollTo(c, anchor: anchor(c, box))
            for i in first...last { wave[i] = d }
        }
        DispatchQueue.main.async {
            for i in first...last {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.86).delay(Double(i - first) * 0.03)) { wave[i] = 0 }
            }
        }
    }
    var big = false
    var tapAllowed: () -> Bool = { true }

    @Environment(\.sizeCategory) private var sizeCategory
    private var uiFont: UIFont {
        big ? UIFont.player(34 * 1.36, .bold, .largeTitle)
            : UIFont.player(22 * 1.45, .bold, .title2)
    }
    private var font: Font { Font(uiFont) }

    var body: some View {
        let cur = clocked ?? line(at: Date())
        return GeometryReader { g in
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: true) {
                VStack(alignment: .leading, spacing: spacing) {
                    ForEach(lines.indices, id: \.self) { i in
                        let shut = lines[i].isEmpty && (open ?? cur) != i
                        row(i, cur: cur, box: g.size, proxy: proxy)
                            .frame(height: shut ? 0 : nil)
                            .padding(.bottom, shut ? -spacing : 0)
                            .opacity(shut ? 0 : 1)
                            .allowsHitTesting(!shut)
                            .accessibilityHidden(shut)
                            .offset(y: wave[i] ?? 0)
                            .blur(radius: !reduceMotion && !scrolling && cur >= 0 ? CGFloat(min(abs(i - cur), 3)) * (big ? 1.1 : 0.9) : 0)
                            .id(i)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, topGap)
                .padding(.bottom, max(24, g.size.height - topGap))
                .padding(.horizontal, Self.bleed)
                .onAppear { if cur >= 0 { proxy.scrollTo(cur, anchor: anchor(cur, g.size)) } }
                .onChange(of: cur) { c in
                    defer { lastCur = c }
                    let rest = [c, open ?? lastCur].contains { lines.indices.contains($0) && lines[$0].isEmpty }
                    withAnimation(rest && !reduceMotion ? .spring(response: 0.5, dampingFraction: 0.86) : nil) { open = c }
                    guard c >= 0, !scrolling else { return }
                    if rest { DispatchQueue.main.async { follow(proxy, c, g.size) }; return }
                    if c == lastCur + 1 && c > 0 && !reduceMotion { stagger(proxy, to: c, box: g.size) } else { follow(proxy, c, g.size) }
                }
                .onChange(of: scrolling) { s in
                    if !s, cur >= 0 { follow(proxy, cur, g.size) }
                }
            }
            .background(LineClock(paused: still, line: line(at:), cur: $clocked))
            .padding(.horizontal, -Self.bleed)
            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in
                if !scrolling { withAnimation(.easeOut(duration: 0.2)) { scrolling = true } }
                stopScrolling(after: 10)
            }.onEnded { _ in stopScrolling(after: 3) })
        }
        }
        .onAppear { music.lyricsOpen = true }
        .onDisappear { music.lyricsOpen = false }
    }

    private func stopScrolling(after sec: Double) {
        scrollToken += 1
        let k = scrollToken
        DispatchQueue.main.asyncAfter(deadline: .now() + sec) {
            guard k == scrollToken else { return }
            withAnimation(.easeOut(duration: 0.3)) { scrolling = false }
        }
    }

    private func row(_ i: Int, cur: Int, box: CGSize, proxy: ScrollViewProxy) -> some View {
        let line = lines[i]
        let width = box.width
        return Button {
            guard tapAllowed() else { return }
            tapped = i
            scrollToken += 1
            scrolling = false
            wave = [:]
            lastCur = -10
            music.seek(max(0, times[i]))
            follow(proxy, i, box)
            for s in [0.2, 0.6] {
                DispatchQueue.main.asyncAfter(deadline: .now() + s) { if tapped == i && !scrolling { follow(proxy, i, box) } }
            }
        } label: {
            Group {
                if line.isEmpty {
                    if i == (open ?? cur) {
                        LyricRest(size: uiFont.pointSize, total: (i + 1 < times.count ? times[i + 1] : times[i] + 8) - times[i],
                                  paused: still, steady: reduceMotion) { time(at: $0) - times[i] }
                            .frame(height: uiFont.lineHeight)
                    } else {
                        Color.clear.frame(height: 0)
                    }
                } else {
                    let layout = LyricLayout.make(line, font: uiFont, width: width)
                    let dim = scrolling ? 0.55 : 0.3
                    if i == cur, !reduceMotion, i < words.count, !words[i].isEmpty {
                        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { tl in
                            LyricRows(layout: layout, font: font, filled: filledUpTo(i, time(at: tl.date)), dim: dim)
                        }
                    } else {
                        LyricRows(layout: layout, font: font, filled: i == cur ? Double(layout.length) : -1, dim: dim)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(line.isEmpty ? "간주" : line)
        .accessibilityHint("여기부터 재생해요")
        .accessibilityAddTraits(i == cur ? .isSelected : [])
    }

    private func filledUpTo(_ i: Int, _ t: Double) -> Double {
        let total = Double(lines[i].utf16.count)
        if i < words.count, !words[i].isEmpty {
            var done = 0.0
            for w in words[i] where w.count >= 4 {
                if t >= w[1] { done = w[3] }
                else if t > w[0] { done = w[2] + (w[3] - w[2]) * (t - w[0]) / max(0.01, w[1] - w[0]); break }
                else { break }
            }
            return min(max(done, 0), total)
        }
        return total
    }
}

private struct LyricRest: View {
    let size: CGFloat
    let total: Double
    let paused: Bool
    let steady: Bool
    let since: (Date) -> Double

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { tl in
            let t = since(tl.date)
            let look = Self.look(t, total)
            HStack(spacing: size * 0.185) {
                ForEach(0..<3, id: \.self) { k in
                    Circle().fill(Color.white.opacity(0.16 + 0.84 * Self.fill(k, t, total))).frame(width: size * 0.31, height: size * 0.31)
                }
            }
            .scaleEffect(steady ? 1 : look.scale)
            .opacity(look.alpha)
        }
    }

    static func fill(_ k: Int, _ t: Double, _ total: Double) -> Double {
        let step = max(0.3, (total - 2.7) / 3)
        let long = max(step * 0.45, step * 0.76 - 0.85)
        return min(max((t - 1 - step * Double(k)) / long, 0), 1)
    }

    static func look(_ t: Double, _ total: Double) -> (scale: CGFloat, alpha: Double) {
        let end = total - 1.7, beat = 4.5
        let first = beat * (((end - 1.4) / beat - 0.5).rounded(.down) + 0.5)
        guard t >= end else {
            let left = max(0, end - 0.4 - t)
            return (first <= 0 || left >= first ? 1 : CGFloat(0.9 - 0.1 * cos(2 * Double.pi * left / beat)), 1)
        }
        let u = t - end
        if u < 0.95 {
            let rest = 1 - min(u / 0.6, 1)
            return (first <= 0 ? 1 : CGFloat(1 - 0.2 * rest * rest), 1)
        }
        let out = min((u - 0.95) / 0.25, 1)
        return (CGFloat(1 - out * out), 1 - out)
    }
}

private struct LineClock: View {
    let paused: Bool
    let line: (Date) -> Int
    @Binding var cur: Int?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { tl in
            let c = line(tl.date)
            Color.clear
                .onAppear { if cur != c { cur = c } }
                .onChange(of: c) { cur = $0 }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct LyricLayout {
    struct Row {
        let start: Int
        let text: String
        let xs: [CGFloat]

        func width(upTo c: Double) -> CGFloat {
            let rel = c - Double(start)
            let n = xs.count - 1
            if rel <= 0 || n <= 0 { return 0 }
            if rel >= Double(n) { return xs[n] + 2 }
            let k = Int(rel)
            return xs[k] + (xs[k + 1] - xs[k]) * CGFloat(rel - Double(k))
        }
    }
    let rows: [Row]
    let length: Int

    private static var cache: [String: LyricLayout] = [:]

    static func make(_ text: String, font: UIFont, width: CGFloat) -> LyricLayout {
        let key = "\(Int(width))|\(font.pointSize)|\(text)"
        if let c = cache[key] { return c }
        let ns = text as NSString
        let maxW = max(40, width - 4)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        func measure(_ a: Int, _ b: Int) -> CGFloat {
            let s = ns.substring(with: NSRange(location: a, length: b - a)).trimmingCharacters(in: .whitespaces)
            if s.isEmpty { return 0 }
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
            return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        }
        var words: [(Int, Int)] = []
        var i = 0
        while i < ns.length {
            var j = i
            while j < ns.length, !isSpace(ns.character(at: j)) { j += 1 }
            while j < ns.length, isSpace(ns.character(at: j)) { j += 1 }
            words.append((i, j))
            i = j
        }
        func greedy(_ target: CGFloat) -> [(Int, Int)] {
            var rows: [(Int, Int)] = []
            var start = -1, end = -1
            for (a, b) in words {
                if start >= 0, measure(start, b) <= target { end = b; continue }
                if start >= 0 { rows.append((start, end)) }
                if measure(a, b) <= target { start = a; end = b; continue }
                var s = a, k = a
                while k < b {
                    let r = ns.rangeOfComposedCharacterSequence(at: k)
                    if k > s, measure(s, r.location + r.length) > target { rows.append((s, k)); s = k }
                    k = r.location + r.length
                }
                start = s; end = b
            }
            if start >= 0 { rows.append((start, end)) }
            return rows
        }
        var spans = greedy(maxW)
        if spans.count > 1 {
            var lo = maxW * 0.4, hi = maxW
            for _ in 0..<10 {
                let mid = (lo + hi) / 2
                if greedy(mid).count <= spans.count { hi = mid } else { lo = mid }
            }
            spans = greedy(hi)
        }
        let rows = spans.map { (a, b) -> Row in
            var e = b
            while e > a, isSpace(ns.character(at: e - 1)) { e -= 1 }
            let s = ns.substring(with: NSRange(location: a, length: e - a))
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
            let xs = (0...(e - a)).map { CTLineGetOffsetForStringIndex(line, $0, nil) }
            return Row(start: a, text: s, xs: xs)
        }
        let r = LyricLayout(rows: rows, length: ns.length)
        if cache.count > 600 { cache.removeAll() }
        cache[key] = r
        return r
    }

    private static func isSpace(_ c: unichar) -> Bool { c == 32 || c == 9 || c == 0xA0 || c == 0x3000 }
}

private struct LyricRows: View {
    let layout: LyricLayout
    let font: Font
    let filled: Double
    var dim = 0.3

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(layout.rows.indices, id: \.self) { r in
                let row = layout.rows[r]
                Text(row.text).font(font).foregroundStyle(Color.white.opacity(dim))
                    .lineLimit(1)
                    .fixedSize()
                    .overlay(alignment: .leading) {
                        if filled >= 0 {
                            Text(row.text).font(font).foregroundStyle(Color.white)
                                .lineLimit(1)
                                .fixedSize()
                                .mask(alignment: .leading) { Rectangle().frame(width: row.width(upTo: filled)) }
                        }
                    }
            }
        }
    }
}

struct CoverImage: View {
    let url: URL
    var small: URL? = nil
    @State private var image: UIImage?
    private var ready: UIImage? { image ?? Self.seen(url) ?? small.flatMap { Self.seen($0) } }
    private static let cache = NSCache<NSURL, UIImage>()
    static func seen(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    var body: some View {
        Color.clear
            .overlay {
                if let img = ready { Image(uiImage: img).resizable().scaledToFill() }
            }
            .clipped()
            .task(id: url) { await load() }
    }

    private func load() async {
        if let c = Self.cache.object(forKey: url as NSURL) { image = c; return }
        if url.scheme != "data" { image = nil }
        for attempt in 1...3 {
            if Task.isCancelled { return }
            if let res = try? await URLSession.shared.data(from: url),
               url.scheme == "data" || (res.1 as? HTTPURLResponse)?.statusCode == 200, let img = UIImage(data: res.0) {
                Self.cache.setObject(img, forKey: url as NSURL)
                image = img
                return
            }
            try? await Task.sleep(nanoseconds: UInt64(attempt) * 600_000_000)
        }
    }
}



struct ShareItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct LyricShare: Identifiable {
    let id = UUID()
    let lines: [String]
    let title: String
    let artist: String
}

struct LyricSharePicker: View {
    let share: LyricShare
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Set<Int> = []
    @State private var sharing = false

    private var text: String {
        let lines = picked.sorted().compactMap { share.lines.indices.contains($0) ? share.lines[$0] : nil }
        let who = [share.title, share.artist].filter { !$0.isEmpty }.joined(separator: " · ")
        return lines.joined(separator: "\n") + (who.isEmpty ? "" : "\n\n— \(who)")
    }

    var body: some View {
        NavStack {
            List {
                ForEach(Array(share.lines.enumerated()), id: \.offset) { i, line in
                    if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                        Button {
                            if picked.contains(i) { picked.remove(i) } else if picked.count < 5 { picked.insert(i) }
                        } label: {
                            HStack(spacing: 12) {
                                Text(line).font(.body.weight(picked.contains(i) ? .semibold : .regular))
                                    .foregroundColor(picked.contains(i) ? .primary : .secondary)
                                Spacer(minLength: 8)
                                if picked.contains(i) { Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true) }
                            }
                        }
                        .accessibilityAddTraits(picked.contains(i) ? .isSelected : [])
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("가사 공유")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("공유") { sharing = true }.disabled(picked.isEmpty)
                }
            }
            .sheet(isPresented: $sharing) { ShareSheet(items: [text]) }
        }
    }
}

enum QueuePart: Hashable { case history, queue, auto }

struct QueueFrameKey: PreferenceKey {
    static var defaultValue: [QueuePart: CGRect] = [:]
    static func reduce(value: inout [QueuePart: CGRect], nextValue: () -> [QueuePart: CGRect]) { value.merge(nextValue()) { $1 } }
}
