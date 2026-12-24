import SwiftUI
import AVFoundation
import CoreMedia

final class ScreenReceiver: ObservableObject {
    @Published var status = "노트북에서 PadLink가 켜져 있는지, 같은 Wi-Fi인지 확인해 주세요"
    @Published private(set) var report: LinkReport?
    @Published var playing = false
    @Published private(set) var running = false
    @Published private(set) var laptopModeChanges = 0
    @Published private(set) var closedByLaptop = false
    let layer = AVSampleBufferDisplayLayer()
    let cursorLayer = CALayer()
    private let audio = ScreenAudio()
    private let playout = Playout()
    var soundOn: Bool { UserDefaults.standard.object(forKey: "screenSound") as? Bool ?? true }
    static var soundOnLine: String { ScreenAudio.opusSupported ? "A 1 opus" : "A 1" }
    static var mirror: Bool {
        get { UserDefaults.standard.bool(forKey: "screenMirror") }
        set { UserDefaults.standard.set(newValue, forKey: "screenMirror") }
    }
    func setSound(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "screenSound")
        sendLine(on ? Self.soundOnLine : "A 0")
        if !on { audio.stop() }
    }
    private(set) var cursorPos = CGPoint.zero
    private(set) var cursorSize = CGSize.zero
    private(set) var cursorHot = CGPoint.zero
    var onCursor: (() -> Void)?

    private var task: Task<Void, Never>?
    private var generation = 0
    private let feedLock = NSLock()
    private var buf: [UInt8] = []
    private var format: CMVideoFormatDescription?
    private var isHevc = false
    private var waitKey = true
    private var catchLag: Int64 = 0, lastLaptopUs: Int64 = 0
    private var delayNow: Int64 = 0
    private var sendRaw: ((Data) -> Void)?
    private var pinger: Timer?
    private var sentSync = false
    private var soundTask: Task<Void, Never>?
    private var soundBuf: [UInt8] = []
    private(set) var videoSize = CGSize.zero
    private let stats = LatencyStats()

    init() {
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = UIColor.black.cgColor
        cursorLayer.isHidden = true
        cursorLayer.contentsGravity = .resize
        cursorLayer.magnificationFilter = .nearest
        var tb: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &tb)
        if let tb {
            CMTimebaseSetTime(tb, time: CMTime(value: Self.nowUs(), timescale: 1_000_000))
            CMTimebaseSetRate(tb, rate: 1)
            layer.controlTimebase = tb
        }
        audio.toPadUs = { [weak self] laptopUs in
            guard let self, let off = self.stats.offset() else { return nil }
            return laptopUs - off
        }
        audio.videoNeedUs = { [weak self] in self?.playout.delayUs ?? 0 }
    }

    private var showDelayUs: Int64 { audio.videoDelayUs ?? playout.delayUs }

    static func nowUs() -> Int64 { Int64(CACurrentMediaTime() * 1_000_000) }

    private var wantRunning = false
    private var retries = 0
    private static let maxRetries = 5
    private var trouble: String?

    func start() {
        wantRunning = true
        retries = 0
        trouble = nil
        connect()
    }

    private static func findTrouble() -> String? {
        let r = LanClient.shared.reach
        if r == .routerBlocked, Link.shared?.connected != true { return nil }
        return r.advice
    }

    private func connect() {
        guard task == nil else { return }
        let px = UIScreen.main.nativeBounds.size
        let w = Int(max(px.width, px.height)), h = Int(min(px.width, px.height))
        feedLock.lock()
        generation += 1
        let gen = generation
        reset()
        feedLock.unlock()
        running = true
        status = retries > 0 ? trouble ?? "다시 연결하는 중 (\(retries)/\(Self.maxRetries))" : "노트북에서 PadLink가 켜져 있는지, 같은 Wi-Fi인지 확인해 주세요"
        event("확장 화면 시작 요청(\(w)x\(h))")
        task = Task { [weak self] in
            do {
                try await LanClient.shared.stream("VIDEO \(w) \(h) 4" + (Self.mirror ? " mirror" : ""), noDelay: true, onOpen: { send in
                    DispatchQueue.main.async { if self?.generation == gen { self?.opened(send) } }
                }) { self?.feed($0, gen) }
                await self?.ended(gen, "노트북이 화면 보내기를 끝냈어요")
            } catch is CancellationError {
                await self?.ended(gen, nil)
            } catch {
                await self?.ended(gen, "확장 화면에 연결할 수 없어요. 다시 시도해 주세요", cause: error.localizedDescription)
            }
        }
    }

    private func opened(_ send: @escaping (Data) -> Void) {
        sendRaw = send
        sentSync = false
        pinger?.invalidate()
        pinger = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        tick()
        if soundOn { sendLine(Self.soundOnLine) }
        openSound(generation)
    }

    private func openSound(_ gen: Int) {
        soundTask?.cancel()
        soundTask = Task { [weak self] in
            for _ in 0..<5 {
                self?.feedLock.lock(); self?.soundBuf.removeAll(); self?.feedLock.unlock()
                do {
                    try await LanClient.shared.stream("SOUND 1", noDelay: true) { self?.feedSound($0, gen) }
                } catch is CancellationError { return }
                catch LanError.refused { return }
                catch {}
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }
            }
        }
    }

    private func feedSound(_ d: Data, _ gen: Int) {
        feedLock.lock(); defer { feedLock.unlock() }
        guard gen == generation else { return }
        soundBuf.append(contentsOf: d)
        var off = 0
        while soundBuf.count - off >= 5 {
            let len = Int(soundBuf[off + 1]) << 24 | Int(soundBuf[off + 2]) << 16 | Int(soundBuf[off + 3]) << 8 | Int(soundBuf[off + 4])
            guard soundBuf.count - off - 5 >= len else { break }
            let body = soundBuf[(off + 5)..<(off + 5 + len)]
            switch soundBuf[off] {
            case 6: if soundOn { audio.push(body) }
            case 8: if soundOn { audio.pushOpus(body) }
            default: break
            }
            off += 5 + len
        }
        if off > 0 { soundBuf.removeFirst(off) }
    }

    private func tick() {
        sendLine("Q \(Self.nowUs())")
        let delay = audio.heardDelayMs
        if soundOn && Self.mirror && ScreenAudio.instant {
            if delay > 0 { sendLine("Y \(delay) \(ScreenAudio.trimMs)"); sentSync = true }
        } else if sentSync {
            sendLine("Y 0"); sentSync = false
        }
        if var r = stats.report() {
            r.delay = Double(showDelayUs) / 1000
            r.codec = isHevc ? "H.265" : "H.264"
            r.audio = audio.info()
            report = r
            sendLine("S \(r.text)")
        }
    }

    func sendLine(_ line: String) {
        sendRaw?(Data((line + "\n").utf8))
    }

    func stop() {
        wantRunning = false
        feedLock.lock(); generation += 1; feedLock.unlock()
        audio.stop()
        sendRaw = nil
        pinger?.invalidate(); pinger = nil
        soundTask?.cancel(); soundTask = nil
        task?.cancel()
        task = nil
        running = false
        playing = false
    }

    @MainActor private func ended(_ gen: Int, _ why: String?, cause: String? = nil) {
        guard gen == generation else { return }
        audio.stop()
        sendRaw = nil
        pinger?.invalidate(); pinger = nil
        soundTask?.cancel(); soundTask = nil
        task = nil
        playing = false
        if let why { event("확장 화면: \(cause ?? why)") }
        trouble = cause == nil ? nil : Self.findTrouble()
        if wantRunning, why != nil, retries < Self.maxRetries {
            retries += 1
            let wait = Double(min(1 << (retries - 1), 8))
            status = trouble ?? "다시 연결하는 중 (\(retries)/\(Self.maxRetries))"
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self, self.wantRunning, self.task == nil else { return }
                self.connect()
            }
            return
        }
        running = false
        if let why { status = trouble ?? why }
    }

    private func reset() {
        buf.removeAll(keepingCapacity: true)
        format = nil; waitKey = true
        catchLag = 0; lastLaptopUs = 0; delayNow = 0
        stats.reset()
        playout.reset()
        layer.flush()
    }

    private func feed(_ d: Data, _ gen: Int) {
        feedLock.lock(); defer { feedLock.unlock() }
        guard gen == generation else { return }
        let now = Self.nowUs()
        stats.bytes += d.count
        buf.append(contentsOf: d)
        var off = 0
        while buf.count - off >= 5 {
            let len = Int(buf[off + 1]) << 24 | Int(buf[off + 2]) << 16 | Int(buf[off + 3]) << 8 | Int(buf[off + 4])
            guard buf.count - off - 5 >= len else { break }
            let type = buf[off]
            let body = buf[(off + 5)..<(off + 5 + len)]
            switch type {
            case 1: config(Array(body))
            case 7: configHevc(Array(body))
            case 2: if len > 9 { frame(body, recvUs: now) }
            case 3: if len >= 16 { stats.pong(padSent: be64(body, 0), laptop: be64(body, 8), now: now) }
            case 4: if len >= 5 { cursorMoved(body) }
            case 5: if len > 8 { cursorShape(Array(body)) }
            case 6: if soundOn { audio.push(body) }
            case 8: if soundOn { audio.pushOpus(body) }
            case 9: switchMode(String(decoding: body, as: UTF8.self))
            case 10:
                let t = String(decoding: body, as: UTF8.self)
                if t.hasPrefix("H "), let ms = Int(t.dropFirst(2)) { audio.setHubSync(ms) }
                else if let ms = Int(t) { audio.syncFloorMs = ms }
            case 11: laptopOff()
            default: break
            }
            off += 5 + len
        }
        if off > 0 { buf.removeFirst(off) }
    }

    private func switchMode(_ mode: String) {
        let m = mode == "mirror"
        DispatchQueue.main.async { [weak self] in
            guard let self, self.wantRunning else { return }
            event("확장 화면: 노트북이 \(m ? "복제" : "확장")로 바꿈")
            Self.mirror = m
            self.laptopModeChanges += 1
            self.stop(); self.start()
        }
    }

    private func laptopOff() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.wantRunning else { return }
            event("확장 화면: 노트북에서 끔")
            self.stop()
            self.closedByLaptop = true
        }
    }

    private func cursorMoved(_ b: ArraySlice<UInt8>) {
        let i = b.startIndex
        let x = Double(Int(b[i]) << 8 | Int(b[i + 1])) / 65535, y = Double(Int(b[i + 2]) << 8 | Int(b[i + 3])) / 65535
        let vis = b[i + 4] == 1
        DispatchQueue.main.async {
            self.cursorPos = CGPoint(x: x, y: y)
            self.cursorLayer.isHidden = !vis || self.cursorLayer.contents == nil
            self.onCursor?()
        }
    }

    private func cursorShape(_ c: [UInt8]) {
        let w = Int(c[0]) << 8 | Int(c[1]), h = Int(c[2]) << 8 | Int(c[3])
        let hx = Int(c[4]) << 8 | Int(c[5]), hy = Int(c[6]) << 8 | Int(c[7])
        guard w > 0, h > 0, c.count >= 8 + w * h * 4,
              let provider = CGDataProvider(data: Data(c[8..<(8 + w * h * 4)]) as CFData),
              let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return }
        DispatchQueue.main.async {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            self.cursorLayer.contents = img
            CATransaction.commit()
            self.cursorSize = CGSize(width: w, height: h)
            self.cursorHot = CGPoint(x: hx, y: hy)
            self.onCursor?()
        }
    }

    private func be64(_ b: ArraySlice<UInt8>, _ at: Int) -> Int64 {
        var v: UInt64 = 0
        for i in 0..<8 { v = v << 8 | UInt64(b[b.startIndex + at + i]) }
        return Int64(bitPattern: v)
    }

    private func config(_ c: [UInt8]) {
        guard c.count > 7 else { return }
        var p = 5
        var sets: [[UInt8]] = []
        let nSps = Int(c[p] & 0x1F); p += 1
        for _ in 0..<nSps where p + 2 <= c.count {
            let l = Int(c[p]) << 8 | Int(c[p + 1]); p += 2
            if p + l <= c.count { sets.append(Array(c[p..<(p + l)])) }
            p += l
        }
        if p < c.count {
            let nPps = Int(c[p]); p += 1
            for _ in 0..<nPps where p + 2 <= c.count {
                let l = Int(c[p]) << 8 | Int(c[p + 1]); p += 2
                if p + l <= c.count { sets.append(Array(c[p..<(p + l)])) }
                p += l
            }
        }
        guard sets.count >= 2 else { event("확장 화면: 설정이 이상함"); return }
        makeFormat(sets)
    }

    private func configHevc(_ c: [UInt8]) {
        guard c.count > 23 else { return }
        var p = 22
        let arrays = Int(c[p]); p += 1
        var sets: [[UInt8]] = []
        for _ in 0..<arrays where p + 3 <= c.count {
            let n = Int(c[p + 1]) << 8 | Int(c[p + 2]); p += 3
            for _ in 0..<n where p + 2 <= c.count {
                let l = Int(c[p]) << 8 | Int(c[p + 1]); p += 2
                if p + l <= c.count { sets.append(Array(c[p..<(p + l)])) }
                p += l
            }
        }
        guard sets.count >= 3 else { event("확장 화면: H.265 설정이 이상함"); return }
        makeFormat(sets, hevc: true)
    }

    private func makeFormat(_ sets: [[UInt8]], hevc: Bool = false) {
        var fd: CMFormatDescription?
        var ptrs: [UnsafePointer<UInt8>] = []
        let copies = sets.map { s -> UnsafeMutablePointer<UInt8> in
            let m = UnsafeMutablePointer<UInt8>.allocate(capacity: s.count)
            m.initialize(from: s, count: s.count)
            return m
        }
        defer { copies.forEach { $0.deallocate() } }
        ptrs = copies.map { UnsafePointer($0) }
        let st = hevc
            ? CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                allocator: kCFAllocatorDefault, parameterSetCount: sets.count,
                parameterSetPointers: ptrs, parameterSetSizes: sets.map { $0.count },
                nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &fd)
            : CMVideoFormatDescriptionCreateFromH264ParameterSets(
                allocator: kCFAllocatorDefault, parameterSetCount: sets.count,
                parameterSetPointers: ptrs, parameterSetSizes: sets.map { $0.count },
                nalUnitHeaderLength: 4, formatDescriptionOut: &fd)
        guard st == noErr, let fd else { event("확장 화면: 형식 만들기 실패 \(st)"); return }
        if let old = format, CMFormatDescriptionEqual(old, otherFormatDescription: fd) { return }
        let dim = CMVideoFormatDescriptionGetDimensions(fd)
        event("확장 화면 형식: \(hevc ? "H.265" : "H.264") \(dim.width)x\(dim.height)")
        format = fd
        isHevc = hevc
        waitKey = true
        videoSize = CGSize(width: Int(dim.width), height: Int(dim.height))
    }

    private func frame(_ body: ArraySlice<UInt8>, recvUs: Int64) {
        guard let format else { return }
        let laptopUs = be64(body, 0)
        let key = body[body.startIndex + 8] == 1
        if key { waitKey = false }
        if waitKey { return }
        if layer.status == .failed {
            event("확장 화면: 풀기 실패(\(layer.error?.localizedDescription ?? "?")), 다음 키프레임부터 다시")
            layer.flush()
            waitKey = true
            return
        }
        var out: [UInt8] = []
        out.reserveCapacity(body.count)
        var p = body.startIndex + 9
        while p + 4 <= body.endIndex {
            let l = Int(body[p]) << 24 | Int(body[p + 1]) << 16 | Int(body[p + 2]) << 8 | Int(body[p + 3])
            guard l > 0, p + 4 + l <= body.endIndex else { break }
            let skip: Bool
            if isHevc { let t = (body[p + 4] >> 1) & 0x3F; skip = (32...35).contains(t) || t == 39 || t == 40 }
            else { let t = body[p + 4] & 0x1F; skip = t == 6 || t == 7 || t == 8 || t == 9 }
            if !skip { out.append(contentsOf: body[p..<(p + 4 + l)]) }
            p += 4 + l
        }
        guard !out.isEmpty else { return }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: out.count,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: out.count, flags: 0, blockBufferOut: &block) == noErr,
              let block else { return }
        out.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: out.count) }
        var sample: CMSampleBuffer?
        var size = out.count
        let now = Self.nowUs()
        var showAt: Int64? = nil
        if let off = stats.offset() {
            playout.frameArrived(lateUs: recvUs + off - laptopUs)
            let dt = lastLaptopUs > 0 ? max(laptopUs - lastLaptopUs, 0) : 0
            lastLaptopUs = laptopUs
            let target = showDelayUs
            delayNow = target >= delayNow || dt == 0 ? target : max(target, delayNow - dt / 2)
            let ideal = laptopUs - off + delayNow
            let late = max(now - ideal, 0)
            catchLag = late > 1_000_000 ? 0 : max(late, catchLag - dt / 2)
            showAt = max(ideal + catchLag, now)
        }
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMTime(value: showAt ?? now, timescale: 1_000_000),
                                        decodeTimeStamp: .invalid)
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
                                        sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr,
              let sample else { return }
        if showAt == nil, let att = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(att) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(att, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        layer.enqueue(sample)
        stats.frame(laptopUs: laptopUs, recvUs: recvUs, enqueuedUs: Self.nowUs())
        if !playing { Task { @MainActor in if !self.playing { self.playing = true; self.retries = 0; self.status = "연결됨" } } }
    }
}

struct LinkReport {
    var fps = 0.0, mbps = 0.0
    var netMid: Double?, netMax: Double?, rtt: Double?, enqueue: Double?
    var delay = 0.0
    var codec = "H.264"
    var audio: ScreenAudio.Info?
    private static func ms(_ v: Double?) -> String { v.map { String(format: "%.0fms", $0) } ?? "-" }
    var text: String {
        var s = String(format: "%@ %.0ffps %.1fMbps", codec, fps, mbps)
        s += " 전송 가운데 \(Self.ms(netMid)) 최대 \(Self.ms(netMax)) 왕복 \(Self.ms(rtt))"
        if let enqueue { s += String(format: " 넣기 %.1fms", enqueue) }
        s += String(format: " 여유 %.0fms", delay)
        if let a = audio { s += " " + a.codec + (a.hearing ? " 입맞춤" : " 조용"); s += String(format: " 소리 지연 %.0fms 쌓임 %.0fms 속도 %+.1f%% 버림 %d 기다림 %d 출력 %@ %.0fms 도착 %.0f/%.0fms", a.delay, a.queued, a.rate, a.drops, a.fills, a.output, a.latency, a.age50, a.age95) }
        return s
    }
}

final class LatencyStats {
    private let lock = NSLock()
    private var pongs: [(rtt: Int64, offset: Int64)] = []
    private var net: [Double] = [], enq: [Double] = []
    var bytes = 0
    private var since = CACurrentMediaTime()

    func reset() {
        lock.lock(); defer { lock.unlock() }
        pongs = []; net = []; enq = []; bytes = 0; since = CACurrentMediaTime(); smooth = nil; firstSmooth = nil
    }

    private var firstSmooth: Int64?
    func clockNote() -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let best = pongs.min(by: { $0.rtt < $1.rtt }), let s = smooth else { return nil }
        if firstSmooth == nil { firstSmooth = s }
        let rtt = Double(best.rtt) / 1000
        return String(format: "시계 왕복 최소 %.0fms(오차 ±%.0f) · 연결 뒤 %+.1fms 움직임 · 최근 핑과 %+.1fms",
                      rtt, rtt / 2, Double(s - (firstSmooth ?? s)) / 1000, Double(best.offset - s) / 1000)
    }

    private var smooth: Int64?
    private var smoothAt = 0.0
    func offset() -> Int64? {
        lock.lock(); defer { lock.unlock() }
        guard let bestPong = pongs.min(by: { $0.rtt < $1.rtt }) else { return nil }
        let best = bestPong.offset
        let t = CACurrentMediaTime()
        if let s = smooth, abs(best - s) > 100_000, bestPong.rtt < 50_000 {
            smooth = best
        } else if let s = smooth, pongs.count >= 5 {
            let step = Int64(max(0, t - smoothAt) * 2000)
            smooth = s + min(max(best - s, -step), step)
        } else {
            smooth = best
        }
        smoothAt = t
        return smooth
    }

    func pong(padSent: Int64, laptop: Int64, now: Int64) {
        lock.lock(); defer { lock.unlock() }
        let rtt = now - padSent
        pongs.append((rtt, laptop - (padSent + rtt / 2)))
        if pongs.count > 20 { pongs.removeFirst() }
    }

    func frame(laptopUs: Int64, recvUs: Int64, enqueuedUs: Int64) {
        lock.lock(); defer { lock.unlock() }
        enq.append(Double(enqueuedUs - recvUs) / 1000)
        guard let best = pongs.min(by: { $0.rtt < $1.rtt }) else { return }
        net.append(Double(recvUs + best.offset - laptopUs) / 1000)
    }

    func report() -> LinkReport? {
        lock.lock(); defer { lock.unlock() }
        let dt = CACurrentMediaTime() - since
        guard dt >= 5 else { return nil }
        defer { net = []; enq = []; bytes = 0; since = CACurrentMediaTime() }
        var r = LinkReport()
        r.fps = Double(enq.count) / dt
        r.mbps = Double(bytes) * 8 / dt / 1e6
        r.rtt = pongs.map { Double($0.rtt) / 1000 }.min()
        if !enq.isEmpty { r.enqueue = enq.reduce(0, +) / Double(enq.count) }
        if !net.isEmpty { let s = net.sorted(); r.netMid = s[s.count / 2]; r.netMax = s[s.count - 1] }
        return r
    }
}

private final class LayerHost: UIView {
    var videoLayer: CALayer? {
        didSet {
            oldValue?.removeFromSuperlayer()
            if let videoLayer { layer.addSublayer(videoLayer) }
        }
    }
    var videoSize: () -> CGSize = { .zero }
    var cursorLayer: CALayer? {
        didSet {
            oldValue?.removeFromSuperlayer()
            if let cursorLayer { cursorLayer.zPosition = 10; layer.addSublayer(cursorLayer) }
        }
    }
    func placeCursor(_ rx: ScreenReceiver) {
        guard let cursorLayer, rx.cursorSize.width > 0, videoSize().width > 0 else { return }
        let r = videoRect, k = r.width / videoSize().width
        CATransaction.begin(); CATransaction.setDisableActions(true)
        cursorLayer.frame = CGRect(x: r.minX + rx.cursorPos.x * r.width - rx.cursorHot.x * k,
                                   y: r.minY + rx.cursorPos.y * r.height - rx.cursorHot.y * k,
                                   width: rx.cursorSize.width * k, height: rx.cursorSize.height * k)
        CATransaction.commit()
    }
    var send: (String) -> Void = { _ in }
    var toggleBar: () -> Void = {}
    private var ids: [ObjectIdentifier: Int] = [:]
    private var pencil: ObjectIdentifier?
    private var gesture = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        videoLayer?.frame = bounds
        CATransaction.commit()
    }

    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) { handle(e) }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) { handle(e) }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { handle(e) }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { handle(e) }

    private var videoRect: CGRect {
        let size = videoSize()
        return size.width > 0 ? AVMakeRect(aspectRatio: size, insideRect: bounds) : bounds
    }

    private func norm(_ p: CGPoint, _ r: CGRect) -> (Int, Int) {
        (Int(min(max((p.x - r.minX) / r.width, 0), 1) * 65535), Int(min(max((p.y - r.minY) / r.height, 0), 1) * 65535))
    }

    private static func phase(_ t: UITouch) -> String {
        switch t.phase {
        case .began: return "d"
        case .ended: return "u"
        case .cancelled: return "c"
        default: return "m"
        }
    }

    private func handle(_ e: UIEvent?) {
        guard let e, let mine = e.allTouches?.filter({ $0.view === self }), !mine.isEmpty else { return }
        let rect = videoRect
        for t in mine where t.type == .pencil {
            let ph = Self.phase(t)
            if ph == "d" { pencil = ObjectIdentifier(t) }
            guard pencil == ObjectIdentifier(t) else { continue }
            let points = (ph == "m" ? e.coalescedTouches(for: t) : nil) ?? [t]
            for c in points {
                let (x, y) = norm(c.location(in: self), rect)
                let force = c.maximumPossibleForce > 0 ? c.force / c.maximumPossibleForce : 0.5
                let curved = pow(min(max(force, 0.01) * 2, 1), 0.6)
                let pressure = ph == "u" || ph == "c" ? 0 : Int(max(curved, 0.02) * 1024)
                let alt = max(c.altitudeAngle, 0.05), az = c.azimuthAngle(in: self)
                let tx = Int(atan(cos(az) / tan(alt)) * 180 / .pi), ty = Int(atan(sin(az) / tan(alt)) * 180 / .pi)
                send("P \(ph) \(x) \(y) \(pressure) \(tx) \(ty)")
            }
            if ph == "u" || ph == "c" { pencil = nil }
        }
        let all = mine.filter { $0.type != .pencil }
        guard !all.isEmpty else { return }
        let live = all.filter { $0.phase != .ended && $0.phase != .cancelled }
        if !gesture, live.count >= 3 {
            gesture = true
            let parts = all.compactMap { t in ids[ObjectIdentifier(t)].map { "\($0) c 0 0" } }
            if !parts.isEmpty { send("T " + parts.joined(separator: " ")) }
            ids.removeAll()
        }
        if gesture {
            if live.isEmpty { gesture = false; toggleBar() }
            return
        }
        var parts: [String] = []
        for t in all {
            let key = ObjectIdentifier(t)
            let ph = Self.phase(t)
            var id = ids[key]
            if id == nil {
                guard ph == "d" || ph == "m" else { continue }
                let used = Set(ids.values)
                guard let free = (0..<10).first(where: { !used.contains($0) }) else { continue }
                id = free
                ids[key] = free
            }
            let (x, y) = norm(t.location(in: self), rect)
            parts.append("\(id!) \(ph) \(x) \(y)")
            if ph == "u" || ph == "c" { ids[key] = nil }
        }
        if !parts.isEmpty { send("T " + parts.joined(separator: " ")) }
    }
}

private struct VideoLayerView: UIViewRepresentable {
    let rx: ScreenReceiver
    let toggleBar: () -> Void
    func makeUIView(context: Context) -> UIView {
        let v = LayerHost()
        v.backgroundColor = .black
        v.videoLayer = rx.layer
        v.cursorLayer = rx.cursorLayer
        rx.onCursor = { [weak v, weak rx] in if let v, let rx { v.placeCursor(rx) } }
        v.videoSize = { [weak rx] in rx?.videoSize ?? .zero }
        v.send = { [weak rx] in rx?.sendLine($0) }
        v.toggleBar = toggleBar
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        (uiView as? LayerHost)?.toggleBar = toggleBar
    }
}

struct ScreenView: View {
    @StateObject private var rx = ScreenReceiver()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var showBar = true
    @State private var barToken = 0
    @State private var showInfo = false
    @State private var sound = UserDefaults.standard.object(forKey: "screenSound") as? Bool ?? true
    @State private var mirror = ScreenReceiver.mirror

    var body: some View {
        ZStack {
            Color.black
            VideoLayerView(rx: rx) { toggleBar() }
            if !rx.playing {
                ConnectCard(running: rx.running, detail: rx.status, mirror: mirror,
                            retry: { rx.start() }, close: { dismiss() })
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .overlay(alignment: .top) {
            ZStack(alignment: .top) {
                if rx.playing && showBar {
                    ControlBar(mirror: $mirror, sound: $sound, showInfo: $showInfo, report: rx.report,
                               close: { dismiss() },
                               changeMode: { m in
                                   ScreenReceiver.mirror = m
                                   DispatchQueue.main.async { rx.stop(); rx.start(); showBarNow() }
                               },
                               changeSound: { s in rx.setSound(s); showBarNow() })
                        .padding(.top, 14)
                        .transition(.move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.9, anchor: .top)))
                } else if rx.playing {
                    Grabber { showBarNow() }
                        .transition(.opacity)
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.74), value: showBar)
        }
        .animation(.easeInOut(duration: 0.25), value: rx.playing)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
        .statusBarHidden()
        .hideSystemOverlays()
        .onAppear {
            KeepAwake.set("확장 화면", true)
            rx.start()
            hideBarSoon()
        }
        .onDisappear {
            KeepAwake.set("확장 화면", false)
            rx.stop()
        }
        .onChange(of: phase) { p in
            if p == .background { rx.stop() }
            if p == .active, !rx.running, !rx.closedByLaptop { rx.start() }
        }
        .onChange(of: rx.playing) { on in if on { showBarNow() } }
        .onChange(of: rx.running) { on in KeepAwake.set("확장 화면", on) }
        .onChange(of: rx.laptopModeChanges) { _ in mirror = ScreenReceiver.mirror }
        .onChange(of: rx.closedByLaptop) { off in if off { dismiss() } }
        .onChange(of: showInfo) { open in if !open { hideBarSoon() } }
    }

    private func toggleBar() {
        if showBar { showBar = false; showInfo = false } else { showBarNow() }
    }

    private func showBarNow() {
        showBar = true
        hideBarSoon()
    }

    private func hideBarSoon(_ seconds: Double = 4) {
        barToken += 1
        let t = barToken
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            if t == barToken && rx.playing && !showInfo { showBar = false }
        }
    }
}

private struct ControlBar: View {
    @Binding var mirror: Bool
    @Binding var sound: Bool
    @Binding var showInfo: Bool
    let report: LinkReport?
    let close: () -> Void
    let changeMode: (Bool) -> Void
    let changeSound: (Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            BarButton(symbol: "xmark", label: "닫기", action: close)
            Picker("화면", selection: Binding(get: { mirror }, set: { mirror = $0; changeMode($0) })) {
                Text("확장").tag(false)
                Text("복제").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 148)
            .accessibilityHint("확장은 iPad를 두 번째 화면으로, 복제는 노트북 화면을 그대로 보여 줘요")
            BarButton(symbol: sound ? "speaker.wave.2.fill" : "speaker.slash.fill",
                      label: sound ? "소리 끄기" : "소리 켜기", active: sound) {
                sound.toggle(); changeSound(sound)
            }
            .replaceSymbolEffect()
            BarButton(symbol: "info", label: "연결 정보", active: showInfo) { showInfo.toggle() }
                .popover(isPresented: $showInfo, arrowEdge: .top) {
                    InfoPanel(report: report, mirror: mirror, sound: sound)
                        .keepPopover()
                }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
        .scaleEffect(pressed ? 0.965 : 1)
        .offset(y: pressed ? 2 : 0)
        .animation(.spring(response: 0.26, dampingFraction: 0.5), value: pressed)
        .simultaneousGesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in if !pressed { pressed = true } }
            .onEnded { _ in pressed = false })
    }

    @State private var pressed = false
}

private struct BarButton: View {
    let symbol: String
    let label: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 36, height: 36)
                .foregroundStyle(active ? Color.black : Color.white)
                .background(Circle().fill(active ? Color.white.opacity(0.92) : Color.white.opacity(0.14)))
                .contentShape(Circle())
        }
        .buttonStyle(PressScale())
        .hoverEffect(.highlight)
        .accessibilityLabel(label)
    }
}

private struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

private struct Grabber: View {
    let tap: () -> Void
    @State private var touching = false
    @State private var drag = CGSize.zero

    var body: some View {
        Capsule()
            .fill(.white.opacity(touching ? 0.8 : 0.45))
            .frame(width: touching ? 68 : 56, height: touching ? 6 : 5)
            .shadow(color: .black.opacity(0.4), radius: 3)
            .offset(x: rubber(drag.width, 16), y: rubber(drag.height, 10))
            .animation(.spring(response: 0.3, dampingFraction: 0.55), value: touching)
            .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.75), value: drag)
            .frame(width: 160, height: 36, alignment: .center)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if !touching { touching = true }
                    drag = v.translation
                }
                .onEnded { _ in
                    touching = false
                    drag = .zero
                    tap()
                })
            .softImpact(on: touching)
            .padding(.top, 2)
            .accessibilityLabel("조절 막대 보기")
            .accessibilityAddTraits(.isButton)
    }

    private func rubber(_ d: CGFloat, _ limit: CGFloat) -> CGFloat { limit * tanh(d / (limit * 2)) }
}

private struct ConnectCard: View {
    let running: Bool
    let detail: String
    let mirror: Bool
    let retry: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            if running {
                ProgressView().controlSize(.large).tint(.white)
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(.yellow)
                    .symbolRenderingMode(.hierarchical)
            }
            VStack(spacing: 6) {
                Text(running ? (mirror ? "노트북 화면을 불러오는 중이에요" : "확장 화면에 연결하는 중이에요") : "연결이 끊겼어요")
                    .font(.title3.weight(.semibold))
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
            }
            HStack(spacing: 12) {
                Button("닫기", action: close)
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                if !running {
                    Button("다시 연결", action: retry)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 28)
        .frame(minWidth: 320)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: 30, y: 10)
    }
}

private struct InfoPanel: View {
    let report: LinkReport?
    let mirror: Bool
    let sound: Bool
    @State private var instant = ScreenAudio.instant
    @State private var trim = ScreenAudio.trimMs

    var body: some View {
        Form {
            if mirror && sound {
                Section {
                    Toggle("노트북과 동시에 재생", isOn: Binding(get: { instant }, set: { instant = $0; ScreenAudio.instant = $0 }))
                    if instant {
                        Stepper(value: Binding(get: { trim }, set: { trim = $0; ScreenAudio.trimMs = $0 }), in: -60...60, step: 5) {
                            Labeled("노트북 지연 조절") {
                                Text("\(trim > 0 ? "+" : "")\(trim) ms").monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("오디오 동기화")
                } footer: {
                    Text("노트북과 iPad에서 소리가 동시에 나요. 노트북 소리가 늦게 들리면 −, 빨리 들리면 +로 조절하세요. (노트북에 VB-Cable 필요)")
                }
            }
            Section("화면") {
                row("방식", mirror ? "복제" : "확장")
                if let r = report {
                    row("압축", r.codec)
                    row("프레임", String(format: "%.0f fps", r.fps))
                    row("데이터", String(format: "%.1f Mbps", r.mbps))
                    row("전송 지연", ms(r.netMid) + (r.netMax.map { String(format: " (최대 %.0f ms)", $0) } ?? ""))
                    row("응답 시간", ms(r.rtt))
                    row("버퍼 여유", String(format: "%.0f ms", r.delay))
                }
            }
            Section("소리") {
                if !sound {
                    row("상태", "꺼짐")
                } else if let a = report?.audio {
                    row("압축", a.codec)
                    row("영상·소리 동기화", a.hearing ? "소리에 맞춤" : "소리 없음")
                    row("출력", a.output)
                    row("출력 지연", String(format: "%.0f ms", a.latency))
                    row("소리 지연", String(format: "%.0f ms", a.delay))
                    row("버퍼", String(format: "%.0f ms", a.queued))
                    row("속도 보정", String(format: "%+.1f %%", a.rate))
                    row("건너뜀 · 끊김 횟수", "\(a.drops) · \(a.fills)")
                } else {
                    row("상태", "소리 없음")
                }
            }
            if report == nil {
                Section { Text("측정하는 중이에요. 5초마다 새로 고쳐요").font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .groupedForm()
        .frame(width: 320, height: 520)
    }

    private func ms(_ v: Double?) -> String { v.map { String(format: "%.0f ms", $0) } ?? "–" }

    private func row(_ title: String, _ value: String) -> some View {
        Labeled(title) {
            Text(value).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}
