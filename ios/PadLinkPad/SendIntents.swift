import AppIntents
import UIKit


@available(iOS 16, *)
struct SendFilesIntent: AppIntent {
    static var title: LocalizedStringResource = "노트북으로 파일 보내기"
    static var description = IntentDescription("사진·영상·파일을 노트북 다운로드 폴더의 PadLink로 보내요. 노트북이 꺼져 있으면 다음에 연결될 때 자동으로 보내요.")
    static var openAppWhenRun = false

    @Parameter(title: "파일", supportedTypeIdentifiers: ["public.item"], inputConnectionBehavior: .connectToPreviousIntentResult)
    var files: [IntentFile]

    static var parameterSummary: some ParameterSummary { Summary("노트북으로 \(\.$files) 보내기") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await SendWake.up()
        let bt = await BackgroundTime("단축어 파일 보내기")
        var ids = Set<String>()
        for f in files {
            if let id = await Self.keep(f) { ids.insert(id) }
        }
        let outcome = await SendBox.shared.watch(ids, sec: 15)
        await bt.end()
        guard !ids.isEmpty else { throw SendError.say("파일을 읽지 못했어요") }
        let what = ids.count == 1 ? "파일" : "파일 \(ids.count)개"
        let text: String
        switch outcome {
        case .sent: text = "\(what)\(ids.count == 1 ? "을" : "를") 노트북으로 보냈어요"
        case .sending: text = "\(what)\(ids.count == 1 ? "을" : "를") 보내는 중이에요. 클 때는 PadLink를 열어 두세요"
        case .waiting: text = "지금은 노트북에 연결할 수 없어요. 연결되면 자동으로 보낼게요"
        case .failed(let why): throw SendError.say(why)
        }
        return .result(dialog: IntentDialog(stringLiteral: text))
    }

    private static func keep(_ f: IntentFile) async -> String? {
        if let u = f.fileURL {
            let access = u.startAccessingSecurityScopedResource()
            defer { if access { u.stopAccessingSecurityScopedResource() } }
            return await SendBox.shared.keep(u, name: f.filename)
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("intent-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        do { try f.data.write(to: tmp) } catch { return nil }
        return await SendBox.shared.keep(tmp, name: f.filename)
    }
}

@available(iOS 16, *)
struct SendTextIntent: AppIntent {
    static var title: LocalizedStringResource = "노트북으로 텍스트 보내기"
    static var description = IntentDescription("텍스트나 링크를 노트북 클립보드에 넣어요. 노트북에서 바로 붙여넣으면 돼요.")
    static var openAppWhenRun = false

    @Parameter(title: "텍스트", inputConnectionBehavior: .connectToPreviousIntentResult)
    var text: String

    static var parameterSummary: some ParameterSummary { Summary("노트북으로 \(\.$text) 보내기") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !text.isEmpty else { throw SendError.say("보낼 텍스트가 없어요") }
        guard text.utf8.count <= 512 * 1024 else { throw SendError.say("텍스트가 너무 길어요") }
        try await SendWake.up()
        guard await SendText.send(text) else { throw SendError.say("노트북에 연결할 수 없어요. 같은 Wi-Fi인지 확인해 주세요") }
        return .result(dialog: IntentDialog(stringLiteral: "노트북 클립보드에 넣었어요"))
    }
}

@available(iOS 16, *)
enum SendError: Error, CustomLocalizedStringResourceConvertible {
    case say(String)
    var localizedStringResource: LocalizedStringResource {
        switch self { case .say(let s): return LocalizedStringResource(stringLiteral: s) }
    }
}

@available(iOS 16, *)
private enum SendWake {
    static func up() async throws {
        guard LanClient.shared.ready else { throw SendError.say("PadLink를 열어 노트북과 먼저 연결해 주세요") }
        await MainActor.run {
            if UIDevice.current.userInterfaceIdiom == .phone { Permissions.shared.skipAll() } else { Permissions.shared.run() }
        }
    }
}

private enum SendText {
    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var ok: Bool?
        var value: Bool? { lock.lock(); defer { lock.unlock() }; return ok }
        func set(_ v: Bool) { lock.lock(); if ok == nil { ok = v }; lock.unlock() }
    }

    static func send(_ text: String) async -> Bool {
        let body = Data(text.utf8)
        var frame = Data([Link.typeClipboard])
        withUnsafeBytes(of: UInt32(body.count).bigEndian) { frame.append(contentsOf: $0) }
        frame.append(body)
        let out = frame, answer = Answer()
        let device = await MainActor.run { UIDevice.current.userInterfaceIdiom == .phone ? "iPhone" : "iPad" }
        let t = Task {
            do {
                try await LanClient.shared.stream("LINK 1 \(device)", noDelay: true, onOpen: { write in
                    write(out)
                    answer.set(true)
                }) { _ in }
            } catch {
                answer.set(false)
            }
        }
        for _ in 0..<100 where answer.value == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        let ok = answer.value ?? false
        if ok {
            try? await Task.sleep(nanoseconds: UInt64(700 + body.count / 200) * 1_000_000)
        }
        t.cancel()
        if ok { event("단축어 글 보냄(\(text.count)자)"); return true }
        return await MainActor.run { Link.shared?.sendOverBluetooth(type: Link.typeClipboard, text: text) ?? false }
    }
}
