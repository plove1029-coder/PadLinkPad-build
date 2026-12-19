import Foundation
import Network

enum LanError: Error, LocalizedError {
    case notReady, unreachable, blocked, refused, closed, timeout, bad
    var errorDescription: String? {
        switch self {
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

enum LanReach { case unknown, checking, ok, unreachable, blocked, routerBlocked, otherNetwork, noWifi }

extension LanReach {
    var diagCode: String? {
        switch self {
        case .routerBlocked: return "router"
        case .otherNetwork: return "other"
        case .noWifi: return "nowifi"
        case .blocked: return "vpn"
        case .unreachable: return "unknown"
        case .unknown, .checking, .ok: return nil
        }
    }
    var isBad: Bool { diagCode != nil }
}

final class LanClient {
    static let shared = LanClient()
    var onReach: ((LanReach) -> Void)?
    private let reachLock = NSLock()
    private var reachSeq = 0, reportedSeq = 0
    private func beginReach() -> Int { reachLock.lock(); defer { reachLock.unlock() }; reachSeq += 1; return reachSeq }
    private func report(_ r: LanReach, _ s: Int) {
        reachLock.lock()
        let fresh = r == .ok || s > reportedSeq
        if fresh { reportedSeq = max(reportedSeq, s) }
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
    private let queue = DispatchQueue(label: "padlink.lan")

    var ready: Bool { port != 0 && !token.isEmpty && !hosts.isEmpty }

    private static let savedKey = "lanInfo"
    private init() {
        if let j = UserDefaults.standard.string(forKey: Self.savedKey) { apply(json: j, save: false) }
    }

    func update(json: String) { apply(json: json, save: true) }

    private func apply(json: String, save: Bool) {
        guard let d = json.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
        port = UInt16(truncatingIfNeeded: (o["port"] as? Int) ?? 0)
        token = o["token"] as? String ?? ""
        hosts = o["hosts"] as? [String] ?? []
        if let n = o["name"] as? String { laptopName = n }
        goodHost = nil
        _ = clearFails()
        if save { UserDefaults.standard.set(json, forKey: Self.savedKey) }
        log("노트북 Wi-Fi 주소: \(hosts.joined(separator: ", ")) 포트 \(port)")
    }

    private(set) var laptopName = ""

    func importLink(_ url: URL) -> Bool {
        guard url.scheme == "padlink", url.host == "lan",
              let d = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "d" })?.value
        else { return false }
        var b = d.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        guard let raw = Data(base64Encoded: b), let json = String(data: raw, encoding: .utf8) else { return false }
        update(json: json)
        return ready
    }

    @discardableResult
    func request(_ command: String, body: Body = .none, sink: ((Data) throws -> Void)? = nil) async throws -> Int64 {
        let c = try await connect()
        defer { c.close() }
        return try await withTaskCancellationHandler {
            try await requestOn(c, command, body: body, sink: sink)
        } onCancel: {
            c.close()
        }
    }

    private func requestOn(_ c: Conn, _ command: String, body: Body, sink: ((Data) throws -> Void)?) async throws -> Int64 {
        try await c.send(Data("PL1 \(token) \(command)\n".utf8))
        switch body {
        case .none: break
        case .data(let d): try await c.send(d)
        case .file(let url, _):
            let h = try FileHandle(forReadingFrom: url)
            defer { try? h.close() }
            while let d = try h.read(upToCount: 256 * 1024), !d.isEmpty { try await c.send(d) }
        case .files(let urls):
            for url in urls {
                let h = try FileHandle(forReadingFrom: url)
                defer { try? h.close() }
                while let d = try h.read(upToCount: 256 * 1024), !d.isEmpty { try await c.send(d) }
            }
        }
        let line = try await c.readLine()
        let parts = line.split(separator: " ")
        guard parts.first == "OK" else { throw LanError.refused }
        guard parts.count > 1, let n = Int64(parts[1]) else { return 0 }
        try await c.read(count: n) { try sink?($0) }
        return n
    }

    func stream(_ command: String, noDelay: Bool = false, onOpen: ((@escaping (Data) -> Void) -> Void)? = nil,
                onData: @escaping (Data) -> Void) async throws {
        let c = try await connect(noDelay: noDelay)
        defer { c.close() }
        try await c.send(Data("PL1 \(token) \(command)\n".utf8))
        let line = try await c.readLine()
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
        let t0 = Date()
        for h in order {
            let c = Conn(host: h, port: port, queue: queue, noDelay: noDelay)
            do {
                try await c.open(timeout: 3)
                conn = c
                goodHost = h
                break
            } catch {
                c.close()
                if case NWError.posix(.ENETDOWN) = error { netDown = true }
                if firstFail(h) { event("Wi-Fi \(h):\(port) 연결 안 됨: \(error.localizedDescription)") }
            }
        }
        guard let c = conn else {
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
}

private final class Conn {
    private let c: NWConnection
    private let queue: DispatchQueue
    private var buffer = Data()

    init(host: String, port: UInt16, queue: DispatchQueue, noDelay: Bool = false) {
        self.queue = queue
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = noDelay
        c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: NWParameters(tls: nil, tcp: tcp))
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
                if let e { k.resume(throwing: e); return }
                if let data, !data.isEmpty { k.resume(returning: data); return }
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
