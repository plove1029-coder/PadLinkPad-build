import SwiftUI

struct Activity: Identifiable {
    let id = UUID()
    let at = Date()
    let time: String
    let text: String
    let isError: Bool
    let isText: Bool
}

final class EventLog: ObservableObject {
    static let shared = EventLog()
    @Published private(set) var lines: [String] = []
    @Published private(set) var activities: [Activity] = []
    @Published private(set) var failure: Activity?
    private let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
    private let shortFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    func add(_ s: String) {
        let line = "\(fmt.string(from: Date())) \(s)"
        DispatchQueue.main.async {
            self.lines.append(line)
            if self.lines.count > 200 { self.lines.removeFirst(self.lines.count - 200) }
        }
    }

    func addActivity(_ s: String, error: Bool, text: Bool, quiet: Bool = false) {
        let a = Activity(time: shortFmt.string(from: Date()), text: s, isError: error, isText: text)
        DispatchQueue.main.async {
            self.activities.insert(a, at: 0)
            if self.activities.count > 20 { self.activities.removeLast(self.activities.count - 20) }
            if error { if !quiet { self.setFailure(a) } } else if let f = self.failure, !text || f.isText { self.setFailure(nil) }
        }
    }

    func setFailure(_ a: Activity?) {
        withAnimation(UI.move) { failure = a }
    }
}

func log(_ s: String) { EventLog.shared.add(s) }

func event(_ s: String) {
    log("[이벤트] \(s)")
    DispatchQueue.main.async { Link.shared?.send(type: Link.typeEvent, text: s) }
}

func activity(_ s: String, error: Bool = false, text: Bool = false, quiet: Bool = false) {
    EventLog.shared.addActivity(s, error: error, text: text, quiet: quiet)
}
