import CryptoKit
import Foundation
import Network
import Security

enum LanError: Error, LocalizedError {
    case notReady, unreachable, blocked, refused, declined, tooBig, noAnswer, closed, timeout, bad, wrongLaptop, tls
    var errorDescription: String? {
        switch self {
        case .declined: return "노트북이 거절함(노트북 연결 정보가 옛것일 수 있음)"
        case .tooBig: return "파일이 너무 커서 노트북이 거절함"
        case .noAnswer: return "연결은 됐는데 노트북이 답 없이 끊음(토큰이 바뀌었을 수 있음)"
        case .tls: return "노트북에는 닿았는데 암호화 연결을 못 엶"
        case .wrongLaptop: return "저장해 둔 노트북과 달라서 붙지 않음(인증서 지문이 다름)"
        case .blocked: return "노트북에 닿지 않음(Network is down) — LocalDevVPN을 끄거나 설정 › PadLink › 로컬 네트워크를 켜면 바로 받음"
        case .notReady: return "노트북 Wi-Fi 정보를 아직 못 받음"
        case .unreachable: return "노트북에 Wi-Fi로 닿지 않음(같은 Wi-Fi인지, 노트북 방화벽 허용했는지 확인)"
        case .refused: return "노트북이 거절함"
        case .closed: return "연결이 끊김"
        case .timeout: return "시간 초과"
        case .bad: return "응답 형식이 이상함"
        }
    }
}

enum LanReach { case unknown, checking, ok, unreachable, blocked, routerBlocked, otherNetwork, noWifi, wrongLaptop, tlsFailed }

extension LanReach {
    var diagCode: String? {
        switch self {
        case .routerBlocked: return "router"
        case .otherNetwork: return "other"
        case .noWifi: return "nowifi"
        case .blocked: return "vpn"
        case .unreachable: return "unknown"
        case .wrongLaptop: return "cert"
        case .tlsFailed: return "tls"
        case .unknown, .checking, .ok: return nil
        }
    }
    var isBad: Bool { diagCode != nil }
    var isStop: Bool { self == .wrongLaptop || self == .tlsFailed }
    var advice: String? {
        switch self {
        case .blocked: return "LocalDevVPN을 끄거나 설정 › PadLink › 로컬 네트워크를 켜 주세요"
        case .routerBlocked: return "공유기가 기기 간 연결을 막고 있어요. 공유기를 다시 시작하거나 iPhone 개인용 핫스팟을 사용해 주세요"
        case .otherNetwork: return "노트북과 다른 Wi-Fi에 연결되어 있어요. 사진·파일·확장 화면을 쓰려면 같은 Wi-Fi에 연결해 주세요"
        case .noWifi: return "Wi-Fi가 꺼져 있어요. 사진·파일·확장 화면을 쓰려면 노트북과 같은 Wi-Fi에 연결해 주세요"
        case .wrongLaptop: return "내 노트북인지 확인할 수 없어 Wi-Fi로는 연결하지 않았어요. 다른 Wi-Fi나 iPhone 개인용 핫스팟에 연결해 주세요"
        case .tlsFailed: return "Wi-Fi로는 안전하게 연결할 수 없어요. 노트북에서 PadLink를 다시 실행해 주세요"
        case .unknown, .checking, .ok, .unreachable: return nil
        }
    }
}

struct LaptopInfo: Equatable {
    let json: String
    let port: UInt16
    let token: String
    let hosts: [String]
    let pin: String
    let name: String

    init?(_ json: String) {
        guard let o = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
              let t = o["token"] as? String, !t.isEmpty else { return nil }
        self.json = json
        port = UInt16(truncatingIfNeeded: (o["port"] as? Int) ?? 0)
        token = t
        hosts = o["hosts"] as? [String] ?? []
        pin = o["fp"] as? String ?? ""
        name = o["name"] as? String ?? ""
    }

    func isSame(_ new: LaptopInfo, needToken: Bool) -> Bool {
        if pin.isEmpty { return token == new.token }
        return pin == new.pin && (!needToken || token == new.token)
    }

    var code: String {
        let c = Array(pin.prefix(12))
        return stride(from: 0, to: c.count, by: 4).map { String(c[$0..<min($0 + 4, c.count)]) }.joined(separator: " ")
    }
}

struct OtherLaptop: Equatable {
    let info: LaptopInfo
    let ble: UUID?

    var name: String {
        let n = String(info.name.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(30))
        return n.isEmpty ? "다른 노트북" : n
    }
}

final class LanClient {
    static let shared = LanClient()
    var onReach: ((LanReach) -> Void)?
    private let reachLock = NSLock()
    private var reachSeq = 0, reportedSeq = 0
    private var reached = LanReach.unknown
    var reach: LanReach { reachLock.lock(); defer { reachLock.unlock() }; return reached }
    private func beginReach() -> Int { reachLock.lock(); defer { reachLock.unlock() }; reachSeq += 1; return reachSeq }
    private func report(_ r: LanReach, _ s: Int) {
        reachLock.lock()
        let fresh = r == .ok || s > reportedSeq
        if fresh { reportedSeq = max(reportedSeq, s); reached = r }
        reachLock.unlock()
        if fresh { onReach?(r) }
    }

    enum Body {
        case none
        case data(Data)
        case file(URL, Int64)
        case files([URL])
    }

    private(set) var port: UInt16 = 0
    private var token = ""
    private var hosts: [String] = []
    private var goodHost: String?
    private(set) var pin = ""
    private let queue = DispatchQueue(label: "padlink.lan")

    var ready: Bool { port != 0 && !token.isEmpty && !hosts.isEmpty }

    private static let savedKey = "lanInfo"
    private init() {
        if let j = UserDefaults.standard.string(forKey: Self.savedKey), let i = LaptopInfo(j) { apply(i) }
    }

    private func apply(_ i: LaptopInfo) {
        port = i.port
        token = i.token
        hosts = i.hosts
        pin = i.pin
        if !i.name.isEmpty { laptopName = i.name }
        goodHost = nil
        _ = clearFails()
        log("노트북 Wi-Fi 주소: \(hosts.joined(separator: ", ")) 포트 \(port)\(pin.isEmpty ? " 암호화 없음" : "")")
    }

    private(set) var laptopName = ""


    private static let bleIdKey = "laptopBle", bleInfoKey = "laptopBleInfo"

    private var known: [LaptopInfo] {
        [Self.savedKey, Self.bleInfoKey].compactMap { key in
            guard let j = UserDefaults.standard.string(forKey: key) else { return nil }
            return LaptopInfo(j)
        }
    }

    func trusts(ble id: UUID) -> Bool {
        known.isEmpty || UserDefaults.standard.string(forKey: Self.bleIdKey) == id.uuidString
    }

    func accepts(_ new: LaptopInfo, ble id: UUID?) -> Bool {
        let all = known
        if all.isEmpty { return true }
        var needToken = false
        if let id { needToken = !trusts(ble: id) }
        return all.contains { $0.isSame(new, needToken: needToken) }
    }

    func take(_ i: LaptopInfo, ble id: UUID?) {
        apply(i)
        UserDefaults.standard.set(i.json, forKey: Self.savedKey)
        guard let id else { return }
        UserDefaults.standard.set(id.uuidString, forKey: Self.bleIdKey)
        UserDefaults.standard.set(i.json, forKey: Self.bleInfoKey)
    }

    static func readLink(_ url: URL) -> LaptopInfo? {
        guard url.scheme == "padlink", url.host == "lan",
              let d = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "d" })?.value
        else { return nil }
        var b = d.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        guard let raw = Data(base64Encoded: b), let json = String(data: raw, encoding: .utf8),
              let i = LaptopInfo(json), i.port != 0, !i.hosts.isEmpty else { return nil }
        return i
    }

    @discardableResult
    func request(_ command: String, body: Body = .none, sink: ((Data) throws -> Void)? = nil, sent: ((Int) -> Void)? = nil) async throws -> Int64 {
        let c = try await connect()
        defer { c.close() }
        return try await withTaskCancellationHandler {
            try await requestOn(c, command, body: body, sink: sink, sent: sent)
        } onCancel: {
            c.close()
        }
    }

    private func requestOn(_ c: Conn, _ command: String, body: Body, sink: ((Data) throws -> Void)?, sent: ((Int) -> Void)?) async throws -> Int64 {
        try await LanWatch.run(command, close: { c.close() }) { w in
            try await self.ask(c, command, body: body, sink: sink, sent: sent, watch: w)
        }
    }

    private func ask(_ c: Conn, _ command: String, body: Body, sink: ((Data) throws -> Void)?, sent: ((Int) -> Void)?, watch: LanWatch) async throws -> Int64 {
        try await c.send(Data("PL1 \(token) \(command)\n".utf8))
        let early = EarlyAnswer()
        func pour(_ url: URL) async throws {
            let h = try FileHandle(forReadingFrom: url)
            defer { try? h.close() }
            while !early.came, let d = try h.read(upToCount: 256 * 1024), !d.isEmpty { try await c.send(d); watch.touch(); sent?(d.count) }
        }
        var reply: Task<String, Error>?
        let isFile: Bool
        switch body {
        case .file, .files: isFile = true
        case .none, .data: isFile = false
        }
        if isFile {
            reply = Task {
                defer { early.set() }
                return try await c.readLine()
            }
        }
        switch body {
        case .none: break
        case .data(let d):
            var at = d.startIndex
            while at < d.endIndex {
                let end = d.index(at, offsetBy: 256 * 1024, limitedBy: d.endIndex) ?? d.endIndex
                try await c.send(d[at..<end])
                watch.touch()
                at = end
            }
        case .file(let url, _): try await pour(url)
        case .files(let urls): for url in urls where !early.came { try await pour(url) }
        }
        let line: String
        if let reply { line = try await reply.value } else { line = try await c.readLine() }
        let parts = line.split(separator: " ")
        guard parts.first == "OK" else {
            guard parts.count > 1 else { throw LanError.refused }
            throw parts[1] == "big" ? LanError.tooBig : LanError.declined
        }
        guard parts.count > 1, let n = Int64(parts[1]) else { return 0 }
        try await c.read(count: n) { watch.touch(); try sink?($0) }
        return n
    }

    func stream(_ command: String, noDelay: Bool = false, onOpen: ((@escaping (Data) -> Void) -> Void)? = nil,
                onData: @escaping (Data) -> Void) async throws {
        let c = try await connect(noDelay: noDelay)
        defer { c.close() }
        try await c.send(Data("PL1 \(token) \(command)\n".utf8))
        let line: String
        do { line = try await c.readLine() } catch LanError.closed { throw LanError.noAnswer }
        guard line == "OK" else {
            event("Wi-Fi 거절(\(command.split(separator: " ").first ?? "")): \(line)")
            throw LanError.refused
        }
        onOpen?({ [weak c] d in c?.sendNow(d) })
        try await withTaskCancellationHandler {
            let rest = c.takeBuffer()
            if !rest.isEmpty { onData(rest) }
            while !Task.isCancelled {
                let d = try await c.receiveSome()
                if !d.isEmpty { onData(d) }
            }
            throw CancellationError()
        } onCancel: {
            c.close()
        }
    }

    private func connect(noDelay: Bool = false) async throws -> Conn {
        guard ready else { throw LanError.notReady }
        await Permissions.shared.waitUntilDone()
        var order = hosts
        if let g = goodHost, let i = order.firstIndex(of: g) { order.remove(at: i); order.insert(g, at: 0) }
        var conn: Conn?
        let seq = beginReach()
        var netDown = false
        var stranger = false
        var tlsBroke = false
        let t0 = Date()
        for h in order {
            let c = Conn(host: h, port: port, pin: pin, queue: queue, noDelay: noDelay)
            do {
                try await c.open(timeout: 3)
                conn = c
                goodHost = h
                break
            } catch {
                c.close()
                if case NWError.posix(.ENETDOWN) = error { netDown = true }
                var why = error.localizedDescription
                if c.wrongPeer {
                    stranger = true
                    why = LanError.wrongLaptop.localizedDescription
                } else if !pin.isEmpty, Self.brokeInTLS(error) {
                    tlsBroke = true
                    why = "암호화 연결 실패(\(error))"
                }
                if firstFail(h) { event("Wi-Fi \(h):\(port) 연결 안 됨: \(why)") }
            }
        }
        guard let c = conn else {
            if stranger {
                report(.wrongLaptop, seq)
                throw LanError.wrongLaptop
            }
            if tlsBroke {
                report(.tlsFailed, seq)
                throw LanError.tls
            }
            let why: LanReach
            switch Self.matchNetwork(order) {
            case .noWifi: why = .noWifi
            case _ where netDown: why = .blocked
            case .same: why = .routerBlocked
            case .other: why = .otherNetwork
            case .unknown: why = .unreachable
            }
            report(why, seq)
            throw netDown ? LanError.blocked : LanError.unreachable
        }
        if let h = goodHost, let hidden = clearFails(), hidden > 0 {
            event("Wi-Fi \(h):\(port) 다시 닿음(그동안 같은 실패 \(hidden)번은 안 적음)")
        }
        report(.ok, seq)
        lastConnectMs = Int(Date().timeIntervalSince(t0) * 1000)
        return c
    }

    private static func brokeInTLS(_ e: Error) -> Bool {
        if case NWError.tls(_) = e { return true }
        if case NWError.posix(.ECONNRESET) = e { return true }
        return false
    }

    private(set) var lastConnectMs = 0

    private let failLock = NSLock()
    private var failedHosts = Set<String>()
    private var hiddenFails = 0

    private func firstFail(_ h: String) -> Bool {
        failLock.lock(); defer { failLock.unlock() }
        if failedHosts.insert(h).inserted { return true }
        hiddenFails += 1
        return false
    }

    private func clearFails() -> Int? {
        failLock.lock(); defer { failLock.unlock() }
        guard !failedHosts.isEmpty else { return nil }
        let n = hiddenFails
        failedHosts.removeAll(); hiddenFails = 0
        return n
    }

    func probe() async {
        guard ready else { return }
        _ = try? await request("PING 0")
    }

    enum NetMatch { case same, other, noWifi, unknown }
    static func matchNetwork(_ hosts: [String]) -> NetMatch {
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return .unknown }
        defer { freeifaddrs(ifap) }
        var mine: [(addr: [UInt8], mask: [UInt8])] = []
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let i = p.pointee
            guard let sa = i.ifa_addr, i.ifa_flags & UInt32(IFF_UP) != 0, i.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
                  String(cString: i.ifa_name).hasPrefix("en") else { continue }
            switch Int32(sa.pointee.sa_family) {
            case AF_INET:
                guard let m = i.ifa_netmask else { continue }
                let a = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { s in withUnsafeBytes(of: s.pointee.sin_addr) { Array($0) } }
                let k = m.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { s in withUnsafeBytes(of: s.pointee.sin_addr) { Array($0) } }
                mine.append((a, k))
            case AF_INET6:
                let a = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { s in withUnsafeBytes(of: s.pointee.sin6_addr) { Array($0) } }
                if a[0] == 0xFE && a[1] & 0xC0 == 0x80 { continue }
                mine.append((a, [UInt8](repeating: 0xFF, count: 8) + [UInt8](repeating: 0, count: 8)))
            default: continue
            }
        }
        if mine.isEmpty { return .noWifi }
        var compared = false
        for h in hosts {
            var v4 = in_addr(), v6 = in6_addr()
            let b: [UInt8]
            if inet_pton(AF_INET, h, &v4) == 1 { b = withUnsafeBytes(of: v4) { Array($0) } }
            else if inet_pton(AF_INET6, h, &v6) == 1 { b = withUnsafeBytes(of: v6) { Array($0) } }
            else { continue }
            compared = true
            for m in mine where m.addr.count == b.count {
                if zip(zip(m.addr, b), m.mask).allSatisfy({ p in p.0.0 & p.1 == p.0.1 & p.1 }) { return .same }
            }
        }
        return compared ? .other : .unknown
    }

    func httpURL(_ path: String) -> String? {
        guard let h = goodHost, port != 0 else { return nil }
        return "http://\(h.contains(":") ? "[\(h)]" : h):\(port)\(path)"
    }

    func fetch(_ command: String) async throws -> Data {
        var out = Data()
        try await request(command) { out.append($0) }
        return out
    }

    func fetchTimed(_ command: String) async throws -> (data: Data, trip: TimeInterval) {
        let c = try await connect()
        defer { c.close() }
        let t0 = Date()
        var out = Data()
        _ = try await requestOn(c, command, body: .none, sink: { out.append($0) }, sent: nil)
        return (out, Date().timeIntervalSince(t0))
    }
}

private final class EarlyAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var answered = false
    var came: Bool { lock.lock(); defer { lock.unlock() }; return answered }
    func set() { lock.lock(); answered = true; lock.unlock() }
}

private final class Conn {
    private let c: NWConnection
    private let queue: DispatchQueue
    private var buffer = Data()

    private final class Peer { var wrong = false }
    private let peer: Peer
    var wrongPeer: Bool { peer.wrong }

    init(host: String, port: UInt16, pin: String, queue: DispatchQueue, noDelay: Bool = false) {
        self.queue = queue
        let tcp = LanWatch.tcpOptions()
        tcp.noDelay = noDelay
        let peer = Peer()
        self.peer = peer
        let tls = pin.isEmpty ? nil : Conn.tls(pin: pin, peer: peer)
        c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: NWParameters(tls: tls, tcp: tcp))
    }

    private static func tls(pin: String, peer: Peer) -> NWProtocolTLS.Options {
        let o = NWProtocolTLS.Options()
        let sec = o.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(sec, .TLSv12)
        sec_protocol_options_set_tls_resumption_enabled(sec, false)
        sec_protocol_options_set_verify_block(sec, { _, trust, done in
            let t = sec_trust_copy_ref(trust).takeRetainedValue()
            SecTrustSetNetworkFetchAllowed(t, false)
            var ok = false
            if let chain = SecTrustCopyCertificateChain(t) as? [SecCertificate], let leaf = chain.first {
                let der = SecCertificateCopyData(leaf) as Data
                ok = SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined() == pin
            }
            if !ok { peer.wrong = true }
            done(ok)
        }, DispatchQueue(label: "padlink.tls"))
        return o
    }

    func open(timeout: Double) async throws {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            var done = false
            let finish: (Error?) -> Void = { e in
                if done { return }
                done = true
                if let e { k.resume(throwing: e) } else { k.resume() }
            }
            c.stateUpdateHandler = { st in
                switch st {
                case .ready: finish(nil)
                case .failed(let e): finish(e)
                case .waiting(let e): finish(e)
                case .cancelled: finish(LanError.closed)
                default: break
                }
            }
            c.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(LanError.timeout) }
        }
    }

    func close() { c.cancel() }

    func sendNow(_ d: Data) { c.send(content: d, completion: .idempotent) }

    func send(_ d: Data) async throws {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            c.send(content: d, completion: .contentProcessed { e in
                if let e { k.resume(throwing: e) } else { k.resume() }
            })
        }
    }

    func takeBuffer() -> Data {
        let d = buffer
        buffer = Data()
        return d
    }

    func receiveSome() async throws -> Data {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Data, Error>) in
            c.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, complete, e in
                if let data, !data.isEmpty { k.resume(returning: data); return }
                if let e { k.resume(throwing: e); return }
                if complete { k.resume(throwing: LanError.closed); return }
                k.resume(returning: Data())
            }
        }
    }

    func readLine() async throws -> String {
        while true {
            if let i = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[buffer.startIndex..<i], as: UTF8.self)
                buffer = Data(buffer[buffer.index(after: i)...])
                return line
            }
            if buffer.count > 2048 { throw LanError.bad }
            buffer.append(try await receiveSome())
        }
    }

    func read(count: Int64, sink: (Data) throws -> Void) async throws {
        var left = count
        if !buffer.isEmpty {
            let n = Int(min(left, Int64(buffer.count)))
            try sink(Data(buffer.prefix(n)))
            buffer = Data(buffer.dropFirst(n))
            left -= Int64(n)
        }
        while left > 0 {
            var d = try await receiveSome()
            if Int64(d.count) > left {
                buffer = Data(d.dropFirst(Int(left)))
                d = Data(d.prefix(Int(left)))
            }
            try sink(d)
            left -= Int64(d.count)
        }
    }
}
