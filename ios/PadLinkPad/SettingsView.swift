import SwiftUI

struct SettingsView: View {
    let phone: Bool
    let pip: PipKeeper?
    let onboarding: () -> Void

    var body: some View {
        SettingsPage(title: "설정") {
            if let pip { KeepAliveRow(pip: pip).homeCard() }
            VStack(spacing: 0) {
                NavigationLink { SettingsPage(title: "최근 활동") { ActivityCard() } } label: { NavRow(symbol: "clock", title: "최근 활동") }
                CardDivider()
                NavigationLink { HelpView(phone: phone) } label: { NavRow(symbol: "lightbulb", title: "도움말") }
                CardDivider()
                Button(action: onboarding) { NavRow(symbol: "questionmark.circle", title: "사용 안내 다시 보기") }
            }
            .buttonStyle(.plain)
            .homeCard()
            VStack(spacing: 0) {
                ValueRow(symbol: "info.circle", title: "버전", value: DiagnosticsView.version)
                CardDivider()
                if let left = AppExpiry.left {
                    ValueRow(symbol: "calendar", title: "앱 사용 기한", value: left)
                    CardDivider()
                }
                NavigationLink { DiagnosticsView().environmentObject(EventLog.shared) } label: { NavRow(symbol: "stethoscope", title: "진단 기록 보기") }
            }
            .buttonStyle(.plain)
            .homeCard()
        }
    }
}

private struct SettingsPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(spacing: UI.edge, content: content)
                .padding(UI.edge)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SettingsButton: ViewModifier {
    @Binding var open: Bool
    let phone: Bool
    let pip: PipKeeper?
    let onboarding: () -> Void

    func body(content: Content) -> some View {
        titled(content).pushes($open) { SettingsView(phone: phone, pip: pip, onboarding: onboarding) }
    }

    @ViewBuilder private func titled(_ content: Content) -> some View {
        if phone, #available(iOS 26.0, *) {
            content.navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .navigationBar)
        } else if phone, #available(iOS 17.0, *) {
            content.toolbarTitleDisplayMode(.inlineLarge).toolbar { gear }
        } else {
            content.navigationBarTitleDisplayMode(.inline).toolbar { gear }
        }
    }

    private var gear: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            Button { open = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("설정")
        }
    }
}
