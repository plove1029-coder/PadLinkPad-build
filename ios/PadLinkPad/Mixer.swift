import SwiftUI


struct MixRow: Decodable, Identifiable {
    let k: String
    let id: String
    let name: String
    var vol: Int
    var mute: Bool
    let canMute: Bool
    let enabled: Bool
    let note: String
    let on: Bool?
    let canSwitch: Bool?
    var busy: Bool?
    var key: String { k + "\n" + id }
}

@MainActor
final class LaptopMixer: ObservableObject {
    @Published private(set) var rows: [MixRow] = []
    @Published private(set) var failed = false
    @Published private(set) var loaded = false
    @Published private(set) var retrying = false
    private var dragging: String?
    private var pending: [String: String] = [:]
    private var sending = false

    private struct Reply: Decodable { let rows: [MixRow] }

    func run() async {
        while !Task.isCancelled {
            if dragging == nil && !sending && pending.isEmpty { await ask("MIX GET") }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    func retry() {
        retrying = true
        Task { await ask("MIX GET"); retrying = false }
    }

    private func ask(_ command: String) async {
        do {
            let data = try await LanClient.shared.fetch(command)
            let reply = try JSONDecoder().decode(Reply.self, from: data)
            if dragging == nil && pending.isEmpty { rows = reply.rows }
            loaded = true
            failed = false
        } catch {
            failed = true
        }
    }

    private static func id64(_ id: String) -> String { id.isEmpty ? "-" : Data(id.utf8).base64EncodedString() }

    func set(_ row: MixRow, _ value: Int) {
        guard let i = rows.firstIndex(where: { $0.key == row.key }), rows[i].vol != value else { return }
        rows[i].vol = value
        push(row.key, "MIX SET \(row.k) \(Self.id64(row.id)) \(value)")
    }

    func toggleMute(_ row: MixRow) {
        guard let i = rows.firstIndex(where: { $0.key == row.key }) else { return }
        rows[i].mute.toggle()
        push(row.key + " mute", "MIX MUTE \(row.k) \(Self.id64(row.id)) \(rows[i].mute ? 1 : 0)")
    }

    func switchSpeaker(_ row: MixRow, _ on: Bool) {
        guard let i = rows.firstIndex(where: { $0.key == row.key }), rows[i].busy != true else { return }
        rows[i].busy = true
        push(row.key + " switch", "MIX SWITCH \(row.k) \(Self.id64(row.id)) \(on ? 1 : 0)")
    }

    func editing(_ row: MixRow, _ on: Bool) { dragging = on ? row.key : nil }

    private func push(_ key: String, _ command: String) {
        pending[key] = command
        guard !sending else { return }
        sending = true
        Task {
            while let next = pending.first {
                pending[next.key] = nil
                await ask(next.value)
            }
            sending = false
        }
    }
}

struct MixerView: View {
    @StateObject private var mixer = LaptopMixer()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if mixer.failed {
                    NoticeRow(symbol: "exclamationmark.triangle.fill", text: "노트북에 닿지 않아요", actionTitle: "다시", busy: mixer.retrying) { mixer.retry() }
                }
                if !mixer.loaded && !mixer.failed {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("노트북에 묻는 중이에요").font(.subheadline)
                    }
                    .homeCard()
                }
                section("전체", mixer.rows.filter { $0.k == "master" })
                section("기기", mixer.rows.filter { $0.k != "app" && $0.k != "master" })
                section("앱", mixer.rows.filter { $0.k == "app" })
                if mixer.loaded {
                    Text(mixer.rows.contains { $0.on != nil } ? "기기 옆 스위치로 「스피커로 쓰기」를 켜고 꺼요" : "「스피커로 쓰기」를 한 번 켠 기기가 여기에 나와요")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("볼륨 믹서")
        .navigationBarTitleDisplayMode(.inline)
        .task { await mixer.run() }
    }

    @ViewBuilder private func section(_ title: String, _ rows: [MixRow]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(rows, id: \.key) { row($0) }
            }
            .homeCard()
        }
    }

    private func row(_ r: MixRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(r.name).font(.subheadline)
                    .accessibilityHidden(true)
                Spacer(minLength: 4)
                Text(r.note == "꺼짐" ? "" : !r.note.isEmpty ? r.note : r.mute ? "음소거" : "\(r.vol)%")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                if r.on != nil { speakerSwitch(r) }
            }
            if r.on != false {
                HStack(spacing: 12) {
                    Button { mixer.toggleMute(r) } label: {
                        Image(systemName: r.mute ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .foregroundStyle(r.mute || !r.canMute ? Color.secondary : Color.accentColor)
                            .frame(width: 44, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!r.canMute)
                    .accessibilityLabel("\(r.name) \(r.mute ? "음소거 풀기" : "음소거")")
                    Slider(value: Binding(get: { Double(r.vol) }, set: { mixer.set(r, Int($0.rounded())) }),
                           in: 0...100, onEditingChanged: { mixer.editing(r, $0) })
                        .disabled(!r.enabled)
                        .accessibilityLabel(r.name)
                        .accessibilityValue(r.enabled ? "\(r.vol)퍼센트" : r.note)
                }
            }
        }
    }

    private func speakerSwitch(_ r: MixRow) -> some View {
        let on = r.on ?? false
        return ZStack {
            Button { mixer.switchSpeaker(r, !on) } label: {
                Text(on ? "ON" : "OFF")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(r.busy == true || r.canSwitch != true)
            .opacity(r.busy == true || r.canSwitch != true ? 0 : 1)
            .accessibilityLabel("\(r.name) 스피커로 쓰기")
            .accessibilityValue(on ? "켬" : "끔")
            if r.busy == true { ProgressView() }
        }
        .fixedSize()
    }
}
