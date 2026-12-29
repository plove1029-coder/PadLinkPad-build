import SwiftUI

struct SongName: Equatable {
    var title: String
    var artist: String
}

struct TitleSwipe<Title: View, Artist: View, Over: View>: View {
    let now: SongName
    let beside: (Bool) -> SongName?
    let skip: (Bool) -> Void
    let spacing: CGFloat
    let bleed: CGFloat
    let title: (SongName) -> Title
    let artist: (SongName) -> Artist
    let over: () -> Over

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 0
    @State private var offset: CGFloat = 0
    @State private var center = 0
    @State private var pages: [Int: SongName] = [:]
    @State private var ahead: SongName?
    @State private var waiting = 0
    @State private var pending = 0
    @State private var slides = 0
    @State private var sends = 0
    @State private var from: CGPoint?
    @State private var mine = false
    @State private var lead: CGFloat = 0
    @State private var marks: [Mark] = []
    @GestureState private var touching = false

    private struct Mark { let at: Date; let x: CGFloat }

    init(now: SongName, spacing: CGFloat = 1, bleed: CGFloat = 0,
         beside: @escaping (Bool) -> SongName?, skip: @escaping (Bool) -> Void,
         @ViewBuilder title: @escaping (SongName) -> Title,
         @ViewBuilder artist: @escaping (SongName) -> Artist,
         @ViewBuilder over: @escaping () -> Over) {
        self.now = now
        self.spacing = spacing
        self.bleed = bleed
        self.beside = beside
        self.skip = skip
        self.title = title
        self.artist = artist
        self.over = over
    }

    private var travel: CGFloat { width + bleed }
    private var slots: [Int] { (Array(pages.keys.filter { $0 != center }) + [center]).sorted() }
    private var sliding: Bool { offset != 0 || !pages.isEmpty }
    private func song(_ slot: Int) -> SongName { slot == center ? ahead ?? now : pages[slot] ?? now }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            deck(title)
            deck(artist)
                .blendMode(bleed > 0 ? .plusLighter : .normal)
                .overlay { over() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GeometryReader { g in
            Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { width = $0 }
        })
        .contentShape(Rectangle())
        .highPriorityGesture(drag)
        .onChange(of: now) { songChanged($0) }
        .onChange(of: touching) { on in if !on, from != nil { from = nil; if mine { back() } } }
    }

    private func deck<Line: View>(_ line: @escaping (SongName) -> Line) -> some View {
        ZStack(alignment: .leading) {
            ForEach(slots, id: \.self) { slot in
                line(song(slot))
                    .offset(x: offset + CGFloat(slot - center) * travel)
                    .accessibilityHidden(slot != center)
                    .transition(.identity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(SwipeEdge(width: width, bleed: bleed, sliding: sliding))
    }


    private var drag: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($touching) { _, on, _ in on = true }
            .onChanged { v in
                let x = v.translation.width
                if from != v.startLocation {
                    from = v.startLocation
                    mine = abs(x) > abs(v.translation.height) && !now.title.isEmpty
                    lead = x < 0 ? -10 : 10
                    marks = []
                    if mine { lookBeside() }
                }
                guard mine else { return }
                mark(v.time, x)
                if waiting == 0 { offset = (x - lead) * 0.357 }
            }
            .onEnded { v in
                from = nil
                guard mine else { return }
                let x = v.translation.width
                let rested = marks.last.map { v.time.timeIntervalSince($0.at) > 0.1 } ?? true
                if x != marks.last?.x { mark(v.time, x) }
                let speed = rested ? 0 : self.speed
                if abs(speed) > 500, (speed < 0) == (x < 0) { go(x < 0 ? 1 : -1) } else { back() }
            }
    }

    private func mark(_ at: Date, _ x: CGFloat) {
        var kept = marks + [Mark(at: at, x: x)]
        while kept.count > 2, at.timeIntervalSince(kept[1].at) >= 0.05 { kept.removeFirst() }
        marks = kept
    }

    private var speed: CGFloat {
        guard let a = marks.first, let b = marks.last else { return 0 }
        let t = b.at.timeIntervalSince(a.at)
        return t > 0 ? (b.x - a.x) / CGFloat(t) : 0
    }

    private func lookBeside() {
        guard waiting == 0 else { return }
        guard ahead == nil else { return }
        slides += 1
        pages = [:]
        pages[center + 1] = beside(true)
        pages[center - 1] = beside(false)
    }


    private func go(_ dir: Int) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let old = ahead ?? now
        pending += 1
        skip(dir > 0)
        giveUpLater()
        if waiting != 0 { waiting = dir; return }
        if let to = pages[center + dir] {
            pages[center] = old
            ahead = to
            slide(dir)
        } else {
            ahead = old
            waiting = dir
        }
    }

    private func slide(_ dir: Int) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.15, dampingFraction: 0.8)) {
            center += dir
            offset = 0
        }
        tidy()
    }

    private func back() {
        guard waiting == 0 else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.1, dampingFraction: 0.95)) { offset = 0 }
        tidy()
    }

    private func tidy() {
        slides += 1
        let seq = slides
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard slides == seq, from == nil, waiting == 0, ahead == nil else { return }
            pages = [:]
        }
    }

    private func giveUpLater() {
        sends += 1
        let seq = sends
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard sends == seq else { return }
            pending = 0
            waiting = 0
            ahead = nil
            if from == nil { back() }
        }
    }

    private func songChanged(_ new: SongName) {
        pending = max(0, pending - 1)
        if waiting != 0 {
            guard new.title != ahead?.title else { return }
            let dir = waiting
            let more = pending > 0
            if let ahead { pages[center] = ahead }
            pages[center + dir] = new
            DispatchQueue.main.async {
                ahead = more ? new : nil
                if !more { waiting = 0 }
                slide(dir)
            }
            return
        }
        if let ahead, new.title == ahead.title || pending == 0 {
            pending = 0
            self.ahead = nil
        }
        if from == nil { tidy() }
    }
}

private struct SwipeEdge: ViewModifier {
    let width: CGFloat
    let bleed: CGFloat
    let sliding: Bool

    func body(content: Content) -> some View {
        if bleed > 0 {
            let total = max(width + bleed, 1)
            content.mask(alignment: .trailing) {
                LinearGradient(stops: [.init(color: sliding ? .clear : .black, location: 0),
                                       .init(color: .black, location: min(bleed / total, 0.5)),
                                       .init(color: .black, location: max(1 - 18 / total, 0.5)),
                                       .init(color: sliding ? .clear : .black, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: width > 0 ? total : nil)
            }
        } else {
            content.clipped()
        }
    }
}
