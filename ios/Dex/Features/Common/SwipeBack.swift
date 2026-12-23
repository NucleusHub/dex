import SwiftUI
import UIKit

extension View {
    /// Swiping right from anywhere on a pushed page goes back, not only from the screen's edge.
    /// iOS 26's own content swipe never starts on pages that hide the navigation bar, as all of Dex's do.
    func fullSwipeBack(_ back: @escaping () -> Void) -> some View { background(Hook(back: back).frame(width: 0, height: 0)) }
}

private struct Hook: UIViewControllerRepresentable {
    let back: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.back = back }

    final class Controller: UIViewController {
        var back: () -> Void = {}

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            install()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            install()
        }

        private func install() {
            guard let nav = navigationController else { return }
            FullSwipeBack.install(on: nav) { [weak self] in self?.back() }
        }
    }
}

private final class FullSwipeBack: NSObject, UIGestureRecognizerDelegate {
    private static var installed: [ObjectIdentifier: FullSwipeBack] = [:]
    private weak var nav: UINavigationController?
    private var back: () -> Void = {}

    static func install(on nav: UINavigationController, back: @escaping () -> Void) {
        if let existing = installed[ObjectIdentifier(nav)] { existing.back = back; return }
        let handler = FullSwipeBack()
        handler.nav = nav
        handler.back = back
        let pan = UIPanGestureRecognizer(target: handler, action: #selector(pan(_:)))
        pan.delegate = handler
        pan.maximumNumberOfTouches = 1
        nav.view.addGestureRecognizer(pan)
        if #available(iOS 26, *) { nav.interactiveContentPopGestureRecognizer?.isEnabled = false }
        installed[ObjectIdentifier(nav)] = handler
    }

    @objc private func pan(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .ended, let view = pan.view else { return }
        let moved = pan.translation(in: view).x, speed = pan.velocity(in: view).x
        if moved > 80 || (moved > 30 && speed > 500) { back() }
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let nav, nav.viewControllers.count > 1, nav.transitionCoordinator == nil,
              let pan = recognizer as? UIPanGestureRecognizer, let view = pan.view else { return false }
        let v = pan.velocity(in: view)
        guard v.x > 0, v.x > abs(v.y) * 1.2 else { return false }
        // The edge belongs to iOS's own interactive back swipe.
        let at = pan.location(in: view), start = at.x - pan.translation(in: view).x
        guard start > 24 else { return false }
        // A sideways row (chips) scrolls back to its start first; pagers never keep the swipe.
        var hit = view.hitTest(at, with: nil)
        while let h = hit {
            if let s = h as? UIScrollView, !s.isPagingEnabled, s.contentSize.width > s.bounds.width + 1, s.contentOffset.x > -s.adjustedContentInset.left + 1 { return false }
            hit = h.superview
        }
        return true
    }

    // Pagers and scroll views that can't move right (vertical ones) wait for this swipe to decide.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard let s = other.view as? UIScrollView, other === s.panGestureRecognizer else { return false }
        return s.isPagingEnabled || s.contentSize.width <= s.bounds.width + 1 || s.contentOffset.x <= -s.adjustedContentInset.left + 1
    }
}
