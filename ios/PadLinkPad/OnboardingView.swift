import SwiftUI

struct OnboardingView: View {
    var phone = false
    let done: () -> Void
    @State private var page = 0

    private struct Page { let symbol: String; let title: String; let lines: [String] }
    private static let pipLines = [
        "앱을 열면 작은 창이|자동으로 나타나요.",
        "창이 있는 동안에는|앱을 닫아도|클립보드가 계속 공유돼요.",
        "화면 끝으로 밀면|숨길 수 있어요.",
    ]
    private static let padPages = [
        Page(symbol: "laptopcomputer", title: "노트북과 연결하기", lines: [
            "노트북에서 PadLink를 켜면|블루투스로 연결돼요.",
            "노트북 마우스와 키보드로|iPad를 조작할 수 있어요.",
        ]),
        Page(symbol: "hand.raised.fill", title: "권한 허용", lines: [
            "「시작하기」를 누르면|권한 창이 하나씩 떠요.",
            "블루투스, 알림, 위치,|사진, 로컬 네트워크를|모두 허용해 주세요.",
            "위치를 한 번 더 물으면|「항상 허용으로 변경」을|골라 주세요.",
        ]),
        Page(symbol: "pip.fill", title: "백그라운드 연결 유지", lines: pipLines),
    ]
    private static let phonePages = [
        Page(symbol: "laptopcomputer", title: "노트북과 연결하기", lines: [
            "노트북에서 PadLink를|켜 두면 자동으로 연결돼요.",
            "못 찾으면 앱이|다른 방법을 알려 줘요.",
        ]),
        Page(symbol: "hand.raised.fill", title: "권한 허용", lines: [
            "「시작하기」를 누르면|권한 창이 하나씩 떠요.",
            "블루투스, 사진, 알림,|로컬 네트워크를|모두 허용해 주세요.",
        ]),
        Page(symbol: "pip.fill", title: "백그라운드 연결 유지", lines: PipKeeper.offByDefault
            ? ["이 iPhone은|꺼 두고 시작해요.", "켜면 앱을 닫아도|클립보드가 계속 공유돼요.", "대신 화면이|자동으로 잠기지 않아요."]
            : pipLines),
    ]
    private var pages: [Page] { phone ? Self.phonePages : Self.padPages }
    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 72

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(pages.indices, id: \.self) { i in
                    GeometryReader { g in
                    ScrollView {
                        VStack(spacing: 20) {
                            Image(systemName: pages[i].symbol)
                                .font(.system(size: iconSize))
                                .foregroundStyle(.tint)
                                .accessibilityHidden(true)
                            Text(pages[i].title).font(.title).bold()
                                .multilineTextAlignment(.center)
                                .accessibilityAddTraits(.isHeader)
                            VStack(spacing: UI.gap) {
                                ForEach(pages[i].lines, id: \.self) { PhraseText($0) }
                            }
                            .font(.body).foregroundStyle(.secondary)
                            .frame(maxWidth: 480)
                        }
                        .padding(.horizontal, 32)
                        .padding(.vertical, 40)
                        .frame(maxWidth: .infinity, minHeight: g.size.height)
                    }
                    .bounceOnlyWhenScrollable()
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))

            Button {
                if page < pages.count - 1 { withAnimation { page += 1 } } else { done() }
            } label: {
                Text(page < pages.count - 1 ? "다음" : "시작하기").frame(maxWidth: 320)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.bottom, 40)
        }
        .interactiveDismissDisabled(false)
    }
}
