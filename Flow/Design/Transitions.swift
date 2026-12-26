import SwiftUI

private struct ZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    /// Shared by cards and detail pages in one navigation stack for the zoom transition.
    var zoomNamespace: Namespace.ID? {
        get { self[ZoomNamespaceKey.self] }
        set { self[ZoomNamespaceKey.self] = newValue }
    }
}

/// Owns a namespace for a NavigationStack and publishes it to cards inside it.
struct ZoomNamespaceProvider<Content: View>: View {
    @Namespace private var namespace
    @ViewBuilder var content: Content

    var body: some View {
        content.environment(\.zoomNamespace, namespace)
    }
}

private struct ZoomSourceModifier: ViewModifier {
    let id: String?
    @Environment(\.zoomNamespace) private var namespace

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *), let namespace, let id {
            content.matchedTransitionSource(id: id, in: namespace) { source in
                source.clipShape(RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous))
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct ZoomDestinationModifier: ViewModifier {
    let id: String?
    @Environment(\.zoomNamespace) private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *), !reduceMotion, let namespace, let id {
            content.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension View {
    func zoomSource(_ id: String?) -> some View { modifier(ZoomSourceModifier(id: id)) }
    func zoomDestination(_ id: String?) -> some View { modifier(ZoomDestinationModifier(id: id)) }
}

/// Single-pass opacity pulse for loading placeholders (avoids duplicate view evaluation and offscreen masks).
struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion || UITestMode.isActive {
            content.opacity(0.85)
        } else {
            content.modifier(Pulse())
        }
    }

    private struct Pulse: ViewModifier {
        @State private var pulsing = false

        func body(content: Content) -> some View {
            content
                // The brightness and nothing else. An animation around the whole view took in where the placeholders stood as
                // the page was first laid out, and they slid up and down over their headings for as long as they were there.
                .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { $0.opacity(pulsing ? 1 : 0.55) }
                .onAppear { pulsing = true }
        }
    }
}

extension View {
    func shimmering() -> some View { modifier(Shimmer()) }
}
