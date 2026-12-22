import AVFoundation
import Foundation

final class AirPlayVolume {
    static let shared = AirPlayVolume()
    private var obs: NSKeyValueObservation?
    private var timer: Timer?
    private var lastSent = -2

    func start() {
        guard obs == nil else { return }
        let s = AVAudioSession.sharedInstance()
        obs = s.observe(\.outputVolume, options: [.new]) { [weak self] _, _ in DispatchQueue.main.async { self?.report(force: false) } }
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.report(force: false)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.report(force: true) }
        report(force: true)
    }

    private var onAirPlay: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }

    private func report(force: Bool) {
        let v = onAirPlay ? Int((AVAudioSession.sharedInstance().outputVolume * 100).rounded()) : -1
        if v == lastSent && !(force && v >= 0) { return }
        lastSent = v
        Link.shared?.send(type: Link.typeDiag, text: "airvol \(v) \(Speaker.model)")
    }

    func laptopSet(_ percent: Int) {
        guard onAirPlay else { return }
        SystemVolume.shared.set(Double(percent) / 100)
    }
}
