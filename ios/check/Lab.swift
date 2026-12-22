import SwiftUI

@main struct LabApp: App { var body: some Scene { WindowGroup { Lab() } } }

struct Lab: View {
    @State var a = 20.0
    @State var b = 20
    @State var c = 20
    @State var d = 20
    var body: some View {
        ScrollView {
            VStack(spacing: 30) {
                Slider(value: $a, in: 0...100).accessibilityLabel("A")
                OldSlider(value: b) { b = $0 }
                NewSlider(value: c) { c = $0 }
                Slider(value: Binding(get: { Double(d) }, set: { d = Int($0.rounded()) }), in: 0...100).accessibilityLabel("D")
                Text("A\(Int(a.rounded())) B\(b) C\(c) D\(d)").accessibilityLabel("값 A\(Int(a.rounded())) B\(b) C\(c) D\(d)")
                Button("다시") { a = 20; b = 20; c = 20; d = 20 }
            }
            .padding(60)
        }
    }
}

struct OldSlider: View {
    let value: Int
    let change: (Int) -> Void
    @State private var held = false
    @State private var finger: Double?
    var body: some View {
        Track(shown: finger ?? Double(value), live: { nil }, name: "B", drag: { v in
            if held { finger = v }
            change(Int(v.rounded()))
        }, hold: { on in
            held = on
            if !on { finger = nil }
        })
        .animation(held ? nil : .spring(response: 0.45, dampingFraction: 1), value: value)
    }
}

struct NewSlider: View {
    let value: Int
    let change: (Int) -> Void
    private final class Grip { var held = false; var at: Double? }
    @State private var grip = Grip()
    @State private var finger: Double?
    var body: some View {
        Track(shown: finger ?? Double(value), live: { grip.at }, name: "C", drag: { v in
            if grip.held { grip.at = v; finger = v }
            change(Int(v.rounded()))
        }, hold: { on in
            grip.held = on
            if !on { grip.at = nil }
            DispatchQueue.main.async { if !grip.held { finger = nil } }
        })
        .animation(grip.held ? nil : .spring(response: 0.45, dampingFraction: 1), value: value)
    }
}

private struct Track: View, Animatable {
    var shown: Double
    let live: () -> Double?
    let name: String
    let drag: (Double) -> Void
    let hold: (Bool) -> Void
    var animatableData: Double {
        get { shown }
        set { shown = newValue }
    }
    var body: some View {
        Slider(value: Binding(get: { live() ?? shown }, set: { drag($0) }), in: 0...100, onEditingChanged: { hold($0) })
            .accessibilityLabel(name)
            .transaction { $0.animation = nil }
    }
}
