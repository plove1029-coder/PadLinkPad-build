import SwiftUI
import UIKit


struct NavStack<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(iOS 16, *) {
            NavigationStack(root: content)
        } else {
            NavigationView(content: content).navigationViewStyle(.stack)
        }
    }
}

extension View {
    @ViewBuilder func menuInOrder() -> some View {
        if #available(iOS 16, *) { menuOrder(.fixed) } else { self }
    }

    @ViewBuilder func pushes<Next: View>(_ on: Binding<Bool>, @ViewBuilder to next: @escaping () -> Next) -> some View {
        if #available(iOS 16, *) {
            navigationDestination(isPresented: on, destination: next)
        } else {
            background { NavigationLink(isActive: on, destination: next) { EmptyView() }.hidden() }
        }
    }
}

struct Labeled<Value: View>: View {
    let title: String
    @ViewBuilder let value: () -> Value

    init(_ title: String, @ViewBuilder value: @escaping () -> Value) {
        self.title = title
        self.value = value
    }

    var body: some View {
        if #available(iOS 16, *) {
            LabeledContent(title, content: value)
        } else {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                value()
            }
        }
    }
}

struct ShareTextButton: View {
    let text: String

    var body: some View {
        if #available(iOS 16, *) {
            ShareLink(item: text)
        } else {
            Button { UIPasteboard.general.string = text } label: { Image(systemName: "doc.on.doc") }
                .accessibilityLabel("기록 복사")
        }
    }
}

extension View {
    @ViewBuilder func groupedForm() -> some View {
        if #available(iOS 16, *) { formStyle(.grouped) } else { self }
    }

    @ViewBuilder func replaceSymbolEffect() -> some View {
        if #available(iOS 17, *) {
            contentTransition(.symbolEffect(.replace, options: .speed(2.5)))
        } else { self }
    }

    @ViewBuilder func bounceOnlyWhenScrollable() -> some View {
        if #available(iOS 16.4, *) { scrollBounceBehavior(.basedOnSize) } else { self }
    }

    @ViewBuilder func hideSystemOverlays() -> some View {
        if #available(iOS 16, *) {
            persistentSystemOverlays(.hidden).defersSystemGestures(on: .all)
        } else { self }
    }

    @ViewBuilder func autoHideHomeIndicator() -> some View {
        if #available(iOS 16, *) { persistentSystemOverlays(.hidden) } else { self }
    }

    @ViewBuilder func keepPopover() -> some View {
        if #available(iOS 16.4, *) { presentationCompactAdaptation(.popover) } else { self }
    }

    @ViewBuilder func softImpact(on trigger: Bool) -> some View {
        if #available(iOS 17, *) {
            sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: trigger) { _, now in now }
        } else { self }
    }

    @ViewBuilder func separatorFromHere() -> some View {
        if #available(iOS 16.0, *) { alignmentGuide(.listRowSeparatorLeading) { $0[.leading] } } else { self }
    }

    @ViewBuilder func separatorEnd(inset: CGFloat) -> some View {
        if #available(iOS 16.0, *) { alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] - inset } } else { self }
    }

    @ViewBuilder func hideListBackground(_ on: Bool) -> some View {
        if #available(iOS 16.0, *) { scrollContentBackground(on ? .hidden : .automatic) } else { self }
    }

    @ViewBuilder func glass<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
        #else
        background(.regularMaterial, in: shape)
        #endif
    }
}
