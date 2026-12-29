import AVFoundation

final class ScreenAudio {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let speed = AVAudioUnitVarispeed()
    private var format: AVAudioFormat?
    private let lock = NSLock()
    private var queued = 0.0
    private var drops = 0, fills = 0
    private var ageMax: Int64 = 0, gapMax: Int64 = 0, drySum: Int64 = 0, emptyAt: Int64 = 0
    private var rate = 1.0
    private var ages: [Int64] = []
    private var lastAge50: Int64 = 0, lastAge95: Int64 = 0
    private var wantS: Int64 = 0
    private var floorUs: Int64 = 0
    var syncFloorMs: Int {
        get { lock.lock(); defer { lock.unlock() }; return Int(floorUs / 1000) }
        set { lock.lock(); floorUs = Int64(max(0, min(newValue, 3000))) * 1000; lock.unlock() }
    }
    var forceInstant = false
    private var hubSync = false
    private var speakerLike: Bool { forceInstant || hubSync }
    private var isInstant: Bool { speakerLike || Self.instant }
    func setHubSync(_ ms: Int) {
        q.async {
            let on = ms > 0
            self.lock.lock()
            if on { self.floorUs = Int64(min(ms, 3000)) * 1000 }
            if on != self.hubSync { self.hubSync = on; self.wantS = 0; self.errMin = .max; self.errN = 0; self.dropLeft = 0 }
            self.lock.unlock()
        }
    }
    var deviceTrimMs = 0
    var deviceGain: Float = 1
    var mixWithOthers = true
    private var needUs: Int64 = 0
    private var errMin: Int64 = .max, errN = 0, dropLeft: Int64 = 0
    var needMs: Int { lock.lock(); defer { lock.unlock() }; return Int(needUs / 1000) }
    private var actual: Int64?
    private var lastAt: Int64 = 0
    private var lastLoudAt: Int64 = 0
    private let quietUs: Int64 = 1_500_000
    var toPadUs: ((Int64) -> Int64?)?
    var videoNeedUs: (() -> Int64)?
    private let videoLagUs: Int64 = 24_000

    static var instant: Bool = UserDefaults.standard.bool(forKey: "screenAudioInstant") {
        didSet { UserDefaults.standard.set(instant, forKey: "screenAudioInstant") }
    }

    static var trimMs: Int = UserDefaults.standard.integer(forKey: "screenSyncTrim") {
        didSet { UserDefaults.standard.set(trimMs, forKey: "screenSyncTrim") }
    }

    private var playRate = 0.0
    private var cutObs: NSObjectProtocol?
    var onCutEnded: (() -> Void)?

    init() {
        engine.attach(node)
        engine.attach(speed)
        cutObs = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            self?.interrupted(n)
        }
    }

    deinit { if let o = cutObs { NotificationCenter.default.removeObserver(o) } }

    private func interrupted(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        q.async {
            guard self.playRate > 0 else { return }
            event(type == .began ? "소리 끊김 시작(전화·Siri·다른 앱)" : "소리 끊김 끝")
            if type == .ended { self.revive(3) }
        }
        if type == .ended { onCutEnded?() }
    }

    private func revive(_ tries: Int) {
        guard playRate > 0, format == nil || !engine.isRunning else { return }
        opusConv = nil
        lastSetup = CACurrentMediaTime()
        setup(playRate)
        if format == nil, tries > 1 { q.asyncAfter(deadline: .now() + 1) { [weak self] in self?.revive(tries - 1) } }
    }

    private let q = DispatchQueue(label: "padlink.screen-audio")

    func push(_ b: ArraySlice<UInt8>) { q.async { self.pushPCM(b) } }
    func pushOpus(_ b: ArraySlice<UInt8>) { q.async { self.pushOpusNow(b) } }
    func stop() {
        let done = DispatchSemaphore(value: 0)
        q.async {
            self.playRate = 0
            self.stopNow()
            done.signal()
        }
        guard done.wait(timeout: .now() + 1) == .timedOut else { return }
        lock.lock(); let at = step; lock.unlock()
        event("소리 줄 막힘: 멈추기를 1초 기다리다 넘어감, 하던 일 「\(at)」")
    }
    func setMuted(_ m: Bool) { q.async { self.muted = m; self.applyVolume() } }
    private var muted = false
    private var outVolume: Float = 1
    private func applyVolume() {
        let v: Float = muted || Self.hush ? 0 : 1
        guard v != outVolume else { return }
        outVolume = v
        engine.mainMixerNode.outputVolume = v
    }

    static var listening = false
    static var hush = false
    private static var sessionMix = true

    static func applySession() throws {
        let mix: AVAudioSession.CategoryOptions = sessionMix ? [.mixWithOthers] : []
        if listening {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default,
                                                            options: mix.union([.defaultToSpeaker, .allowBluetoothA2DP, .allowAirPlay]))
        } else {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: PipKeeper.sessionMode, options: mix)
        }
    }
    func setMix(_ mix: Bool) {
        q.async {
            guard self.mixWithOthers != mix else { return }
            self.mixWithOthers = mix
            Self.sessionMix = mix
            guard self.format != nil else { return }
            let t = CACurrentMediaTime()
            try? self.doing("섞기 바꾸기") { try Self.applySession() }
            event("소리 섞기 \(mix ? "켬" : "끔"): \(Int((CACurrentMediaTime() - t) * 1000))ms")
        }
    }

    var videoDelayUs: Int64? {
        lock.lock(); defer { lock.unlock() }
        let now = Int64(CACurrentMediaTime() * 1_000_000)
        guard !isInstant, let a = actual, now - lastAt < 500_000, now - lastLoudAt < quietUs else { return nil }
        return max(a - videoLagUs, 0)
    }

    var heardDelayMs: Int {
        lock.lock(); defer { lock.unlock() }
        return Int((actual ?? 0) / 1000)
    }

    private var resting = false
    private func setResting(_ r: Bool) {
        guard resting != r else { return }
        resting = r
        try? doing("출력 묶음 바꾸기") { try AVAudioSession.sharedInstance().setPreferredIOBufferDuration(r ? 0.04 : 0.005) }
        event("스피커로 쓰기: \(r ? "조용해서 쉼" : "다시 소리"), 출력 묶음 \(Int(AVAudioSession.sharedInstance().ioBufferDuration * 1000))ms")
    }

    private func pushPCM(_ b: ArraySlice<UInt8>) {
        let i = b.startIndex
        guard b.count > 13 else { return }
        var laptopUs: Int64 = 0
        for k in 0..<8 { laptopUs = laptopUs << 8 | Int64(b[i + k]) }
        let rate = Double(Int(b[i + 8]) << 24 | Int(b[i + 9]) << 16 | Int(b[i + 10]) << 8 | Int(b[i + 11]))
        guard rate > 0, b[i + 12] == 2, ready(rate) else { return }
        guard let format else { return }
        let frames = (b.count - 13) / 4
        setResting(frames == 0)
        guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return }
        buf.frameLength = AVAudioFrameCount(frames)
        let l = buf.floatChannelData![0], r = buf.floatChannelData![1]
        var p = i + 13
        for f in 0..<frames {
            l[f] = Float(Int16(bitPattern: UInt16(b[p]) | UInt16(b[p + 1]) << 8)) / 32768
            r[f] = Float(Int16(bitPattern: UInt16(b[p + 2]) | UInt16(b[p + 3]) << 8)) / 32768
            p += 4
        }
        codec = "PCM"
        enqueue(buf, laptopUs: laptopUs)
    }

    private static let opusFormat: AVAudioFormat? = {
        var d = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
                                            mFramesPerPacket: 480, mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        return AVAudioFormat(streamDescription: &d)
    }()
    static let opusSupported: Bool = {
        guard let o = opusFormat, let pcm = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2) else { return false }
        return AVAudioConverter(from: o, to: pcm) != nil
    }()
    private var opusConv: AVAudioConverter?

    private func pushOpusNow(_ b: ArraySlice<UInt8>) {
        let i = b.startIndex
        guard b.count > 8, let of = Self.opusFormat else { return }
        var laptopUs: Int64 = 0
        for k in 0..<8 { laptopUs = laptopUs << 8 | Int64(b[i + k]) }
        guard ready(48000), let format else { return }
        setResting(false)
        if opusConv == nil { opusConv = AVAudioConverter(from: of, to: format) }
        guard let conv = opusConv else { return }
        let n = b.count - 8
        let comp = AVAudioCompressedBuffer(format: of, packetCapacity: 1, maximumPacketSize: n)
        b[(i + 8)...].withUnsafeBytes { comp.data.copyMemory(from: $0.baseAddress!, byteCount: n) }
        comp.byteLength = UInt32(n)
        comp.packetCount = 1
        comp.packetDescriptions?[0] = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(n))
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960) else { return }
        var given = false
        var err: NSError?
        let st = conv.convert(to: out, error: &err) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return comp
        }
        guard st != .error, out.frameLength > 0 else { return }
        codec = "Opus"
        enqueue(out, laptopUs: laptopUs)
    }

    private var latPort = "", latSeen: [Int: Double] = [:], latBest = -1
    private var latRawMs = 0, latUsedMs = 0
    private func steadyLatencyUs(_ s: AVAudioSession, _ dur: Double) -> Int64 {
        let raw = Int((s.outputLatency + s.ioBufferDuration) * 1000)
        latRawMs = raw
        guard speakerLike else { latUsedMs = raw; return Int64(raw) * 1000 }
        let port = s.currentRoute.outputs.first?.portName ?? ""
        if port != latPort {
            latPort = port; latSeen = [:]; latBest = -1
            if let v = UserDefaults.standard.object(forKey: "speakerOutLat." + port) as? Int { latSeen[v] = 60 }
        }
        latSeen[raw, default: 0] += dur
        let best = latSeen.max { $0.value < $1.value }?.key ?? raw
        if best != latBest {
            latBest = best
            UserDefaults.standard.set(best, forKey: "speakerOutLat." + port)
        }
        latUsedMs = best
        return Int64(best) * 1000
    }

    func forgetLatency() { q.async { self.latPort = "" } }
    var hearingNow: Bool {
        lock.lock(); defer { lock.unlock() }
        return format != nil && Int64(CACurrentMediaTime() * 1_000_000) - lastLoudAt < quietUs
    }

    private func enqueue(_ buf: AVAudioPCMBuffer, laptopUs: Int64) {
        guard let format else { return }
        applyVolume()
        let sr = format.sampleRate
        let dur = Double(buf.frameLength) / sr
        let s = AVAudioSession.sharedInstance()
        let outUs = steadyLatencyUs(s, dur) + Int64(deviceTrimMs) * 1000
        var peak: Float = 0
        if let ch = buf.floatChannelData {
            for c in 0..<Int(format.channelCount) {
                for f in 0..<Int(buf.frameLength) { peak = max(peak, abs(ch[c][f])) }
            }
        }
        let g = deviceGain
        if g > 1.001, let ch = buf.floatChannelData {
            for c in 0..<Int(format.channelCount) {
                for f in 0..<Int(buf.frameLength) {
                    var x = ch[c][f] * g
                    let a = abs(x)
                    if a > 0.9 { x = (x < 0 ? -1 : 1) * (0.9 + 0.1 * tanh((a - 0.9) / 0.1)) }
                    ch[c][f] = x
                }
            }
        }
        lock.lock()
        let now = Int64(CACurrentMediaTime() * 1_000_000)
        if now - lastLoudAt < quietUs {
            if lastAt > 0 { gapMax = max(gapMax, now - lastAt) }
            if emptyAt > 0 { drySum += now - emptyAt }
        }
        emptyAt = 0
        lastAt = now
        if peak > 0.001 { lastLoudAt = now }
        var gap: Int64 = 0
        var newRate = 1.0
        if let padT = toPadUs?(laptopUs) {
            ageMax = max(ageMax, now - padT)
            ages.append(now - padT)
            if ages.count > 300 { ages.removeFirst() }
            let sorted = ages.sorted()
            let age95 = sorted[Int(Double(sorted.count - 1) * 0.95)]
            lastAge50 = sorted[sorted.count / 2]; lastAge95 = age95
            let instant = isInstant
            let margin: Int64 = speakerLike ? 100_000 : 30_000
            var want = instant ? age95 + outUs + margin : max((videoNeedUs?() ?? 0) + videoLagUs, age95 + outUs + 60_000)
            if instant {
                needUs = want
                want = max(want, floorUs)
                if speakerLike && floorUs > 0 { want = floorUs }
                wantS = speakerLike ? want : (want > wantS ? want : max(want, wantS - 50))
                want = wantS
            }
            let heard = now + Int64(queued / rate * 1_000_000) + outUs
            let a = heard - padT
            let err = a - want
            var dropNow = false
            if speakerLike {
                if dropLeft > 0 {
                    if queued >= 0.005 { dropLeft -= Int64(dur * 1_000_000); dropNow = true } else { dropLeft = 0 }
                } else {
                    errMin = min(errMin, err); errN += 1
                    if errN >= 50 {
                        if errMin > 25_000 { dropLeft = errMin - 5_000 }
                        errMin = .max; errN = 0
                    }
                }
            }
            if speakerLike && instant && err > 80_000 {
                drops += 1; lock.unlock(); return
            }
            if queued < 0.005 {
                gap = min(max(want - a, 0), speakerLike ? 1_000_000 : 300_000)
                if gap > 0 { fills += 1 }
            } else if instant && err < -80_000 {
                gap = min(-err, 1_000_000); fills += 1
            } else if dropNow || (!speakerLike && err > 150_000) {
                drops += 1; lock.unlock(); return
            }
            newRate = 1 + min(max(Double(err) / 1_000_000 * 0.2, -0.02), 0.02)
            if abs(err) < 5_000 { newRate = 1 }
            let now_a = a + gap
            actual = actual.map { $0 + (now_a - $0) / 8 } ?? now_a
        } else if queued <= 0 {
            gap = 60_000
        }
        rate = newRate
        let startAt = Double(now + Int64(queued * 1_000_000) + gap + outUs) / 1_000_000
        let gapFrames = AVAudioFrameCount(Double(gap) / 1_000_000 * sr)
        queued += dur + Double(gapFrames) / sr
        let mine = turn
        lock.unlock()
        if abs(speed.rate - Float(newRate)) > 0.0005 { speed.rate = Float(newRate) }
        if gapFrames > 0, let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: gapFrames) {
            silence.frameLength = gapFrames
            for c in 0..<2 { silence.floatChannelData![c].update(repeating: 0, count: Int(gapFrames)) }
            let gd = Double(gapFrames) / sr
            node.scheduleBuffer(silence) { [weak self] in self?.consumed(gd, mine) }
        }
        if forceInstant { BeatMeter.shared.feed(buf, at: startAt) }
        node.scheduleBuffer(buf) { [weak self] in self?.consumed(dur, mine) }
        if engine.isRunning && !node.isPlaying { node.play() }
    }

    private var turn = 0
    private func consumed(_ d: Double, _ of: Int) {
        lock.lock(); defer { lock.unlock() }
        guard of == turn else { return }
        queued = max(0, queued - d)
        if queued < 0.001 { emptyAt = Int64(CACurrentMediaTime() * 1_000_000) }
    }

    struct Info { var queued: Double; var drops: Int; var fills: Int; var output: String; var latency: Double; var rawLatency = 0.0; var codec: String; var rate: Double; var delay: Double; var hearing = true; var age50 = 0.0; var age95 = 0.0; var ageMax = 0.0; var gapMax = 0.0; var dry = 0.0 }
    private var codec = "PCM"

    func info() -> Info? {
        let now = CACurrentMediaTime()
        lock.lock()
        let last = lastInfo, asked = askedAt, told = stuckTold, at = step
        if asked == 0 { askedAt = now } else if now - asked > 4 { stuckTold = true }
        lock.unlock()
        guard asked == 0 else {
            guard now - asked > 4 else { return last }
            if !told { event("소리 줄 막힘: \(Int(now - asked))초째, 하던 일 「\(at)」") }
            return nil
        }
        q.async {
            let i = self.infoNow()
            self.lock.lock()
            let stuck = self.stuckTold
            self.lastInfo = i
            self.askedAt = 0
            self.stuckTold = false
            self.lock.unlock()
            if stuck { event("소리 줄 풀림: \(Int(CACurrentMediaTime() - now))초 만에") }
        }
        return last
    }
    private var lastInfo: Info?
    private var askedAt = 0.0
    private var stuckTold = false
    private var step = ""
    private func doing<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        lock.lock(); step = name; lock.unlock()
        defer { lock.lock(); step = ""; lock.unlock() }
        return try work()
    }
    private func infoNow() -> Info? {
        let s = AVAudioSession.sharedInstance()
        let out = s.currentRoute.outputs.first?.portName ?? "?"
        let lat = speakerLike && latUsedMs > 0 ? Double(latUsedMs) : (s.outputLatency + s.ioBufferDuration) * 1000
        lock.lock(); defer { drops = 0; fills = 0; ageMax = 0; gapMax = 0; drySum = 0; lock.unlock() }
        guard format != nil else { return nil }
        let heard = Int64(CACurrentMediaTime() * 1_000_000) - lastLoudAt < quietUs
        return Info(queued: queued * 1000, drops: drops, fills: fills, output: out, latency: lat, rawLatency: Double(latRawMs), codec: codec,
                    rate: (rate - 1) * 100, delay: Double(actual ?? 0) / 1000, hearing: heard,
                    age50: Double(lastAge50) / 1000, age95: Double(lastAge95) / 1000,
                    ageMax: Double(ageMax) / 1000, gapMax: Double(gapMax) / 1000, dry: Double(drySum) / 1000)
    }

    private var lastSetup = 0.0
    private func ready(_ rate: Double) -> Bool {
        if format?.sampleRate == rate && engine.isRunning { return true }
        let t = CACurrentMediaTime()
        guard t - lastSetup > 1 else { return false }
        lastSetup = t
        if format != nil { event("확장 화면 소리: 출력이 바뀌어 다시 켬(\(AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName ?? "?"))") }
        opusConv = nil
        setup(rate)
        return format != nil
    }

    private func setup(_ rate: Double) {
        playRate = rate
        doing("엔진 멈추기") { stopNow() }
        lock.lock(); step = "엔진 켜기"; lock.unlock()
        defer { lock.lock(); step = ""; lock.unlock() }
        guard let f = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return }
        do {
            Self.sessionMix = mixWithOthers
            try Self.applySession()
            try? AVAudioSession.sharedInstance().setPreferredIOBufferDuration(0.005)
            try AVAudioSession.sharedInstance().setActive(true)
            engine.connect(node, to: speed, format: f)
            engine.connect(speed, to: engine.mainMixerNode, format: f)
            speed.rate = 1
            try engine.start()
            format = f
            event("확장 화면 소리: \(Int(rate))Hz 재생 시작")
        } catch {
            event("확장 화면 소리 못 켬: \(error.localizedDescription)")
        }
    }

    private func stopNow() {
        lock.lock(); turn += 1; lock.unlock()
        node.stop()
        if engine.isRunning { engine.stop() }
        format = nil
        resting = false
        lock.lock(); queued = 0; rate = 1; ages = []; actual = nil; wantS = 0; needUs = 0; errMin = .max; errN = 0; dropLeft = 0; hubSync = false; lastInfo = nil; lock.unlock()
    }
}

final class BeatMeter {
    static let shared = BeatMeter()
    private let lock = NSLock()
    private var marks: [(at: Double, pulse: Double)] = []
    private var low: Float = 0, avg = 0.0, env = 0.0
    private var fullSlow = 0.0, lowSlow = 0.0
    private var lastNote = 0.0, peak = 0.0, shareSum = 0.0, shareN = 0, lastAsked = 0.0

    func feed(_ buf: AVAudioPCMBuffer, at start: Double) {
        guard let ch = buf.floatChannelData, buf.frameLength > 0, buf.format.channelCount >= 2 else { return }
        let n = Int(buf.frameLength), sr = buf.format.sampleRate
        let a = Float(1 - exp(-2 * Double.pi * 150 / sr))
        lock.lock(); defer { lock.unlock() }
        let step = max(1, Int(sr * 0.02))
        var i = 0
        while i < n {
            let end = min(i + step, n), dur = Double(end - i) / sr
            var sum: Float = 0, all: Float = 0
            for f in i..<end {
                let m = (ch[0][f] + ch[1][f]) * 0.5
                low += a * (m - low); sum += low * low; all += m * m
            }
            let rms = Double((sum / Float(end - i)).squareRoot())
            let full = Double((all / Float(end - i)).squareRoot())
            let share = fullSlow > 0.0005 ? lowSlow / fullSlow : 0
            let weight = min(max((share - 0.3) / 0.2, 0.25), 1)
            let hit = rms > 0.0005 ? min(max((rms - avg * 1.4) / (avg * 0.8 + 0.0005), 0), 1) * weight : 0
            avg += (rms - avg) * min(1, dur)
            fullSlow += (full - fullSlow) * min(1, dur / 4)
            lowSlow += (rms - lowSlow) * min(1, dur / 4)
            env = max(hit, env * exp(-dur / 0.12))
            marks.append((start + Double(i) / sr, env))
            peak = max(peak, env); shareSum += share; shareN += 1
            i = end
        }
        let now = CACurrentMediaTime()
        if now - lastNote > 10, shareN > 0, now - lastAsked < 2 {
            let s = String(format: "%.2f", shareSum / Double(shareN)), p = String(format: "%.2f", peak)
            lastNote = now; peak = 0; shareSum = 0; shareN = 0
            DispatchQueue.main.async { event("박자: 저음 몫 \(s), 가장 센 박자 \(p)") }
        }
        let old = CACurrentMediaTime() - 1
        if let k = marks.firstIndex(where: { $0.at >= old }), k > 0 { marks.removeFirst(k) }
    }

    func pulse(at t: Double) -> Double {
        lock.lock(); defer { lock.unlock() }
        lastAsked = t
        guard let m = marks.last(where: { $0.at <= t }), t - m.at < 0.1 else { return 0 }
        return m.pulse
    }
}
