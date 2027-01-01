import AVKit
import SwiftUI
import UIKit

final class PipKeeper: NSObject, ObservableObject {
    static let shared = PipKeeper()

    @Published var active = false
    @Published var possible = false
    @Published var supported = AVPictureInPictureController.isPictureInPictureSupported()
    @Published private(set) var displayLayer: AVSampleBufferDisplayLayer?
    private var didSetup = false
    private var startWhenPossible = false
    static let offByDefault: Bool = { if #available(iOS 16, *) { return false } else { return true } }()
    static let sessionMode: AVAudioSession.Mode = .moviePlayback
    private var controller: AVPictureInPictureController?
    private var timer: Timer?
    private var possibleObservation: NSKeyValueObservation?
    private var suspendedObservation: NSKeyValueObservation?
    var statusText: () -> String = { "PadLink" }
    var connected: () -> Bool = { false }
    var wifiBad: () -> Bool = { false }

    private static let offKey = "pipOff"
    private static let onKey = "pipOn"
    @Published private(set) var wanted = PipKeeper.offByDefault ? UserDefaults.standard.bool(forKey: PipKeeper.onKey)
                                                               : !UserDefaults.standard.bool(forKey: PipKeeper.offKey)
    private var autoTried = false
    private var activeObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?
    private var returning = false

    func setup() {
        guard !didSetup else { return }
        didSetup = true
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: Self.sessionMode, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            log("오디오 세션 설정 실패: \(error.localizedDescription)")
        }
        guard supported else { log("이 기기는 PIP를 지원하지 않음"); return }
        if Self.offByDefault && !wanted {
            log("PIP 레이어 안 만듦(꺼 둠, 「켜기」를 누르면 만듦)")
            return
        }
        build()
    }

    private func build() {
        guard controller == nil else { return }
        let layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspect
        layer.preventsDisplaySleepDuringVideoPlayback = false
        var tb: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &tb)
        if let tb {
            CMTimebaseSetTime(tb, time: CMClockGetTime(CMClockGetHostTimeClock()))
            CMTimebaseSetRate(tb, rate: Self.offByDefault && !wanted ? 0 : 1.0)
            layer.controlTimebase = tb
        }
        displayLayer = layer
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer, playbackDelegate: self)
        let c = AVPictureInPictureController(contentSource: source)
        c.delegate = self
        c.canStartPictureInPictureAutomaticallyFromInline = wanted
        c.requiresLinearPlayback = true
        possibleObservation = c.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] c, _ in
            let p = c.isPictureInPicturePossible
            DispatchQueue.main.async {
                guard let self else { return }
                self.possible = p
                guard p else { return }
                if self.startWhenPossible {
                    self.startWhenPossible = false
                    event("PIP 켜는 중(레이어 만든 뒤)")
                    c.startPictureInPicture()
                } else {
                    self.autoStart()
                }
            }
            log("PIP 켤 수 있음: \(p ? "예" : "아니요")")
        }
        suspendedObservation = c.observe(\.isPictureInPictureSuspended, options: [.new]) { c, _ in
            event("PIP 일시 중단: \(c.isPictureInPictureSuspended ? "예" : "아니요")")
        }
        controller = c
        activeObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.autoStart()
        }
        backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.autoTried = false
        }
        render()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.render()
        }
        timer?.tolerance = 0.2
        log("PIP 준비됨(화면 꺼짐 막기 \(layer.preventsDisplaySleepDuringVideoPlayback ? "켬" : "끔"), \(wanted ? "켬" : "끔"))")
    }

    private func tearDown() {
        timer?.invalidate()
        timer = nil
        possibleObservation = nil
        suspendedObservation = nil
        if let o = activeObserver { NotificationCenter.default.removeObserver(o) }
        activeObserver = nil
        if let o = backgroundObserver { NotificationCenter.default.removeObserver(o) }
        backgroundObserver = nil
        controller?.delegate = nil
        controller = nil
        displayLayer?.flush()
        displayLayer?.controlTimebase = nil
        displayLayer = nil
        drawn = nil
        possible = false
        startWhenPossible = false
        log("PIP 레이어 치움(꺼 둠)")
    }

    func start() {
        if !didSetup { setup() }
        guard let c = controller else {
            guard supported else { return }
            remember(true)
            startWhenPossible = true
            autoTried = true
            log("PIP 레이어 만드는 중(켜기)")
            build()
            return
        }
        if c.isPictureInPictureActive {
            remember(false)
            c.stopPictureInPicture()
            return
        }
        remember(true)
        guard c.isPictureInPicturePossible else {
            log("아직 PIP를 켤 수 없음(홈 뒤에 둔 그림이 화면에 붙었는지 확인)")
            return
        }
        log("PIP 켜는 중")
        c.startPictureInPicture()
    }

    private func remember(_ on: Bool) {
        wanted = on
        UserDefaults.standard.set(!on, forKey: Self.offKey)
        UserDefaults.standard.set(on, forKey: Self.onKey)
        controller?.canStartPictureInPictureAutomaticallyFromInline = on
        if Self.offByDefault, let tb = displayLayer?.controlTimebase { CMTimebaseSetRate(tb, rate: on ? 1.0 : 0) }
    }

    private func autoStart() {
        guard wanted, !autoTried else { return }
        Permissions.shared.whenDone { [weak self] in
            guard let self, self.wanted, !self.autoTried, UIApplication.shared.applicationState == .active,
                  let c = self.controller else { return }
            if c.isPictureInPictureActive { self.autoTried = true; return }
            guard c.isPictureInPicturePossible else { return }
            self.autoTried = true
            event("PIP 저절로 켜는 중(앱 열림)")
            c.startPictureInPicture()
        }
    }

    private var drawn: (key: String, pixel: CVPixelBuffer)?
    var carried: UIImage? {
        didSet {
            carriedNo += 1
            render()
        }
    }
    private var carriedNo = 0
    private func render() {
        guard let displayLayer else { return }
        let on = connected()
        let half = on && wifiBad()
        let text = statusText()
        let key = carried == nil ? "\(on)\(half)\(text)" : "끄는 그림 \(carriedNo)"
        if drawn?.key != key {
            guard let pixel = Self.pixelBuffer(from: carried ?? picture(text, on: on, half: half)) else { log("PIP 그림 버퍼 만들기 실패"); return }
            drawn = (key, pixel)
        }
        guard let pixel = drawn?.pixel, let buffer = Self.sampleBuffer(pixel) else { log("PIP 그림 버퍼 만들기 실패"); return }
        if displayLayer.status == .failed {
            log("표시 레이어 오류: \(displayLayer.error?.localizedDescription ?? "?") — 다시 시작")
            displayLayer.flush()
        }
        displayLayer.enqueue(buffer)
    }

    private func picture(_ text: String, on: Bool, half: Bool) -> UIImage {
        let size = CGSize(width: 240, height: 180)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 5
        let dot: UIColor = half ? .systemOrange : on ? .systemGreen : .systemGray
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(white: 0.08, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            dot.setFill()
            UIBezierPath(ovalIn: CGRect(x: 20, y: 24, width: 18, height: 18)).fill()
            let title: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 30), .foregroundColor: UIColor.white]
            ("PadLink" as NSString).draw(at: CGPoint(x: 50, y: 14), withAttributes: title)
            let body: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 20), .foregroundColor: UIColor.white]
            (text as NSString).draw(in: CGRect(x: 20, y: 70, width: 210, height: 50), withAttributes: body)
            let state: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 18),
                                                        .foregroundColor: on ? dot : UIColor.lightGray]
            ((half ? "블루투스만 연결됨" : on ? "연결됨" : "연결 해제됨") as NSString).draw(at: CGPoint(x: 20, y: 128), withAttributes: state)
        }
    }

    private static func pixelBuffer(from image: UIImage) -> CVPixelBuffer? {
        guard let cg = image.cgImage else { return nil }
        let w = cg.width, h = cg.height
        var pb: CVPixelBuffer?
        let attrs = [kCVPixelBufferCGImageCompatibilityKey: true,
                     kCVPixelBufferCGBitmapContextCompatibilityKey: true,
                     kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, attrs, &pb) == kCVReturnSuccess, let pixel = pb else { return nil }
        CVPixelBufferLockBaseAddress(pixel, [])
        if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: w, height: h, bitsPerComponent: 8,
                               bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        CVPixelBufferUnlockBaseAddress(pixel, [])
        return pixel
    }

    private static func sampleBuffer(_ pixel: CVPixelBuffer) -> CMSampleBuffer? {
        var fmt: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixel, formatDescriptionOut: &fmt)
        guard let format = fmt else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 1),
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixel, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &sb)
        if let s = sb, let arr = CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: true), CFArrayGetCount(arr) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(arr, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sb
    }
}

extension PipKeeper: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) {
        DispatchQueue.main.async {
            self.active = true
            let before = self.displayLayer?.preventsDisplaySleepDuringVideoPlayback ?? false
            self.displayLayer?.preventsDisplaySleepDuringVideoPlayback = false
            event("PIP 켜짐(화면 꺼짐 막기: 켜질 때 \(before ? "켬" : "끔") → 끔)")
        }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        DispatchQueue.main.async {
            self.active = false
            if Self.offByDefault && !self.wanted { self.tearDown() }
            if self.returning { self.returning = false; self.autoTried = false; self.autoStart() }
        }
        event("PIP 꺼짐")
    }

    func pictureInPictureController(_ c: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        DispatchQueue.main.async { self.returning = true }
        done(true)
    }

    func pictureInPictureController(_ c: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        event("PIP 시작 실패: \(error.localizedDescription)")
    }
}

extension PipKeeper: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ c: AVPictureInPictureController, setPlaying playing: Bool) {}
    func pictureInPictureControllerTimeRangeForPlayback(_ c: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }
    func pictureInPictureControllerIsPlaybackPaused(_ c: AVPictureInPictureController) -> Bool { false }
    func pictureInPictureController(_ c: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}
    func pictureInPictureController(_ c: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion: @escaping () -> Void) {
        completion()
    }
}

final class PipHostView: UIView {
    let host: AVSampleBufferDisplayLayer
    init(layer: AVSampleBufferDisplayLayer) {
        host = layer
        super.init(frame: .zero)
        backgroundColor = .black
        self.layer.addSublayer(layer)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        host.frame = bounds
    }
}

struct PipLayerView: UIViewRepresentable {
    let layer: AVSampleBufferDisplayLayer
    func makeUIView(context: Context) -> PipHostView { PipHostView(layer: layer) }
    func updateUIView(_ v: PipHostView, context: Context) { v.setNeedsLayout() }
}
