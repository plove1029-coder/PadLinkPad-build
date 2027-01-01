import UIKit
import UniformTypeIdentifiers

@MainActor final class DragIn: NSObject, UIDragInteractionDelegate {
    static let shared = DragIn()

    final class Job {
        let id: Int
        let kind: String
        let names: [String]
        var front = true
        var lifted = false
        var thumb: UIImage?
        var thumbDone = false
        var background: BackgroundTime?
        var panel: UIView?
        private let lock = NSLock()
        private var bodies: [Int: Task<URL, Error>] = [:]

        init(id: Int, kind: String, names: [String]) {
            self.id = id
            self.kind = kind
            self.names = names
        }

        func body(_ n: Int) -> Task<URL, Error> {
            lock.lock(); defer { lock.unlock() }
            if let t = bodies[n] { return t }
            let id = self.id, name = fileName(n)
            let t = Task { try await DragIn.download(id: id, n: n, name: name) }
            bodies[n] = t
            return t
        }

        var isFile: Bool { kind == "file" || kind == "image" }

        func fileName(_ n: Int) -> String {
            isFile && n < names.count ? Link.safeName(names[n]) : "text.txt"
        }
    }

    private var waiting: Job?
    private var current: Job?
    private var activeObserver: NSObjectProtocol?

    nonisolated private static let root = FileManager.default.temporaryDirectory.appendingPathComponent("dragin")


    func handle(_ o: [String: Any]) {
        if DragPip.shared.handle(o) || DragGive.shared.handle(o) { return }
        guard let op = o["op"] as? String, let id = (o["id"] as? NSNumber)?.intValue else { return }
        if op == "end" {
            event("끌기(\(id)) 끝: \(o["how"] as? String ?? "?")")
            if waiting?.id == id { waiting = nil }
            guard let job = current, job.id == id else { return }
            guard job.lifted else { removePanel(); return }
            job.panel?.alpha = 0
            job.panel?.isUserInteractionEnabled = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                if self?.current === job { self?.removePanel() }
            }
            return
        }
        guard op == "in", let kind = o["kind"] as? String, let items = o["items"] as? [[String: Any]], !items.isEmpty else { return }
        if Link.shared?.wifi.isBad == true { event("끌기(\(id)): Wi-Fi가 안 닿아 받지 않음"); return }
        Self.sweep()
        removePanel()
        let job = Job(id: id, kind: kind, names: items.map { $0["name"] as? String ?? "" })
        event("끌기(\(id)) 들어옴: \(kind) \(items.count)개(\(Link.appState()))")
        if kind == "file" { fetchThumb(job) } else { job.thumbDone = true }
        if activeObserver == nil {
            activeObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { self?.showWaiting() }
            }
        }
        waiting = job
        if UIApplication.shared.applicationState != .background {
            showWaiting()
        } else {
            job.front = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                if self?.waiting === job { self?.waiting = nil }
            }
        }
    }

    private func fetchThumb(_ job: Job) {
        Task {
            let data = try? await LanClient.shared.fetch("DRAGTHUMB \(job.id)")
            await MainActor.run {
                job.thumb = data.flatMap { UIImage(data: $0) }
                job.thumbDone = true
            }
        }
    }


    private static func window() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let front = scenes.filter { $0.activationState == .foregroundActive } + scenes.filter { $0.activationState != .foregroundActive }
        let windows = front.flatMap { $0.windows }
        return windows.first { $0.isKeyWindow } ?? windows.first
    }

    private func showWaiting() {
        guard let job = waiting, let window = Self.window() else { return }
        waiting = nil
        guard window.bounds.size == window.screen.bounds.size else {
            event("끌기(\(job.id)): PadLink가 화면 전체가 아니라 받지 않음")
            return
        }
        current = job
        let panel = DragPanel(frame: window.bounds, job: job)
        panel.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let drag = UIDragInteraction(delegate: self)
        drag.isEnabled = true
        panel.addInteraction(drag)
        job.panel = panel
        window.addSubview(panel)
        panel.layoutIfNeeded()
        let settle: Double = job.front ? 0.05 : 0.15
        DispatchQueue.main.asyncAfter(deadline: .now() + settle) { [weak self] in self?.sayReady(job, tries: 30) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            if self?.current === job && !job.lifted {
                event("끌기(\(job.id)): 안 집혀 판을 치움")
                self?.removePanel()
            }
        }
    }

    private func sayReady(_ job: Job, tries: Int) {
        guard current === job else { return }
        if !job.thumbDone && tries > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in self?.sayReady(job, tries: tries - 1) }
            return
        }
        reply(["op": "ready", "id": job.id, "front": job.front])
    }

    private func removePanel() {
        current?.panel?.removeFromSuperview()
        current = nil
    }

    private func reply(_ o: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: o) else { return }
        Link.shared?.send(type: Link.typeDragReply, text: String(decoding: d, as: UTF8.self))
    }


    func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: UIDragSession) -> [UIDragItem] {
        guard let job = current, interaction.view === job.panel else { return [] }
        session.localContext = job
        return job.names.indices.map { n in
            let item = UIDragItem(itemProvider: Self.provider(job, n))
            item.localObject = n
            return item
        }
    }

    func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: UIDragSession) -> UITargetedDragPreview? {
        guard let job = session.localContext as? Job, let panel = job.panel, let n = item.localObject as? Int else { return nil }
        let view = Self.picture(job, n)
        let settings = UIDragPreviewParameters()
        settings.backgroundColor = .clear
        settings.visiblePath = UIBezierPath(roundedRect: view.bounds, cornerRadius: 12)
        let target = UIDragPreviewTarget(container: panel, center: session.location(in: panel))
        return UITargetedDragPreview(view: view, parameters: settings, target: target)
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionWillBegin session: UIDragSession) {
        guard let job = session.localContext as? Job else { return }
        job.lifted = true
        Task { @MainActor in job.background = BackgroundTime("끌어 놓기") }
        event("끌기(\(job.id)) 집힘")
        reply(["op": "lift", "id": job.id])
    }

    func dragInteraction(_ interaction: UIDragInteraction, session: UIDragSession, didEndWith operation: UIDropOperation) {
        guard let job = session.localContext as? Job else { return }
        let placed = operation == .copy || operation == .move
        event("끌기(\(job.id)) 놓음: \(placed ? "앱이 받음" : "받는 곳 없음")(\(Link.appState()))")
        reply(["op": "done", "id": job.id, "placed": placed])
        if current === job { removePanel() }
        if placed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 25) {
                Task { @MainActor in job.background?.end() }
            }
        } else {
            keep(job)
        }
    }


    nonisolated private static func type(_ name: String) -> UTType {
        let ext = (name as NSString).pathExtension
        return (ext.isEmpty ? nil : UTType(filenameExtension: ext)) ?? .data
    }

    nonisolated private static func provider(_ job: Job, _ n: Int) -> NSItemProvider {
        let p = NSItemProvider()
        if job.isFile {
            let name = job.fileName(n)
            let type = job.kind == "image" ? UTType.png : Self.type(name)
            p.suggestedName = name
            p.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all) { done in
                Task {
                    do { done(try await job.body(n).value, false, nil) } catch { done(nil, false, error) }
                }
                return nil
            }
        } else {
            if job.kind == "link" {
                p.registerObject(ofClass: NSURL.self, visibility: .all) { done in
                    Task {
                        do {
                            let s = try await Self.text(job, n)
                            done(NSURL(string: s.trimmingCharacters(in: .whitespacesAndNewlines)), nil)
                        } catch { done(nil, error) }
                    }
                    return nil
                }
            }
            p.registerObject(ofClass: NSString.self, visibility: .all) { done in
                Task {
                    do { done(try await Self.text(job, n) as NSString, nil) } catch { done(nil, error) }
                }
                return nil
            }
        }
        return p
    }

    nonisolated private static func text(_ job: Job, _ n: Int) async throws -> String {
        let file = try await job.body(n).value
        return String(decoding: try Data(contentsOf: file), as: UTF8.self)
    }

    nonisolated static func download(id: Int, n: Int, name: String) async throws -> URL {
        let dir = root.appendingPathComponent("\(id)-\(n)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        do {
            let h = try FileHandle(forWritingTo: url)
            defer { try? h.close() }
            try await LanClient.shared.request("DRAGGET \(id) \(n)", sink: { try h.write(contentsOf: $0) })
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            event("끌기(\(id)) 내용 \(n) 못 받음: \(error.localizedDescription)")
            throw error
        }
    }

    nonisolated static func sweep() {
        let fm = FileManager.default
        for d in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            let made = (try? d.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
            if Date().timeIntervalSince(made) > 600 { try? fm.removeItem(at: d) }
        }
    }

    private func keep(_ job: Job) {
        Task {
            var saved: [String] = []
            for n in job.names.indices {
                guard let from = try? await job.body(n).value else { continue }
                if job.isFile {
                    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    let to = Link.unique(docs.appendingPathComponent(job.fileName(n)))
                    do {
                        try FileManager.default.copyItem(at: from, to: to)
                        saved.append(to.lastPathComponent)
                    } catch { event("끌기(\(job.id)) 저장 실패: \(error.localizedDescription)") }
                } else if let data = try? Data(contentsOf: from) {
                    let s = String(decoding: data, as: UTF8.self)
                    await MainActor.run { Link.shared?.keepDragged(s) }
                }
            }
            if let first = saved.first {
                let what = saved.count == 1 ? "\(first) 파일을" : "파일 \(saved.count)개를"
                event("끌기(\(job.id)) 「파일」에 남김 \(saved.count)개")
                activity("\(what) 받았어요. 「파일」 앱의 PadLink 폴더에 있어요")
                await MainActor.run {
                    if UIApplication.shared.applicationState != .active { postNotice("\(what) 받았어요") }
                }
            }
            await MainActor.run { job.background?.end() }
        }
    }


    private static func symbol(_ job: Job, _ n: Int) -> String {
        switch job.kind {
        case "link": return "link"
        case "text": return "text.alignleft"
        case "image": return "photo"
        default:
            let t = type(job.fileName(n))
            if t.conforms(to: .image) { return "photo" }
            if t.conforms(to: .movie) { return "film" }
            if t.conforms(to: .audio) { return "music.note" }
            return "doc"
        }
    }

    private static func picture(_ job: Job, _ n: Int) -> UIView {
        let thumb = n == 0 ? job.thumb : nil
        let view = UIImageView(frame: CGRect(x: 0, y: 0, width: 96, height: 96))
        view.contentMode = .scaleAspectFit
        if let thumb {
            view.image = thumb
        } else {
            view.contentMode = .center
            view.backgroundColor = .secondarySystemBackground
            view.layer.cornerRadius = 12
            view.tintColor = .secondaryLabel
            view.image = UIImage(systemName: symbol(job, n), withConfiguration: UIImage.SymbolConfiguration(pointSize: 40))
        }
        return view
    }
}

private final class DragPanel: UIView {
    init(frame: CGRect, job: DragIn.Job) {
        super.init(frame: frame)
        backgroundColor = .systemBackground
        let label = UILabel()
        label.text = job.isFile && job.names.count > 1 ? "\(job.names.count)개 옮기는 중" : "옮기는 중"
        label.font = .preferredFont(forTextStyle: .headline)
        label.textColor = .secondaryLabel
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }
}
