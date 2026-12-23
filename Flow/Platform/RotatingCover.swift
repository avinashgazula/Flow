#if os(iOS)
import SwiftUI

extension View {
    /// A full-screen cover that may turn to landscape. SwiftUI's own `fullScreenCover` only allows
    /// portrait on iPhone, so a player inside it can't rotate (iOS refuses the request); this one is
    /// presented by UIKit with a controller that allows every orientation but upside down.
    /// The content closes it with the `close` it's handed.
    /// `startsInLandscape` turns an iPhone to landscape as the cover appears (Settings → Playback → Auto Rotate).
    func rotatingCover<Item: Identifiable, Cover: View>(item: Binding<Item?>, startsInLandscape: Bool = false,
                                                        @ViewBuilder content: @escaping (Item, _ close: @escaping () -> Void) -> Cover) -> some View {
        background(RotatingCoverPresenter(item: item, startsInLandscape: startsInLandscape, content: content))
    }
}

private final class RotatingHostingController: UIHostingController<AnyView> {
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    func close() {
        guard presentingViewController != nil, !isBeingDismissed else { return }
        dismiss(animated: true) { OrientationLock.restore() }
    }
}

private struct RotatingCoverPresenter<Item: Identifiable, Cover: View>: UIViewControllerRepresentable {
    @Binding var item: Item?
    let startsInLandscape: Bool
    let content: (Item, @escaping () -> Void) -> Cover
    @Environment(AppModel.self) private var model

    final class Coordinator {
        fileprivate var presented: RotatingHostingController?
        var presentedID: AnyHashable?

        @MainActor func dismiss() {
            guard let cover = presented else { return }
            presented = nil
            presentedID = nil
            cover.close()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ host: UIViewController, context: Context) {
        let coordinator = context.coordinator
        if let item {
            guard coordinator.presentedID != AnyHashable(item.id) else { return }
            coordinator.presented?.dismiss(animated: false)
            let binding = $item
            // The cover closes itself as well as asking for it. The page underneath may not be updated while it is covered, or
            // may have been rebuilt (an iPhone Pro Max turned sideways lays the tabs out again), and a close that waited for
            // that page left the viewer in the player with no way out.
            let cover = RotatingHostingController(rootView: AnyView(EmptyView()))
            let close = { [weak cover] in
                binding.wrappedValue = nil
                if coordinator.presented === cover { coordinator.dismiss() } else { cover?.close() }
            }
            cover.rootView = AnyView(content(item, close).environment(model))
            cover.modalPresentationStyle = .fullScreen
            cover.view.backgroundColor = .black
            coordinator.presented = cover
            coordinator.presentedID = AnyHashable(item.id)
            let landscape = startsInLandscape
            // The representable's own controller may not be in a window yet on the first pass.
            DispatchQueue.main.async {
                guard coordinator.presented === cover else { return }
                (host.view.window?.rootViewController?.topmostPresented ?? host).present(cover, animated: true) {
                    // Asked once the cover is on screen and deciding orientations; asked any earlier, iOS keeps portrait.
                    guard landscape else { return }
                    cover.setNeedsUpdateOfSupportedInterfaceOrientations()
                    OrientationLock.landscape()
                }
            }
        } else {
            coordinator.dismiss()
        }
    }
}

private extension UIViewController {
    var topmostPresented: UIViewController {
        presentedViewController?.topmostPresented ?? self
    }
}
#endif
