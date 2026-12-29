import AVFoundation
import Speech
import SwiftUI

final class VoiceSearch: ObservableObject {
    enum Phase { case off, starting, on }
    @Published private(set) var phase = Phase.off
    @Published private(set) var heard = ""
    @Published var said: String?
    @Published var denied = false

    private var turn = 0
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var timer: Timer?
    private var began = 0.0, lastWord = 0.0
    private var observers: [NSObjectProtocol] = []

    private let line = DispatchQueue(label: "padlink.voice", qos: .userInitiated)
    private var engine: AVAudioEngine?
    private var changed: NSObjectProtocol?

    init() {
        let c = NotificationCenter.default
        observers.append(c.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in self?.stop() })
        observers.append(c.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if raw == AVAudioSession.InterruptionType.began.rawValue { self?.stop() }
        })
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }


    func start() {
        guard phase == .off else { return }
        phase = .starting
        heard = ""
        turn += 1
        let me = turn
        SFSpeechRecognizer.requestAuthorization { [weak self] speech in
            guard speech == .authorized else {
                DispatchQueue.main.async { self?.refused(me) }
                return
            }
            AVAudioSession.sharedInstance().requestRecordPermission { mic in
                DispatchQueue.main.async {
                    if mic { self?.open(me) } else { self?.refused(me) }
                }
            }
        }
    }

    func finish() {
        guard phase != .off else { return }
        let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        stop()
        if !text.isEmpty { said = text }
    }

    func stop() {
        guard phase != .off else { return }
        turn += 1
        phase = .off
        timer?.invalidate()
        timer = nil
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        recognizer = nil
        line.async { self.closeMic() }
    }

    private func refused(_ me: Int) {
        guard me == turn, phase == .starting else { return }
        phase = .off
        denied = true
    }

    private func fail(_ why: String) {
        stop()
        LaptopMusic.shared.failure = why
    }


    private func open(_ me: Int) {
        guard me == turn, phase == .starting else { return }
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: "ko-KR")), r.isAvailable else {
            return fail("지금은 받아쓰기를 사용할 수 없어요")
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .search
        recognizer = r
        request = req
        line.async { [weak self] in
            guard let self else { return }
            let ok = self.openMic(req)
            DispatchQueue.main.async {
                guard me == self.turn, self.phase == .starting else { return }
                if ok { self.listen(r, req, me) } else { self.fail("마이크를 켤 수 없어요") }
            }
        }
    }

    private func listen(_ r: SFSpeechRecognizer, _ req: SFSpeechAudioBufferRecognitionRequest, _ me: Int) {
        phase = .on
        began = CACurrentMediaTime()
        lastWord = began
        task = r.recognitionTask(with: req) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            let code = (error as NSError?)?.code
            let why = error?.localizedDescription
            DispatchQueue.main.async { self?.got(text, final: final, code: code, why: why, me) }
        }
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func got(_ text: String?, final: Bool, code: Int?, why: String?, _ me: Int) {
        guard me == turn, phase == .on else { return }
        if let text, !text.isEmpty, text != heard {
            heard = text
            lastWord = CACurrentMediaTime()
        }
        if final { return finish() }
        guard let code else { return }
        event("받아쓰기 오류 \(code): \(why ?? "")")
        if !heard.isEmpty { return finish() }
        switch code {
        case 1110: stop()
        case 201: fail("설정 › 일반 › 키보드에서 받아쓰기를 켜 주세요")
        default: fail("말을 알아듣지 못했어요")
        }
    }

    private func tick() {
        guard phase == .on else { return }
        let now = CACurrentMediaTime()
        if now - lastWord > (heard.isEmpty ? 6 : 1.5) || now - began > 50 { finish() }
    }


    private func openMic(_ req: SFSpeechAudioBufferRecognitionRequest) -> Bool {
        let t = CACurrentMediaTime()
        ScreenAudio.hush = true
        ScreenAudio.listening = true
        do {
            try ScreenAudio.applySession()
            try AVAudioSession.sharedInstance().setActive(true)
            let e = AVAudioEngine()
            engine = e
            changed = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: nil) { [weak self] _ in
                self?.line.async { self?.resume(req) }
            }
            guard try run(e, req) else { return false }
            event("받아쓰기 시작: 여는 데 \(Int((CACurrentMediaTime() - t) * 1000))ms")
            return true
        } catch {
            event("받아쓰기 못 켬: \(error.localizedDescription)")
            return false
        }
    }

    private func run(_ e: AVAudioEngine, _ req: SFSpeechAudioBufferRecognitionRequest) throws -> Bool {
        let input = e.inputNode
        input.removeTap(onBus: 0)
        let f = input.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else {
            event("받아쓰기: 마이크 형식이 비어 있음")
            return false
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: f) { buf, _ in req.append(buf) }
        e.prepare()
        try e.start()
        return true
    }

    private func resume(_ req: SFSpeechAudioBufferRecognitionRequest) {
        guard let e = engine, !e.isRunning else { return }
        let ok = (try? run(e, req)) ?? false
        event("받아쓰기: 소리 길이 바뀌어 다시 켬(\(ok ? "됨" : "안 됨"))")
    }

    private func closeMic() {
        guard ScreenAudio.listening else { return }
        if let o = changed { NotificationCenter.default.removeObserver(o) }
        changed = nil
        if let e = engine {
            e.inputNode.removeTap(onBus: 0)
            e.stop()
            engine = nil
        }
        ScreenAudio.listening = false
        do { try ScreenAudio.applySession() } catch { event("받아쓰기 뒤 소리 되돌리기 실패: \(error.localizedDescription)") }
        event("받아쓰기 끝")
        line.asyncAfter(deadline: .now() + 0.4) { if !ScreenAudio.listening { ScreenAudio.hush = false } }
    }
}

struct ListeningMic: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var big = false

    var body: some View {
        Image(systemName: "mic.fill").foregroundColor(.accentColor)
            .scaleEffect(big ? 1.25 : 1)
            .animation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true), value: big)
            .onAppear { if !still { big = true } }
    }
}

struct VoiceHook: ViewModifier {
    @ObservedObject var voice: VoiceSearch
    let hear: (String) -> Void
    let done: (String) -> Void
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .onChange(of: voice.heard) { h in
                if voice.phase == .on, !h.isEmpty { hear(h) }
            }
            .onChange(of: voice.said) { said in
                guard let said else { return }
                voice.said = nil
                done(said)
            }
            .onDisappear { voice.stop() }
            .alert("마이크와 음성 인식 권한이 필요해요", isPresented: $voice.denied) {
                Button("취소", role: .cancel) {}
                Button("설정 열기") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            } message: {
                Text("설정 › PadLink에서 마이크와 음성 인식을 켜 주세요")
            }
    }
}
