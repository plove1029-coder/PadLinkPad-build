import SwiftUI
import UIKit

struct PlayerPresenter: UIViewRepresentable {
    @Binding var shown: Bool
    @Environment(\.scenePhase) private var phase

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ anchor: UIView, context: Context) {
        let c = context.coordinator
        c.shown = $shown
        if let h = c.host, h.presentingViewController == nil, !h.isBeingPresented {
            c.host = nil
            DispatchQueue.main.async { c.shown?.wrappedValue = false }
            return
        }
        let root = AnyView(MusicPlayer(close: { [weak c] animated in c?.close(animated) })
            .environment(\.scenePhase, phase))
        if let host = c.host {
            if !shown { c.close(true) } else if c.phase != phase { host.rootView = root; c.phase = phase }
        } else if shown {
            DispatchQueue.main.async { [weak anchor] in
                guard c.host == nil, c.shown?.wrappedValue == true, var top = anchor?.window?.rootViewController else { return }
                while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
                if let tc = top.transitionCoordinator ?? (top.isBeingPresented ? top.presentingViewController?.transitionCoordinator : nil) {
                    tc.animate(alongsideTransition: nil) { [weak anchor] _ in
                        guard let anchor else { return }
                        self.updateUIView(anchor, context: context)
                    }
                    return
                }
                let host = PlayerHost(rootView: root)
                host.onEscape = { [weak c] in c?.close(true) }
                host.modalPresentationStyle = .overFullScreen
                host.modalPresentationCapturesStatusBarAppearance = true
                host.overrideUserInterfaceStyle = .dark
                host.view.backgroundColor = .clear
                host.view.accessibilityViewIsModal = true
                c.host = host
                c.phase = phase
                top.present(host, animated: true)
                if host.presentingViewController == nil {
                    c.host = nil
                    c.shown?.wrappedValue = false
                }
            }
        }
    }

    static func dismantleUIView(_ anchor: UIView, coordinator: Coordinator) {
        coordinator.host?.presentingViewController?.dismiss(animated: false)
    }

    final class Coordinator {
        var host: PlayerHost?
        var phase: ScenePhase?
        var shown: Binding<Bool>?

        func close(_ animated: Bool) {
            guard let h = host else { return }
            host = nil
            h.presentingViewController?.dismiss(animated: animated)
            shown?.wrappedValue = false
        }
    }
}

final class PlayerHost: UIHostingController<AnyView> {
    var onEscape: () -> Void = {}
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override func accessibilityPerformEscape() -> Bool {
        onEscape()
        return true
    }
}

struct PullToClose: UIViewRepresentable {
    let close: () -> Void
    static var onBar = false

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Anchor {
        let v = Anchor()
        v.isUserInteractionEnabled = false
        v.coordinator = context.coordinator
        return v
    }

    func updateUIView(_ view: Anchor, context: Context) { context.coordinator.close = close }

    static func dismantleUIView(_ view: Anchor, coordinator: Coordinator) { coordinator.detach() }

    final class Anchor: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var responder: UIResponder? = self
            while let r = responder, !(r is UIViewController) { responder = r.next }
            guard var controller = responder as? UIViewController else { return }
            while let parent = controller.parent { controller = parent }
            coordinator?.attach(controller.view)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var close: () -> Void = {}
        private weak var target: UIView?
        private var pan: UIPanGestureRecognizer?

        func attach(_ view: UIView) {
            guard target !== view else { return }
            detach()
            let p = UIPanGestureRecognizer(target: self, action: #selector(moved(_:)))
            p.delegate = self
            p.maximumNumberOfTouches = 1
            view.addGestureRecognizer(p)
            target = view
            pan = p
        }

        func detach() {
            if let pan { target?.removeGestureRecognizer(pan) }
            pan = nil
            target = nil
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let p = g as? UIPanGestureRecognizer, let view = p.view else { return false }
            let v = p.velocity(in: view)
            guard !PullToClose.onBar, v.y > 0, v.y > abs(v.x) * 1.5 else { return false }
            var hit = view.hitTest(p.location(in: view), with: nil)
            while let h = hit, h !== view {
                if let s = h as? UIScrollView, s.contentSize.height > s.bounds.height + 1,
                   s.contentOffset.y > 1 - s.adjustedContentInset.top { return false }
                hit = h.superview
            }
            return true
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            PullToClose.onBar = false
            return true
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other === (other.view as? UIScrollView)?.panGestureRecognizer
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !(other.view is UIScrollView)
        }

        @objc private func moved(_ p: UIPanGestureRecognizer) {
            guard let view = p.view else { return }
            let y = max(0, p.translation(in: view.window).y)
            switch p.state {
            case .changed:
                view.layer.cornerRadius = 38
                view.layer.cornerCurve = .continuous
                view.clipsToBounds = true
                view.transform = CGAffineTransform(translationX: 0, y: y)
            case .ended where p.velocity(in: view.window).y > 900
                || (y > view.bounds.height * 0.18 && p.velocity(in: view.window).y > -300):
                UIView.animate(withDuration: 0.25, delay: 0, options: .curveEaseOut, animations: {
                    view.transform = CGAffineTransform(translationX: 0, y: view.bounds.height)
                }, completion: { _ in self.close() })
            case .ended, .cancelled, .failed:
                UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, animations: {
                    view.transform = .identity
                }, completion: { _ in
                    view.layer.cornerRadius = 0
                    view.clipsToBounds = false
                })
            default:
                break
            }
        }
    }
}
