import SwiftUI


extension View {
    func homeCard() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct AdaptiveStack<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if #available(iOS 16, *) {
            let layout = size.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
                : AnyLayout(HStackLayout(alignment: .center, spacing: spacing))
            layout(content)
        } else {
            HStack(alignment: .center, spacing: spacing, content: content)
        }
    }
}

struct StatusChip: View {
    enum Tone { case good, warn, neutral }
    let tone: Tone
    let text: String

    private var symbol: String {
        switch tone {
        case .good: return "checkmark"
        case .warn: return "exclamationmark"
        case .neutral: return "ellipsis"
        }
    }
    private var color: Color {
        switch tone {
        case .good: return .green
        case .warn: return .orange
        case .neutral: return .gray
        }
    }

    var body: some View {
        Label {
            Text(text).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tone == .good ? "\(text), 정상" : tone == .warn ? "\(text), 문제" : text)
    }
}

extension StatusChip {
    static func expiry() -> [StatusChip] {
        guard let exp = AppExpiry.date else { return [] }
        let hours = exp.timeIntervalSinceNow / 3600
        guard hours < AppExpiry.warnHours else { return [] }
        let left = hours >= 1 ? "\(Int(hours))시간" : "곧 만료"
        return [StatusChip(tone: .warn, text: "앱 기한 \(left) · SideStore에서 갱신")]
    }
}

struct StatusHeader: View {
    let symbol: String
    let color: Color
    let title: String
    var detail = ""
    var spinner = false
    var chips: [StatusChip] = []
    var actionTitle: String?
    var action: () -> Void = {}
    var titleTrailing = ""
    var chipsInline = false
    @ScaledMetric(relativeTo: .title) private var iconSize: CGFloat = 36

    @ViewBuilder private var chipRows: some View {
        if #available(iOS 16, *) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { ForEach(chips.indices, id: \.self) { chips[$0] } }
                VStack(alignment: .leading, spacing: 6) { ForEach(chips.indices, id: \.self) { chips[$0] } }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) { ForEach(chips.indices, id: \.self) { chips[$0] } }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                AdaptiveStack(spacing: 14) {
                    Image(systemName: symbol)
                        .font(.system(size: iconSize))
                        .foregroundStyle(color)
                        .frame(minWidth: iconSize * 4 / 3)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(title).font(.title3.weight(.bold))
                            if !titleTrailing.isEmpty {
                                Text(titleTrailing).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.tail)
                            }
                            if spinner { ProgressView() }
                        }
                        if !detail.isEmpty {
                            Text(detail).font(.subheadline).foregroundStyle(.secondary)
                        }
                        if chipsInline && !chips.isEmpty {
                            chipRows.padding(.top, 4)
                        }
                    }
                    Spacer(minLength: 0)
                }
                if !chipsInline && !chips.isEmpty {
                    chipRows
                }
            }
            .accessibilityElement(children: .combine)
            if let a = actionTitle {
                Button(a, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .homeCard()
    }
}

struct NoticeRow: View {
    let symbol: String
    let text: String
    let actionTitle: String
    var busy = false
    let action: () -> Void

    var body: some View {
        AdaptiveStack {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(.orange).accessibilityHidden(true)
                Text(text).font(.subheadline)
            }
            Spacer(minLength: 8)
            if busy {
                ProgressView().controlSize(.small).accessibilityLabel("\(actionTitle) 하는 중")
            } else {
                Button(actionTitle, action: action).buttonStyle(.bordered).controlSize(.small)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct TransferRow: View {
    let text: String
    let value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "dot.radiowaves.left.and.right").font(.subheadline)
            ProgressView(value: value).accessibilityLabel(text)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct SendTiles: View {
    @Binding var picking: Bool
    let link: Link
    var body: some View {
        AdaptiveStack(spacing: 12) {
            ActionTile(title: "파일 보내기", symbol: "square.and.arrow.up") { picking = true }
            ActionTile(title: "클립보드 보내기", symbol: "doc.on.clipboard") { link.sendPasteboardNow() }
        }
    }
}

struct ActionTile: View {
    let title: String
    let symbol: String
    var prominent = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.title2).accessibilityHidden(true)
                Text(title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
            }
            .padding(.vertical, 10).padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 80)
            .foregroundStyle(prominent ? Color.white : Color.accentColor)
            .background(prominent ? Color.accentColor : Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.4)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ActivityCard: View {
    @ObservedObject var log = EventLog.shared
    var limit = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "최근 활동")
            if log.activities.isEmpty {
                Text("아직 주고받은 게 없어요").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(log.activities.prefix(limit)) { a in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: a.isError ? "exclamationmark.circle.fill" : "checkmark.circle")
                            .foregroundStyle(a.isError ? Color.orange : Color.green)
                        AdaptiveStack(spacing: 4) {
                            Text(a.text).font(.subheadline)
                            Spacer(minLength: 8)
                            Text(a.time).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(a.isError ? "문제, " : "")\(a.text), \(a.time)")
                }
            }
        }
        .homeCard()
    }
}

struct KeepAliveCard: View {
    @ObservedObject var pip: PipKeeper
    var tile = CGSize(width: 96, height: 72)

    var body: some View {
        AdaptiveStack(spacing: 14) {
            Group {
                if let layer = pip.displayLayer {
                    PipLayerView(layer: layer).id(ObjectIdentifier(layer))
                } else {
                    Color(white: 0.08)
                }
            }
                .frame(width: tile.width, height: tile.height)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("뒤에서 켜 두기").font(.headline)
                Label {
                    Text(pip.active ? "켜짐 · 앱을 닫아도 클립보드가 오가요"
                         : !pip.supported ? "이 기기는 PIP를 지원하지 않아요"
                         : !pip.wanted ? (PipKeeper.offByDefault ? "꺼 둠 · 켜면 화면이 저절로 안 잠겨요" : "꺼 둠 · 앱을 열어도 안 켜져요. 켜면 다음부터 저절로 켜져요")
                         : pip.possible ? "꺼짐 · 켜면 작은 창이 뜨니 화면 끝으로 밀어 두세요" : "준비 중…")
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: pip.active ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(pip.active ? Color.green : Color.secondary)
                        .symbolSwap()
                }
                .font(.footnote)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Toggle("뒤에서 켜 두기", isOn: Binding(get: { want ?? pip.active }, set: { on in
                guard on != pip.active else { want = nil; return }
                withAnimation(.snappy) { want = on }
                pip.start()
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { withAnimation(.snappy) { want = nil } }
            }))
            .labelsHidden()
            .tint(.green)
            .disabled(!pip.supported)
        }
        .animation(.snappy, value: pip.active)
        .onChange(of: pip.active) { _ in withAnimation(.snappy) { want = nil } }
        .homeCard()
    }

    @State private var want: Bool?
}

private extension View {
    @ViewBuilder func symbolSwap() -> some View {
        if #available(iOS 17.0, *) { self.contentTransition(.symbolEffect(.replace)) } else { self }
    }
}

struct HelpLinks: View {
    let phone: Bool
    var onboarding: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            if let onboarding {
                Button(action: onboarding) { row("사용 안내 다시 보기", "questionmark.circle") }
                Divider().padding(.leading, 48)
            }
            NavigationLink { HelpView(phone: phone) } label: { row("도움말", "lightbulb") }
            Divider().padding(.leading, 48)
            NavigationLink { DiagnosticsView().environmentObject(EventLog.shared) } label: { row("진단 기록 보기", "stethoscope") }
        }
        .buttonStyle(.plain)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func row(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(minWidth: 24).foregroundStyle(.tint).accessibilityHidden(true)
            Text(title)
            Spacer()
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(16)
        .contentShape(Rectangle())
    }
}

struct HelpView: View {
    let phone: Bool
    private var device: String { phone ? "iPhone" : "iPad" }

    private var items: [(String, String)] {
        var a: [(String, String)] = [
            ("노트북 음악은 어떻게 틀어요?",
             "홈 「노트북 음악 › Apple Music」에서 찾아 누르면 노트북 Apple Music에서 틀어요. 곡 옆 … 에서 「바로 다음에 틀기」도 돼요. 단축어를 만들어 두었으면 Apple Music 앱 공유 › 「노트북에서 틀기」, 시리에게 「노트북에서 틀어줘」로도 틀어요."),
            ("노트북 소리를 여기서 들으려면",
             "홈 「소리」에서 「듣기」를 고르세요. 노트북·다른 기기와 같은 때 나요. 어긋나게 들리면 상태 줄 오른쪽 ⓘ(기기 조정)에서 맞추세요."),
            ("여기서 튼 소리를 노트북으로 보내려면",
             "홈 「소리」에서 「보내기」를 고르고, 아래에 뜨는 목록에서 노트북을 고르세요. 이 기기는 조용해지고 노트북·다른 기기에서 나요. 「듣기」와 함께 켤 수는 없어요."),
            ("소리 크기는 어디서 바꿔요?",
             "홈 「소리 › 볼륨 믹서」에서 노트북·기기·앱마다 바꿔요. 노트북 트레이 왼쪽 클릭 › 「볼륨 믹서…」도 같은 화면이에요."),
            ("클립보드는 어떻게 오가요?",
             "글·사진을 복사하면 노트북으로, 노트북에서 복사하면 여기로 저절로 와요. 앱을 닫아도 오가게 하려면 홈의 「뒤에서 켜 두기」를 켜세요."),
            ("「붙여넣기 허용」 창이 계속 떠요",
             "설정 › PadLink › 다른 앱에서 붙여넣기 › 허용으로 바꾸면 더 묻지 않아요."),
            ("받은 파일은 어디 있어요?",
             "「파일」 앱 › 나의 \(device) › PadLink. 노트북으로 보낸 파일은 노트북 다운로드 › PadLink에 있어요."),
            ("뒤에서 켜 두기(PIP) 창이 거슬려요",
             "작은 창을 화면 왼쪽이나 오른쪽 끝으로 밀면 숨겨져요. 숨겨도 계속 동작해요."),
            ("학교처럼 Wi-Fi가 이상한 곳",
             "기기끼리 막힌 Wi-Fi에서도 글 클립보드는 블루투스로 오가요. 사진·파일·\(phone ? "스피커로 쓰기" : "확장 화면·스피커로 쓰기")는 Wi-Fi가 꼭 있어야 하니 아이폰 핫스팟에 둘 다 연결하세요. 못 받은 사진·파일은 Wi-Fi가 닿으면 다시 받아요."),
            ("앱이 안 열려요(기한 지남)",
             "SideStore를 열고 PadLink를 갱신(Refresh)하세요. LocalDevVPN이 켜져 있어야 해요. 갱신 뒤에는 LocalDevVPN을 꺼야 Wi-Fi 길이 열려요."),
        ]
        if phone {
            a.insert(("노트북을 못 찾아요",
                      "노트북 트레이 PadLink 오른쪽 클릭 › 「아이폰 연결 QR…」을 카메라로 다시 찍으세요. 같은 Wi-Fi가 아니어도 블루투스로 붙어 있으면 클립보드는 오가요."), at: 0)
        } else {
            a.insert(("커서를 아이패드로 옮기려면",
                      "노트북 화면 끝으로 커서를 밀면 넘어와요. 어느 쪽 끝인지는 노트북 트레이 오른쪽 클릭 › 「기기 위치」에서 바꿔요. 키보드만 보내려면 노트북에서 Shift를 두 번 누르세요(돌아갈 때도 Shift 두 번)."), at: 0)
            a.insert(("키보드·마우스가 안 붙어요",
                      "설정 › 블루투스에서 노트북을 눌러 연결해 보세요. 안 되면 노트북 트레이 오른쪽 클릭 › 「블루투스 다시 맺기 › 아이패드…」를 따라 하세요."), at: 0)
        }
        return a
    }

    var body: some View {
        List {
            ForEach(items.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 6) {
                    Text(items[i].0).font(.headline)
                    Text(items[i].1).font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("도움말")
        .navigationBarTitleDisplayMode(.inline)
    }
}
