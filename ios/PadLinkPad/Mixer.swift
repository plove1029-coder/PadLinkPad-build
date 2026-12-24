import AVFoundation
import SwiftUI


struct MixRow: Decodable, Identifiable, Equatable {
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
    private var touched: [String: Date] = [:]
    private var soonTask: Task<Void, Never>?

    private struct Reply: Decodable { let rows: [MixRow] }

    func run() async {
        let volume = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.askSoon() }
        }
        defer { volume.invalidate() }
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    private func refresh() async {
        guard UIApplication.shared.applicationState != .background else { return }
        if dragging == nil && !sending && pending.isEmpty { await ask("MIX GET") }
    }

    private func askSoon() {
        soonTask?.cancel()
        soonTask = Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            if !Task.isCancelled { await refresh() }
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
            let fresh = dragging == nil && pending.isEmpty ? settled(reply.rows) : rows
            if fresh != rows || !loaded || failed {
                withAnimation(UI.move) { rows = fresh; loaded = true; failed = false }
            }
        } catch {
            if !failed { withAnimation(UI.move) { failed = true } }
        }
    }

    private func settled(_ new: [MixRow]) -> [MixRow] {
        touched = touched.filter { Date().timeIntervalSince($0.value) < 1.2 }
        var out = new
        for i in out.indices where touched[out[i].key] != nil {
            if let mine = rows.first(where: { $0.key == out[i].key }) { out[i].vol = mine.vol }
        }
        return out
    }

    private static func id64(_ id: String) -> String { id.isEmpty ? "-" : Data(id.utf8).base64EncodedString() }

    func set(_ row: MixRow, _ value: Int) {
        guard let i = rows.firstIndex(where: { $0.key == row.key }), rows[i].vol != value else { return }
        rows[i].vol = value
        touched[row.key] = Date()
        push(row.key, "MIX SET \(row.k) \(Self.id64(row.id)) \(value)")
    }

    func toggleMute(_ row: MixRow) {
        guard let i = rows.firstIndex(where: { $0.key == row.key }) else { return }
        withAnimation(UI.move) { rows[i].mute.toggle() }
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
            VStack(alignment: .leading, spacing: UI.edge) {
                if mixer.failed {
                    NoticeRow(symbol: "exclamationmark.triangle.fill", text: "노트북에 연결할 수 없어요", actionTitle: "다시 시도", busy: mixer.retrying) { mixer.retry() }
                }
                if !mixer.loaded && !mixer.failed {
                    HStack(spacing: UI.gap) {
                        RowIcon(symbol: "", busy: true)
                        Text("불러오는 중이에요").font(.body)
                    }
                    .cardRow()
                    .homeCard()
                }
                section("", mixer.rows.filter { $0.k == "master" })
                section("재생 중", mixer.rows.filter { $0.k == "air" })
                section("기기", mixer.rows.filter { !["app", "master", "air"].contains($0.k) })
                section("앱", mixer.rows.filter { $0.k == "app" })
            }
            .padding(UI.edge)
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
            VStack(alignment: .leading, spacing: 0) {
                if !title.isEmpty { SectionTitle(text: title).cardRow() }
                ForEach(rows, id: \.key) { r in
                    let first = r.key == rows.first?.key
                    if !first { CardDivider() }
                    row(r).cardRow(afterTitle: first && !title.isEmpty)
                }
            }
            .homeCard()
        }
    }

    private func row(_ r: MixRow) -> some View {
        VStack(alignment: .leading, spacing: UI.line) {
            HStack(spacing: 8) {
                Text(appleName(r.name)).font(.body)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                if !r.note.isEmpty && r.note != "꺼짐" {
                    Text(r.note).font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                speakerSwitch(r)
            }
            if r.on != false {
                HStack(spacing: UI.gap) {
                    Button { mixer.toggleMute(r) } label: {
                        Image(systemName: r.mute ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.body)
                            .replaceSymbolEffect()
                            .foregroundStyle(r.mute || !r.canMute ? Color.secondary : Color.accentColor)
                            .frame(width: UI.icon, height: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, -14)
                    .disabled(!r.canMute)
                    .accessibilityLabel("\(appleName(r.name)) \(r.mute ? "음소거 해제" : "음소거")")
                    VolumeSlider(name: appleName(r.name), value: r.vol, enabled: r.enabled, muted: r.mute, note: r.note,
                                 change: { mixer.set(r, $0) }, editing: { mixer.editing(r, $0) })
                }
            }
        }
    }

    @ViewBuilder private func speakerSwitch(_ r: MixRow) -> some View {
        if r.busy == true {
            ProgressView().controlSize(.small)
        } else if let on = r.on, r.canSwitch == true {
            EndButton(action: { mixer.switchSpeaker(r, !on) }) {
                Text(on ? "ON" : "OFF").font(.subheadline.weight(.semibold))
            }
            .accessibilityLabel("\(appleName(r.name)), 스피커로 사용")
            .accessibilityValue(on ? "켬" : "끔")
        }
    }
}


struct VolumeSlider: View {
    let name: String
    let value: Int
    let enabled: Bool
    let muted: Bool
    let note: String
    let change: (Int) -> Void
    let editing: (Bool) -> Void
    private final class Grip { var held = false; var at: Double? }
    @State private var grip = Grip()
    @State private var finger: Double?

    var body: some View {
        VolumeTrack(shown: finger ?? Double(value), live: { grip.at }, name: name, spoken: enabled ? "\(value)퍼센트" : note,
                    enabled: enabled, muted: muted, drag: { v in
            if grip.held { grip.at = v; finger = v }
            change(Int(v.rounded()))
        }, hold: { on in
            grip.held = on
            if !on { grip.at = nil }
            editing(on)
            DispatchQueue.main.async { if !grip.held { finger = nil } }
        })
        .animation(grip.held ? nil : UI.move, value: value)
    }
}

private struct VolumeTrack: View, Animatable {
    var shown: Double
    let live: () -> Double?
    let name: String
    let spoken: String
    let enabled: Bool
    let muted: Bool
    let drag: (Double) -> Void
    let hold: (Bool) -> Void
    @ScaledMetric(relativeTo: .subheadline) private var percentWidth: CGFloat = 44

    var animatableData: Double {
        get { shown }
        set { shown = newValue }
    }

    var body: some View {
        HStack(spacing: UI.gap) {
            Slider(value: Binding(get: { live() ?? shown }, set: { drag($0) }), in: 0...100, onEditingChanged: { hold($0) })
                .tint(muted ? Color.gray : Color.accentColor)
                .disabled(!enabled)
                .accessibilityLabel(name)
                .accessibilityValue(spoken)
            Text(enabled ? "\(Int(shown.rounded()))%" : "–")
                .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: percentWidth, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .transaction { $0.animation = nil }
    }
}
