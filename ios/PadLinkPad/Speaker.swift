import SwiftUI
import AVFoundation
import AVKit

final class Speaker: ObservableObject {
    static let shared = Speaker()

    @Published private(set) var on = UserDefaults.standard.bool(forKey: "speakerOn")
    @Published private(set) var status = "꺼짐"
    @Published private(set) var detail = ""
    @Published private(set) var linked = false
    @Published private(set) var playing = false
    @Published private(set) var syncing = false
    @Published private(set) var muted = false
    @Published private(set) var outName = Speaker.kind
    @Published private(set) var sending = false
    @Published private(set) var cutting = false
    @Published private(set) var sendNote = ""
    private var restored = false
    private var sent: [String: Int] = [:]
    static func synced(_ k: String) -> Bool { k == laptopTrimKey || k.hasPrefix("speakerDeviceTrim.") || k.hasPrefix("speakerOutLat.") }
    @Published var deviceTrim = 0 {
        didSet { UserDefaults.standard.set(deviceTrim, forKey: Self.trimKey(trimPort)); audio.deviceTrimMs = deviceTrim }
    }
    @Published private(set) var trimPort = ""
    static func trimKey(_ port: String) -> String { "speakerDeviceTrim." + port }
    static let stanmoreKey = "speakerStanmoreGain"
    private func applyGain() {
        let v = trimPort.uppercased().contains("STANMORE") ? UserDefaults.standard.object(forKey: Self.stanmoreKey) as? Int ?? 100 : 100
        audio.deviceGain = Float(v) / 100
    }
    static var currentPort: String { AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName ?? "" }

    private func loadTrim() { useRoute(AVAudioSession.sharedInstance().currentRoute.outputs.first) }

    @Published private(set) var outType: AVAudioSession.Port?
    private static let routeLine = DispatchQueue(label: "padlink.route", qos: .userInitiated)

    private static func readRoute(_ then: @escaping (AVAudioSessionPortDescription?) -> Void) {
        routeLine.async {
            let out = AVAudioSession.sharedInstance().currentRoute.outputs.first
            DispatchQueue.main.async { then(out) }
        }
    }

    private func useRoute(_ out: AVAudioSessionPortDescription?) {
        if outType != out?.portType { outType = out?.portType }
        let p = out?.portName ?? ""
        guard p != trimPort else { return }
        trimPort = p
        let v = UserDefaults.standard.integer(forKey: Self.trimKey(p))
        deviceTrim = v
        audio.deviceTrimMs = v
        applyGain()
    }

    private let audio = ScreenAudio()
    private let stats = LatencyStats()
    private var task: Task<Void, Never>?
    private var sendRaw: ((Data) -> Void)?
    private var timer: Timer?
    private var ticks = 0
    private let feedLock = NSLock()
    private var buf: [UInt8] = []
    private var lastRx = 0.0
    private var target = 0

    static var deviceName: String { UIDevice.current.userInterfaceIdiom == .phone ? "아이폰" : "아이패드" }
    static let kind = UIDevice.current.userInterfaceIdiom == .phone ? "iPhone" : "iPad"

    static let model: String = {
        var u = utsname()
        uname(&u)
        let s = withUnsafeBytes(of: &u.machine) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
        return s.isEmpty ? "unknown" : s
    }()

    static let laptopTrimKey = "speakerLaptopTrim"

    private init() {
        let d = UserDefaults.standard
        if d.object(forKey: Self.laptopTrimKey) == nil {
            d.set(-25, forKey: Self.laptopTrimKey)
            if ScreenAudio.trimMs == -35 { ScreenAudio.trimMs = 0 }
        }
        audio.forceInstant = true
        if let old = d.object(forKey: "speakerDeviceTrim") as? Int {
            let k = Self.trimKey(Self.currentPort)
            if d.object(forKey: k) == nil { d.set(old, forKey: k) }
            d.removeObject(forKey: "speakerDeviceTrim")
        }
        loadTrim()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.trimsDirty = true
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Self.readRoute { out in
                self?.useRoute(out)
                self?.checkOutput(out)
            }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.checkOutput()
            self.wake("앱을 엶")
            self.lastVol = -1
            self.reportVolume(AVAudioSession.sharedInstance().outputVolume)
        }
        audio.toPadUs = { [weak self] laptopUs in
            guard let self, let off = self.stats.offset() else { return nil }
            return laptopUs - off
        }
        audio.onCutEnded = { [weak self] in self?.recheck() }
        DispatchQueue.main.async {
            self.checkOutput()
            if self.on { self.start() }
        }
    }

    func set(_ v: Bool) {
        if v && sending { cutThenListen(); return }
        on = v
        UserDefaults.standard.set(v, forKey: "speakerOn")
        if v { start() } else { stop() }
    }


    private var sendTarget = ""
    private var listOpen = false
    private var asked = false
    private var refusal = "", outAtOpen = ""
    private var leaving: Task<Void, Never>?

    func clearSendNote() { sendNote = "" }

    private func checkOutput() { checkOutput(AVAudioSession.sharedInstance().currentRoute.outputs.first) }

    private func checkOutput(_ out: AVAudioSessionPortDescription?) {
        let check = UserDefaults.standard.string(forKey: "checkOutput")
        let type = check == nil ? out?.portType : .airPlay
        let port = (check ?? out?.portName ?? "").replacingOccurrences(of: "\u{A0}", with: " ")
        let own = port.isEmpty || port == "\u{0}" || type == .builtInSpeaker || type == .builtInReceiver
        let name = own ? Self.kind : port
        let there = !own && (type == .airPlay && (port == LanClient.shared.laptopName || port == sendTarget)
                             || type == .bluetoothA2DP && port == sendTarget)
        guard name != outName || there != sending else { return }
        event("AirPlay: 「\(name)」\(there ? " = 노트북" : "")")
        let turned = there != sending
        withAnimation(UI.move) {
            outName = name
            sending = there
            if there { sendNote = "" }
            if there && on { set(false); event("스피커로 쓰기: 소리가 노트북으로 나가기 시작해 끔") }
        }
        guard turned else { return }
        watchVolume(there && type == .bluetoothA2DP)
        if !there { leaveSoon() }
    }

    func listOpened() {
        listOpen = true
        leaving?.cancel()
        refusal = ""
        outAtOpen = outName
        withAnimation(UI.move) { sendNote = "" }
        Task { @MainActor [weak self] in
            guard let data = try? await LanClient.shared.fetch("SEND 1 \(Self.kind) \(Self.model) list"), let self else { return }
            let text = String(decoding: data, as: UTF8.self)
            if text.hasPrefix("1 ") {
                self.asked = true
                if let a = text.firstIndex(of: "「"), let b = text.firstIndex(of: "」"), a < b { self.sendTarget = String(text[text.index(after: a)..<b]) }
                self.checkOutput()
                if !self.listOpen && !self.sending { self.leaveSoon() }
            } else if text.hasPrefix("0 ") {
                self.refusal = String(text.dropFirst(2))
                if !self.listOpen { self.sayRefusal() }
            }
        }
    }

    func listClosed() {
        event("AirPlay: 목록 닫힘")
        listOpen = false
        if !sending { leaveSoon() }
        sayRefusal()
    }

    private func sayRefusal() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, !self.listOpen, !self.sending, !self.refusal.isEmpty, self.outName == self.outAtOpen else { return }
            withAnimation(UI.move) { self.sendNote = self.refusal }
        }
    }

    private func leaveSoon() {
        leaving?.cancel()
        leaving = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled, let self, self.asked, !self.sending, !self.listOpen else { return }
            self.asked = false
            _ = try? await LanClient.shared.fetch("SEND 0 \(Self.kind) \(Self.model) left")
        }
    }

    private func cutThenListen() {
        guard !cutting else { return }
        cutting = true
        sendNote = ""
        event("스피커로 쓰기: 노트북으로 나가는 중이라 끊고 켬")
        Task { @MainActor [weak self] in
            let told = (try? await LanClient.shared.fetch("SEND 0 \(Self.kind) \(Self.model) air")) != nil
            for _ in 0..<40 {
                guard told, let self, self.sending else { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
                self.checkOutput()
            }
            guard let self else { return }
            withAnimation(UI.move) {
                self.cutting = false
                if self.sending { self.sendNote = "AirPlay에서 \(Self.kind == "iPad" ? "iPad를" : "iPhone을") 선택한 뒤 켜 주세요" } else { self.set(true) }
            }
        }
    }

    private var volObs: NSKeyValueObservation?
    private var lastVol: Float = -1

    private func watchVolume(_ on: Bool) {
        volObs?.invalidate(); volObs = nil; lastVol = -1
        guard on else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.volObs != nil, AVAudioSession.sharedInstance().outputVolume < 0.999 else { return }
            SystemVolume.shared.set(1)
            event("노트북으로 소리 보내기: 이 기기 볼륨 100%로(노트북 음악과 같은 크기)")
        }
        volObs = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.initial, .new]) { [weak self] s, _ in
            let v = s.outputVolume
            DispatchQueue.main.async { self?.reportVolume(v) }
        }
    }
    private func reportVolume(_ v: Float) {
        guard volObs != nil, abs(v - lastVol) > 0.001 else { return }
        lastVol = v
        Task { _ = try? await LanClient.shared.fetch("SENDVOL \(String(format: "%.3f", v))") }
    }

    func laptopWantsOn() {
        guard !on else { wake("노트북에서 소리가 남"); return }
        if sending || cutting { event("스피커로 쓰기: 노트북이 켜라 했지만 노트북으로 보내기 중이라 둠"); return }
        set(true)
        event("스피커로 쓰기: 노트북이 켬(시리·볼륨 믹서)")
    }

    func laptopEndedSend() {
        guard sending else { return }
        event("노트북으로 소리 보내기: 노트북이 끝냄")
        checkOutput()
    }


    private func start() {
        guard task == nil else { return }
        dozing = false
        goneAt = 0
        aloneSince = nil
        status = "노트북에 연결하는 중이에요"
        detail = ""
        event("스피커로 쓰기 켬")
        let music = LaptopMusic.shared
        audio.setMix(!(music.nowIsRecent && music.now?.state == "playing"))
        music.nowPlaying(true)
        task = Task { [weak self] in
            var wait: UInt64 = 1
            while !Task.isCancelled {
                guard let self else { return }
                self.feedLock.lock(); self.buf.removeAll(); self.feedLock.unlock()
                self.stats.reset()
                do {
                    let name = UIDevice.current.userInterfaceIdiom == .phone ? "iPhone" : "iPad"
                    try await LanClient.shared.stream("LISTEN 1 \(name) \(Self.model)", noDelay: true, onOpen: { send in
                        DispatchQueue.main.async { self.opened(send) }
                    }) { self.feed($0) }
                    await self.show("노트북에 다시 연결하는 중이에요", "")
                    wait = 1
                } catch is CancellationError {
                    return
                } catch {
                    log("스피커로 쓰기: 노트북 연결 실패, 다시 시도: \(error.localizedDescription)")
                    await self.show("노트북에 다시 연결하는 중이에요", "")
                }
                await MainActor.run { self.closed() }
                if Task.isCancelled { return }
                if await MainActor.run(body: { self.dozeAlone() }) { return }
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
                wait = min(wait * 2, 8)
            }
        }
    }

    private func recheck() {
        guard linked else { return }
        let since = CACurrentMediaTime()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.on, self.linked, let old = self.task else { return }
            self.feedLock.lock()
            let last = self.lastRx
            self.feedLock.unlock()
            guard last < since else { return }
            event("스피커로 쓰기: 소리 끊김 뒤 노트북에서 오는 게 없어 다시 연결")
            old.cancel()
            Task { @MainActor in
                await old.value
                guard self.on, self.task == old else { return }
                self.closed()
                self.task = nil
                self.start()
            }
        }
    }


    private var dozing = false

    private func doze() {
        guard on, linked, !dozing, !sending, !cutting, let old = task,
              !UIApplication.shared.isProtectedDataAvailable, UIApplication.shared.applicationState != .active,
              Link.shared?.bleReady == true, !audio.hearingNow else { return }
        event("스피커로 쓰기: 오래 조용해서 푹 쉼")
        sendLine("Z 1")
        dozing = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            old.cancel()
            await old.value
            guard self.dozing, self.task == old else { return }
            self.closed()
            self.task = nil
            self.audio.stop()
        }
    }

    private var goneAt: CFTimeInterval = 0
    private var aloneSince: Date?

    private func dozeAlone() -> Bool {
        let now = CACurrentMediaTime()
        if goneAt == 0 { goneAt = now }
        guard on, !sending, !cutting, now - goneAt > 60,
              !UIApplication.shared.isProtectedDataAvailable, UIApplication.shared.applicationState != .active,
              Link.shared?.bleReady != true else { return false }
        event("스피커로 쓰기: 노트북이 1분 넘게 없어 푹 쉼")
        aloneSince = Date()
        dozing = true
        task = nil
        audio.stop()
        return true
    }

    func wake(_ why: String) {
        guard dozing, on else { return }
        dozing = false
        let alone = aloneSince.map { ", 노트북 없이 \(Int(-$0.timeIntervalSinceNow / 60))분 쉼" } ?? ""
        event("스피커로 쓰기: 깨어남(\(why)\(alone))")
        guard let old = task else { start(); return }
        old.cancel()
        Task { @MainActor in
            await old.value
            guard self.on, self.task == old else { return }
            self.closed()
            self.task = nil
            self.start()
        }
    }

    func laptopWantsOff() {
        guard on else { return }
        event("스피커로 쓰기: 볼륨 믹서에서 끔(푹 쉬던 중)")
        set(false)
    }

    private func stop() {
        if !linked { Link.shared?.send(type: Link.typeDiag, text: "speaker 0 \(Self.model)") }
        dozing = false
        task?.cancel()
        task = nil
        closed()
        audio.stop()
        LaptopMusic.shared.nowPlaying(false)
        audio.setMix(true)
        status = "꺼짐"
        detail = ""
        event("스피커로 쓰기 끔")
    }

    func musicPlaying(_ playing: Bool) {
        guard task != nil else { return }
        audio.setMix(!playing)
    }

    @MainActor private func show(_ s: String, _ d: String) { status = s; detail = d }

    private func opened(_ send: @escaping (Data) -> Void) {
        sendRaw = send
        linked = true
        goneAt = 0
        restored = false
        sent = [:]
        trimsDirty = true
        status = "연결됨 · 소리 기다리는 중"
        sendLine("M 3")
        SystemVolume.shared.prepare()
        mixObs = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.initial, .new]) { [weak self] s, _ in
            let v = s.outputVolume
            DispatchQueue.main.async { self?.sendVolumeLine(v) }
        }
        timer?.invalidate()
        ticks = 0
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = 0.2
        tick()
    }

    private func closed() {
        timer?.invalidate()
        timer = nil
        sendRaw = nil
        mixObs?.invalidate(); mixObs = nil
        linked = false
        playing = false
        setMuted(false)
    }

    private func restore(_ kv: [(String, Int)]) {
        let d = UserDefaults.standard
        if let g = kv.first(where: { $0.0 == Self.stanmoreKey })?.1 {
            d.set(g, forKey: Self.stanmoreKey)
            applyGain()
            if restored && kv.count == 1 { return }
        }
        for (k, v) in kv where Self.synced(k) { d.set(v, forKey: k); sent[k] = v }
        trimPort = "\u{0}"
        loadTrim()
        audio.forgetLatency()
        restored = true
        if !kv.isEmpty { event("스피커로 쓰기: 노트북에 적어 둔 맞추기 \(kv.count)개 불러옴") }
    }

    private var trimsDirty = true
    private func syncUp() {
        guard restored else { return }
        trimsDirty = false
        for (k, v) in UserDefaults.standard.dictionaryRepresentation() where Self.synced(k) {
            guard let n = v as? Int, sent[k] != n else { continue }
            sendLine("K \(k)\t\(n)")
            sent[k] = n
        }
    }

    private func sendLine(_ l: String) { sendRaw?(Data((l + "\n").utf8)) }

    private func setMuted(_ m: Bool) {
        muted = m
        audio.setMuted(m)
    }

    private var mixObs: NSKeyValueObservation?
    private var mixCheck: DispatchWorkItem?
    private func sendVolumeLine(_ v: Float) { sendLine("U \(Int((v * 100).rounded()))") }

    private func setVolume(_ pct: Int) {
        SystemVolume.shared.set(Double(pct) / 100)
        mixCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.sendVolumeLine(AVAudioSession.sharedInstance().outputVolume)
            SystemVolume.shared.report()
        }
        mixCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func tick() {
        Self.readRoute { [weak self] in self?.useRoute($0) }
        sendLine("Q \(ScreenReceiver.nowUs())")
        let heard = audio.heardDelayMs, need = audio.needMs
        let trim = UserDefaults.standard.integer(forKey: Self.laptopTrimKey)
        if heard > 0 && need > 0 { sendLine("Y \(heard) \(trim) \(need)") }
        ticks += 1
        if trimsDirty || ticks % 30 == 0 { syncUp() }
        let off = target > 0 && abs(heard - target) > 25
        if off != syncing { syncing = off }
        let hearing = audio.hearingNow
        if hearing != playing {
            playing = hearing
            if hearing { LaptopMusic.shared.soundBack() }
        }
        guard ticks % 5 == 0 else { return }
        if let i = audio.info() {
            let line = "\(i.output)(맞추기 \(deviceTrim)) · 들리기까지 \(Int(i.delay))ms(맞춤 \(target)ms, 이 기기 최소 \(need)ms) · 출력 \(Int(i.latency))ms\(Int(i.rawLatency) != Int(i.latency) ? "(iOS \(Int(i.rawLatency)))" : "") · 끼움 \(i.fills) 버림 \(i.drops) · 도착 최대 \(Int(i.ageMax))ms 간격 \(Int(i.gapMax))ms 바닥 \(Int(i.dry))ms" + (stats.clockNote().map { " · " + $0 } ?? "")
            let s = i.hearing ? "소리 내는 중" : "연결됨 · 조용함"
            if s != status { status = s }
            if line != detail { detail = line }
            sendLine("S \(line)")
        }
    }

    private func feed(_ d: Data) {
        feedLock.lock(); defer { feedLock.unlock() }
        lastRx = CACurrentMediaTime()
        buf.append(contentsOf: d)
        var off = 0
        while buf.count - off >= 5 {
            let len = Int(buf[off + 1]) << 24 | Int(buf[off + 2]) << 16 | Int(buf[off + 3]) << 8 | Int(buf[off + 4])
            guard buf.count - off - 5 >= len else { break }
            let body = buf[(off + 5)..<(off + 5 + len)]
            switch buf[off] {
            case 3:
                if len >= 16 { stats.pong(padSent: be64(body, 0), laptop: be64(body, 8), now: ScreenReceiver.nowUs()) }
            case 6: audio.push(body)
            case 8: audio.pushOpus(body)
            case 10:
                if let ms = Int(String(decoding: body, as: UTF8.self)) { audio.syncFloorMs = ms; target = ms }
            case 11:
                let kv: [(String, Int)] = String(decoding: body, as: UTF8.self).split(separator: "\n").compactMap { line in
                    let p = line.split(separator: "\t")
                    guard p.count == 2, let v = Int(p[1]) else { return nil }
                    return (String(p[0]), v)
                }
                DispatchQueue.main.async { self.restore(kv) }
            case 13:
                if let pct = Int(String(decoding: body, as: UTF8.self)) { DispatchQueue.main.async { self.setVolume(max(0, min(pct, 100))) } }
            case 14:
                let m = String(decoding: body, as: UTF8.self) == "1"
                DispatchQueue.main.async { self.setMuted(m) }
            case 15:
                DispatchQueue.main.async {
                    guard self.on else { return }
                    event("스피커로 쓰기: 볼륨 믹서에서 끔")
                    self.set(false)
                }
            case 16:
                DispatchQueue.main.async { self.doze() }
            default: break
            }
            off += 5 + len
        }
        if off > 0 { buf.removeFirst(off) }
    }

    private func be64(_ b: ArraySlice<UInt8>, _ at: Int) -> Int64 {
        var v: Int64 = 0
        for k in 0..<8 { v = v << 8 | Int64(b[b.startIndex + at + k]) }
        return v
    }
}

struct RoutePicker: UIViewRepresentable {
    var tint: UIColor? = nil
    var active: UIColor? = nil
    var onList: ((Bool) -> Void)? = nil

    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        if let tint { v.tintColor = tint }
        v.activeTintColor = active ?? .tintColor
        v.prioritizesVideoDevices = false
        v.delegate = context.coordinator
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
    func makeCoordinator() -> Watcher { Watcher(onList) }

    final class Watcher: NSObject, AVRoutePickerViewDelegate {
        private let onList: ((Bool) -> Void)?
        init(_ onList: ((Bool) -> Void)?) { self.onList = onList }
        func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) { onList?(true) }
        func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) { onList?(false) }
    }
}

struct SoundCard: View {
    @ObservedObject var speaker = Speaker.shared
    @AppStorage(Speaker.laptopTrimKey) private var laptopTrim = -25
    @State private var showAdjust = false

    private struct Look { let symbol: String; let color: Color; let title: String; let detail: String; let spinner: Bool }

    private var output: String {
        let p = speaker.trimPort
        return p.isEmpty || p == "\u{0}" ? "이 기기" : p
    }

    private var look: Look {
        if !speaker.linked {
            return Look(symbol: "antenna.radiowaves.left.and.right", color: .gray, title: speaker.status,
                        detail: "노트북과 같은 Wi-Fi에 있어야 해요", spinner: true)
        }
        if speaker.muted {
            return Look(symbol: "speaker.slash.fill", color: .orange, title: "음소거됨",
                        detail: "볼륨 믹서에서 해제할 수 있어요", spinner: false)
        }
        if !speaker.playing {
            return Look(symbol: "speaker.slash.fill", color: .gray, title: "노트북에서 재생 중인 소리가 없어요",
                        detail: "", spinner: false)
        }
        if speaker.syncing {
            return Look(symbol: "clock.arrow.2.circlepath", color: .orange, title: "소리를 동기화하는 중이에요",
                        detail: "", spinner: true)
        }
        return Look(symbol: "checkmark.circle.fill", color: .green, title: "\(output)에서 재생 중",
                    detail: "", spinner: false)
    }

    private func trimRow(_ title: String, _ hint: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        Stepper(value: value, in: range, step: 5) {
            AdaptiveStack(spacing: 8) {
                VStack(alignment: .leading, spacing: UI.line) {
                    Text(title).font(.body)
                    Text(hint).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text("\(value.wrappedValue > 0 ? "+" : "")\(value.wrappedValue)ms")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue("\(value.wrappedValue) 밀리초")
        .accessibilityHint(hint)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: "소리").cardRow()
            HStack(spacing: UI.gap) {
                RowIcon(symbol: "laptopcomputer", busy: speaker.cutting)
                Text("스피커로 사용").font(.body).accessibilityHidden(true)
                Spacer(minLength: 8)
                RowSwitch(title: "스피커로 사용", isOn: Binding(get: { speaker.on || speaker.cutting }, set: { v in
                    withAnimation(UI.move) { speaker.clearSendNote(); speaker.set(v) }
                }))
                .disabled(speaker.cutting)
            }
            .cardRow(afterTitle: true)
            if speaker.on {
                CardDivider()
                listenRow
            }
            CardDivider()
            ChoiceRow(symbol: "airplayaudio", title: "AirPlay", value: speaker.outName)
                .overlay(RoutePicker(tint: .clear, active: .clear, onList: { $0 ? speaker.listOpened() : speaker.listClosed() })
                    .accessibilityLabel("AirPlay").accessibilityValue(speaker.outName))
            if !speaker.sendNote.isEmpty {
                Text(speaker.sendNote).font(.subheadline).foregroundStyle(.secondary).cardRow(afterTitle: true)
            }
            CardDivider()
            NavigationLink { MixerView() } label: { NavRow(symbol: "slider.horizontal.3", title: "볼륨 믹서") }
                .buttonStyle(.plain)
                .accessibilityHint("노트북·기기·앱 볼륨을 한 화면에서 바꿔요")
        }
        .homeCard()
    }

    private var listenRow: some View {
        let l = look
        return HStack(spacing: UI.gap) {
            RowIcon(symbol: l.symbol, color: l.color, busy: l.spinner)
            VStack(alignment: .leading, spacing: UI.line) {
                Text(l.title).font(.body)
                if !l.detail.isEmpty { Text(l.detail).font(.subheadline).foregroundStyle(.secondary) }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            InfoButton(name: "오디오 동기화") { showAdjust = true }
        }
        .cardRow()
        .sheet(isPresented: $showAdjust) { adjustSheet }
    }

    @ViewBuilder private var adjustSheet: some View {
        let sheet = NavStack {
            ScrollView {
                VStack(alignment: .leading, spacing: UI.edge) {
                    Text("다른 기기와 소리가 어긋나면 들으면서 5ms씩 조절해 보세요.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    trimRow("\(output) 지연 조절", "늦게 들리면 +, 빨리 들리면 −", $speaker.deviceTrim, -300...300)
                    Divider()
                    trimRow("노트북 지연 조절", "늦게 들리면 −, 빨리 들리면 +", $laptopTrim, -100...100)
                    if !speaker.detail.isEmpty {
                        Text(speaker.detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(UI.edge)
            }
            .navigationTitle("오디오 동기화")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("완료") { showAdjust = false } }
            }
        }
        if #available(iOS 16.0, *) { sheet.presentationDetents([.medium, .large]) } else { sheet }
    }
}
