import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

struct PhoneView: View {
    @StateObject private var link = Link(lan: true)
    @ObservedObject private var speaker = Speaker.shared
    @ObservedObject private var log = EventLog.shared
    @ObservedObject private var pip = PipKeeper.shared
    @AppStorage("onboarded") private var onboarded = false
    @State private var showOnboarding = false
    @State private var qrHint = false
    @State private var picking = false
    @State private var showSend = false

    private var laptop: Bool { link.laptopKnown || link.connected }

    var body: some View {
        NavStack {
            ScrollView {
                VStack(spacing: 16) {
                    statusHeader
                        .contentShape(Rectangle())
                        .onTapGesture { if laptop && link.connected { withAnimation(.snappy) { showSend.toggle() } } }
                        .accessibilityAction(named: showSend ? "보내기 닫기" : "파일·클립보드 보내기") {
                            if laptop && link.connected { withAnimation(.snappy) { showSend.toggle() } }
                        }
                    if showSend && laptop && link.connected {
                        SendTiles(picking: $picking, link: link)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if let p = link.bleProgress { TransferRow(text: p.text, value: p.value) }
                    if laptop {
                        if link.connected, pip.supported, !pip.active, pip.wanted || !PipKeeper.offByDefault {
                            NoticeRow(symbol: "pip", text: "뒤에서 켜 두기가 꺼져 있어 앱을 닫으면 클립보드가 멈춰요",
                                      actionTitle: "켜기") { pip.start() }
                        }
                        if link.connected, !link.classicOk {
                            NoticeRow(symbol: "link", text: "마우스 쓸 때 AssistiveTouch가 저절로 안 켜져요",
                                      actionTitle: "다시 연결", busy: link.classicRetrying) { link.retryClassic() }
                        }
                        MusicCard(enabled: link.connected && link.wifi == .ok)
                        SoundCard()
                        ActivityCard()
                        KeepAliveCard(pip: pip)
                    }
                    HelpLinks(phone: true) { showOnboarding = true }
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("PadLink")
        }
        .sheet(isPresented: $showOnboarding, onDismiss: { onboarded = true; Permissions.shared.skipAll() }) {
            OnboardingView(phone: true) { showOnboarding = false }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): urls.forEach { link.sendFile($0) }
            case .failure(let e): EventLog.shared.add("파일 고르기 실패: \(e.localizedDescription)")
            }
        }
        .onAppear {
            Permissions.shared.whenDone {
                ScreenshotCopier.shared.start()
                AppExpiry.scheduleReminder()
            }
            if !onboarded, CBManager.authorization == .notDetermined { showOnboarding = true } else { Permissions.shared.skipAll() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { qrHint = true }
            let l = link
            pip.statusText = { [weak l] in
                guard let l else { return "노트북" }
                return l.deviceName.isEmpty ? "노트북" : l.deviceName
            }
            pip.connected = { [weak l] in l?.connected ?? false }
            pip.wifiBad = { false }
            pip.setup()
        }
        .onOpenURL { url in
            if LaptopMusic.shared.openLink(url) {
                event("Apple Music 링크를 노트북으로")
            } else if LanClient.shared.importLink(url) {
                event("노트북 Wi-Fi 정보 받음(QR)")
                link.restartLan()
                if speaker.on { speaker.set(false); speaker.set(true) }
            } else {
                event("모르는 주소: \(url.absoluteString.prefix(40))")
            }
            link.laptopKnown = LanClient.shared.ready
        }
    }


    @ViewBuilder private var statusHeader: some View {
        if !laptop && qrHint {
            StatusHeader(symbol: "qrcode.viewfinder", color: .orange, title: "노트북 QR을 찍어 주세요",
                         detail: "블루투스로 노트북을 못 찾았어요. 노트북 트레이 PadLink 오른쪽 클릭 › 「아이폰 연결 QR…」을 카메라로 찍고 「PadLink에서 열기」를 눌러 주세요",
                         spinner: true)
        } else if !laptop {
            StatusHeader(symbol: "antenna.radiowaves.left.and.right", color: .gray, title: "노트북 찾는 중",
                         detail: "블루투스로 노트북 PadLink를 찾고 있어요", spinner: true)
        } else if link.connected {
            let ok = link.wifi == .ok
            StatusHeader(symbol: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill", color: ok ? .green : .orange,
                         title: ok ? "노트북과 연결됨" : "블루투스로 연결됨",
                         detail: ok ? ""
                                    : "Wi-Fi로는 노트북에 안 닿아요 · 글만 오가고 사진·파일·스피커로 쓰기는 같은 Wi-Fi에서 돼요",
                         chips: [ok ? StatusChip(tone: .good, text: "Wi-Fi") : StatusChip(tone: .warn, text: "Wi-Fi 안 닿음 · 사진·파일 멈춤")]
                                + StatusChip.expiry(),
                         titleTrailing: link.deviceName.isEmpty ? "노트북" : link.deviceName, chipsInline: true)
        } else {
            StatusHeader(symbol: "antenna.radiowaves.left.and.right", color: .gray, title: "노트북 찾는 중",
                         detail: "노트북 PadLink가 켜져 있는지, 같은 Wi-Fi인지 확인해 주세요. 계속 안 되면 QR을 다시 찍어 주세요",
                         spinner: true, chips: StatusChip.expiry(), actionTitle: "다시 연결") { link.reconnect() }
        }
    }

}
