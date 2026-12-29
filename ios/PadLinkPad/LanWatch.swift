import Foundation
import Network

final class LanWatch: @unchecked Sendable {
    static func tcpOptions() -> NWProtocolTCP.Options {
        let o = NWProtocolTCP.Options()
        o.enableKeepalive = true
        o.keepaliveIdle = 25
        o.keepaliveInterval = 5
        o.keepaliveCount = 3
        o.connectionDropTime = 30
        return o
    }

    private static func limit(_ command: String) -> Int {
        if command.hasPrefix("MUSIC NOW") { return 30 }
        if command.hasPrefix("MUSIC ") || command.hasPrefix("SEND ") { return 120 }
        if command.hasPrefix("GETF") { return 120 }
        if command.hasPrefix("DRAGGET") { return 120 }
        if command.hasPrefix("PUT") { return 60 }
        return 30
    }

    private let lock = NSLock()
    private var quiet = 0
    private var over = false

    func touch() { lock.lock(); quiet = 0; lock.unlock() }

    private var fired: Bool { lock.lock(); defer { lock.unlock() }; return over }

    private func tick(_ sec: Int, _ limit: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        quiet += sec
        if quiet >= limit { over = true }
        return over
    }

    static func run<T>(_ command: String, close: @escaping () -> Void, work: (LanWatch) async throws -> T) async throws -> T {
        let w = LanWatch()
        let max = limit(command)
        let guardTask = Task.detached {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { return }
                if w.tick(5, max) {
                    event("Wi-Fi 요청 \(command.split(separator: " ").first ?? ""): \(max)초 동안 답이 없어 끊음")
                    close()
                    return
                }
            }
        }
        defer { guardTask.cancel() }
        do {
            return try await work(w)
        } catch {
            if w.fired { throw LanError.timeout }
            throw error
        }
    }
}
