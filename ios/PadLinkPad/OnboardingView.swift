import SwiftUI

struct OnboardingView: View {
    var phone = false
    let done: () -> Void
    @State private var page = 0

    private struct Page { let symbol: String; let title: String; let body: String }
    private static let padPages = [
        Page(symbol: "laptopcomputer", title: "노트북에서 PadLink 켜기",
             body: "노트북에서 PadLink를 켜면 블루투스로 이 아이패드와 짝을 맺어요. 노트북 마우스와 키보드로 아이패드를 조작할 수 있어요."),
        Page(symbol: "hand.raised.fill", title: "권한 허용",
             body: "「시작하기」를 누르면 권한 창이 하나씩 떠요: 블루투스 → 알림 → 위치(사용 중, 그다음 항상) → 사진 → 로컬 네트워크(노트북에 처음 Wi-Fi로 붙을 때). 하나에 답하면 다음 창이 떠요. 사진은 스크린샷을 노트북에 바로 붙여넣는 데 써요. 클립보드를 처음 읽을 때는 「붙여넣기 허용」도 떠요."),
        Page(symbol: "pip.fill", title: "뒤에서 켜 두기",
             body: "앱을 열면 작은 PIP 창이 저절로 떠요. 이 창이 있으면 앱을 닫아도 클립보드가 계속 오가요. PIP 창은 화면 끝으로 밀어 숨기세요."),
    ]
    private static let phonePages = [
        Page(symbol: "laptopcomputer", title: "노트북과 잇기",
             body: "노트북 PadLink와 이 아이폰을 블루투스(키보드·마우스)로 맺어 두었으면 앱이 노트북을 찾아 Wi-Fi 정보까지 저절로 받아요. 블루투스로 안 붙으면 노트북 트레이 PadLink 오른쪽 클릭 › 「아이폰 연결 QR…」을 카메라로 찍고 「PadLink에서 열기」를 누르세요."),
        Page(symbol: "hand.raised.fill", title: "권한 허용",
             body: "「시작하기」를 누르면 권한 창이 하나씩 떠요: 블루투스 → 사진 → 알림 → 로컬 네트워크(노트북에 처음 Wi-Fi로 붙을 때). 하나에 답하면 다음 창이 떠요. 사진은 스크린샷을 노트북에 바로 붙여넣는 데 써요."),
        Page(symbol: "pip.fill", title: "뒤에서 켜 두기",
             body: PipKeeper.offByDefault
                ? "이 아이폰은 PIP 창을 꺼 두고 시작해요. 켜면 앱을 닫아도 클립보드가 오가지만 화면이 저절로 안 잠겨요."
                : "앱을 열면 작은 PIP 창이 저절로 떠요. 이 창이 있으면 앱을 닫아도 클립보드가 계속 오가요. PIP 창은 화면 끝으로 밀어 숨기세요."),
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
                            Text(pages[i].body)
                                .font(.body).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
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
