import UIKit
import UniformTypeIdentifiers

@MainActor final class DragPip {
    static let shared = DragPip()

    private final class Put {
        let id: Int
        let files: [URL]
        private let lock = NSLock()
        private var wasRead = false
        init(id: Int, files: [URL]) { self.id = id; self.files = files }
        var read: Bool { lock.lock(); defer { lock.unlock() }; return wasRead }
        func markRead() -> Bool { lock.lock(); defer { lock.unlock() }; let first = !wasRead; wasRead = true; return first }
    }

    private var showing = 0
    private var puts: [Put] = []

    func handle(_ o: [String: Any]) -> Bool {
        guard let op = o["op"] as? String, let id = (o["id"] as? NSNumber)?.intValue else { return false }
        let names = (o["items"] as? [[String: Any]] ?? []).map { $0["name"] as? String ?? "" }
        switch op {
        case "show": show(id, kind: o["kind"] as? String ?? "file", names: names)
        case "hide": if id == showing { hide() }
        case "put": put(id, names)
        case "pasted":
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.keepIfUnread(id) }
        case "keep": keepIfUnread(id)
        default: return false
        }
        return true
    }


    private func show(_ id: Int, kind: String, names: [String]) {
        showing = id
        event("끄는 그림(\(id)): \(kind) \(names.count)개(PIP \(PipKeeper.shared.active ? "켜짐" : "꺼짐"))")
        let first = names.first ?? ""
        PipKeeper.shared.carried = Self.card(nil, kind: kind, name: first, count: names.count)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in if self?.showing == id { self?.hide() } }
        guard kind == "file" else { return }
        Task {
            guard let d = try? await LanClient.shared.fetch("DRAGTHUMB \(id)"), let thumb = UIImage(data: d), showing == id else { return }
            PipKeeper.shared.carried = Self.card(thumb, kind: kind, name: first, count: names.count)
        }
    }

    private func hide() {
        showing = 0
        PipKeeper.shared.carried = nil
    }

    private static func card(_ thumb: UIImage?, kind: String, name: String, count: Int) -> UIImage {
        let size = CGSize(width: 240, height: 180)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 5
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(white: 0.12, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let label = count > 1 ? "\(count)개" : kind == "file" ? name : ""
            let area = CGRect(x: 12, y: 12, width: 216, height: label.isEmpty ? 156 : 126)
            let icon = UIImage(systemName: symbol(kind, name), withConfiguration: UIImage.SymbolConfiguration(pointSize: 72))?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
            if let picture = thumb ?? icon, picture.size.width > 0, picture.size.height > 0 {
                let most: CGFloat = thumb == nil ? 1 : .greatestFiniteMagnitude
                let k = min(area.width / picture.size.width, area.height / picture.size.height, most)
                let w = picture.size.width * k, h = picture.size.height * k
                picture.draw(in: CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h))
            }
            guard !label.isEmpty else { return }
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byTruncatingMiddle
            (label as NSString).draw(in: CGRect(x: 12, y: 146, width: 216, height: 26), withAttributes: [
                .font: UIFont.systemFont(ofSize: 18, weight: .medium), .foregroundColor: UIColor.white, .paragraphStyle: style,
            ])
        }
    }

    private static func symbol(_ kind: String, _ name: String) -> String {
        switch kind {
        case "link": return "link"
        case "text": return "text.alignleft"
        case "image": return "photo"
        default:
            let t = type(name)
            if t.conforms(to: .image) { return "photo" }
            if t.conforms(to: .movie) { return "film" }
            if t.conforms(to: .audio) { return "music.note" }
            return "doc"
        }
    }


    nonisolated private static func type(_ name: String) -> UTType {
        let ext = (name as NSString).pathExtension
        return (ext.isEmpty ? nil : UTType(filenameExtension: ext)) ?? .data
    }

    private func put(_ id: Int, _ names: [String]) {
        guard !names.isEmpty else { return }
        DragIn.sweep()
        Task {
            let bt = BackgroundTime("끌어 놓은 파일 받기")
            defer { bt.end() }
            var files: [URL] = []
            do {
                for n in names.indices { files.append(try await DragIn.download(id: id, n: n, name: Link.safeName(names[n]))) }
            } catch {
                event("놓은 파일(\(id)) 못 받음: \(error.localizedDescription)")
                activity("\(Self.what(names)) 받지 못했어요", error: true)
                files.forEach { try? FileManager.default.removeItem(at: $0) }
                answer(id, false)
                return
            }
            let p = Put(id: id, files: files)
            puts.append(p)
            if puts.count > 3 { puts.removeFirst() }
            let ok = Link.shared?.putDropped(files.map { Self.provider($0, p) }) ?? false
            event("놓은 파일(\(id)) \(files.count)개 클립보드에 넣기 \(ok ? "됨" : "안 됨")(\(Link.appState()))")
            answer(id, ok)
        }
    }

    nonisolated private static func provider(_ file: URL, _ put: Put) -> NSItemProvider {
        let p = NSItemProvider()
        p.suggestedName = file.lastPathComponent
        p.registerFileRepresentation(forTypeIdentifier: type(file.lastPathComponent).identifier, fileOptions: [], visibility: .all) { done in
            if put.markRead() { event("놓은 파일(\(put.id)): 앱이 읽어 감") }
            done(file, false, nil)
            return nil
        }
        return p
    }

    private func keepIfUnread(_ id: Int) {
        guard let p = puts.first(where: { $0.id == id }), !p.read else { return }
        puts.removeAll { $0.id == id }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var saved: [String] = []
        for f in p.files {
            let to = Link.unique(docs.appendingPathComponent(f.lastPathComponent))
            do {
                try FileManager.default.copyItem(at: f, to: to)
                saved.append(to.lastPathComponent)
            } catch { event("놓은 파일(\(id)) 저장 실패: \(error.localizedDescription)") }
        }
        event("놓은 파일(\(id)): 읽어 간 앱이 없어 「파일」에 남김 \(saved.count)개")
        guard !saved.isEmpty else { return }
        activity("\(Self.what(saved)) 받았어요. 「파일」 앱의 PadLink 폴더에 있어요")
        if UIApplication.shared.applicationState != .active { postNotice("\(Self.what(saved)) 받았어요") }
    }

    private static func what(_ names: [String]) -> String {
        names.count == 1 ? "\(names[0]) 파일을" : "파일 \(names.count)개를"
    }

    private func answer(_ id: Int, _ ok: Bool) {
        guard let d = try? JSONSerialization.data(withJSONObject: ["op": "put", "id": id, "ok": ok] as [String: Any]) else { return }
        Link.shared?.send(type: Link.typeDragReply, text: String(decoding: d, as: UTF8.self))
    }
}
