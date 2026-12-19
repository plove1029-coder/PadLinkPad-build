import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var link: Link
    @EnvironmentObject var log: EventLog
    @ObservedObject var pip = PipKeeper.shared
    @Environment(\.openURL) private var openURL
    @AppStorage("onboarded") private var onboarded = false
    @State private var picking = false
    @State private var screen = false
    @State private var showOnboarding = false
    @State private var showSend = false

    var body: some View {
        NavStack {
            ScrollView {
                VStack(spacing: 16) {
                    statusHeader
                        .contentShape(Rectangle())
                        .onTapGesture { if link.connected { withAnimation(.snappy) { showSend.toggle() } } }
                        .accessibilityAction(named: showSend ? "보내기 닫기" : "파일·클립보드 보내기") {
                            if link.connected { withAnimation(.snappy) { showSend.toggle() } }
                        }
                    if showSend && link.connected {
                        SendTiles(picking: $picking, link: link)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if let p = link.bleProgress { TransferRow(text: p.text, value: p.value) }
                    if link.connected, pip.supported, !pip.active, pip.wanted || !PipKeeper.offByDefault {
                        NoticeRow(symbol: "pip", text: "뒤에서 켜 두기가 꺼져 있어 앱을 닫으면 클립보드가 멈춰요",
                                  actionTitle: "켜기") { pip.start() }
                    }
                    actions
                    MusicCard(enabled: link.connected && !link.wifi.isBad)
                    SoundCard()
                    ActivityCard()
                    KeepAliveCard(pip: pip, tile: CGSize(width: 120, height: 90))
                    HelpLinks(phone: false) { showOnboarding = true }
                }
                .padding(20)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("PadLink")
            .navigationBarTitleDisplayMode(.inline)
        }
        .sheet(isPresented: $showOnboarding, onDismiss: { onboarded = true; Permissions.shared.run() }) {
            OnboardingView { showOnboarding = false }
        }
        .fullScreenCover(isPresented: $screen) { ScreenView() }
        .onOpenURL { url in
            if LaptopMusic.shared.openLink(url) { EventLog.shared.add("Apple Music 링크를 노트북으로") }
            else if LanClient.shared.importLink(url) {
                EventLog.shared.add("노트북 Wi-Fi 정보 받음(QR)")
                link.restartLan()
                link.laptopKnown = LanClient.shared.ready
            }
        }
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
            let detail = !link.hidOk ? "설정 › 블루투스에서 노트북을 눌러 연결해 보세요" : wifiBad ? wifiAdvice : ""
            if link.wifi == .checking, link.hidOk {
                return StatusLook(symbol: "antenna.radiowaves.left.and.right", color: .gray, title: "Wi-Fi를 확인하는 중이에요",
                                  detail: "", spinner: true, action: nil)
            }
            return StatusLook(symbol: bad ? "exclamationmark.circle.fill" : "checkmark.circle.fill", color: bad ? .orange : .green,
                              title: !link.hidOk ? "키보드·마우스 연결 안 됨" : wifiBad ? "연결됨 · 글만 오가요" : "노트북과 연결됨",
                              detail: detail, spinner: false, action: wifiBad ? "Wi-Fi 다시 확인" : nil)
        case .searching:
            return StatusLook(symbol: "antenna.radiowaves.left.and.right", color: .gray, title: "노트북 찾는 중",
                              detail: "노트북에서 PadLink를 켜 주세요", spinner: true, action: "다시 찾기")
        case .connecting:
            return StatusLook(symbol: "antenna.radiowaves.left.and.right", color: .gray, title: "연결하는 중",
                              detail: "잠시만 기다려 주세요", spinner: true, action: nil)
        case .noService:
            return StatusLook(symbol: "laptopcomputer.slash", color: .orange, title: "노트북 PadLink가 꺼져 있는 것 같아요",
                              detail: "노트북 트레이에서 PadLink를 켜면 저절로 이어져요", spinner: false, action: "다시 찾기")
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
                              detail: "「다시 연결」을 누르면 숫자가 떠요. 노트북 「장치 추가」 알림을 바로 누르고, 양쪽 숫자가 같으면 승인하세요",
                              spinner: false, action: "다시 연결")
        }
    }

    private func statusAction() {
        switch link.phase {
        case .btOff, .btDenied:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        case .connected:
            link.checkWifi()
        default:
            link.reconnect()
        }
    }

    private var statusHeader: some View {
        let l = look
        return StatusHeader(symbol: l.symbol, color: l.color, title: l.title, detail: l.detail, spinner: l.spinner,
                            chips: link.phase == .connected ? pathChips + expiryChips : expiryChips,
                            actionTitle: l.action, action: statusAction,
                            titleTrailing: link.phase == .connected ? (link.deviceName.isEmpty ? "노트북" : link.deviceName) : "",
                            chipsInline: link.phase == .connected)
    }

    private var pathChips: [StatusChip] {
        var c = [link.hidOk ? StatusChip(tone: .good, text: "키보드·마우스") : StatusChip(tone: .warn, text: "키보드·마우스 안 됨")]
        switch link.wifi {
        case .ok: c.append(StatusChip(tone: .good, text: "Wi-Fi"))
        case .checking, .unknown: c.append(StatusChip(tone: .neutral, text: "Wi-Fi 확인 중"))
        default: c.append(StatusChip(tone: .warn, text: "Wi-Fi 안 닿음 · 사진·파일 멈춤"))
        }
        return c
    }

    private var wifiAdvice: String {
        switch link.wifi {
        case .blocked: return "LocalDevVPN을 끄거나 설정 › PadLink › 로컬 네트워크를 켜 주세요"
        case .routerBlocked: return "공유기가 기기끼리 막고 있어요 · 사진·파일·확장 화면은 공유기를 껐다 켜거나 아이폰 핫스팟에서"
        case .otherNetwork: return "노트북과 다른 Wi-Fi예요 · 사진·파일·확장 화면은 같은 Wi-Fi나 아이폰 핫스팟에서"
        case .noWifi: return "Wi-Fi가 꺼져 있어요 · 사진·파일·확장 화면은 같은 Wi-Fi에서 돼요"
        default: return "사진·파일·확장 화면은 노트북과 같은 Wi-Fi에서 돼요"
        }
    }

    private var expiryChips: [StatusChip] { StatusChip.expiry() }


    private var actions: some View {
        ActionTile(title: "노트북 확장 화면", symbol: "display", prominent: true) { screen = true }
            .disabled(!link.connected)
    }
}

struct DiagnosticsView: View {
    @EnvironmentObject var log: EventLog

    private var version: String {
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
                ShareTextButton(text: "PadLink \(version)\n" + log.lines.joined(separator: "\n"))
            }
        }
        .safeAreaInset(edge: .bottom) {
            Text("버전 \(version)").font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).padding(.vertical, 6).background(.bar)
        }
    }
}
