import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

struct PhoneView: View {
    @StateObject private var link = Link(lan: true)
    @ObservedObject private var pip = PipKeeper.shared
    @Environment(\.openURL) private var openURL
    @AppStorage("onboarded") private var onboarded = false
    @State private var showOnboarding = false
    @State private var showSettings = false
    @State private var qrHint = false
    @State private var picking = false
    @State private var showSend = false

    private var laptop: Bool { link.laptopKnown || link.connected }

    var body: some View {
        NavStack {
            ScrollView {
                VStack(spacing: UI.edge) {
                    if #available(iOS 26.0, *) {
                        TitleRow(title: "PadLink", symbol: "gearshape", name: "설정") { showSettings = true }
                    }
                    statusHeader
                        .contentShape(Rectangle())
                        .onTapGesture { if laptop && link.connected { withAnimation(UI.move) { showSend.toggle() } } }
                        .accessibilityAction(named: showSend ? "보내기 닫기" : "파일·클립보드 보내기") {
                            if laptop && link.connected { withAnimation(UI.move) { showSend.toggle() } }
                        }
                    if showSend && laptop && link.connected {
                        SendTiles(picking: $picking, link: link)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    HomeNotices(link: link, pip: pip)
                    if laptop {
                        if link.connected, !link.classicOk {
                            NoticeRow(symbol: "link", text: "마우스를 연결해도 AssistiveTouch가 자동으로 켜지지 않아요",
                                      actionTitle: "다시 연결", busy: link.classicRetrying) { link.retryClassic() }
                        }
                        MusicCard(enabled: link.connected && link.wifi == .ok)
                        SoundCard()
                    }
                }
                .padding(UI.edge)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("PadLink")
            .modifier(SettingsButton(open: $showSettings, phone: true, pip: laptop ? pip : nil) { showOnboarding = true })
        }
        .background { if laptop { PipStage(pip: pip) } }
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
        .modifier(Incoming(link: link))
    }


    @ViewBuilder private var statusHeader: some View {
        if link.otherLaptop != nil, !link.connected {
            StatusHeader(symbol: "exclamationmark.triangle.fill", color: .orange, title: "전에 쓰던 노트북과 달라요",
                         actionTitle: "확인하기") { link.askLaptopAgain() }
        } else if let stop = link.wifiStop, !link.connected {
            let other = stop == .wrongLaptop
            StatusHeader(symbol: "exclamationmark.triangle.fill", color: .orange,
                         title: other ? "내 노트북인지 확인할 수 없어요" : "노트북에 안전하게 연결할 수 없어요",
                         detail: other ? "저장해 둔 노트북과 달라서 연결하지 않았어요. 노트북 작업 표시줄의 PadLink 아이콘을 클릭하고 「iPhone › QR 코드…」를 열어 다시 스캔해 주세요"
                                       : "노트북에서 PadLink를 다시 실행해 주세요",
                         actionTitle: "다시 연결") { link.reconnect() }
        } else if link.infoOld, qrHint, !link.connected {
            StatusHeader(symbol: "qrcode.viewfinder", color: .orange, title: "노트북의 QR 코드를 다시 스캔해 주세요",
                         detail: "노트북의 연결 정보가 바뀌었어요. 노트북 작업 표시줄의 PadLink 아이콘을 클릭하고 「iPhone › QR 코드…」를 열어 카메라로 스캔해 주세요",
                         actionTitle: "다시 연결") { link.reconnect() }
        } else if !link.connected, link.blePhase == .btOff || link.blePhase == .btDenied, !laptop || qrHint {
            let off = link.blePhase == .btOff
            StatusHeader(symbol: "exclamationmark.triangle.fill", color: .orange,
                         title: off ? "블루투스가 꺼져 있어요" : "블루투스 권한이 필요해요",
                         detail: off ? "설정에서 블루투스를 켜 주세요" : "설정 › PadLink › 블루투스를 켜 주세요",
                         actionTitle: "설정 열기") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        } else if !laptop && qrHint {
            StatusHeader(symbol: "qrcode.viewfinder", color: .orange, title: "노트북의 QR 코드를 스캔해 주세요",
                         detail: "블루투스로 노트북을 못 찾았어요. 노트북 작업 표시줄의 PadLink 아이콘을 클릭하고 「iPhone › QR 코드…」를 열어 카메라로 스캔한 뒤 「PadLink에서 열기」를 눌러 주세요",
                         spinner: true)
        } else if !laptop {
            StatusHeader(symbol: "antenna.radiowaves.left.and.right", color: .gray, title: "노트북 찾는 중",
                         detail: "블루투스로 노트북을 찾고 있어요", spinner: true)
        } else if link.connected {
            let ok = link.wifi == .ok
            StatusHeader(symbol: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill", color: ok ? .green : .orange,
                         title: ok ? "노트북과 연결됨" : "블루투스로 연결됨",
                         detail: ok ? "Wi-Fi"
                                    : link.wifiStop == .wrongLaptop ? "내 노트북인지 확인할 수 없어 연결하지 않았어요. 다른 Wi-Fi나 iPhone 개인용 핫스팟에 연결해 주세요"
                                    : link.wifiStop == .tlsFailed ? "노트북에 안전하게 연결할 수 없어요. 노트북에서 PadLink를 다시 실행해 주세요"
                                    : "지금은 텍스트만 복사돼요. 사진·파일·소리를 쓰려면 노트북과 같은 Wi-Fi에 연결해 주세요",
                         titleTrailing: link.deviceName.isEmpty ? "노트북" : link.deviceName, expanded: showSend)
        } else {
            StatusHeader(symbol: "antenna.radiowaves.left.and.right", color: .gray, title: "노트북 찾는 중",
                         detail: "노트북에서 PadLink가 켜져 있는지, 같은 Wi-Fi인지 확인해 주세요. 계속 안 되면 QR 코드를 다시 스캔해 주세요",
                         spinner: true, actionTitle: "다시 연결") { link.reconnect() }
        }
    }

}
