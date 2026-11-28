import SwiftUI
import UIKit

/// A touch strip for sliders that live inside a vertical ScrollView.
/// The pan only begins when the finger moves sideways, so vertical swipes scroll the page.
/// A tap jumps straight to the tapped spot.
struct HorizontalDrag: UIViewRepresentable {
    var onChanged: (CGPoint) -> Void
    var onEnded: (CGPoint) -> Void = { _ in }
    var tap = true

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.delegate = context.coordinator
        pan.cancelsTouchesInView = true
        v.addGestureRecognizer(pan)
        if tap {
            let t = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
            v.addGestureRecognizer(t)
        }
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) { context.coordinator.parent = self }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: HorizontalDrag
        init(_ p: HorizontalDrag) { parent = p }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            let p = g.location(in: g.view)
            switch g.state {
            case .began, .changed: parent.onChanged(p)
            case .ended, .cancelled, .failed: parent.onEnded(p)
            default: break
            }
        }
        @objc func tap(_ g: UITapGestureRecognizer) {
            let p = g.location(in: g.view)
            parent.onChanged(p)
            parent.onEnded(p)
        }
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y) * 1.2
        }
    }
}

extension View {
    /// Sideways drags (and taps) report a location in this view's space; vertical swipes pass through to scrolling.
    func horizontalDrag(tap: Bool = true, onChanged: @escaping (CGPoint) -> Void, onEnded: @escaping (CGPoint) -> Void = { _ in }) -> some View {
        overlay(HorizontalDrag(onChanged: onChanged, onEnded: onEnded, tap: tap))
    }
}
