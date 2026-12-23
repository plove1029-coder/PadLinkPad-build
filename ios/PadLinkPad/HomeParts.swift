import SwiftUI


enum UI {
    static let edge: CGFloat = 16
    static let gap: CGFloat = 12
    static let line: CGFloat = 4
    static let icon: CGFloat = 28
    static let move = Animation.spring(response: 0.45, dampingFraction: 1)
}

extension View {
    func homeCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: UI.edge))
    }

    func cardRow(afterTitle: Bool = false) -> some View {
        padding(.horizontal, UI.edge)
            .padding(.top, afterTitle ? 0 : UI.edge)
            .padding(.bottom, UI.edge)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CardDivider: View {
    var body: some View { Divider().padding(.horizontal, UI.edge) }
}

struct PhraseText: View {
    private let plain: String
    private let joined: String
    @Environment(\.dynamicTypeSize) private var size

    init(_ text: String) {
        let parts = text.components(separatedBy: "|")
        plain = parts.joined(separator: " ")
        joined = parts.map { $0.replacingOccurrences(of: " ", with: "\u{A0}") }.joined(separator: " ")
    }

    var body: some View {
        Text(size.isAccessibilitySize ? plain : joined)
            .multilineTextAlignment(.center)
            .accessibilityLabel(plain)
    }
}

struct RowIcon: View {
    let symbol: String
    var color = Color.accentColor
    var busy = false
    @ScaledMetric(relativeTo: .title3) private var scaled: CGFloat = UI.icon

    var body: some View {
        Group {
            if busy { ProgressView() } else { Image(systemName: symbol).font(.title3).foregroundStyle(color) }
        }
        .frame(width: max(UI.icon, scaled), height: UI.edge)
        .accessibilityHidden(true)
    }
}

struct NavRow: View {
    let symbol: String
    let title: String

    var body: some View {
        HStack(spacing: UI.gap) {
            RowIcon(symbol: symbol)
            Text(title).font(.body)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .cardRow()
        .contentShape(Rectangle())
    }
}

struct ValueRow: View {
    let symbol: String
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: UI.gap) {
            RowIcon(symbol: symbol)
            Text(title).font(.body)
            Spacer(minLength: 8)
            Text(value).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .cardRow()
    }
}

struct ChoiceRow: View {
    let symbol: String
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: UI.gap) {
            RowIcon(symbol: symbol)
            AdaptiveStack(spacing: 8) {
                Text(title).font(.body).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 0)
                Text(value).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .cardRow()
        .contentShape(Rectangle())
    }
}

struct RowSwitch: View {
    let title: String
    let isOn: Binding<Bool>

    var body: some View {
        Toggle(title, isOn: isOn)
            .labelsHidden()
            .tint(.green)
            .padding(.trailing, 2)
            .frame(height: UI.edge)
    }
}

struct EndButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) {
            label().frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .padding(.vertical, -14)
    }
}

struct InfoButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        EndButton(action: action) { Image(systemName: "info.circle").font(.body) }
            .accessibilityLabel(name)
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

struct StatusHeader: View {
    let symbol: String
    let color: Color
    let title: String
    var detail = ""
    var spinner = false
    var actionTitle: String?
    var action: () -> Void = {}
    var titleTrailing = ""
    var expanded: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: UI.gap) {
            HStack(spacing: 8) {
            AdaptiveStack(spacing: UI.gap) {
                RowIcon(symbol: symbol, color: color, busy: spinner)
                VStack(alignment: .leading, spacing: UI.line) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(title).font(.headline).layoutPriority(1)
                        Spacer(minLength: 0)
                        if !titleTrailing.isEmpty {
                            Text(titleTrailing).font(.subheadline).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.tail)
                        }
                    }
                    if !detail.isEmpty {
                        Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            if let expanded {
                Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(expanded ? 180 : 0))
                    .accessibilityHidden(true)
            }
            }
            if let a = actionTitle {
                Button(a, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .cardRow()
        .homeCard()
    }
}

struct NoticeRow: View {
    let symbol: String
    let text: String
    var actionTitle = ""
    var busy = false
    var action: () -> Void = {}

    var body: some View {
        AdaptiveStack(spacing: UI.gap) {
            HStack(spacing: UI.gap) {
                RowIcon(symbol: symbol, color: .orange)
                Text(text).font(.body)
            }
            Spacer(minLength: 0)
            if busy {
                ProgressView().controlSize(.small).accessibilityLabel("\(actionTitle) 하는 중")
            } else if !actionTitle.isEmpty {
                Button(actionTitle, action: action).buttonStyle(.bordered).controlSize(.small)
            }
        }
        .cardRow()
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: UI.edge))
    }
}

struct TransferRow: View {
    let transfer: Link.Transfer

    var body: some View {
        VStack(alignment: .leading, spacing: UI.gap) {
            HStack(spacing: UI.gap) {
                if transfer.done {
                    RowIcon(symbol: "checkmark.circle.fill", color: .green)
                } else {
                    RowIcon(symbol: transfer.sending ? "arrow.up.circle" : "arrow.down.circle")
                }
                Text(transfer.text).font(.body).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if !transfer.left.isEmpty {
                    Text(transfer.left).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
                }
            }
            .accessibilityElement(children: .combine)
            ProgressView(value: transfer.value).accessibilityLabel(transfer.text)
                .animation(UI.move, value: transfer.value)
        }
        .cardRow()
        .homeCard()
    }
}

struct HomeNotices: View {
    @ObservedObject var link: Link
    @ObservedObject var pip: PipKeeper
    @ObservedObject private var log = EventLog.shared
    @ObservedObject private var box = SendBox.shared

    var body: some View {
        if let t = link.transfer { TransferRow(transfer: t) }
        if let t = box.transfer { TransferRow(transfer: t) }
        if box.waiting > 0 {
            NoticeRow(symbol: "clock", text: "Wi-Fi로 노트북에 닿으면 파일 \(box.waiting)개를 보낼게요", actionTitle: "취소") { box.cancelWaiting() }
        }
        if let f = log.failure, Date().timeIntervalSince(f.at) < 3600 {
            NoticeRow(symbol: "exclamationmark.circle.fill", text: f.text, actionTitle: "확인") { log.setFailure(nil) }
        }
        if let t = AppExpiry.notice { NoticeRow(symbol: "exclamationmark.triangle.fill", text: t) }
        if link.connected, pip.supported, !pip.active, pip.wanted {
            NoticeRow(symbol: "pip", text: "뒤에서 켜 두기가 꺼져 있어 앱을 닫으면 클립보드가 멈춰요", actionTitle: "켜기") { pip.start() }
        }
    }
}

struct SendTiles: View {
    @Binding var picking: Bool
    let link: Link
    var body: some View {
        AdaptiveStack(spacing: UI.edge) {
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
                Text(title).font(.headline).multilineTextAlignment(.center)
            }
            .padding(.vertical, UI.edge).padding(.horizontal, UI.gap)
            .frame(maxWidth: .infinity)
            .foregroundStyle(prominent ? Color.white : Color.accentColor)
            .background(prominent ? Color.accentColor : Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: UI.edge))
            .contentShape(RoundedRectangle(cornerRadius: UI.edge))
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

    var body: some View {
        VStack(alignment: .leading, spacing: UI.gap) {
            if log.activities.isEmpty {
                Text("아직 주고받은 게 없어요").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(log.activities) { a in
                    HStack(spacing: UI.gap) {
                        RowIcon(symbol: a.isError ? "exclamationmark.circle.fill" : "checkmark.circle", color: a.isError ? .orange : .green)
                        AdaptiveStack(spacing: UI.line) {
                            Text(a.text).font(.body)
                            Spacer(minLength: 8)
                            Text(a.time).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(a.isError ? "문제, " : "")\(a.text), \(a.time)")
                }
            }
        }
        .cardRow()
        .homeCard()
    }
}

struct PipStage: View {
    @ObservedObject var pip: PipKeeper
    var size = CGSize(width: 96, height: 72)

    var body: some View {
        if let layer = pip.displayLayer {
            PipLayerView(layer: layer).id(ObjectIdentifier(layer))
                .frame(width: size.width, height: size.height)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

struct KeepAliveRow: View {
    @ObservedObject var pip: PipKeeper

    var body: some View {
        HStack(spacing: UI.gap) {
            RowIcon(symbol: "pip")
            VStack(alignment: .leading, spacing: UI.line) {
                Text("뒤에서 켜 두기").font(.body)
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            }
            .accessibilityHidden(true)
            Spacer(minLength: 8)
            RowSwitch(title: "뒤에서 켜 두기", isOn: Binding(get: { want ?? pip.active }, set: { on in
                guard on != pip.active else { want = nil; return }
                withAnimation(UI.move) { want = on }
                pip.start()
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { withAnimation(UI.move) { want = nil } }
            }))
            .disabled(!pip.supported)
            .accessibilityHint(detail)
        }
        .animation(UI.move, value: pip.active)
        .onChange(of: pip.active) { _ in withAnimation(UI.move) { want = nil } }
        .cardRow()
    }

    @State private var want: Bool?

    private var detail: String {
        if !pip.supported { return "이 기기는 PIP를 지원하지 않아요" }
        if pip.active { return "" }
        if !pip.wanted && PipKeeper.offByDefault { return "켜면 화면이 저절로 안 잠겨요" }
        return pip.possible || !pip.wanted ? "" : "준비 중…"
    }
}

struct HelpView: View {
    let phone: Bool
    private var device: String { phone ? "iPhone" : "iPad" }

    private static var shortcutHelp: String {
        guard #available(iOS 16, *) else { return "" }
        return " 사진 여러 장이나 글·링크는 단축어로 보내요. 단축어 앱에서 「노트북으로 파일 보내기」나 「노트북으로 글 보내기」를 넣은 단축어를 만들고 「공유 시트에서 보기」를 켜면 공유에 떠요."
    }

    private var items: [(String, String)] {
        var a: [(String, String)] = [
            ("노트북 음악은 어떻게 틀어요?",
             "홈 「Apple Music」에서 찾아 누르면 노트북 Apple Music에서 틀어요. 곡 옆 … 에서 「바로 다음에 재생」도 돼요. 단축어를 만들어 두었으면 Apple Music 앱 공유 › 「노트북에서 틀기」, 시리에게 「노트북에서 틀어줘」로도 틀어요."),
            ("노트북 소리를 여기서 들으려면",
             "홈 「소리」에서 「노트북 소리 듣기」를 켜세요. 노트북·다른 기기와 같은 때 나요. 어긋나게 들리면 상태 줄 오른쪽 ⓘ(기기 조정)에서 맞추세요."),
            ("여기서 튼 소리를 노트북으로 보내려면",
             "홈 「소리」에서 「AirPlay」를 눌러 목록에서 노트북 이름을 고르세요. 제어 센터에서 골라도 똑같아요. 이 기기는 조용해지고 노트북·다른 기기에서 나요. 그만두려면 같은 목록에서 \(device)\(phone ? "을" : "를") 고르세요. 「노트북 소리 듣기」와는 하나만 쓸 수 있어서, 하나를 켜면 다른 하나는 꺼져요."),
            ("소리 크기는 어디서 바꿔요?",
             "홈 「소리 › 볼륨 믹서」에서 노트북·기기·앱마다 바꿔요. 기기 옆 ON·OFF를 누르면 그 기기에서 듣기가 켜지고 꺼져요(한 번이라도 들은 기기만 나와요). 노트북 트레이 왼쪽 클릭 › 「볼륨 믹서…」도 같은 화면이에요."),
            ("클립보드는 어떻게 오가요?",
             "글·사진을 복사하면 노트북으로, 노트북에서 복사하면 여기로 저절로 와요. 앱을 닫아도 오가게 하려면 홈 오른쪽 위 톱니를 눌러 「뒤에서 켜 두기」를 켜세요."),
            ("다른 앱에서 노트북으로 보내려면",
             "사진 한 장이나 파일은 공유 › PadLink를 누르세요. 노트북이 꺼져 있으면 담아 두었다가 닿을 때 보내요.\(Self.shortcutHelp)"),
            ("「붙여넣기 허용」 창이 계속 떠요",
             "설정 › PadLink › 다른 앱에서 붙여넣기 › 허용으로 바꾸면 더 묻지 않아요."),
            ("받은 파일은 어디 있어요?",
             "「파일」 앱 › 나의 \(device) › PadLink. 노트북으로 보낸 파일은 노트북 다운로드 › PadLink에 있어요."),
            ("뒤에서 켜 두기(PIP) 창이 거슬려요",
             "작은 창을 화면 왼쪽이나 오른쪽 끝으로 밀면 숨겨져요. 숨겨도 계속 동작해요."),
            ("학교처럼 Wi-Fi가 이상한 곳",
             "기기끼리 막힌 Wi-Fi에서도 글 클립보드는 블루투스로 오가요. 사진·파일·\(phone ? "노트북 소리 듣기" : "확장 화면·노트북 소리 듣기")는 Wi-Fi가 꼭 있어야 하니 아이폰 핫스팟에 둘 다 연결하세요. 못 받은 사진·파일은 Wi-Fi가 닿으면 다시 받아요."),
            ("앱이 안 열려요(기한 지남)",
             "SideStore를 열고 PadLink를 갱신(Refresh)하세요. LocalDevVPN이 켜져 있어야 해요. 갱신 뒤에는 LocalDevVPN을 꺼야 Wi-Fi 길이 열려요."),
        ]
        if phone {
            a.insert(("노트북을 못 찾아요",
                      "노트북 트레이 PadLink 왼쪽 클릭 › 「아이폰 › 연결 QR…」을 카메라로 다시 찍으세요. 같은 Wi-Fi가 아니어도 블루투스로 붙어 있으면 클립보드는 오가요."), at: 0)
        } else {
            a.insert(("커서를 아이패드로 옮기려면",
                      "노트북 화면 끝으로 커서를 밀면 넘어와요. 어느 쪽 끝인지는 노트북 트레이 오른쪽 클릭 › 「기기 위치」에서 바꿔요. 키보드만 보내려면 노트북에서 Shift를 두 번 누르세요(돌아갈 때도 Shift 두 번)."), at: 0)
            a.insert(("키보드·마우스가 안 붙어요",
                      "설정 › 블루투스에서 노트북을 눌러 연결해 보세요. 안 되면 노트북 트레이 왼쪽 클릭 › 「아이패드 › 블루투스 다시 맺기…」를 따라 하세요."), at: 0)
        }
        return a
    }

    var body: some View {
        List {
            ForEach(items.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: UI.line) {
                    Text(items[i].0).font(.headline)
                    Text(items[i].1).font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.vertical, UI.line)
            }
        }
        .navigationTitle("도움말")
        .navigationBarTitleDisplayMode(.inline)
    }
}
