import SwiftUI
import FlowKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The title's other pictures, each fading in over the last and drifting slowly while it has the screen. The system draws
/// both movements by itself once they have begun, so they carry on while the app is busy getting the film ready, which is the
/// very time this is on the screen.
struct OpeningPictures {
    let shown: OpeningProgress.Picture?
    let reduceMotion: Bool

    fileprivate func update(_ layer: PicturesLayer, isNew: Bool) {
        guard let shown else { return }
        // A view that takes over from another starts with what that one was showing.
        layer.show(shown, fades: !isNew, drifts: !reduceMotion)
    }
}

fileprivate final class PicturesLayer: CALayer {
    private var number = 0

    func show(_ picture: OpeningProgress.Picture, fades: Bool, drifts: Bool) {
        guard picture.number != number else { return }
        number = picture.number
        masksToBounds = true
        let next = CALayer()
        next.contents = picture.image
        next.contentsGravity = .resizeAspectFill
        next.bounds = bounds
        next.position = CGPoint(x: bounds.midX, y: bounds.midY)
        let before = sublayers ?? []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Only once it is covered: until then the one before shows through.
        CATransaction.setCompletionBlock { before.forEach { $0.removeFromSuperlayer() } }
        addSublayer(next)
        if fades {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.9
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            next.add(fade, forKey: "fade")
        }
        CATransaction.commit()
        guard drifts else { return }
        // Nearer, and to one side and the other in turn. Far longer than a picture is shown for, so one that has to wait for
        // the next never comes to a stop. Always large enough that no edge is seen.
        let side: CGFloat = number.isMultiple(of: 2) ? 1 : -1
        func place(scale: CGFloat, shift: CGFloat) -> CATransform3D {
            CATransform3DScale(CATransform3DMakeTranslation(side * shift * bounds.width, 0, 0), scale, scale, 1)
        }
        let drift = CABasicAnimation(keyPath: "transform")
        drift.fromValue = place(scale: 1.07, shift: -0.01)
        drift.toValue = place(scale: 1.22, shift: 0.05)
        drift.duration = 12
        drift.timingFunction = CAMediaTimingFunction(name: .linear)
        drift.fillMode = .forwards
        drift.isRemovedOnCompletion = false
        next.add(drift, forKey: "drift")
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for picture in sublayers ?? [] {
            picture.bounds = bounds
            picture.position = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        CATransaction.commit()
    }
}

#if canImport(UIKit)
extension OpeningPictures: UIViewRepresentable {
    final class Pictures: UIView {
        override class var layerClass: AnyClass { PicturesLayer.self }
        fileprivate var isNew = true
    }

    func makeUIView(context: Context) -> Pictures {
        let view = Pictures()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: Pictures, context: Context) {
        guard let layer = view.layer as? PicturesLayer else { return }
        update(layer, isNew: view.isNew)
        view.isNew = false
    }
}
#else
extension OpeningPictures: NSViewRepresentable {
    final class Pictures: NSView {
        fileprivate var isNew = true
        override func makeBackingLayer() -> CALayer { PicturesLayer() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Pictures {
        let view = Pictures()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: Pictures, context: Context) {
        guard let layer = view.layer as? PicturesLayer else { return }
        update(layer, isNew: view.isNew)
        view.isNew = false
    }
}
#endif

extension View {
    /// The title's own artwork comes nearer and goes back, for as long as nothing takes over from it.
    func comesNearer(_ active: Bool) -> some View { modifier(ComesNearer(active: active)) }
}

private struct ComesNearer: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var nearer = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(nearer ? 1.15 : 1)
            .onAppear {
                guard active, !reduceMotion else { return }
                withAnimation(.timingCurve(0.3, 0.2, 0.7, 0.8, duration: 12).repeatForever(autoreverses: true)) { nearer = true }
            }
    }
}
