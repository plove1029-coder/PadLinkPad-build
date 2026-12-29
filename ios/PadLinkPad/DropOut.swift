import SwiftUI
import UniformTypeIdentifiers

struct DropOut: UIViewRepresentable {
    let link: Link

    func makeUIView(context: Context) -> Probe {
        let v = Probe()
        v.link = link
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ v: Probe, context: Context) {}

    final class Probe: UIView, UIDropInteractionDelegate {
        weak var link: Link?
        private var drop: UIDropInteraction?
        private weak var host: UIWindow?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let drop { host?.removeInteraction(drop) }
            drop = nil
            guard let window else { return }
            let d = UIDropInteraction(delegate: self)
            window.addInteraction(d)
            drop = d
            host = window
        }

        func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
            session.localDragSession == nil && link?.connected == true
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
            UIDropProposal(operation: .copy)
        }

        func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
            event("끌어다 놓음 \(session.items.count)개 → 노트북")
            for item in session.items { send(item.itemProvider) }
        }

        private func send(_ p: NSItemProvider) {
            let types = p.registeredTypeIdentifiers.compactMap { UTType($0) }
            let media = types.contains { $0.conforms(to: .image) || $0.conforms(to: .movie) }
            if !media && types.contains(where: { $0.conforms(to: .url) && !$0.conforms(to: .fileURL) }) {
                _ = p.loadObject(ofClass: URL.self) { [weak self] url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { self?.send(text: url.absoluteString) }
                }
                return
            }
            if p.suggestedName == nil && p.canLoadObject(ofClass: String.self) {
                _ = p.loadObject(ofClass: String.self) { [weak self] s, _ in
                    guard let s else { return }
                    DispatchQueue.main.async { self?.send(text: s) }
                }
                return
            }
            guard let type = types.first(where: { $0.conforms(to: .data) && !$0.conforms(to: .url) }) else {
                activity("이 항목은 노트북으로 보낼 수 없어요", error: true)
                return
            }
            _ = p.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                guard let url else {
                    event("놓은 것을 못 읽음: \(error?.localizedDescription ?? "?")")
                    activity("놓은 파일을 읽을 수 없어요", error: true)
                    return
                }
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-Inbox")
                let to = dir.appendingPathComponent(url.lastPathComponent)
                do {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: to)
                } catch {
                    event("놓은 것을 못 담음: \(error.localizedDescription)")
                    activity("놓은 파일을 읽을 수 없어요", error: true)
                    return
                }
                DispatchQueue.main.async { SendBox.shared.add(to) }
            }
        }

        private func send(text: String) {
            guard let link, !text.isEmpty else { return }
            link.send(type: Link.typeClipboard, text: text)
            activity("텍스트를 보냈어요 (\(text.count)자)", text: true)
        }
    }
}
