import UIKit
import UniformTypeIdentifiers

@MainActor final class DragGive {
    static let shared = DragGive()

    nonisolated private static let maxBytes: Int64 = 200 << 20
    private static let maxItems = 100

    private enum Loaded { case ok(URL, Int64), big, unread }

    private var id = 0
    private var base = 0
    private var task: Task<Void, Never>?
    private var swallowUntil: Date?
    private var giving = false
    private var ahead = false
    private var taken = false
    private var copiedAs: Int?
    private var watching = false { didSet { Link.shared?.pulling = watching } }

    func handle(_ o: [String: Any]) -> Bool {
        guard let op = o["op"] as? String, let from = (o["id"] as? NSNumber)?.intValue else { return false }
        switch op {
        case "pull": begin(from, ahead: o["ahead"] as? Bool ?? false)
        case "take": if from == id { taken = true }
        case "pullend": if from == id { end(keep: o["keep"] as? Bool ?? true) }
        default: return false
        }
        return true
    }

    private func begin(_ me: Int, ahead: Bool) {
        task?.cancel()
        putBack()
        id = me
        base = UIPasteboard.general.changeCount
        swallowUntil = nil
        giving = false
        self.ahead = ahead
        taken = false
        if ahead, UIApplication.shared.isProtectedDataAvailable { ClipKeep.shared.noteEmpty() }
        guard !ahead || ClipKeep.shared.ready else {
            watching = false
            answer(me, ["state": "nokeep"])
            return
        }
        watching = true
        answer(me, ["state": "ready"])
        task = Task { await self.watch(me) }
    }

    private func end(keep: Bool) {
        if ahead, giving { return }
        if ahead, copiedAs != nil {
            task?.cancel()
            putBack()
            watching = false
        } else if keep {
            task?.cancel()
            watching = false
        } else if giving {
            task?.cancel()
        } else if watching {
            swallowUntil = Date().addingTimeInterval(0.7)
        }
    }


    private func watch(_ me: Int) async {
        let bt = BackgroundTime("끌어가기")
        defer { bt.end() }
        let limit = Date().addingTimeInterval(14)
        var emptySince: Date?
        while !Task.isCancelled, id == me, Date() < (swallowUntil ?? limit) {
            let pb = UIPasteboard.general
            let now = pb.changeCount
            if now != base {
                let types = pb.types
                if pb.numberOfItems == 0 {
                    if let since = emptySince {
                        if Date().timeIntervalSince(since) > 1 { base = now; emptySince = nil }
                    } else {
                        emptySince = Date()
                        event("끌어가기(\(me)): 클립보드 번호만 바뀜(\(base) → \(now))")
                    }
                } else if now == Link.shared?.seenChange || types.contains(Link.ownMark) || types.contains("com.apple.is-remote-clipboard") {
                    base = now
                    emptySince = nil
                } else if ahead {
                    Link.shared?.sawChange(now)
                    await giveAhead(me, pb, now)
                    return
                } else {
                    Link.shared?.sawChange(now)
                    giving = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                        guard let self, self.id == me, self.watching else { return }
                        Link.shared?.sawChange(UIPasteboard.general.changeCount)
                        self.watching = false
                    }
                    if swallowUntil != nil { event("끌어가기(\(me)): 먼저 떼어 보내지 않음"); return }
                    await give(me, pb)
                    return
                }
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if id == me { watching = false }
    }


    private func giveAhead(_ me: Int, _ pb: UIPasteboard, _ now: Int) async {
        copiedAs = now
        let isText = (pb.hasStrings || pb.hasURLs) && !pb.itemProviders.contains { Self.isFolder($0) || Self.fileType($0) != nil }
        if swallowUntil != nil || !isText {
            putBack()
            watching = false
            if swallowUntil == nil { fail(me, "kind") }
            return
        }
        answer(me, ["state": "copied"])
        let limit = Date().addingTimeInterval(30)
        while !taken, !Task.isCancelled, id == me, Date() < limit {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard !Task.isCancelled, id == me else { return }
        guard taken, pb.changeCount == now else {
            putBack()
            watching = false
            fail(me, "late")
            return
        }
        giving = true
        if let s = pb.string ?? pb.url?.absoluteString, !s.isEmpty { answer(me, ["state": "text", "text": s]) } else { fail(me, "unread") }
        putBack()
        let back = pb.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.id == me, self.watching else { return }
            if UIPasteboard.general.changeCount != back { ClipKeep.shared.restore() }
            self.watching = false
        }
    }

    private func putBack() {
        guard let n = copiedAs else { return }
        copiedAs = nil
        guard UIPasteboard.general.changeCount == n else { return }
        event("끌어가기(\(id)): 클립보드를 되돌림 \(ClipKeep.shared.restore() ? "됨" : "안 됨")")
    }


    private func give(_ me: Int, _ pb: UIPasteboard) async {
        let items = pb.itemProviders
        event("끌어가기(\(me)): \(items.count)개(\(Link.appState())) \((items.first?.registeredTypeIdentifiers ?? []).prefix(8).joined(separator: " "))")
        guard items.count <= Self.maxItems else { fail(me, "many"); return }
        if items.contains(where: { Self.isFolder($0) }) { fail(me, "folder"); return }
        let found = items.compactMap { p in Self.fileType(p).map { (p, $0) } }
        if found.isEmpty {
            guard let s = pb.string ?? pb.url?.absoluteString, !s.isEmpty else { fail(me, "unread"); return }
            answer(me, ["state": "text", "text": s])
            return
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("give-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var files: [(url: URL, size: Int64)] = []
        var total: Int64 = 0
        for (p, type) in found {
            answer(me, ["state": "reading"])
            let r = await Self.load(p, type, into: dir)
            if Task.isCancelled { return }
            switch r {
            case .ok(let url, let size):
                files.append((url, size))
                total += size
            case .big: fail(me, "big"); return
            case .unread: fail(me, "unread"); return
            }
            if total > Self.maxBytes { fail(me, "big"); return }
        }
        answer(me, ["state": "files", "n": files.count, "size": total])
        do {
            for f in files {
                let name = Data(f.url.lastPathComponent.utf8).base64EncodedString()
                try await LanClient.shared.request("PUTF \(f.size) \(name) \(me)", body: .file(f.url, f.size))
            }
            event("끌어가기(\(me)): 파일 \(files.count)개 보냄(\(total / 1024)KB)")
        } catch {
            if Task.isCancelled { return }
            if case LanError.declined = error { event("끌어가기(\(me)): 노트북이 이미 그만둠"); return }
            event("끌어가기(\(me)) 보내기 실패: \(error.localizedDescription)")
            if case LanError.refused = error { fail(me, "space") } else { fail(me, "wifi") }
        }
    }

    private static func isFolder(_ p: NSItemProvider) -> Bool {
        let types = p.registeredTypeIdentifiers.compactMap { UTType($0) }
        return types.contains { $0.conforms(to: .directory) } && !types.contains { $0.conforms(to: .data) && !$0.conforms(to: .url) }
    }

    private static func fileType(_ p: NSItemProvider) -> String? {
        let ids = p.registeredTypeIdentifiers
        let types = ids.compactMap { UTType($0) }
        if let t = types.first(where: { $0.conforms(to: .movie) }) { return t.identifier }
        let pictures = types.filter { $0.conforms(to: .image) }
        if let t = pictures.first(where: { $0 == .jpeg || $0 == .png }) ?? pictures.first { return t.identifier }
        let isFile = ids.contains(UTType.fileURL.identifier)
        let plain = ids.contains(UTType.utf8PlainText.identifier) || ids.contains(UTType.utf16PlainText.identifier)
            || types.contains { $0.conforms(to: .url) && !$0.conforms(to: .fileURL) }
        if plain && !isFile { return nil }
        let data = types.first { $0.conforms(to: .data) && !$0.conforms(to: .url) }?.identifier ?? ids.first { $0.hasPrefix("dyn.") }
        if isFile || !(p.suggestedName ?? "").isEmpty { return data }
        return p.canLoadObject(ofClass: NSString.self) ? nil : data
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var cont: CheckedContinuation<Loaded, Never>?
        init(_ c: CheckedContinuation<Loaded, Never>) { cont = c }
        @discardableResult func give(_ r: Loaded) -> Bool {
            lock.lock()
            let c = cont
            cont = nil
            lock.unlock()
            c?.resume(returning: r)
            return c != nil
        }
    }

    nonisolated private static func load(_ p: NSItemProvider, _ type: String, into dir: URL) async -> Loaded {
        let named = !(p.suggestedName ?? "").isEmpty
        return await withCheckedContinuation { (c: CheckedContinuation<Loaded, Never>) in
            let once = Once(c)
            let progress = p.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                guard let url else {
                    event("끌어가기: 못 꺼냄(\(type)): \(error?.localizedDescription ?? "?")")
                    once.give(.unread)
                    return
                }
                once.give(keep(url, type, named: named, in: dir))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                if once.give(.unread) {
                    event("끌어가기: 10초 안에 못 꺼냄(\(type))")
                    progress.cancel()
                }
            }
        }
    }

    nonisolated private static func keep(_ url: URL, _ type: String, named: Bool, in dir: URL) -> Loaded {
        func size(_ u: URL) -> Int64 {
            ((try? FileManager.default.attributesOfItem(atPath: u.path)[.size]) as? NSNumber)?.int64Value ?? 0
        }
        guard size(url) <= maxBytes else { return .big }
        let t = UTType(type)
        var name = url.lastPathComponent
        if !named {
            let ext = url.pathExtension
            name = (t?.conforms(to: .image) == true ? "iPad 사진" : "iPad 파일") + (ext.isEmpty ? "" : "." + ext)
        }
        do {
            if t?.conforms(to: .heic) == true || t?.conforms(to: .heif) == true, let jpeg = UIImage(contentsOfFile: url.path)?.jpegData(compressionQuality: 0.92) {
                let to = Link.unique(dir.appendingPathComponent((name as NSString).deletingPathExtension + ".jpg"))
                try jpeg.write(to: to)
                return .ok(to, Int64(jpeg.count))
            }
            let to = Link.unique(dir.appendingPathComponent(name))
            try FileManager.default.copyItem(at: url, to: to)
            return .ok(to, size(to))
        } catch {
            event("끌어가기: 못 담음: \(error.localizedDescription)")
            return .unread
        }
    }


    private func fail(_ me: Int, _ why: String) {
        event("끌어가기(\(me)): 못 보냄 \(why)")
        answer(me, ["state": "fail", "why": why])
    }

    private func answer(_ me: Int, _ o: [String: Any]) {
        var all = o
        all["op"] = "pull"
        all["id"] = me
        guard let d = try? JSONSerialization.data(withJSONObject: all) else { return }
        Link.shared?.send(type: Link.typeDragReply, text: String(decoding: d, as: UTF8.self))
    }
}
