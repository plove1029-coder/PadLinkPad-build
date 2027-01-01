import CoreBluetooth
import Network
import SwiftUI
import UIKit
import UserNotifications

final class Link: NSObject, ObservableObject {
    static let serviceUUID = CBUUID(string: "6E1A0001-5C3B-4F7A-9D2E-8B4C2A7F1D10")
    static let pipeUUID = CBUUID(string: "6E1A0002-5C3B-4F7A-9D2E-8B4C2A7F1D10")
    static let typeHello: UInt8 = 1, typeClipboard: UInt8 = 2, typeEvent: UInt8 = 3,
        typeImage: UInt8 = 4, typeLan: UInt8 = 5, typeFile: UInt8 = 6, typeLock: UInt8 = 7,
        typeDiag: UInt8 = 8,
        typePiece: UInt8 = 9, typeAsk: UInt8 = 10, typeStart: UInt8 = 11, typeResult: UInt8 = 12,
        typeDrag: UInt8 = 13, typeDragReply: UInt8 = 14
    static weak var shared: Link?
    private static let first: UInt8 = 1, last: UInt8 = 2

    enum Phase { case starting, searching, connecting, connected, noService, btOff, btDenied, needsPairing, otherLaptop }

    @Published var status = "시작 중"
    @Published var connected = false {
        didSet { if !connected { classicOk = true } }
    }
    @Published var classicOk = true {
        didSet { if classicOk { classicRetrying = false } }
    }
    @Published var classicRetrying = false
    @Published var phase = Phase.starting
    @Published var deviceName = ""
    @Published var wifi = LanReach.unknown
    @Published var wifiStop: LanReach?
    @Published var infoOld = false
    @Published private(set) var reconnecting = false
    @Published var hidOk = true
    @Published var laptopKnown = LanClient.shared.ready
    private var probing = false
    private var wifiDiagPending = false
    private var wifiDiagSent = false
    fileprivate var lockObservers: [NSObjectProtocol] = []
    static func label(_ p: CBPeripheral) -> String { "\(p.name ?? "노트북") [LE]" }

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var pipe: CBCharacteristic?
    private var rxType: UInt8 = 0
    private var rx = Data()

    private var lastChange = UIPasteboard.general.changeCount
    var pulling = false
    var seenChange: Int { lastChange }
    func sawChange(_ n: Int) { lastChange = n }
    private var frontChange: Int?
    private var lastFromLaptop: String?
    private var timer: Timer?

    let lanMode: Bool
    private var lanUp = false
    private var bleUp = false
    private var bleOn = false
    private let me: String

    init(lan: Bool = false) {
        lanMode = lan
        me = lan ? "아이폰" : "아이패드"
        super.init()
        Link.shared = self
        DispatchQueue.main.async { AirPlayVolume.shared.start() }
        if CBManager.authorization != .notDetermined { startBluetooth() }
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.lanMode, !self.lanUp { self.restartLan() }
            self.putLate()
            self.retryPending()
            self.checkWifi()
        }
        LanClient.shared.onReach = { [weak self] r in
            DispatchQueue.main.async {
                guard let self else { return }
                let stop = r.isStop ? r : nil
                if self.wifiStop != stop { self.wifiStop = stop }
                guard self.connected else { return }
                if self.wifi != r { event("Wi-Fi 상태: \(r)") }
                self.wifi = r
                self.diagnoseWifi(r)
                if r == .ok { self.retryUnsentImage() }
            }
        }
        ScreenshotCopier.shared.onCopied = { [weak self] d in self?.sendScreenshot(d) }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let vpn = path.usesInterfaceType(.other)
            DispatchQueue.main.async {
                guard let self else { return }
                if self.lastVpn != vpn { event("네트워크 바뀜: VPN \(vpn ? "있음" : "없음")") }
                self.lastVpn = vpn
                if path.status == .satisfied, !vpn { self.retryPending() }
                self.checkWifi()
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "padlink.path"))
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.checkPasteboard()
            self?.checkLanAlive()
        }
        timer?.tolerance = 0.2
        if lan { startLan() }
    }

    func startBluetooth() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: nil)
    }

    func checkWifi() {
        guard !lanMode, connected, LanClient.shared.ready, !probing else { return }
        probing = true
        if wifi != .ok { wifi = .checking }
        Task {
            await LanClient.shared.probe()
            await MainActor.run { self.probing = false }
        }
    }

    private func diagnoseWifi(_ r: LanReach) {
        guard !lanMode else { return }
        guard let _ = r.diagCode else { wifiDiagSent = false; return }
        guard !wifiDiagPending, !wifiDiagSent else { return }
        wifiDiagPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self else { return }
            guard self.connected else { self.wifiDiagPending = false; return }
            Task {
                await LanClient.shared.probe()
                await MainActor.run {
                    self.wifiDiagPending = false
                    guard self.connected, let code = self.wifi.diagCode else { return }
                    self.wifiDiagSent = true
                    event("Wi-Fi 계속 안 닿음: \(code)")
                    self.send(type: Self.typeDiag, text: "wifi \(code)")
                }
            }
        }
    }

    private func setStatus(_ s: String, _ phase: Phase) {
        DispatchQueue.main.async { self.status = s; self.phase = phase }
        log(s)
    }

    @Published private(set) var blePhase = Phase.starting
    private func bleStatus(_ s: String, _ phase: Phase) {
        blePhase = phase
        if lanMode { log("블루투스: \(s)"); return }
        setStatus(s, phase)
    }

    private func setBle(_ up: Bool, name: String = "") {
        bleUp = up
        if !lanMode { connected = up; return }
        let was = connected
        connected = lanUp || up
        guard !lanUp else { return }
        if up {
            deviceName = LanClient.shared.laptopName.isEmpty ? name : LanClient.shared.laptopName
            setStatus("블루투스로 연결됨 — Wi-Fi로는 노트북에 안 닿음", .connected)
            if !was { retryPending() }
        } else if was {
            setStatus("연결 끊김 — 다시 찾는 중", .searching)
        }
    }

    func retryClassic() {
        guard !classicRetrying else { return }
        event("일반 블루투스 다시 연결 누름")
        classicRetrying = true
        send(type: Self.typeDiag, text: "classic retry")
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.classicRetrying = false }
    }

    func reconnect() {
        reconnecting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.reconnecting = false }
        refusedBle = []
        if lanMode {
            wifiStop = nil
            infoOld = false
            restartLan()
            if !bleUp, central != nil, central.state == .poweredOn { pairingPaused = false; failsBeforeReady = 0; find() }
            return
        }
        guard central != nil, central.state == .poweredOn else { return }
        pairingPaused = false
        failsBeforeReady = 0
        if let p = peripheral, p.state != .disconnected {
            central.cancelPeripheralConnection(p)
            return
        }
        find()
    }

    private var retryScheduled = false

    private var failsBeforeReady = 0
    private var pairingPaused = false

    private static func isPairingError(_ e: Error?) -> Bool {
        guard let e = e as NSError? else { return false }
        if e.domain == CBATTErrorDomain {
            return e.code == CBATTError.insufficientAuthentication.rawValue || e.code == CBATTError.insufficientEncryption.rawValue
        }
        if e.domain == CBErrorDomain {
            return e.code == CBError.peerRemovedPairingInformation.rawValue || e.code == CBError.encryptionTimedOut.rawValue
        }
        return false
    }

    private func failedBeforeReady(_ e: Error?) -> Bool {
        failsBeforeReady += 1
        guard Self.isPairingError(e) || failsBeforeReady >= 2 else { return false }
        pairingPaused = true
        event("페어링 안 돼 자동 연결 멈춤(\(failsBeforeReady)번, \(e?.localizedDescription ?? "오류 없음"))")
        bleStatus("노트북과 페어링이 필요해요", .needsPairing)
        return true
    }

    private func scheduleFind(after seconds: Double) {
        guard !retryScheduled, !pairingPaused else { return }
        retryScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            self.retryScheduled = false
            guard !self.bleOn, self.central != nil, self.central.state == .poweredOn else { return }
            self.find()
        }
    }

    private func find() {
        let near = central.retrieveConnectedPeripherals(withServices: [Self.serviceUUID]).filter { !refusedBle.contains($0.identifier) }
        if let p = near.first(where: { LanClient.shared.trusts(ble: $0.identifier) }) ?? near.first {
            log("시스템에 연결된 노트북 발견: \(p.name ?? "이름 없음")")
            use(p)
        } else {
            bleStatus("노트북 찾는 중 (노트북에서 PadLink가 켜져 있는지 확인)", .searching)
            central.scanForPeripherals(withServices: [Self.serviceUUID])
        }
    }

    private func use(_ p: CBPeripheral) {
        central.stopScan()
        peripheral = p
        p.delegate = self
        bleStatus("연결 중: \(Self.label(p))", .connecting)
        central.connect(p)
    }


    @Published private(set) var otherLaptop: OtherLaptop?
    private var refusedBle = Set<UUID>()

    private func onLan(_ text: String, ble id: UUID) {
        guard let info = LaptopInfo(text) else { log("노트북 Wi-Fi 정보가 이상함"); return }
        if LanClient.shared.accepts(info, ble: id) { takeLan(info, ble: id); return }
        let o = OtherLaptop(info: info, ble: id)
        if otherLaptop?.ble != id { event("블루투스로 붙은 기기가 아는 노트북과 다름(이름 \(o.name), 확인 번호 \(info.code)) — 바꿀지 물음") }
        if bleUp { setBle(false); bleDropped() }
        bleStatus("노트북이 맞는지 확인해야 해요", .otherLaptop)
        if otherLaptop != o { otherLaptop = o }
    }

    func scanned(_ info: LaptopInfo) {
        if LanClient.shared.accepts(info, ble: nil) { takeScanned(info); return }
        event("다른 노트북의 QR — 바꿀지 물음")
        otherLaptop = OtherLaptop(info: info, ble: nil)
    }

    func answerLaptop(_ o: OtherLaptop, change: Bool) {
        otherLaptop = nil
        event(change ? "노트북을 바꿈: \(o.name)" : "노트북을 안 바꿈")
        guard let id = o.ble else {
            if change { takeScanned(o.info) }
            return
        }
        if change { takeLan(o.info, ble: id); return }
        refusedBle.insert(id)
        if let p = peripheral, p.identifier == id, p.state != .disconnected { central.cancelPeripheralConnection(p) }
    }

    func askLaptopAgain() {
        let o = otherLaptop
        otherLaptop = nil
        DispatchQueue.main.async { if self.otherLaptop == nil { self.otherLaptop = o } }
    }

    private func takeScanned(_ info: LaptopInfo) {
        LanClient.shared.take(info, ble: nil)
        event("노트북 Wi-Fi 정보 받음(QR)")
        wifiStop = nil
        infoOld = false
        laptopKnown = LanClient.shared.ready
        restartLan()
        let speaker = Speaker.shared
        if speaker.on { speaker.set(false); speaker.set(true) }
    }

    private func takeLan(_ info: LaptopInfo, ble id: UUID) {
        let had = LanClient.shared.ready
        let oldPin = LanClient.shared.pin
        LanClient.shared.take(info, ble: id)
        let newPin = LanClient.shared.pin != oldPin
        if newPin { wifiStop = nil }
        infoOld = false
        if otherLaptop?.ble == id { otherLaptop = nil }
        if let p = peripheral, p.identifier == id { openBle(p) }
        laptopKnown = LanClient.shared.ready
        let name = LanClient.shared.laptopName
        if connected, !name.isEmpty { deviceName = name }
        let same = info.json == lastLanInfo && Date().timeIntervalSince(lastLanInfoAt) < 5
        if lanMode, !lanUp || newPin, LanClient.shared.ready, !same {
            lastLanInfo = info.json
            lastLanInfoAt = Date()
            event(had ? "노트북 Wi-Fi 정보 새로 받음(블루투스) — 다시 연결" : "노트북 Wi-Fi 정보 받음(블루투스, QR 없이)")
            restartLan()
        }
        checkWifi()
    }

    private func openBle(_ p: CBPeripheral) {
        guard bleOn, !bleUp else { return }
        blePhase = .connected
        DispatchQueue.main.async { Speaker.shared.wake("블루투스가 다시 붙음") }
        if lanMode {
            setBle(true, name: Self.label(p))
            log("블루투스 앱 통로 붙음: \(Self.label(p))")
            return
        }
        setBle(true)
        let known = LanClient.shared.laptopName
        deviceName = known.isEmpty ? Self.label(p) : known
        setStatus("연결됨: \(Self.label(p))", .connected)
        watchLock()
        sendLock(!UIApplication.shared.isProtectedDataAvailable)
        if let exp = AppExpiry.date { send(type: Self.typeDiag, text: "expire \(Int(exp.timeIntervalSince1970))") }
        sendScreen(force: true)
    }


    func send(type: UInt8, text: String) {
        if lanMode, let s = lanSend {
            let body = Data(text.utf8)
            var f = Data([type])
            withUnsafeBytes(of: UInt32(body.count).bigEndian) { f.append(contentsOf: $0) }
            f.append(body)
            s(f)
            return
        }
        sendBle(type: type, text: text)
    }

    func sendOverBluetooth(type: UInt8, text: String) -> Bool {
        guard bleReady else { return false }
        sendBle(type: type, text: text)
        return true
    }

    private func sendBle(type: UInt8, text: String) {
        guard let p = peripheral, let c = pipe, bleUp || type == Self.typeHello else {
            if type != Self.typeEvent { log("연결 안 됨 — 못 보냄") }
            return
        }
        let data = Data(text.utf8)
        let chunk = max(20, min(p.maximumWriteValueLength(for: .withResponse), 500)) - 2
        var off = 0
        repeat {
            let n = min(chunk, data.count - off)
            var flags: UInt8 = 0
            if off == 0 { flags |= Self.first }
            if off + n >= data.count { flags |= Self.last }
            var frame = Data([type, flags])
            frame.append(data.subdata(in: off..<(off + n)))
            p.writeValue(frame, for: c, type: .withResponse)
            off += n
        } while off < data.count
    }

    func sendPasteboardNow() -> Bool {
        if let m = pasteboardMedia() {
            lastChange = UIPasteboard.general.changeCount
            sendPasteboardMedia(m)
            return false
        }
        if UIPasteboard.general.hasImages {
            lastChange = UIPasteboard.general.changeCount
            sendPasteboardImage(background: false)
            return false
        }
        guard let s = UIPasteboard.general.string, !s.isEmpty else {
            log("\(me) 클립보드에 글이 없음")
            if !UIPasteboard.general.hasStrings { activity("클립보드에 보낼 내용이 없어요", error: true, text: true) }
            return false
        }
        lastChange = UIPasteboard.general.changeCount
        send(type: Self.typeClipboard, text: s)
        log("\(me) 클립보드 보냄(\(s.count)자)")
        activity("텍스트를 보냈어요 (\(s.count)자)", text: true)
        return true
    }

    private var unlockedAt = Date.distantPast
    private var unlockObserver: NSObjectProtocol?

    private var keepOnce = false

    private func checkPasteboard() {
        if unlockObserver == nil {
            unlockObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
                self?.unlockedAt = Date()
            }
        }
        guard UIApplication.shared.isProtectedDataAvailable, !pulling else { return }
        let pb = UIPasteboard.general
        let justUnlocked = Date().timeIntervalSince(unlockedAt) < 3
        if !justUnlocked, UIApplication.shared.applicationState == .active || pb.changeCount > 0 { frontChange = pb.changeCount }
        guard Permissions.shared.done else { return }
        if let l = late, l.front == pb.changeCount, lateTries < 5 {
            lateTries += 1
            putLate()
        }
        if keepOnce, connected, !justUnlocked, pb.changeCount == lastChange {
            keepOnce = false
            ClipKeep.shared.readOnce()
        }
        guard pb.changeCount != lastChange else { return }
        let was = lastChange
        lastChange = pb.changeCount
        if justUnlocked {
            event("잠금 해제 직후 클립보드 번호 변화(\(was) → \(lastChange)) — 읽지 않음")
            return
        }
        guard connected else { return }
        let bg = UIApplication.shared.applicationState != .active
        let types = pb.types
        if types.contains("com.apple.is-remote-clipboard") {
            event("\(me) 클립보드: 다른 기기에서 온 것이라 안 읽음")
            return
        }
        if types.contains(Self.ownMark) {
            ClipKeep.shared.moved(from: was)
            event("\(me) 클립보드: PadLink가 넣은 사진이라 안 읽음(\(was) → \(lastChange))")
            return
        }
        event("\(me) 클립보드 바뀜(\(was) → \(lastChange)): \(types.prefix(6).joined(separator: " "))")
        if mediaSending { recheckAfterMedia = true; event("\(me) 클립보드 바뀜 — 사진·영상 보내는 중이라 다 보낸 뒤 다시 봄"); return }
        if let m = pasteboardMedia() { sendPasteboardMedia(m); return }
        if pb.hasImages { sendPasteboardImage(background: bg); return }
        guard pb.hasStrings else { return }
        guard let s = pb.string else {
            event("\(me) 클립보드를 읽지 못함(\(Self.appState())) — 설정 > PadLink > 다른 앱에서 붙여넣기 > 허용")
            return
        }
        if bg { log("뒤에서 \(me) 클립보드 읽음") }
        ClipKeep.shared.read()
        guard !s.isEmpty, s != lastFromLaptop else { return }
        send(type: Self.typeClipboard, text: s)
        log("\(me) 클립보드 보냄(\(s.count)자)")
        activity("텍스트를 보냈어요 (\(s.count)자)", text: true)
    }


    static let ownMark = "com.padlink.own-image"

    static func ownImage(_ d: Data, type: String = "public.png") -> [String: Any] {
        [type: d, ownMark: Data([1])]
    }

    static func laptopOpens(_ d: Data) -> Bool {
        d.starts(with: [0x89, 0x50, 0x4E, 0x47]) || d.starts(with: [0xFF, 0xD8])
    }

    private func pasteboardImageData() -> Data? {
        let pb = UIPasteboard.general
        for t in ["public.png", "public.jpeg"] {
            if let d = pb.data(forPasteboardType: t) { return d }
        }
        return pb.image?.pngData()
    }

    private static let movieType = "public.movie"

    private func pasteboardMedia() -> [NSItemProvider]? {
        let pb = UIPasteboard.general
        guard pb.numberOfItems > 1 || !(pb.hasStrings || pb.hasImages) else { return nil }
        let ps = pb.itemProviders
        let media = ps.filter { $0.hasItemConformingToTypeIdentifier(Self.movieType) || $0.hasItemConformingToTypeIdentifier("public.image") }
        guard !media.isEmpty, media.count > 1 || media.contains(where: { $0.hasItemConformingToTypeIdentifier(Self.movieType) }) else { return nil }
        return Array(media.prefix(100))
    }

    private static func exportItem(_ p: NSItemProvider, to dir: URL, index: Int) async -> URL? {
        await withCheckedContinuation { (cont: CheckedContinuation<URL?, Never>) in
            if p.hasItemConformingToTypeIdentifier(movieType) {
                p.loadFileRepresentation(forTypeIdentifier: movieType) { url, _ in
                    guard let url else { cont.resume(returning: nil); return }
                    let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension.lowercased()
                    let dst = dir.appendingPathComponent("\(index).\(ext)")
                    do { try FileManager.default.copyItem(at: url, to: dst); cont.resume(returning: dst) }
                    catch { cont.resume(returning: nil) }
                }
                return
            }
            let direct = ["public.jpeg", "public.png"].first { p.registeredTypeIdentifiers.contains($0) }
            p.loadDataRepresentation(forTypeIdentifier: direct ?? "public.image") { data, _ in
                let out = direct == nil ? data.flatMap { UIImage(data: $0)?.jpegData(compressionQuality: 0.92) } : data
                guard let d = out else { cont.resume(returning: nil); return }
                let dst = dir.appendingPathComponent("\(index).\(direct == "public.png" ? "png" : "jpg")")
                do { try d.write(to: dst); cont.resume(returning: dst) } catch { cont.resume(returning: nil) }
            }
        }
    }

    private static func mediaText(_ files: [URL]) -> String {
        let v = files.filter { !["jpg", "png"].contains($0.pathExtension) }.count
        let p = files.count - v
        return [p > 0 ? "사진 \(p)장" : nil, v > 0 ? "영상 \(v)개" : nil].compactMap { $0 }.joined(separator: "·")
    }

    private var mediaSending = false
    private var recheckAfterMedia = false
    private var mediaIsRecheck = false
    private var lastMediaList: (list: String, at: Date)?

    private func sendPasteboardMedia(_ providers: [NSItemProvider]) {
        mediaSending = true
        let recheck = mediaIsRecheck
        mediaIsRecheck = false
        Task {
            defer {
                Task { @MainActor in
                    self.mediaSending = false
                    if self.recheckAfterMedia {
                        self.recheckAfterMedia = false
                        self.mediaIsRecheck = true
                        self.lastChange = -1
                    }
                }
            }
            let bt = await BackgroundTime("사진·영상 보내기")
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clip-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var files: [URL] = []
            for (i, p) in providers.enumerated() {
                if let u = await Self.exportItem(p, to: dir, index: i + 1) { files.append(u) }
            }
            guard !files.isEmpty else {
                event("\(self.me) 클립보드 사진·영상을 읽지 못함(\(providers.count)개)")
                activity("클립보드를 읽을 수 없어요. 설정 › PadLink › 다른 앱에서 붙여넣기를 허용으로 바꿔 주세요", error: true, text: true)
                await bt.end()
                return
            }
            let sizes = files.map { ((try? FileManager.default.attributesOfItem(atPath: $0.path)[.size]) as? NSNumber)?.int64Value ?? 0 }
            let total = sizes.reduce(0, +)
            let list = zip(sizes, files).map { "\($0).\($1.pathExtension)" }.joined(separator: ",")
            let what = Self.mediaText(files), kb = total / 1024
            if recheck, let l = await MainActor.run(body: { self.lastMediaList }), l.list == list, Date().timeIntervalSince(l.at) < 120 {
                event("\(what): 방금 보낸 묶음과 같아 안 보냄")
                await bt.end()
                return
            }
            await MainActor.run { self.lastMediaList = (list, Date()) }
            let t0 = Date()
            event("\(what) 보내기 시작(\(kb)KB, \(Self.appState()))")
            let m = self.begin(what, sending: true, size: total)
            defer { self.finish(m) }
            do {
                try await LanClient.shared.request("PUTM \(total) \(list)", body: .files(files), sent: { self.advance(m, $0) })
                event("\(self.me) \(what) 보냄(\(kb)KB, \(String(format: "%.1f", Date().timeIntervalSince(t0)))초)")
                activity("\(what)\(what.hasSuffix("개") ? "를" : "을") 보냈어요 (\(kb)KB)")
            } catch {
                event("\(what) 보내기 실패(\(Self.appState())): \(error.localizedDescription)")
                let them = "\(what)\(what.hasSuffix("개") ? "를" : "을")"
                var text = Self.failText("\(them) 보내지 못했어요", error)
                if case LanError.refused = error { text = "노트북 저장 공간이 부족해 \(them) 보내지 못했어요" }
                if case LanError.tooBig = error { text = "8GB가 넘어 \(them) 보낼 수 없어요" }
                activity(text, error: true)
            }
            await bt.end()
        }
    }

    private func sendPasteboardImage(background bg: Bool) {
        guard let d = pasteboardImageData() else {
            event("\(me) 클립보드 사진을 읽지 못함\(bg ? "(뒤에 있을 때)" : "") — 설정 > PadLink > 다른 앱에서 붙여넣기 > 허용")
            activity("클립보드를 읽을 수 없어요. 설정 › PadLink › 다른 앱에서 붙여넣기를 허용으로 바꿔 주세요", error: true, text: true)
            return
        }
        ClipKeep.shared.read()
        sendImage(d)
    }

    private func sendScreenshot(_ d: Data) {
        guard Self.laptopOpens(d) else { return }
        lastChange = UIPasteboard.general.changeCount
        guard connected else { unsentImage = (d, Date()); event("연결이 끊겨 스크린샷은 다시 붙으면 보냄"); return }
        sendImage(d)
    }

    private var lastImage: (data: Data, at: Date)?
    private var unsentImage: (data: Data, at: Date)?
    private var imageTask: Task<Void, Never>?
    private var imageSeq = 0

    private func sendImage(_ d: Data, retry: Bool = false) {
        if !retry, let l = lastImage, Date().timeIntervalSince(l.at) < 120, l.data == d {
            event("\(me) 사진이 방금 보내거나 받은 것과 같아 안 보냄")
            return
        }
        lastImage = (d, Date())
        guard wifiFirst || !bleCarry else { bleSendImage(d); return }
        if let old = imageTask { old.cancel(); event("새 사진이 와서 보내던 사진은 그만 보냄") }
        unsentImage = nil
        imageSeq += 1
        let seq = imageSeq
        imageTask = Task {
            defer { Task { @MainActor in if self.imageSeq == seq { self.imageTask = nil } } }
            let bt = await BackgroundTime("사진 보내기")
            let t0 = Date()
            event("사진 보내기 시작(\(d.count / 1024)KB, \(Self.appState())\(retry ? ", 다시" : ""))")
            do {
                try await LanClient.shared.request("PUT \(d.count)", body: .data(d))
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                event("\(self.me) 사진 보냄(\(d.count / 1024)KB, 연결 \(LanClient.shared.lastConnectMs)ms, 전체 \(ms)ms)")
                activity("사진을 보냈어요 (\(d.count / 1024)KB)")
            } catch {
                if Task.isCancelled { await bt.end(); return }
                event("사진 보내기 실패(\(Self.appState())): \(error.localizedDescription)")
                if await MainActor.run(body: { self.bleCarry && self.bleReady }) {
                    await MainActor.run { self.bleSendImage(d) }
                } else {
                    await MainActor.run { self.unsentImage = (d, Date()) }
                    activity(Self.failText("사진을 보내지 못했어요. Wi-Fi에 다시 연결되면 보낼게요", error), error: true)
                }
            }
            await bt.end()
        }
    }

    private func retryUnsentImage() {
        SendBox.shared.flush()
        guard let u = unsentImage else { return }
        unsentImage = nil
        guard Date().timeIntervalSince(u.at) < 60 else { return }
        event("못 보낸 사진 다시 보내기")
        sendImage(u.data, retry: true)
    }

    private func receiveImage(id: Int) {
        guard wifiFirst || !bleCarry else { askBle("img", id); return }
        Task {
            let bt = await BackgroundTime("사진 받기")
            event("사진 받기 시작(\(id), \(Self.appState()))")
            do {
                let d = try await LanClient.shared.fetch("GET \(id)")
                await MainActor.run {
                    let seen = self.lastChange, before = UIPasteboard.general.changeCount
                    let item = Self.ownImage(d)
                    UIPasteboard.general.setItems([item], options: [.localOnly: true])
                    self.lastChange = UIPasteboard.general.changeCount
                    self.lastImage = (d, Date())
                    if self.pendingImage == id { self.pendingImage = nil }
                    let kb = "\(d.count / 1024)KB"
                    self.settle(Late(item: item, name: "사진", size: kb,
                                     done: "사진을 받았어요. 바로 붙여넣을 수 있어요 (\(kb))", failed: "사진을 받지 못했어요",
                                     isText: false, front: self.frontChange, at: Date()), seen: seen, before: before)
                }
            } catch {
                if await MainActor.run(body: { self.bleCarry && self.bleReady }) {
                    event("Wi-Fi로 사진 못 받음(\(error.localizedDescription)) — 블루투스로")
                    await MainActor.run { self.askBle("img", id) }
                    await bt.end()
                    return
                }
                activity(Self.failText("사진을 받지 못했어요", error), error: true)
                await MainActor.run { self.pendingImage = id }
                event("노트북 사진 받기 실패(\(Self.appState())): \(error.localizedDescription) — 앞으로 열거나 VPN을 끄면 다시 받음")
                if case LanError.blocked = error { postNotice("노트북 사진을 받지 못했어요. LocalDevVPN을 끄거나 로컬 네트워크 권한을 켜면 바로 받아요") }
            }
            await bt.end()
        }
    }


    private struct PendingFile { let id: Int; let name: String; let size: Int64 }
    private var pendingImage: Int?
    private var pendingFiles: [PendingFile] = []
    private let pathMonitor = NWPathMonitor()
    private var lastVpn: Bool?

    private func retryPending() {
        retryUnsentImage()
        if let id = pendingImage {
            pendingImage = nil
            event("못 받은 사진 다시 받기")
            receiveImage(id: id)
        }
        let files = pendingFiles
        pendingFiles = []
        for f in files {
            event("못 받은 파일 다시 받기: \(f.name)")
            receiveFile(id: f.id, name: f.name, size: f.size)
        }
    }

    static func appState() -> String {
        let run = { () -> String in
            switch UIApplication.shared.applicationState {
            case .active: return "앞"
            case .inactive: return "비활성"
            case .background: return "뒤, \(Int(min(UIApplication.shared.backgroundTimeRemaining, 9999)))초 남음"
            @unknown default: return "?"
            }
        }
        return Thread.isMainThread ? run() : DispatchQueue.main.sync(execute: run)
    }

    private func receiveFile(id: Int, name: String, size: Int64) {
        let place = lanMode ? "나의 iPhone" : "나의 iPad"
        let pf = PendingFile(id: id, name: name, size: size)
        guard wifiFirst || !bleCarry else { askBle("file", id, file: pf); return }
        Task {
            let bt = await BackgroundTime("파일 받기")
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let url = Self.unique(dir.appendingPathComponent(Self.safeName(name)))
            let m = self.begin(name, sending: false, size: size)
            defer { self.finish(m) }
            do {
                FileManager.default.createFile(atPath: url.path, contents: nil)
                let h = try FileHandle(forWritingTo: url)
                defer { try? h.close() }
                event("파일 받기 시작: \(url.lastPathComponent)(\(size / 1024)KB, \(Self.appState()))")
                try await LanClient.shared.request("GETF \(id)", sink: { try h.write(contentsOf: $0); self.advance(m, $0.count) })
                event("파일 받음: \(url.lastPathComponent) — 「파일」 앱 › \(place) › PadLink")
                activity("\(url.lastPathComponent) 파일을 받았어요. 「파일」 앱의 PadLink 폴더에 있어요")
                await MainActor.run {
                    if UIApplication.shared.applicationState != .active {
                        postNotice("\(url.lastPathComponent) 파일을 받았어요")
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: url)
                if await MainActor.run(body: { self.bleCarry && self.bleReady }) {
                    event("Wi-Fi로 파일 못 받음(\(name), \(error.localizedDescription)) — 블루투스로")
                    await MainActor.run { self.askBle("file", id, file: pf) }
                    await bt.end()
                    return
                }
                activity(Self.failText("\(name) 파일을 받지 못했어요", error), error: true)
                await MainActor.run { self.pendingFiles.append(PendingFile(id: id, name: name, size: size)) }
                event("파일 받기 실패(\(name), \(Self.appState())): \(error.localizedDescription) — 앞으로 열거나 VPN을 끄면 다시 받음")
                if case LanError.blocked = error { postNotice("\(name) 파일을 받지 못했어요. LocalDevVPN을 끄거나 로컬 네트워크 권한을 켜면 바로 받아요") }
            }
            await bt.end()
        }
    }

    func sendFile(_ url: URL) {
        let tryWifi = wifiFirst || !bleCarry
        Task {
            let bt = await BackgroundTime("파일 보내기")
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                guard tryWifi else { throw LanError.unreachable }
                let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
                let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                let name = Data(url.lastPathComponent.utf8).base64EncodedString()
                event("파일 보내기 시작: \(url.lastPathComponent)(\(size / 1024)KB, \(Self.appState()))")
                let m = self.begin(url.lastPathComponent, sending: true, size: size)
                defer { self.finish(m) }
                try await LanClient.shared.request("PUTF \(size) \(name)", body: .file(url, size), sent: { self.advance(m, $0) })
                event("노트북으로 파일 보냄: \(url.lastPathComponent) (노트북 다운로드 › PadLink)")
                activity("\(url.lastPathComponent) 파일을 보냈어요")
            } catch {
                if tryWifi { event("파일 보내기 실패(\(url.lastPathComponent)): \(error.localizedDescription)") }
                if await MainActor.run(body: { self.bleCarry && self.bleReady }) {
                    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ble-" + UUID().uuidString)
                    do {
                        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
                        let copy = tmp.appendingPathComponent(url.lastPathComponent)
                        try FileManager.default.copyItem(at: url, to: copy)
                        await MainActor.run { self.bleSendFile(copy, cleanup: tmp) }
                    } catch {
                        try? FileManager.default.removeItem(at: tmp)
                        event("블루투스로 보내려던 파일을 읽지 못함(\(url.lastPathComponent)): \(error.localizedDescription)")
                        activity("\(url.lastPathComponent) 파일을 읽지 못해 보내지 못했어요", error: true)
                    }
                } else {
                    let name = url.lastPathComponent
                    activity(SendBox.refusedText(name, error) ?? Self.failText("\(name) 파일을 보내지 못했어요", error), error: true)
                }
            }
            await bt.end()
        }
    }

    private static func failText(_ what: String, _ error: Error) -> String {
        if case LanError.blocked = error {
            return "노트북에 연결할 수 없어요. LocalDevVPN을 끄거나 설정 › PadLink › 로컬 네트워크를 켜 주세요"
        }
        if case LanError.wrongLaptop = error {
            return "\(what). 내 노트북인지 확인할 수 없어 연결하지 않았어요"
        }
        if case LanError.tls = error {
            return "\(what). 노트북에 안전하게 연결할 수 없어요. 노트북에서 PadLink를 다시 실행해 주세요"
        }
        return "\(what). 노트북과 같은 Wi-Fi인지 확인해 주세요"
    }

    static func safeName(_ n: String) -> String {
        let s = (n as NSString).lastPathComponent.replacingOccurrences(of: ":", with: "_")
        return s.isEmpty || s == "." || s == ".." ? "받은 파일" : s
    }

    static func unique(_ url: URL) -> URL {
        guard FileManager.default.fileExists(atPath: url.path) else { return url }
        let stem = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        let dir = url.deletingLastPathComponent()
        var i = 2
        while true {
            let u = dir.appendingPathComponent(ext.isEmpty ? "\(stem) (\(i))" : "\(stem) (\(i)).\(ext)")
            if !FileManager.default.fileExists(atPath: u.path) { return u }
            i += 1
        }
    }

    private static func json(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }


    private var wifiFirst: Bool {
        if lanMode { return lanUp }
        guard LanClient.shared.ready else { return false }
        switch wifi {
        case .ok, .unknown, .checking: return true
        default: return false
        }
    }
    var bleReady: Bool { bleUp && pipe != nil }
    private var bleCarry: Bool { false }

    private static let bleMaxFile = 200 * 1024 * 1024
    private static let shrinkOver = 150 * 1024

    struct Transfer: Equatable { let text: String; let left: String; let value: Double; let sending: Bool; var done = false }
    @Published private(set) var transfer: Transfer?
    private var progressAt = Date.distantPast

    private final class Moving {
        let what: String, sending: Bool, size: Int64, started = Date()
        var done: Int64 = 0
        init(_ what: String, sending: Bool, size: Int64) { self.what = what; self.sending = sending; self.size = size }
    }
    private var moving: [Moving] = []

    private func begin(_ what: String, sending: Bool, size: Int64) -> Moving {
        let m = Moving(what, sending: sending, size: size)
        DispatchQueue.main.async { self.moving.append(m) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) { self.showTransfer(force: true) }
        return m
    }

    private func advance(_ m: Moving, _ n: Int) {
        DispatchQueue.main.async { m.done += Int64(n); self.showTransfer() }
    }

    private func finish(_ m: Moving) {
        DispatchQueue.main.async { self.moving.removeAll { $0 === m }; self.showTransfer(force: true) }
    }

    private func showTransfer(force: Bool = false) {
        guard force || Date().timeIntervalSince(progressAt) > 0.25 else { return }
        progressAt = Date()
        let list = moving.filter { Date().timeIntervalSince($0.started) > 1 }
        guard let first = list.first else { setTransfer(nil); return }
        let done = list.reduce(0) { $0 + $1.done }, size = max(1, list.reduce(0) { $0 + $1.size })
        let sending = list.allSatisfy(\.sending), mixed = !sending && list.contains(where: \.sending)
        let verb = mixed ? "주고받는 중" : sending ? "보내는 중" : "받는 중"
        setTransfer(Transfer(text: "\(list.count == 1 ? first.what : "파일 \(list.count)개") \(verb)",
                             left: Self.leftText(Double(done) / Double(size), Date().timeIntervalSince(first.started)),
                             value: min(1, Double(done) / Double(size)), sending: sending))
    }

    static func leftText(_ v: Double, _ sec: Double) -> String {
        guard v > 0.03, v < 1, sec > 3 else { return "" }
        let left = max(1, Int((sec / v - sec).rounded()))
        return left < 90 ? "\(left)초 남음" : "\(Int((Double(left) / 60).rounded()))분 남음"
    }

    private func setTransfer(_ t: Transfer?) {
        guard t != transfer else { return }
        if (t == nil) == (transfer == nil) { transfer = t } else { withAnimation(UI.move) { transfer = t } }
    }

    private func showProgress(_ verb: String, _ what: String, done: Int, size: Int, started: Date, force: Bool = false) {
        guard force || Date().timeIntervalSince(progressAt) > 0.5 else { return }
        progressAt = Date()
        let v = size > 0 ? Double(done) / Double(size) : 0
        setTransfer(Transfer(text: "블루투스로 \(what) \(verb)", left: Self.leftText(v, Date().timeIntervalSince(started)), value: v, sending: verb == "보내는 중"))
    }

    private final class InTransfer {
        let t: UInt16, kind: String, name: String, fmt: String, size: Int
        var got = 0
        var data = Data()
        var handle: FileHandle?
        var url: URL?
        let started = Date()
        init(t: UInt16, kind: String, name: String, fmt: String, size: Int) {
            self.t = t; self.kind = kind; self.name = name; self.fmt = fmt; self.size = size
        }
    }

    private final class OutTransfer {
        let t: UInt16, kind: String, name: String, size: Int, what: String
        let read: (Int, Int) -> Data?
        let cleanup: () -> Void
        var off = 0
        var pumping = false
        var finished = false
        let started = Date()
        var bt: BackgroundTime?
        init(t: UInt16, kind: String, name: String, size: Int, what: String, read: @escaping (Int, Int) -> Data?, cleanup: @escaping () -> Void) {
            self.t = t; self.kind = kind; self.name = name; self.size = size; self.what = what; self.read = read; self.cleanup = cleanup
        }
    }

    private var inT: [UInt16: InTransfer] = [:]
    private var askedFiles: [Int: PendingFile] = [:]
    private var askedImage: Int?
    private var outQueue: [OutTransfer] = []
    private var outCur: OutTransfer?
    private var outSeq: UInt16 = 0


    private func askBle(_ kind: String, _ id: Int, file: PendingFile? = nil) {
        if let f = file { askedFiles[id] = f } else { askedImage = id }
        event("블루투스로 \(kind == "img" ? "사진" : "파일") 달라고 함(\(id), Wi-Fi \(lanMode ? (lanUp ? "붙음" : "없음") : "\(wifi)"))")
        activity("Wi-Fi에 연결되지 않아 블루투스로 받는 중이에요")
        sendBle(type: Self.typeAsk, text: "\(kind) \(id)")
    }

    private func onStart(_ o: [String: Any]) {
        guard let t = (o["t"] as? NSNumber)?.uint16Value, let kind = o["k"] as? String,
              let size = (o["size"] as? NSNumber)?.intValue, size > 0 else { return }
        let x = InTransfer(t: t, kind: kind, name: o["name"] as? String ?? "받은 파일", fmt: o["fmt"] as? String ?? "", size: size)
        if kind == "file" {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ble-in-\(t)-" + UUID().uuidString)
            FileManager.default.createFile(atPath: tmp.path, contents: nil)
            guard let h = try? FileHandle(forWritingTo: tmp) else { sendBle(type: Self.typeResult, text: "\(t) fail open"); return }
            try? h.truncate(atOffset: UInt64(size))
            x.handle = h
            x.url = tmp
        } else {
            x.data = Data(count: size)
        }
        inT[t] = x
        showProgress("받는 중", kind == "img" ? "사진" : x.name, done: 0, size: size, started: x.started, force: true)
        event("블루투스로 받기 시작: \(kind == "img" ? "사진" : x.name)(\(size / 1024)KB, \(Self.appState()))")
    }

    private func onPiece(_ f: Data) {
        let b = [UInt8](f)
        guard b.count >= 8 else { return }
        let t = UInt16(b[2]) << 8 | UInt16(b[3])
        let off = Int(b[4]) << 24 | Int(b[5]) << 16 | Int(b[6]) << 8 | Int(b[7])
        let n = b.count - 8
        guard let x = inT[t], off + n <= x.size else { return }
        if let h = x.handle {
            do { try h.seek(toOffset: UInt64(off)); try h.write(contentsOf: b[8...]) } catch { failIn(x, "쓰기 실패"); return }
        } else {
            x.data.replaceSubrange(off..<(off + n), with: b[8...])
        }
        x.got += n
        showProgress("받는 중", x.kind == "img" ? "사진" : x.name, done: x.got, size: x.size, started: x.started)
        if x.got >= x.size { finishIn(x) }
    }

    private func finishIn(_ x: InTransfer) {
        inT[x.t] = nil
        if inT.isEmpty, outCur == nil { setTransfer(nil) }
        let sec = max(0.1, Date().timeIntervalSince(x.started))
        let speed = "\(x.size / 1024)KB, \(Int(sec))초"
        if x.kind == "img" {
            UIPasteboard.general.setItems([Self.ownImage(x.data, type: x.fmt == "jpeg" ? "public.jpeg" : "public.png")], options: [.localOnly: true])
            lastChange = UIPasteboard.general.changeCount
            ClipKeep.shared.put(Self.ownImage(x.data, type: x.fmt == "jpeg" ? "public.jpeg" : "public.png"), local: true)
            if let id = askedImage, pendingImage == id { pendingImage = nil }
            askedImage = nil
            event("노트북 사진 받음(블루투스, \(speed))")
            activity("사진을 받았어요. 바로 붙여넣을 수 있어요 (블루투스, \(speed))")
        } else {
            try? x.handle?.close()
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let dest = Self.unique(dir.appendingPathComponent(Self.safeName(x.name)))
            do {
                try FileManager.default.moveItem(at: x.url!, to: dest)
            } catch {
                failIn(x, "옮기기 실패")
                return
            }
            if let k = askedFiles.first(where: { $0.value.name == x.name })?.key { askedFiles[k] = nil }
            event("파일 받음(블루투스, \(speed)): \(dest.lastPathComponent)")
            activity("\(dest.lastPathComponent) 파일을 받았어요. 「파일」 앱의 PadLink 폴더에 있어요")
            if UIApplication.shared.applicationState != .active { postNotice("\(dest.lastPathComponent) 파일을 받았어요") }
        }
        sendBle(type: Self.typeResult, text: "\(x.t) ok")
    }

    private func failIn(_ x: InTransfer, _ why: String) {
        inT[x.t] = nil
        if inT.isEmpty, outCur == nil { setTransfer(nil) }
        try? x.handle?.close()
        if let u = x.url { try? FileManager.default.removeItem(at: u) }
        event("블루투스로 받기 실패(\(x.name)): \(why)")
        activity("\(x.kind == "img" ? "사진을" : "\(x.name) 파일을") 받지 못했어요. 다시 시도해 주세요", error: true)
        if bleReady { sendBle(type: Self.typeResult, text: "\(x.t) fail \(why)") }
    }


    private func bleSendImage(_ d: Data) {
        var data = d, name = "image.png"
        if d.count > Self.shrinkOver, let j = UIImage(data: d)?.jpegData(compressionQuality: 0.7), j.count < d.count {
            data = j
            name = "image.jpg"
        }
        enqueueOut(kind: "img", name: name, size: data.count, what: "사진", read: { off, n in data.subdata(in: off..<(off + n)) }, cleanup: {})
    }

    private func bleSendFile(_ url: URL, cleanup dir: URL) {
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
        let drop = { try? FileManager.default.removeItem(at: dir); return }
        guard size > 0 else { drop(); activity("빈 파일은 보내지 않아요(\(url.lastPathComponent))", error: true); return }
        guard size <= Self.bleMaxFile else {
            drop()
            activity("200MB가 넘는 파일은 Wi-Fi로만 보낼 수 있어요. 노트북과 같은 Wi-Fi에 연결해 주세요", error: true)
            return
        }
        guard let h = try? FileHandle(forReadingFrom: url) else { drop(); activity("파일을 읽지 못했어요(\(url.lastPathComponent))", error: true); return }
        enqueueOut(kind: "file", name: url.lastPathComponent, size: size, what: url.lastPathComponent, read: { off, n in
            try? h.seek(toOffset: UInt64(off))
            return try? h.read(upToCount: n)
        }, cleanup: { try? h.close(); drop() })
    }

    private func enqueueOut(kind: String, name: String, size: Int, what: String, read: @escaping (Int, Int) -> Data?, cleanup: @escaping () -> Void) {
        outSeq &+= 1
        if outSeq == 0 { outSeq = 1 }
        outQueue.append(OutTransfer(t: outSeq, kind: kind, name: name, size: size, what: what, read: read, cleanup: cleanup))
        startNextOut()
    }

    private func startNextOut() {
        guard outCur == nil, !outQueue.isEmpty else { return }
        let o = outQueue.removeFirst()
        guard bleReady else { failOut(o, "블루투스 연결 없음"); startNextOut(); return }
        outCur = o
        MainActor.assumeIsolated { o.bt = BackgroundTime("블루투스 보내기") }
        let name = o.name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        event("블루투스로 보내기 시작: \(o.what)(\(o.size / 1024)KB, \(Self.appState()))")
        activity("Wi-Fi에 연결되지 않아 블루투스로 보내는 중이에요")
        showProgress("보내는 중", o.what, done: 0, size: o.size, started: o.started, force: true)
        sendBle(type: Self.typeStart, text: "{\"t\":\(o.t),\"k\":\"\(o.kind)\",\"name\":\"\(name)\",\"size\":\(o.size)}")
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.outCur === o, !o.pumping, o.off == 0 else { return }
            self.failOut(o, "노트북이 답하지 않음")
        }
    }

    private func pumpOut() {
        guard let o = outCur, o.pumping, let p = peripheral, let c = pipe else { return }
        let chunk = max(20, p.maximumWriteValueLength(for: .withoutResponse)) - 8
        while o.off < o.size, p.canSendWriteWithoutResponse {
            let n = min(chunk, o.size - o.off)
            guard let d = o.read(o.off, n), d.count == n else { failOut(o, "파일 읽기 실패"); return }
            var f = Data([Self.typePiece, Self.first | Self.last, UInt8(o.t >> 8), UInt8(o.t & 0xff)])
            withUnsafeBytes(of: UInt32(o.off).bigEndian) { f.append(contentsOf: $0) }
            f.append(d)
            p.writeValue(f, for: c, type: .withoutResponse)
            o.off += n
        }
        showProgress("보내는 중", o.what, done: o.off, size: o.size, started: o.started)
        guard o.off >= o.size else { return }
        o.pumping = false
        event("블루투스 조각 다 보냄(\(o.what)) — 노트북 확인 기다림")
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, self.outCur === o, !o.finished else { return }
            self.failOut(o, "노트북이 다 받지 못함")
        }
    }

    private func onResult(_ text: String) {
        let a = text.split(separator: " ").map(String.init)
        guard a.count >= 2 else { return }
        if a[0] == "no" {
            let id = a.count > 2 ? Int(a[2]) ?? -1 : -1
            let why = a.count > 3 ? a[3] : ""
            if a[1] == "img" { askedImage = nil } else { askedFiles[id] = nil }
            event("노트북이 블루투스로 못 줌: \(text)")
            activity(why == "big" ? "200MB가 넘는 파일은 Wi-Fi로만 받을 수 있어요. 노트북과 같은 Wi-Fi에 연결해 주세요"
                                  : "노트북에서 \(a[1] == "img" ? "사진을" : "파일을") 찾을 수 없어요", error: true)
            return
        }
        guard let t = UInt16(a[0]) else { return }
        guard let o = outCur, o.t == t else { return }
        switch a[1] {
        case "start":
            if let p = peripheral {
                event("블루투스 조각 \(p.maximumWriteValueLength(for: .withoutResponse))바이트(응답 있는 쓰기 \(p.maximumWriteValueLength(for: .withResponse)))")
            }
            o.pumping = true
            pumpOut()
        case "ok":
            o.finished = true
            let sec = max(0.1, Date().timeIntervalSince(o.started))
            event("블루투스로 보냄: \(o.what)(\(o.size / 1024)KB, \(Int(sec))초)")
            activity("\(o.kind == "img" ? "사진을" : "\(o.what) 파일을") 보냈어요 (블루투스, \(o.size / 1024)KB, \(Int(sec))초)")
            endOut(o)
        default:
            if a.count > 2, a[2] == "dup" {
                event("같은 사진을 다른 기기가 이미 보내 그만둠")
                activity("같은 사진을 다른 기기가 이미 보내고 있어요")
                endOut(o)
                return
            }
            failOut(o, "노트북: \(a.dropFirst(2).joined(separator: " "))")
        }
    }

    private func failOut(_ o: OutTransfer, _ why: String) {
        event("블루투스로 보내기 실패(\(o.what)): \(why)")
        activity("\(o.kind == "img" ? "사진을" : "\(o.what) 파일을") 보내지 못했어요. 다시 시도해 주세요", error: true)
        endOut(o)
    }

    private func endOut(_ o: OutTransfer) {
        o.finished = true
        o.pumping = false
        o.cleanup()
        MainActor.assumeIsolated { o.bt?.end() }
        o.bt = nil
        if outCur === o { outCur = nil }
        if inT.isEmpty, outQueue.isEmpty { setTransfer(nil) }
        startNextOut()
    }

    private func bleDropped() {
        for x in inT.values { failIn(x, "블루투스 끊김") }
        if let id = askedImage { pendingImage = id; askedImage = nil }
        for f in askedFiles.values where !pendingFiles.contains(where: { $0.id == f.id }) { pendingFiles.append(f) }
        askedFiles = [:]
        if let o = outCur { failOut(o, "블루투스 끊김") }
        while let o = outQueue.first { outQueue.removeFirst(); failOut(o, "블루투스 끊김") }
    }


    private func handle(frame: Data, from id: UUID) {
        guard frame.count >= 2 else { return }
        let type = frame[frame.startIndex], flags = frame[frame.startIndex + 1]
        guard bleUp || type == Self.typeLan else { return }
        if type == Self.typePiece { onPiece(Data(frame)); return }
        if flags & Self.first != 0 { rx = Data(); rxType = type }
        rx.append(frame.subdata(in: (frame.startIndex + 2)..<frame.endIndex))
        guard flags & Self.last != 0 else { return }
        let text = String(decoding: rx, as: UTF8.self)
        rx = Data()
        if rxType == Self.typeLan { onLan(text, ble: id) } else if bleUp { deliver(type: rxType, text: text) }
    }

    private struct Late {
        let item: [String: Any]
        let name: String
        let size: String
        let done: String
        let failed: String
        let isText: Bool
        let front: Int?
        let at: Date
    }
    private var late: Late?
    private var lateTries = 0

    private func settle(_ l: Late, seen: Int, before: Int, local: Bool = true) {
        let ok = lastChange != before
        let nums = ok ? "" : ", 번호 앞에서 \(Self.num(l.front))·감시 \(seen)·지금 \(before)"
        event("노트북 \(l.name) 받음(\(l.size), \(Self.appState())\(nums)) — 넣기 \(ok ? "됨" : "안 됨")")
        if ok {
            frontChange = lastChange
            ClipKeep.shared.put(l.item, local: local)
            activity(l.done, text: l.isText)
        } else {
            if late == nil { late = l; lateTries = 0 }
            activity(l.failed, error: true, text: l.isText, quiet: UIApplication.shared.applicationState != .active)
        }
    }

    private static func num(_ n: Int?) -> String { n.map { "\($0)" } ?? "모름" }

    private func putLate() {
        guard let l = late else { return }
        let pb = UIPasteboard.general
        let now = pb.changeCount, sec = Int(Date().timeIntervalSince(l.at))
        let nums = "\(l.size), \(sec)초 뒤, 번호 앞에서 \(Self.num(l.front)) → 지금 \(now)"
        guard (0..<300).contains(sec) else {
            late = nil
            event("못 넣은 노트북 \(l.name): 오래돼 버림(\(nums))")
            return
        }
        guard now == l.front else {
            event("못 넣은 노트북 \(l.name): 번호가 달라 안 넣음(\(nums))")
            return
        }
        pb.setItems([l.item], options: [.localOnly: true])
        lastChange = pb.changeCount
        let ok = lastChange != now
        event("못 넣은 노트북 \(l.name) 다시 넣기 \(ok ? "됨" : "안 됨")(\(nums))")
        guard ok else { return }
        late = nil
        frontChange = lastChange
        ClipKeep.shared.put(l.item, local: true)
        if let d = l.item["public.png"] as? Data { lastImage = (d, Date()) }
        activity(l.done, text: l.isText)
    }

    func keepDragged(_ text: String) {
        lastFromLaptop = text
        let seen = lastChange, before = UIPasteboard.general.changeCount
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
        lastChange = UIPasteboard.general.changeCount
        late = nil
        settle(Late(item: ["public.utf8-plain-text": text], name: "클립보드", size: "\(text.count)자",
                    done: "텍스트를 받았어요 (\(text.count)자)", failed: "텍스트를 받지 못했어요",
                    isText: true, front: frontChange, at: Date()), seen: seen, before: before)
    }

    func putDropped(_ items: [NSItemProvider]) -> Bool {
        for p in items {
            p.registerDataRepresentation(forTypeIdentifier: Self.ownMark, visibility: .all) { done in
                done(Data([1]), nil)
                return nil
            }
        }
        let pb = UIPasteboard.general, before = pb.changeCount
        pb.setItemProviders(items, localOnly: true, expirationDate: nil)
        lastChange = pb.changeCount
        late = nil
        guard lastChange != before else { return false }
        frontChange = lastChange
        ClipKeep.shared.put(files: items)
        return true
    }

    private func deliver(type: UInt8, text: String) {
        switch type {
        case Self.typeClipboard:
            lastFromLaptop = text
            let seen = lastChange, before = UIPasteboard.general.changeCount
            UIPasteboard.general.string = text
            lastChange = UIPasteboard.general.changeCount
            late = nil
            settle(Late(item: ["public.utf8-plain-text": text], name: "클립보드", size: "\(text.count)자",
                        done: "텍스트를 받았어요 (\(text.count)자)", failed: "텍스트를 받지 못했어요",
                        isText: true, front: frontChange, at: Date()), seen: seen, before: before, local: false)
        case Self.typeHello:
            log("노트북 hello: \(text)")
        case Self.typeDiag:
            if text == "orient?" { sendOrientation(); return }
            if text == "send 0" { DispatchQueue.main.async { Speaker.shared.laptopEndedSend() }; return }
            if text.hasPrefix("airvol set "), let p = Int(text.dropFirst(11)) { DispatchQueue.main.async { AirPlayVolume.shared.laptopSet(p) }; return }
            if text.hasPrefix("speaker 1 ") {
                let models = text.split(separator: " ").dropFirst(2)
                if models.contains(where: { Speaker.model.hasPrefix(String($0)) }) { DispatchQueue.main.async { Speaker.shared.laptopWantsOn() } }
                return
            }
            if text.hasPrefix("speaker 0 ") {
                let models = text.split(separator: " ").dropFirst(2)
                if models.contains(where: { Speaker.model.hasPrefix(String($0)) }) { DispatchQueue.main.async { Speaker.shared.laptopWantsOff() } }
                return
            }
            log("노트북 진단: \(text)")
            if text.hasPrefix("hid ") { let ok = text == "hid 1"; DispatchQueue.main.async { self.hidOk = ok } }
            if text.hasPrefix("classic ") { let ok = text == "classic 1"; DispatchQueue.main.async { self.classicOk = ok } }
        case Self.typeLan:
            break
        case Self.typeImage:
            if let id = Self.json(text)["id"] as? Int {
                event("사진 알림 받음(\(id))")
                late = nil
                receiveImage(id: id)
            }
        case Self.typeFile:
            let o = Self.json(text)
            if let id = o["id"] as? Int, let name = o["name"] as? String {
                event("파일 알림 받음(\(id))")
                receiveFile(id: id, name: name, size: (o["size"] as? NSNumber)?.int64Value ?? 0)
            }
        case Self.typeDrag:
            let o = Self.json(text)
            DispatchQueue.main.async { DragIn.shared.handle(o) }
        case Self.typeStart:
            onStart(Self.json(text))
        case Self.typeResult:
            onResult(text)
        default:
            log("모르는 종류 \(type)")
        }
    }


    private var lanTask: Task<Void, Never>?
    private var lastLanInfo = ""
    private var lastLanInfoAt = Date.distantPast
    private var lanSend: ((Data) -> Void)?
    private var lanBuf = Data()
    private var lanGen = 0
    private var lastLanRx = Date()

    func startLan() {
        guard lanMode, lanTask == nil else { return }
        guard LanClient.shared.ready else { setStatus("노트북 QR을 찍어 주세요", .searching); return }
        lanGen += 1
        let gen = lanGen
        if !bleUp { setStatus("노트북에 연결하는 중", .connecting) }
        lanTask = Task { [weak self] in
            await Permissions.shared.waitUntilDone()
            var wait: UInt64 = 1
            var cuts = 0
            while !Task.isCancelled {
                guard let self else { return }
                var old: Bool?
                do {
                    try await LanClient.shared.stream("LINK 1 iPhone", noDelay: true, onOpen: { send in
                        DispatchQueue.main.async { if gen == self.lanGen { self.lanOpened(send) } }
                    }) { d in
                        DispatchQueue.main.async { if gen == self.lanGen { self.lanFeed(d) } }
                    }
                    wait = 1
                } catch is CancellationError {
                    return
                } catch {
                    log("노트북 연결 안 됨: \(error.localizedDescription)")
                    switch error {
                    case LanError.refused:
                        if LanClient.shared.pin.isEmpty { old = true }
                    case LanError.noAnswer:
                        cuts += 1
                        if cuts > 1 { old = true }
                    default:
                        cuts = 0
                        old = false
                    }
                }
                let found = old
                await MainActor.run {
                    guard gen == self.lanGen else { return }
                    self.lanClosed()
                    if let found, self.infoOld != found { self.infoOld = found }
                }
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
                let bleOn = await MainActor.run { self.bleUp }
                let cap: UInt64 = bleOn ? 30 : 8
                wait = min(wait * 2, cap)
            }
        }
    }

    func restartLan() {
        guard lanMode else { return }
        lanTask?.cancel()
        lanTask = nil
        lanGen += 1
        lanClosed()
        startLan()
    }

    private func lanOpened(_ sender: @escaping (Data) -> Void) {
        lanSend = sender
        lanBuf = Data()
        lastLanRx = Date()
        lanUp = true
        infoOld = false
        connected = true
        wifi = .ok
        let name = LanClient.shared.laptopName
        deviceName = name.isEmpty ? "노트북" : name
        setStatus("연결됨: \(deviceName)", .connected)
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        send(type: Self.typeHello, text: "{\"app\":\"PadLinkPhone\",\"ver\":\"\(ver)\"}")
        retryPending()
        sendScreen(force: true)
    }

    private func lanClosed() {
        let was = lanUp
        lanUp = false
        lanSend = nil
        lanBuf = Data()
        connected = bleUp
        wifi = .unknown
        if bleUp {
            if was { setBle(true) }
        } else if was {
            setStatus("연결 끊김 — 다시 찾는 중", .searching)
        }
    }

    private func lanFeed(_ d: Data) {
        lastLanRx = Date()
        lanBuf.append(d)
        while lanBuf.count >= 5 {
            let h = [UInt8](lanBuf.prefix(5))
            let len = Int(h[1]) << 24 | Int(h[2]) << 16 | Int(h[3]) << 8 | Int(h[4])
            guard len <= 512 * 1024 else { event("노트북에서 온 내용이 이상함(\(len)) — 다시 연결"); restartLan(); return }
            guard lanBuf.count >= 5 + len else { return }
            let body = Data(lanBuf.dropFirst(5).prefix(len))
            lanBuf = Data(lanBuf.dropFirst(5 + len))
            if h[0] != 0 { deliver(type: h[0], text: String(decoding: body, as: UTF8.self)) }
        }
    }

    private func checkLanAlive() {
        guard lanMode, lanUp, Date().timeIntervalSince(lastLanRx) > 50 else { return }
        event("노트북 응답 없음 — 다시 연결")
        restartLan()
    }
}

extension Link: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        Permissions.shared.bluetoothAnswered()
        switch c.state {
        case .poweredOn: find()
        case .unauthorized: bleStatus("블루투스 권한이 없어요. 설정 › PadLink › 블루투스를 켜 주세요", .btDenied)
        case .poweredOff: bleStatus("블루투스가 꺼져 있어요", .btOff)
        default: bleStatus("블루투스 상태: \(c.state.rawValue)", .starting)
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard !refusedBle.contains(p.identifier) else { return }
        log("검색으로 노트북 발견: \(p.name ?? "이름 없음")")
        use(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        bleStatus("서비스 찾는 중", .connecting)
        p.discoverServices([Self.serviceUUID])
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        if failedBeforeReady(error) { return }
        bleStatus("연결 실패: \(error?.localizedDescription ?? "")", .searching)
        scheduleFind(after: 3)
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        let wasReady = bleOn
        bleOn = false
        if otherLaptop?.ble == p.identifier { otherLaptop = nil }
        if !lanMode { wifi = .unknown }
        wifiDiagSent = false
        hidOk = true
        pipe = nil
        setBle(false)
        bleDropped()
        if !wasReady, blePhase != .noService, failedBeforeReady(error) { return }
        bleStatus("연결 끊김\(error.map { "(\($0.localizedDescription))" } ?? "") — 다시 찾는 중", .searching)
        scheduleFind(after: 2)
    }
}

extension Link: CBPeripheralDelegate {
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == Self.serviceUUID }) else {
            bleStatus("노트북 PadLink 앱 서비스를 기다리는 중(노트북 PadLink가 켜져 있는지 확인)", .noService)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, !self.bleOn, self.peripheral === p, p.state == .connected else { return }
                p.discoverServices([Self.serviceUUID])
            }
            return
        }
        p.discoverCharacteristics([Self.pipeUUID], for: s)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard let c = s.characteristics?.first(where: { $0.uuid == Self.pipeUUID }) else {
            bleStatus("특성을 찾지 못함: \(error?.localizedDescription ?? "")", .noService)
            return
        }
        pipe = c
        p.setNotifyValue(true, for: c)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        if let error {
            if Self.isPairingError(error) {
                failsBeforeReady = 1
                if failedBeforeReady(error) { central.cancelPeripheralConnection(p) }
                return
            }
            bleStatus("알림 켜기 실패: \(error.localizedDescription)", .noService); return
        }
        failsBeforeReady = 0
        pairingPaused = false
        bleOn = true
        keepOnce = !lanMode
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let app = lanMode ? "PadLinkPhone" : "PadLinkPad"
        let can = lanMode ? "" : ",\"drag\":4"
        sendBle(type: Self.typeHello, text: "{\"app\":\"\(app)\",\"ver\":\"\(ver)\"\(can)}")
        if LanClient.shared.trusts(ble: p.identifier) { openBle(p); return }
        bleStatus("처음 보는 블루투스 기기라 노트북이 맞는지 확인하는 중", .connecting)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.bleOn, !self.bleUp, self.otherLaptop == nil, self.peripheral === p else { return }
            event("처음 보는 블루투스 기기에서 노트북 정보가 안 옴")
            self.bleStatus("노트북에서 정보가 안 옴", .noService)
        }
    }

    private static var lastScreen = ""
    private static var screenObs: NSObjectProtocol?

    func sendScreen(force: Bool = false) {
        if Self.screenObs == nil {
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            Self.screenObs = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.sendScreen() }
            }
        }
        let b = UIScreen.main.bounds
        let s = "screen \(Int(b.width)) \(Int(b.height))"
        guard force || s != Self.lastScreen else { return }
        Self.lastScreen = s
        send(type: Self.typeDiag, text: s)
    }

    private func sendOrientation() {
        DispatchQueue.main.async {
            guard UIDevice.current.userInterfaceIdiom == .phone else { return }
            PhoneOrientation.read { [weak self] wide, why in
                guard let self, let wide else { return }
                self.send(type: Self.typeDiag, text: "orient \(wide ? 1 : 0) \(PhoneOrientation.model) \(why)")
            }
        }
    }

    private func watchLock() {
        guard lockObservers.isEmpty else { return }
        let nc = NotificationCenter.default
        lockObservers = [
            nc.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main) { [weak self] _ in self?.sendLock(true) },
            nc.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in self?.sendLock(false) },
        ]
    }
    private func sendLock(_ locked: Bool) {
        log("화면 \(locked ? "잠김" : "풀림") 알림")
        send(type: Self.typeLock, text: locked ? "1" : "0")
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard let v = c.value else { return }
        handle(frame: v, from: p.identifier)
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        if let error { log("보내기 실패: \(error.localizedDescription)") }
    }

    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) {
        pumpOut()
    }

    func peripheral(_ p: CBPeripheral, didModifyServices invalidated: [CBService]) {
        log("노트북 서비스가 바뀜(\(invalidated.count)개)")
        if invalidated.contains(where: { $0.uuid == Self.serviceUUID }) {
            pipe = nil
            bleOn = false
            if otherLaptop?.ble == p.identifier { otherLaptop = nil }
            setBle(false)
            bleDropped()
            bleStatus("노트북 PadLink 앱 서비스가 사라짐 — 다시 찾는 중", .noService)
        }
        if !bleOn { p.discoverServices([Self.serviceUUID]) }
    }
}

func postNotice(_ body: String) {
    let c = UNMutableNotificationContent()
    c.title = "PadLink"
    c.body = body
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil), withCompletionHandler: nil)
}


final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    @MainActor init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            event("뒤 시간 다 씀: \(name)")
            self?.end()
        }
    }

    @MainActor func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
