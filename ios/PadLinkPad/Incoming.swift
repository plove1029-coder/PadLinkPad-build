import QuickLook
import SwiftUI

struct Incoming: ViewModifier {
    @ObservedObject var link: Link
    @State private var preview: URL?
    @State private var ask: [URL] = []

    func body(content: Content) -> some View {
        content
            .onOpenURL { receive($0) }
            .alert("노트북을 바꿀까요?", isPresented: Binding(get: { link.otherLaptop != nil }, set: { _ in }), presenting: link.otherLaptop) { o in
                Button("바꾸기") { link.answerLaptop(o, change: true) }
                Button("취소", role: .cancel) { link.answerLaptop(o, change: false) }
            } message: { o in
                Text(Self.question(o))
            }
            .quickLookPreview($preview)
            .background(Color.clear.alert("노트북으로 보낼까요?", isPresented: Binding(get: { !ask.isEmpty }, set: { _ in })) {
                Button("보내기") { answer(true) }
                Button("취소", role: .cancel) { answer(false) }
            } message: {
                Text(ask.count > 1 ? "파일 \(ask.count)개" : ask.first?.lastPathComponent ?? "")
            })
    }

    private func answer(_ send: Bool) {
        let all = ask
        ask = []
        for u in all {
            if send { SendBox.shared.add(u) }
            u.stopAccessingSecurityScopedResource()
        }
    }

    private static func question(_ o: OtherLaptop) -> String {
        let what = "복사한 텍스트·사진과 파일이 새 노트북(\(o.name))으로 가요. "
        return what + (o.info.code.isEmpty ? "내 노트북이 아니면 취소해 주세요."
                                           : "노트북의 「iPhone › QR 코드…」 창에 나온 확인 번호가 \(o.info.code)일 때만 바꿔 주세요.")
    }

    private func receive(_ url: URL) {
        if url.isFileURL {
            if SendBox.isReceived(url) {
                preview = url
            } else if SendBox.isInboxCopy(url) {
                SendBox.shared.add(url)
            } else if url.startAccessingSecurityScopedResource() {
                ask.append(url)
            } else {
                event("파일을 열 수 없음: \(url.lastPathComponent)")
                activity("파일을 열 수 없어요. 공유 메뉴에서 PadLink를 선택해 주세요", error: true)
            }
            return
        }
        if LaptopMusic.shared.openLink(url) { event("Apple Music 링크를 노트북으로"); return }
        guard let info = LanClient.readLink(url) else { event("모르는 주소: \(url.absoluteString.prefix(40))"); return }
        link.scanned(info)
    }
}
