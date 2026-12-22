import SwiftUI

@main
struct PadLinkPadApp: App {
    static let isPhone = UIDevice.current.userInterfaceIdiom == .phone

    init() {
        if !Self.isPhone { NearWaker.shared.start() }
    }

    var body: some Scene {
        WindowGroup {
            Group { if Self.isPhone { PhoneView() } else { PadRoot() } }
                .task { await AutoUpdate.run() }
        }
    }
}

private struct PadRoot: View {
    #if targetEnvironment(simulator)
    @StateObject private var link = Link(lan: true)
    #else
    @StateObject private var link = Link()
    #endif
    @StateObject private var log = EventLog.shared

    var body: some View {
        ContentView()
            .environmentObject(link)
            .environmentObject(log)
    }
}
