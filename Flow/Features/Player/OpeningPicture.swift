#if os(iOS)
import SwiftUI
import UIKit
import FlowKit

/// The tapped card's picture on its way to filling the screen. iOS draws this move by itself once it has begun, so it carries
/// on while the app is busy finding a source and laying its pages out sideways; drawn by SwiftUI it stood still for a quarter
/// of a second in the middle, and then jumped. The growing runs into the screen's own turn, on that turn's timing.
struct OpeningPicture: UIViewControllerRepresentable {
    /// The copy the card shows, which is in memory, and the one for the whole screen.
    let small: URL?
    let large: URL?
    /// Where the card's picture is; nil comes up in the middle.
    let card: CGRect?
    let turns: Bool
    let reduceMotion: Bool
    /// It fills the screen, and the screen has turned.
    let arrived: () -> Void

    func makeUIViewController(context: Context) -> OpeningPictureController { OpeningPictureController(self) }
    func updateUIViewController(_ controller: OpeningPictureController, context: Context) {}
}

final class OpeningPictureController: UIViewController {
    private let opening: OpeningPicture
    private let holder = UIView()
    private let smallPicture = UIImageView()
    private let largePicture = UIImageView()
    /// The page as it was, over black: it dims where it stood, rather than being seen to lay itself out sideways.
    private var page: UIView?
    private var turn: Task<Void, Never>?
    private var started = false
    private var turning = false
    private var settled = false

    init(_ opening: OpeningPicture) {
        self.opening = opening
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        // Well past the edges: the corners show while the screen turns.
        let dark = UIView(frame: CGRect(x: -2_000, y: -2_000, width: 5_000, height: 5_000))
        dark.backgroundColor = .black
        view.addSubview(dark)
        if let page = Self.window?.snapshotView(afterScreenUpdates: false) {
            if let card = opening.card, !opening.reduceMotion {
                // The picture has left its place on the page.
                let gap = UIView(frame: card)
                gap.backgroundColor = UIColor(Theme.Palette.bg)
                gap.layer.cornerRadius = Theme.Radius.artwork
                page.addSubview(gap)
            }
            view.addSubview(page)
            self.page = page
        }
        holder.clipsToBounds = true
        holder.layer.cornerCurve = .continuous
        for picture in [smallPicture, largePicture] {
            picture.contentMode = .scaleAspectFill
            picture.clipsToBounds = true
            picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            holder.addSubview(picture)
        }
        largePicture.alpha = 0
        view.addSubview(holder)
        if let small = opening.small {
            if let image = ImagePipeline.shared.cached(small, maxPixel: 700) {
                smallPicture.image = UIImage(cgImage: image)
            } else {
                Task { [weak self] in
                    guard let image = await ImagePipeline.shared.image(small, maxPixel: 700) else { return }
                    self?.smallPicture.image = UIImage(cgImage: image)
                }
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !started, view.window != nil, view.bounds.width > 0 {
            started = true
            begin()
        } else if settled {
            holder.frame = view.bounds
        }
    }

    private func begin() {
        let bounds = view.bounds
        let turns = opening.turns && bounds.width < bounds.height
        // Upright, as wide as the screen; the turn takes it the rest of the way.
        let target = turns ? CGRect(x: 0, y: (bounds.height - bounds.width * 9 / 16) / 2, width: bounds.width, height: bounds.width * 9 / 16) : bounds
        UIView.performWithoutAnimation {
            if let card = opening.card, !opening.reduceMotion {
                holder.frame = view.convert(card, from: nil)
                holder.layer.cornerRadius = Theme.Radius.artwork
            } else {
                holder.frame = opening.reduceMotion ? target : target.insetBy(dx: target.width * 0.03, dy: target.height * 0.03)
                holder.alpha = 0
            }
            holder.layoutIfNeeded()
        }
        // With Reduce Motion iOS turns by fading from what was on the screen to what will be. Left alone until then, that is one
        // fade from the page to the picture; faded here first, the page was seen to come back.
        let fadesInTheTurn = turns && opening.reduceMotion
        if !fadesInTheTurn { move(to: target, turns: turns) }
        guard turns else { return }
        // On its way before anything heavier is asked for.
        CATransaction.flush()
        turn = Task { [weak self] in
            await OrientationLock.landscapeOnceFree()
            // The phone was not allowed to turn: fill what there is.
            guard let self, !self.turning, !self.settled else { return }
            self.move(to: self.view.bounds, turns: false)
        }
    }

    private func move(to target: CGRect, turns: Bool) {
        // Critically damped: nothing this size should bounce.
        UIView.animate(springDuration: 0.5, bounce: 0) {
            holder.frame = target
            holder.layer.cornerRadius = 0
        } completion: { [weak self] _ in
            if !turns { self?.settle() }
        }
        // From a card, the page dims as the picture leaves it. With no card to leave, the page goes first: the two are different
        // pictures, and each showed through the other.
        let lifts = holder.alpha == 1
        UIView.animate(withDuration: lifts ? 0.3 : 0.16, delay: 0, options: .curveEaseOut) { [self] in page?.alpha = 0 }
        UIView.animate(withDuration: 0.25, delay: lifts ? 0 : 0.1, options: .curveEaseOut) { [self] in holder.alpha = 1 }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        turn?.cancel()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        guard started, !settled else { return }
        turning = true
        if opening.reduceMotion {
            UIView.performWithoutAnimation {
                page?.alpha = 0
                holder.alpha = 1
                holder.frame = CGRect(origin: .zero, size: size)
                holder.layoutIfNeeded()
            }
        }
        coordinator.animate(alongsideTransition: { [self] _ in
            holder.frame = CGRect(origin: .zero, size: size)
            page?.center = CGPoint(x: size.width / 2, y: size.height / 2)
        }, completion: { [weak self] _ in self?.settle() })
    }

    /// The artwork comes nearer and goes back, so nothing on the screen stands still, until `OpeningPictures` takes over from it.
    /// Drawn by iOS itself, and on what is inside the holder, whose own frame follows the screen.
    private func comeNearer() {
        guard !opening.reduceMotion else { return }
        let nearer = CABasicAnimation(keyPath: "sublayerTransform.scale")
        nearer.fromValue = 1
        nearer.toValue = 1.15
        nearer.duration = 12
        nearer.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.2, 0.7, 0.8)
        nearer.autoreverses = true
        nearer.repeatCount = .infinity
        nearer.isRemovedOnCompletion = false
        holder.layer.add(nearer, forKey: "nearer")
    }

    private func settle() {
        guard !settled else { return }
        settled = true
        page?.removeFromSuperview()
        page = nil
        view.setNeedsLayout()
        opening.arrived()
        comeNearer()
        // Only now: it is a large picture to put on the screen, and nobody misses the detail while it moves.
        guard let large = opening.large else { return }
        Task { [weak self] in
            guard let image = await ImagePipeline.shared.image(large, maxPixel: 1600), let self else { return }
            largePicture.image = UIImage(cgImage: image)
            UIView.animate(withDuration: 0.3, delay: 0, options: .curveEaseOut) { self.largePicture.alpha = 1 }
        }
    }
}
#endif
