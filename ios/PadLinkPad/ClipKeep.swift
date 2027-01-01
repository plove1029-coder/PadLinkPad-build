import UIKit

final class ClipKeep {
    static let shared = ClipKeep()

    private static let maxBytes = 20 << 20

    private enum Content {
        case item([String: Any])
        case files([NSItemProvider])
        case empty
    }

    private var content: Content?
    private var local = false
    private var count = -1
    private var turn = 0
    private var got: [String: Any] = [:]
    private var left = 0
    private var size = 0

    var ready: Bool { content != nil && count == UIPasteboard.general.changeCount }

    func noteEmpty() {
        if !ready, UIPasteboard.general.numberOfItems == 0 { set(.empty, local: true) }
    }

    func readOnce() {
        let pb = UIPasteboard.general
        guard !ready, pb.hasStrings || pb.hasImages, !pb.types.contains("com.apple.is-remote-clipboard") else { return }
        read()
    }

    func put(_ item: [String: Any], local: Bool) {
        let bytes = item.values.reduce(0) { $0 + (($1 as? Data)?.count ?? ($1 as? String)?.utf8.count ?? 0) }
        set(bytes <= Self.maxBytes ? .item(item) : nil, local: local)
    }

    func put(files: [NSItemProvider]) { set(.files(files), local: true) }

    private func set(_ c: Content?, local: Bool) {
        guard Link.shared?.lanMode == false else { return }
        turn += 1
        got = [:]
        content = c
        self.local = local
        count = UIPasteboard.general.changeCount
    }

    func read() {
        guard Link.shared?.lanMode == false else { return }
        let pb = UIPasteboard.general, now = pb.changeCount
        turn += 1
        got = [:]
        content = nil
        guard pb.numberOfItems == 1, let p = pb.itemProviders.first else { return }
        let types = p.registeredTypeIdentifiers, mine = turn
        left = types.count
        size = 0
        for t in types {
            _ = p.loadDataRepresentation(forTypeIdentifier: t) { data, _ in
                DispatchQueue.main.async { self.came(data, t, turn: mine, count: now) }
            }
        }
    }

    private func came(_ data: Data?, _ type: String, turn mine: Int, count now: Int) {
        guard mine == turn else { return }
        left -= 1
        if let data {
            got[type] = data
            size += data.count
        }
        if size > Self.maxBytes {
            turn += 1
            got = [:]
            return
        }
        guard left == 0 else { return }
        if !got.isEmpty, UIPasteboard.general.changeCount == now {
            content = .item(got)
            local = false
            count = now
        }
        got = [:]
    }

    func moved(from was: Int) {
        if count == was { count = UIPasteboard.general.changeCount }
    }

    @discardableResult func restore() -> Bool {
        let pb = UIPasteboard.general, before = pb.changeCount
        switch content {
        case .item(let item): pb.setItems([item], options: local ? [.localOnly: true] : [:])
        case .files(let files): pb.setItemProviders(files, localOnly: true, expirationDate: nil)
        case .empty: pb.items = []
        case nil: return false
        }
        let now = pb.changeCount
        guard now != before else { return false }
        count = now
        Link.shared?.sawChange(now)
        return true
    }
}
