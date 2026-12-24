import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var link: Link
    @ObservedObject var pip = PipKeeper.shared
    @Environment(\.openURL) private var openURL
    @AppStorage("onboarded") private var onboarded = false
    @State private var picking = false
    @State private var screen = false
    @State private var showOnboarding = false
    @State private var showSettings = false
    @State private var showSend = false

    var body: some View {
        NavStack {
            ScrollView {
                VStack(spacing: UI.edge) {
                    statusHeader
                        .contentShape(Rectangle())
                        .onTapGesture { if link.connected { withAnimation(UI.move) { showSend.toggle() } } }
                        .accessibilityAction(named: showSend ? "보내기 닫기" : "파일·클립보드 보내기") {
                            if link.connected { withAnimation(UI.move) { showSend.toggle() } }
                        }
                    if showSend && link.connected {
                        SendTiles(picking: $picking, link: link)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    HomeNotices(link: link, pip: pip)
                    actions
                    MusicCard(enabled: link.connected && !link.wifi.isBad)
                    SoundCard()
                }
                .padding(UI.edge)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("PadLink")
            .modifier(SettingsButton(open: $showSettings, phone: false, pip: pip) { showOnboarding = true })
        }
        .background { PipStage(pip: pip, size: CGSize(width: 120, height: 90)) }
        .sheet(isPresented: $showOnboarding, onDismiss: { onboarded = true; Permissions.shared.run() }) {
            OnboardingView { showOnboarding = false }
        }
        .fullScreenCover(isPresented: $screen) { ScreenView() }
        .modifier(Incoming(link: link))
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): urls.forEach { link.sendFile($0) }
            case .failure(let e): EventLog.shared.add("파일 고르기 실패: \(e.localizedDescription)")
            }
        }
        .onAppear {
            let l = link
            pip.statusText = { [weak l] in
                guard let l else { return "노트북" }
                return l.deviceName.isEmpty ? "노트북" : l.deviceName
            }
            pip.connected = { [weak l] in l?.connected ?? false }
            pip.wifiBad = { [weak l] in l?.wifi.isBad ?? false }
            pip.setup()
            Permissions.shared.whenDone {
                ScreenshotCopier.shared.start()
                AppExpiry.scheduleReminder()
            }
            if !onboarded { showOnboarding = true } else { Permissions.shared.run() }
        }
    }


    private struct StatusLook {
        let symbol: String
        let color: Color
        let title: String
        let detail: String
        let spinner: Bool
        let action: String?
    }

    private var look: StatusLook {
        switch link.phase {
        case .connected:
            let wifiBad = link.wifi.isBad, bad = wifiBad || !link.hidOk
            let detail = [link.hidOk ? "" : "설정 › 블루투스에서 노트북을 눌러 연결해 보세요", wifiBad ? wifiAdvice : ""]
                .filter { !$0.isEmpty }.joined(separator: "\n")
            if link.wifi == .checking, link.hidOk {
                return StatusLook(symbol: "antenna.radiowaves.left.and.right", color: .gray, title: "Wi-Fi를 확인하는 중이에요",
                                  detail: "", spinner: true, action: nil)
            }
            return StatusLook(symbol: bad ? "exclamationmark.circle.fill" : "checkmark.circle.fill", color: bad ? .orange : .green,
                              title: !link.hidOk ? "키보드·마우스 연결 안 됨" : wifiBad ? "블루투스로만 연결됨" : "노트북과 연결됨",
                              detail: bad ? detail : paths, spinner: false, action: wifiBad ? "Wi-Fi 다시 확인" : nil)
        case .searching:
            return StatusLook(symbol: "antenna.radiowaves.left.and.right", color: .gray, title: "노트북 찾는 중",
                              detail: "노트북에서 PadLink를 켜 주세요", spinner: true, action: "다시 찾기")
        case .connecting:
            return StatusLook(symbol: "antenna.radiowaves.left.and.right", color: .gray, title: "연결하는 중",
                              detail: "잠시만 기다려 주세요", spinner: true, action: nil)
        case .noService:
            return StatusLook(symbol: "laptopcomputer.slash", color: .orange, title: "노트북의 PadLink가 꺼져 있는 것 같아요",
                              detail: "노트북 시작 메뉴에서 PadLink를 실행하면 자동으로 연결돼요", spinner: false, action: "다시 찾기")
        case .btOff:
            return StatusLook(symbol: "exclamationmark.triangle.fill", color: .orange, title: "블루투스가 꺼져 있어요",
                              detail: "설정에서 블루투스를 켜 주세요", spinner: false, action: "설정 열기")
        case .btDenied:
            return StatusLook(symbol: "exclamationmark.triangle.fill", color: .orange, title: "블루투스 권한이 필요해요",
                              detail: "설정 › PadLink › 블루투스를 켜 주세요", spinner: false, action: "설정 열기")
        case .starting:
            return StatusLook(symbol: "hourglass", color: .gray, title: "시작하는 중", detail: "", spinner: true, action: nil)
        case .needsPairing:
            return StatusLook(symbol: "lock.trianglebadge.exclamationmark", color: .orange, title: "노트북과 페어링이 필요해요",
                              detail: "「다시 연결」을 누른 뒤 노트북에 뜨는 「장치 추가」 알림을 클릭하고, 두 기기의 숫자가 같으면 허용해 주세요",
                              spinner: false, action: "다시 연결")
        case .otherLaptop:
            return StatusLook(symbol: "exclamationmark.triangle.fill", color: .orange, title: "전에 쓰던 노트북과 달라요",
                              detail: "", spinner: false, action: "확인하기")
        }
    }

    private func statusAction() {
        switch link.phase {
        case .btOff, .btDenied:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        case .connected:
            link.checkWifi()
        case .otherLaptop:
            link.askLaptopAgain()
        default:
            link.reconnect()
        }
    }

    private var statusHeader: some View {
        let l = look
        return StatusHeader(symbol: l.symbol, color: l.color, title: l.title, detail: l.detail, spinner: l.spinner,
                            actionTitle: l.action, action: statusAction,
                            titleTrailing: link.phase == .connected ? (link.deviceName.isEmpty ? "노트북" : link.deviceName) : "",
                            expanded: link.connected ? showSend : nil)
    }

    private var paths: String { "블루투스 · " + (link.wifi == .ok ? "Wi-Fi" : "Wi-Fi 확인 중") }

    private var wifiAdvice: String {
        switch link.wifi {
        case .blocked: return "LocalDevVPN을 끄거나 설정 › PadLink › 로컬 네트워크를 켜 주세요"
        case .routerBlocked: return "공유기가 기기 간 연결을 막고 있어요. 공유기를 다시 시작하거나 iPhone 개인용 핫스팟을 사용해 주세요"
        case .otherNetwork: return "노트북과 다른 Wi-Fi에 연결되어 있어요. 사진·파일·확장 화면을 쓰려면 같은 Wi-Fi에 연결해 주세요"
        case .noWifi: return "Wi-Fi가 꺼져 있어요. 사진·파일·확장 화면을 쓰려면 노트북과 같은 Wi-Fi에 연결해 주세요"
        case .wrongLaptop: return "내 노트북인지 확인할 수 없어 연결하지 않았어요. 다른 Wi-Fi나 iPhone 개인용 핫스팟에 연결해 주세요"
        case .tlsFailed: return "노트북에 안전하게 연결할 수 없어요. 노트북에서 PadLink를 다시 실행해 주세요"
        default: return "사진·파일·확장 화면을 쓰려면 노트북과 같은 Wi-Fi에 연결해 주세요"
        }
    }


    private var actions: some View {
        ActionTile(title: "확장 화면", symbol: "display", prominent: true) { screen = true }
            .disabled(!link.connected)
    }
}

struct DiagnosticsView: View {
    @EnvironmentObject var log: EventLog

    static var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(log.lines.enumerated()), id: \.offset) { i, line in
                        Text(line).font(.system(.caption, design: .monospaced)).id(i)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .onChange(of: log.lines.count) { n in proxy.scrollTo(n - 1, anchor: .bottom) }
            .onAppear { proxy.scrollTo(log.lines.count - 1, anchor: .bottom) }
        }
        .navigationTitle("진단 기록")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                ShareTextButton(text: "PadLink \(Self.version)\n" + log.lines.joined(separator: "\n"))
            }
        }
    }
}
