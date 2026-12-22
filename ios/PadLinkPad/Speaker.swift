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
    @Published private(set) var heardMs = 0
    @Published private(set) var targetMs = 0
    @Published private(set) var muted = false
    @Published private(set) var sending = false
    @Published private(set) var sendNote = ""
    @Published private(set) var sendBusy = false
    @Published private(set) var sendWant = false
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

    private func loadTrim() {
        let p = Self.currentPort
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
    private var target = 0

    static var deviceName: String { UIDevice.current.userInterfaceIdiom == .phone ? "아이폰" : "아이패드" }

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
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.loadTrim()
        }
        audio.toPadUs = { [weak self] laptopUs in
            guard let self, let off = self.stats.offset() else { return nil }
            return laptopUs - off
        }
        if on { DispatchQueue.main.async { self.start() } }
    }

    func set(_ v: Bool) {
        if v && sending { setSending(false) }
        on = v
        UserDefaults.standard.set(v, forKey: "speakerOn")
        if v { start() } else { stop() }
    }

    func setSending(_ v: Bool) {
        guard !sendBusy else { return }
        sendBusy = true
        sendWant = v
        Task { [weak self] in
            defer { Task { @MainActor in self?.sendBusy = false } }
            let name = UIDevice.current.userInterfaceIdiom == .phone ? "iPhone" : "iPad"
            do {
                let data = try await LanClient.shared.fetch("SEND \(v ? 1 : 0) \(name) \(Self.model)")
                let text = String(decoding: data, as: UTF8.self)
                let ok = text.hasPrefix("1 ")
                let note = text.count > 2 && (text.hasPrefix("1 ") || text.hasPrefix("0 ")) ? String(text.dropFirst(2)) : text
                await MainActor.run {
                    if v && ok, self?.on == true { self?.set(false) }
                    self?.sendNote = note; self?.sending = v && ok; self?.watchVolume(v && ok)
                }
            } catch {
                await MainActor.run { self?.sendNote = "노트북에 닿지 않아요" }
            }
        }
    }

    private var volObs: NSKeyValueObservation?
    private var lastVol: Float = -1
    private var routeObs: NSObjectProtocol?
    private func fullVolumeOnLaptop(_ on: Bool) {
        if let o = routeObs { NotificationCenter.default.removeObserver(o); routeObs = nil }
        guard on else { return }
        let apply: () -> Void = { [weak self] in
            guard let self, self.sending,
                  AVAudioSession.sharedInstance().currentRoute.outputs.contains(where: { $0.portType == .bluetoothA2DP }),
                  AVAudioSession.sharedInstance().outputVolume < 0.999 else { return }
            SystemVolume.shared.set(1)
            event("노트북으로 소리 보내기: 이 기기 볼륨 100%로(노트북 음악과 같은 크기)")
        }
        apply()
        routeObs = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { apply() }
        }
    }

    func laptopWantsOn() {
        guard !on else { return }
        if sending || sendBusy { event("스피커로 쓰기: 노트북이 켜라 했지만 노트북으로 보내기 중이라 둠"); return }
        set(true)
        event("스피커로 쓰기: 노트북이 켬(시리·볼륨 믹서)")
    }

    func laptopEndedSend() {
        guard sending, !sendBusy else { return }
        sending = false
        watchVolume(false)
        sendNote = "노트북이 보내기를 끝냈어요"
        event("노트북으로 소리 보내기: 노트북이 끝냄 → 토글 끔")
    }

    private var activeObs: NSObjectProtocol?

    private func watchVolume(_ on: Bool) {
        volObs?.invalidate(); volObs = nil; lastVol = -1
        if let o = activeObs { NotificationCenter.default.removeObserver(o); activeObs = nil }
        fullVolumeOnLaptop(on)
        guard on else { return }
        activeObs = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.lastVol = -1
            self.reportVolume(AVAudioSession.sharedInstance().outputVolume)
        }
        volObs = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.initial, .new]) { [weak self] s, _ in
            let v = s.outputVolume
            DispatchQueue.main.async { self?.reportVolume(v) }
        }
    }
    private func reportVolume(_ v: Float) {
        guard sending, volObs != nil, abs(v - lastVol) > 0.001 else { return }
        lastVol = v
        Task { [weak self] in
            guard let data = try? await LanClient.shared.fetch("SENDVOL \(String(format: "%.3f", v))"),
                  String(decoding: data, as: UTF8.self) == "0" else { return }
            await MainActor.run {
                guard let self, self.sending, !self.sendBusy else { return }
                self.sending = false
                self.watchVolume(false)
                self.sendNote = "노트북이 보내기를 끝냈어요"
            }
        }
    }

    private func start() {
        guard task == nil else { return }
        status = "노트북에 연결하는 중이에요"
        detail = ""
        event("스피커로 쓰기 켬")
        audio.setMix(LaptopMusic.shared.now?.state != "playing")
        LaptopMusic.shared.nowPlaying(true)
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
                    await self.show("노트북이 소리 보내기를 끝냈어요", "")
                    wait = 1
                } catch is CancellationError {
                    return
                } catch {
                    await self.show("노트북에 닿지 않아 다시 시도해요", error.localizedDescription)
                }
                await MainActor.run { self.closed() }
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
                wait = min(wait * 2, 8)
            }
        }
    }

    private func stop() {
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
        restored = false
        sent = [:]
        status = "연결됨 · 소리 기다리는 중"
        sendLine("M 2")
        SystemVolume.shared.prepare()
        mixObs = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.initial, .new]) { [weak self] s, _ in
            let v = s.outputVolume
            DispatchQueue.main.async { self?.sendVolumeLine(v) }
        }
        timer?.invalidate()
        ticks = 0
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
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

    private func syncUp() {
        guard restored else { return }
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
        loadTrim()
        sendLine("Q \(ScreenReceiver.nowUs())")
        let heard = audio.heardDelayMs, need = audio.needMs
        let trim = UserDefaults.standard.integer(forKey: Self.laptopTrimKey)
        if heard > 0 && need > 0 { sendLine("Y \(heard) \(trim) \(need)") }
        syncUp()
        heardMs = heard
        targetMs = target
        playing = audio.hearingNow
        ticks += 1
        guard ticks % 5 == 0 else { return }
        if let i = audio.info() {
            let line = "\(i.output)(맞추기 \(deviceTrim)) · 들리기까지 \(Int(i.delay))ms(맞춤 \(target)ms, 이 기기 최소 \(need)ms) · 출력 \(Int(i.latency))ms\(Int(i.rawLatency) != Int(i.latency) ? "(iOS \(Int(i.rawLatency)))" : "") · 끼움 \(i.fills) 버림 \(i.drops) · 도착 최대 \(Int(i.ageMax))ms 간격 \(Int(i.gapMax))ms 바닥 \(Int(i.dry))ms" + (stats.clockNote().map { " · " + $0 } ?? "")
            status = i.hearing ? "소리 내는 중" : "연결됨 · 조용함"
            detail = line
            sendLine("S \(line)")
        }
    }

    private func feed(_ d: Data) {
        feedLock.lock(); defer { feedLock.unlock() }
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

    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        if let tint { v.tintColor = tint }
        v.activeTintColor = active ?? .tintColor
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct SoundCard: View {
    enum Mode: Hashable { case off, listen, send }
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
                        detail: "노트북 PadLink와 같은 Wi-Fi에 있어야 해요", spinner: true)
        }
        if speaker.muted {
            return Look(symbol: "speaker.slash.fill", color: .orange, title: "음소거했어요",
                        detail: "볼륨 믹서에서 풀 수 있어요", spinner: false)
        }
        if !speaker.playing {
            return Look(symbol: "speaker.slash.fill", color: .gray, title: "노트북 소리를 기다리는 중",
                        detail: "노트북에서 음악을 틀면 \(output)에서도 함께 나요", spinner: false)
        }
        if speaker.targetMs > 0 && abs(speaker.heardMs - speaker.targetMs) > 25 {
            return Look(symbol: "clock.arrow.2.circlepath", color: .orange, title: "맞추는 중",
                        detail: "\(speaker.heardMs) → \(speaker.targetMs)ms · 맞춰진 뒤에 들어 보세요", spinner: true)
        }
        return Look(symbol: "checkmark.circle.fill", color: .green, title: "맞춰짐 · \(output)에서 나는 중",
                    detail: "노트북·다른 기기와 같은 때 나요(들리기까지 \(speaker.heardMs)ms)", spinner: false)
    }

    private func trimRow(_ title: String, _ hint: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        Stepper(value: value, in: range, step: 5) {
            AdaptiveStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline)
                    Text(hint).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text("\(value.wrappedValue > 0 ? "+" : "")\(value.wrappedValue)ms")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue("\(value.wrappedValue) 밀리초")
        .accessibilityHint(hint)
    }

    private var mode: Mode {
        if speaker.sendBusy { return speaker.sendWant ? .send : speaker.on ? .listen : .off }
        return speaker.sending ? .send : speaker.on ? .listen : .off
    }

    private func choose(_ m: Mode) {
        switch m {
        case .off:
            if speaker.on { speaker.set(false) }
            if speaker.sending { speaker.setSending(false) }
        case .listen: speaker.set(true)
        case .send: speaker.setSending(true)
        }
    }

    private var subtitle: String {
        if speaker.sendBusy { return speaker.sendWant ? "노트북이 받을 준비를 하는 중이에요" : "보내기를 끄는 중이에요" }
        switch mode {
        case .off: return "노트북 소리를 여기서 듣거나, 여기서 튼 소리를 노트북으로 보내요"
        case .listen: return "노트북 소리를 이 \(Speaker.deviceName == "아이폰" ? "아이폰(연결된 블루투스 스피커)" : "아이패드")에서 같은 때 함께 내요"
        case .send: return "여기서 튼 소리를 노트북·다른 기기에서 같은 때 내요. 이 기기는 조용해져요"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Group {
                    if speaker.sendBusy { ProgressView() }
                    else { Image(systemName: mode == .send ? "airplayaudio" : "hifispeaker.fill").font(.title3).foregroundStyle(.tint) }
                }
                .frame(minWidth: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("소리").font(.headline)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker("소리", selection: Binding(get: { mode }, set: { choose($0) })) {
                Text("끔").tag(Mode.off).accessibilityLabel("끔")
                Text("듣기").tag(Mode.listen).accessibilityLabel("노트북 소리를 여기서 듣기")
                Text("보내기").tag(Mode.send).accessibilityLabel("여기 소리를 노트북으로 보내기")
            }
            .pickerStyle(.segmented)
            .disabled(speaker.sendBusy)
            if mode == .listen && speaker.on { listenPart }
            if mode == .send || !speaker.sendNote.isEmpty && !speaker.on { sendPart }
            Divider()
            mixerRow
        }
        .homeCard()
    }

    private var listenPart: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            let l = look
            HStack(spacing: 12) {
                Group {
                    if l.spinner { ProgressView() } else { Image(systemName: l.symbol).foregroundStyle(l.color) }
                }
                .font(.title3).frame(minWidth: 28)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.title).font(.subheadline.weight(.semibold))
                    Text(l.detail).font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                Button { showAdjust = true } label: {
                    Image(systemName: "info.circle").font(.title3).frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel("기기 조정")
            }
        }
        .sheet(isPresented: $showAdjust) { adjustSheet }
    }

    @ViewBuilder private var adjustSheet: some View {
        let sheet = NavStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("소리가 노트북·다른 기기와 안 맞으면 여기서 직접 맞출 수 있어요. 들어 보면서 5ms씩 옮겨 보세요.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    trimRow("\(output) 맞추기", "늦게 들리면 +, 이르면 −", $speaker.deviceTrim, -300...300)
                    Divider()
                    trimRow("노트북 스피커 맞추기", "노트북이 늦게 들리면 −, 이르면 +", $laptopTrim, -100...100)
                    if !speaker.detail.isEmpty {
                        Text(speaker.detail).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(20)
            }
            .navigationTitle("기기 조정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("완료") { showAdjust = false } }
            }
        }
        if #available(iOS 16.0, *) { sheet.presentationDetents([.medium, .large]) } else { sheet }
    }

    private var sendPart: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            if !speaker.sendNote.isEmpty {
                Text(speaker.sendNote).font(.caption).foregroundStyle(.secondary)
            }
            if speaker.sending {
                Text("여기서 노트북을 고르세요").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                RoutePicker().frame(height: 44)
            }
        }
    }

    private var mixerRow: some View {
        NavigationLink { MixerView() } label: {
            HStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3").font(.title3).foregroundStyle(.tint).frame(minWidth: 28).accessibilityHidden(true)
                Text("볼륨 믹서").font(.subheadline)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("노트북·기기·앱 소리 크기를 한 화면에서 바꿔요")
    }
}
