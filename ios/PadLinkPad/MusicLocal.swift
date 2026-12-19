import MediaPlayer
import SwiftUI

final class MusicLocal: ObservableObject {
    static let shared = MusicLocal()

    @Published private(set) var playlists: [MPMediaPlaylist] = []
    @Published private(set) var me: String?
    private var loading = false

    static func key(_ s: String) -> String {
        s.replacingOccurrences(of: "[‘’`´']", with: "'", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces).lowercased()
    }

    func load() async {
        guard !loading, playlists.isEmpty else { return }
        loading = true
        defer { loading = false }
        let status: MPMediaLibraryAuthorizationStatus = await withCheckedContinuation { c in
            if MPMediaLibrary.authorizationStatus() == .notDetermined {
                MPMediaLibrary.requestAuthorization { c.resume(returning: $0) }
            } else {
                c.resume(returning: MPMediaLibrary.authorizationStatus())
            }
        }
        guard status == .authorized else { return }
        let found: [MPMediaPlaylist] = await Task.detached {
            (MPMediaQuery.playlists().collections as? [MPMediaPlaylist]) ?? []
        }.value
        var count: [String: Int] = [:]
        for p in found {
            let a = p.authorDisplayName ?? ""
            if !a.isEmpty, a != "Apple Music" { count[a, default: 0] += 1 }
        }
        let name = count.max { $0.value < $1.value }?.key
        await MainActor.run {
            playlists = found
            me = name
        }
    }

    func playlist(_ name: String) -> MPMediaPlaylist? {
        let k = Self.key(name)
        return playlists.first { Self.key($0.name ?? "") == k }
    }

    func rank(_ name: String) -> Int? {
        let k = Self.key(name)
        return playlists.firstIndex { Self.key($0.name ?? "") == k }
    }

    static func enrich(_ items: [LaptopMusic.Item], with list: MPMediaPlaylist) async -> [LaptopMusic.Item] {
        let songs = list.items
        return await Task.detached { () -> [LaptopMusic.Item] in
            items.enumerated().map { idx, x in
                let t = key(x.t)
                let m = songs.indices.contains(idx) && key(songs[idx].title ?? "") == t ? songs[idx]
                    : songs.first { key($0.title ?? "") == t }
                guard let m else { return x }
                var y = x
                let secs = Int(m.playbackDuration)
                if secs > 0 { y.d = String(format: "%d:%02d", secs / 60, secs % 60) }
                if let img = m.artwork?.image(at: CGSize(width: 96, height: 96)),
                   let jpg = img.jpegData(compressionQuality: 0.8) {
                    y.a = "data:image/jpeg;base64," + jpg.base64EncodedString()
                }
                return y
            }
        }.value
    }
}

final class MusicTint: ObservableObject {
    static let shared = MusicTint()
    @Published var sidebar: Color?
}

struct SidebarExtend: ViewModifier {
    let on: Bool
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), on { content.backgroundExtensionEffect() } else { content }
        #else
        content
        #endif
    }
}
