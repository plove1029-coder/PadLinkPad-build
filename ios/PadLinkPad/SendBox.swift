import SwiftUI

final class SendBox: ObservableObject {
    static let shared = SendBox()

    @Published private(set) var transfer: Link.Transfer?
    @Published private(set) var waiting = 0

    private struct Item {
        let dir: URL, file: URL, size: Int64
        var id: String { dir.lastPathComponent }
        var name: String { file.lastPathComponent.precomposedStringWithCanonicalMapping }
    }
    private var items: [Item] = []
    private var failed: [String: String] = [:]
    private var run: Task<Void, Never>?
    private var retryAt = Date.distantPast
    private var retrySeq = 0
    private var midwayFails = 0
    private var lastWhy = ""
    private var sentNames: [String] = []
    private var sentBytes: Int64 = 0, nowBytes: Int64 = 0
    private var startedAt = Date(), shownAt = Date.distantPast

    private static let maxTries = 5
    private static let disk = DispatchQueue(label: "padlink.sendbox", qos: .userInitiated)
    private static let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SendBox")

    private init() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.root, withIntermediateDirectories: true)
        var r = Self.root, v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? r.setResourceValues(v)
        let dirs = (try? fm.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? []
        for d in dirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if !d.lastPathComponent.hasPrefix("tmp-"), let i = Self.item(d) { items.append(i) } else { try? fm.removeItem(at: d) }
        }
        waiting = items.count
    }


    func add(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        let name = url.lastPathComponent
        event("공유받음: \(name)")
        if run == nil { begin(); show("\(name) 보내는 중", 0) }
        Task {
            let bt = await BackgroundTime("공유받은 파일 담기")
            _ = await keep(url, name: name, onFail: { e in
                let full = (e as? CocoaError)?.code == .fileWriteOutOfSpace
                activity(full ? "\(Speaker.kind) 저장 공간이 부족해 \(name) 파일을 보낼 수 없어요" : "\(name) 파일을 읽을 수 없어요. 다시 공유해 주세요", error: true)
            })
            if access { url.stopAccessingSecurityScopedResource() }
            await bt.end()
        }
    }

    func keep(_ url: URL, name: String, onFail: (Error) -> Void = { _ in }) async -> String? {
        var kept: Item?
        do { kept = try await Self.store(url, name) } catch {
            event("공유받은 파일을 못 담음(\(name)): \(error.localizedDescription)")
            onFail(error)
        }
        let item = kept
        await MainActor.run {
            if let item { self.items.append(item) }
            if self.midwayFails >= Self.maxTries { self.retryAt = .distantPast }
            self.flush()
            if self.run == nil, self.transfer?.done != true { self.setTransfer(nil) }
        }
        return item?.id
    }

    private static func store(_ url: URL, _ name: String) async throws -> Item {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Item, Error>) in
            disk.async { k.resume(with: Result { try Self.storeNow(url, name) }) }
        }
    }

    private static func storeNow(_ url: URL, _ name: String) throws -> Item {
        let fm = FileManager.default
        let id = "\(Int64(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString)"
        let tmp = root.appendingPathComponent("tmp-" + id)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        do {
            var isDir: ObjCBool = false
            _ = fm.fileExists(atPath: url.path, isDirectory: &isDir)
            let folder = isDir.boolValue, copy = isInboxCopy(url)
            let to = tmp.appendingPathComponent(name.replacingOccurrences(of: "/", with: "_") + (folder ? ".zip" : ""))
            if copy && !folder {
                try fm.moveItem(at: url, to: to)
            } else {
                var coordError: NSError?
                var copyError: Error?
                NSFileCoordinator().coordinate(readingItemAt: url, options: folder ? .forUploading : [], error: &coordError) { u in
                    do { try fm.copyItem(at: u, to: to) } catch { copyError = error }
                }
                if let e = coordError { throw e }
                if let e = copyError { throw e }
                if copy { try? fm.removeItem(at: url) }
            }
            let dir = root.appendingPathComponent(id)
            try fm.moveItem(at: tmp, to: dir)
            guard let i = item(dir) else { throw CocoaError(.fileReadUnknown) }
            return i
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
    }

    private static func item(_ dir: URL) -> Item? {
        let fm = FileManager.default
        guard let f = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?.first,
              let size = ((try? fm.attributesOfItem(atPath: f.path))?[.size] as? NSNumber)?.int64Value else { return nil }
        return Item(dir: dir, file: f, size: size)
    }

    static func isInboxCopy(_ url: URL) -> Bool {
        let p = plain(url)
        return p.hasPrefix(plain(URL(fileURLWithPath: NSHomeDirectory())) + "/") && (p.contains("/Documents/Inbox/") || p.contains("-Inbox/"))
    }

    static func isReceived(_ url: URL) -> Bool {
        let docs = plain(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]), p = plain(url)
        return p.hasPrefix(docs + "/") && !p.hasPrefix(docs + "/Inbox/")
    }

    private static func plain(_ u: URL) -> String {
        let p = u.standardizedFileURL.path
        return p.hasPrefix("/private/") ? String(p.dropFirst("/private".count)) : p
    }


    func flush() {
        guard run == nil, !items.isEmpty else { return }
        guard LanClient.shared.ready, Date() >= retryAt else { setWaiting(items.count); return }
        begin()
        if waiting == 0 { progress(force: true) }
        run = Task { [weak self] in await self?.sendAll() }
    }

    func cancelWaiting() {
        event("공유받은 파일 \(items.count)개 보내기 취소")
        items.forEach { remove($0) }
        run?.cancel()
        setWaiting(0)
    }

    private func sendAll() async {
        let bt = await BackgroundTime("공유받은 파일 보내기")
        var errors: [String] = []
        var stopped = false
        while !Task.isCancelled, let i = await MainActor.run(body: { self.items.first }) {
            do {
                let name = Data(i.name.utf8).base64EncodedString()
                try await LanClient.shared.request("PUTF \(i.size) \(name)", body: .file(i.file, i.size), sent: { n in
                    DispatchQueue.main.async {
                        self.nowBytes += Int64(n)
                        if self.run != nil { KeepAwake.set("파일 보내기", true) }
                        let first = self.waiting > 0
                        self.setWaiting(0)
                        self.progress(force: first)
                    }
                })
                event("공유받은 파일 보냄: \(i.name)(\(i.size / 1024)KB)")
                await MainActor.run {
                    self.sentNames.append(i.name)
                    self.sentBytes += i.size
                    self.nowBytes = 0
                    self.lastWhy = ""
                    self.midwayFails = 0
                    self.remove(i)
                }
            } catch {
                let (stop, lost) = await MainActor.run { self.failedOnce(i, error) }
                if let lost { errors.append(lost) }
                if stop { stopped = true; break }
            }
        }
        let bad = errors, later = stopped
        await MainActor.run { self.finish(bad, later: later) }
        await bt.end()
    }

    static func refusedText(_ name: String, _ error: Error) -> String? {
        if case LanError.refused = error { return "노트북 저장 공간이 부족해 \(name) 파일을 보내지 못했어요" }
        if case LanError.tooBig = error { return "\(name) 파일은 8GB가 넘어 보낼 수 없어요" }
        return nil
    }

    private func failedOnce(_ i: Item, _ error: Error) -> (stop: Bool, lost: String?) {
        nowBytes = 0
        guard items.contains(where: { $0.id == i.id }) else { return (false, nil) }
        let why = error.localizedDescription
        if why != lastWhy { event("공유받은 파일 보내기 실패(\(i.name)): \(why)"); lastWhy = why }
        func drop(_ why: String) -> (stop: Bool, lost: String?) { failed[i.id] = why; remove(i); return (false, why) }
        if let refused = Self.refusedText(i.name, error) { return drop(refused) }
        if let e = error as? CocoaError {
            if e.code == .fileReadNoPermission { return (true, nil) }
            return drop("\(i.name) 파일을 읽을 수 없어요. 다시 공유해 주세요")
        }
        var midway = !(error is LanError)
        if case LanError.closed = error { midway = true }
        if case LanError.timeout = error { midway = true }
        if case LanError.bad = error { midway = true }
        if midway, let at = items.firstIndex(where: { $0.id == i.id }) {
            midwayFails += 1
            let again = items.remove(at: at)
            items.append(again)
            retryAt = Date().addingTimeInterval(midwayFails >= Self.maxTries ? 600 : 10)
        }
        return (true, nil)
    }

    private func finish(_ errors: [String], later: Bool) {
        run = nil
        KeepAwake.set("파일 보내기", false)
        let n = sentNames.count, what = n == 1 ? sentNames[0] : "파일 \(n)개"
        if n > 0 { activity(n == 1 ? "\(what) 파일을 보냈어요" : "\(what)를 보냈어요") }
        errors.forEach { activity($0, error: true) }
        if items.isEmpty, n > 0 {
            setTransfer(Link.Transfer(text: "\(what) 보냄", left: "", value: 1, sending: true, done: true))
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if self.transfer?.done == true { self.setTransfer(nil) } }
        } else {
            setTransfer(nil)
        }
        if !later, !items.isEmpty { flush(); return }
        setWaiting(items.count)
        guard !items.isEmpty else { return }
        retrySeq += 1
        let seq = retrySeq
        DispatchQueue.main.asyncAfter(deadline: .now() + max(20, retryAt.timeIntervalSinceNow + 1)) {
            if seq == self.retrySeq, UIApplication.shared.applicationState == .active { self.flush() }
        }
    }

    private func remove(_ i: Item) {
        items.removeAll { $0.id == i.id }
        let dir = i.dir
        Self.disk.async { try? FileManager.default.removeItem(at: dir) }
    }


    private func begin() {
        sentNames = []
        sentBytes = 0; nowBytes = 0
        startedAt = Date()
    }

    private func progress(force: Bool = false) {
        guard force || Date().timeIntervalSince(shownAt) > 0.25, let first = items.first else { return }
        shownAt = Date()
        let all = max(1, sentBytes + items.reduce(0) { $0 + $1.size }), count = sentNames.count + items.count
        show(count == 1 ? "\(first.name) 보내는 중" : "파일 \(count)개 보내는 중", min(1, Double(sentBytes + nowBytes) / Double(all)))
    }

    private func show(_ text: String, _ value: Double) {
        setTransfer(Link.Transfer(text: text, left: Link.leftText(value, Date().timeIntervalSince(startedAt)), value: value, sending: true))
    }

    private func setWaiting(_ n: Int) {
        if n != waiting { withAnimation(UI.move) { waiting = n } }
    }

    private func setTransfer(_ t: Link.Transfer?) {
        guard t != transfer else { return }
        if (t == nil) == (transfer == nil) { transfer = t } else { withAnimation(UI.move) { transfer = t } }
    }


    enum Outcome { case sent, sending, waiting, failed(String) }

    func watch(_ ids: Set<String>, sec: Double) async -> Outcome {
        let end = Date().addingTimeInterval(sec)
        while true {
            let now = await MainActor.run { () -> Outcome? in
                if let why = ids.compactMap({ self.failed[$0] }).first { return .failed(why) }
                if !self.items.contains(where: { ids.contains($0.id) }) { return .sent }
                return self.run == nil ? .waiting : nil
            }
            if let now { return now }
            if Date() > end { return .sending }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
    }
}

enum KeepAwake {
    private static var who = Set<String>()
    static func set(_ name: String, _ on: Bool) {
        if on { who.insert(name) } else { who.remove(name) }
        if UIApplication.shared.isIdleTimerDisabled == who.isEmpty { UIApplication.shared.isIdleTimerDisabled = !who.isEmpty }
    }
}
