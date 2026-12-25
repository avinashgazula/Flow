import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins
import FlowKit
import VideoToolbox
import Network
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

#if canImport(UIKit)
typealias PlatformImage = UIImage
#else
typealias PlatformImage = NSImage
#endif

/// Debug builds launched by the UI tests (`-FlowUITest YES`). Every tap there waits for the app to fall idle first, so a push,
/// a sheet or a shimmer that is still moving makes each step wait out the animation; with this set the system animations
/// are off and loading placeholders hold still. Release builds never read it.
enum UITestMode {
    static let isActive: Bool = {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "FlowUITest")
        #else
        false
        #endif
    }()
}

/// Whether the connection is metered (cellular, a personal hotspot, Low Data Mode), for Resolution on Cellular.
enum NetworkConditions {
    private static let queue = DispatchQueue(label: "app.flow.network")
    private static let monitor = NWPathMonitor()
    private static let lock = NSLock()
    nonisolated(unsafe) private static var expensive = false
    nonisolated(unsafe) private static var constrained = false
    /// The monitor is started on its own queue, never the main thread: starting it asks the system about the network and
    /// can wait on it, and once on CI that wait never ended, which froze the app on the Play it was started from.
    private static let started: Void = {
        queue.async {
            monitor.pathUpdateHandler = { path in
                lock.withLock {
                    expensive = path.isExpensive || path.isConstrained
                    constrained = path.isConstrained
                }
                let offline = path.status != .satisfied, metered = path.isExpensive
                Task { @MainActor in Connection.shared.update(offline: offline, metered: metered) }
            }
            monitor.start(queue: queue)
        }
    }()

    /// Starts watching, at launch, so the answer is known by the first Play.
    static func watch() { _ = started }

    /// Not metered until the system says otherwise.
    static var isExpensive: Bool {
        watch()
        return lock.withLock { expensive }
    }

    /// Low Data Mode: nothing is fetched that wasn't asked for.
    static var isConstrained: Bool {
        watch()
        return lock.withLock { constrained }
    }
}

/// The same, for what is drawn from it.
@MainActor
@Observable
final class Connection {
    static let shared = Connection()
    private(set) var isOffline = false
    /// Mobile data or a personal hotspot.
    private(set) var isMetered = false

    #if DEBUG
    private var pretends = false
    #endif

    fileprivate func update(offline: Bool, metered: Bool) {
        #if DEBUG
        guard !pretends else { return }
        #endif
        set(offline: offline, metered: metered)
    }

    private func set(offline: Bool, metered: Bool) {
        if isOffline != offline { isOffline = offline }
        if isMetered != metered { isMetered = metered }
    }

    #if DEBUG
    /// A simulator is always on the Mac's own connection.
    func pretend(offline: Bool = false, metered: Bool = false) {
        pretends = true
        set(offline: offline, metered: metered)
    }
    #endif
}

enum Platform {
    static var isPhone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    static var isPad: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        false
        #endif
    }

    static var isTV: Bool {
        #if os(tvOS)
        true
        #else
        false
        #endif
    }

    static var isMac: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    static var supportsDownloads: Bool { !isTV }

    /// External players offered here (none on Apple TV, whose apps can't be handed a link this way).
    static var externalPlayers: [ExternalPlayer] {
        #if os(iOS)
        ExternalPlayer.available(on: .iOS)
        #elseif os(macOS)
        ExternalPlayer.available(on: .macOS)
        #else
        []
        #endif
    }

    /// AV1 needs a hardware decoder (iPhone 15 Pro, M3 Macs and later); elsewhere AVPlayer can't play it.
    static let decodesAV1: Bool = VTIsHardwareDecodeSupported(CMVideoCodecType(0x6176_3031)) // 'av01'

    /// What this device is called in messages: "iPhone", "iPad", "Mac" or "Apple TV".
    /// What diagnostics say it runs on.
    static var osName: String {
        #if os(tvOS)
        "tvOS"
        #elseif os(macOS)
        "macOS"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS"
        #endif
    }

    static var deviceKind: String {
        #if os(tvOS)
        "Apple TV"
        #elseif os(macOS)
        "Mac"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }

    static var deviceName: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        UIDevice.current.name
        #endif
    }

    /// Stable per-install identifier used by media servers to tell devices apart.
    static var deviceID: String {
        let key = "flow.deviceID"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    /// Poster width for shelves, scaled per platform.
    static var posterWidth: CGFloat {
        #if os(tvOS)
        250
        #elseif os(macOS)
        160
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? 160 : 106
        #endif
    }

    static var landscapeWidth: CGFloat {
        #if os(tvOS)
        480
        #elseif os(macOS)
        300
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? 300 : 236
        #endif
    }

    static var horizontalPadding: CGFloat {
        #if os(tvOS)
        80
        #elseif os(macOS)
        24
        #else
        // A tablet's content would hug the edge below a centred top bar at the phone's margin.
        UIDevice.current.userInterfaceIdiom == .pad ? 24 : 18
        #endif
    }

    static func copyToPasteboard(_ string: String) {
        #if os(iOS)
        UIPasteboard.general.string = string
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        #endif
    }

    static func pasteboardString() -> String? {
        #if os(iOS)
        UIPasteboard.general.string
        #elseif os(macOS)
        NSPasteboard.general.string(forType: .string)
        #else
        nil
        #endif
    }

    static func haptic() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }
}

enum QRCode {
    static func image(for string: String, scale: CGFloat = 10) -> Image? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) else { return nil }
        let context = CIContext()
        guard let cg = context.createCGImage(output, from: output.extent) else { return nil }
        return Image(decorative: cg, scale: 1)
    }
}

/// Default keys baked in at build time through Config/*.xcconfig → Info.plist.
enum BundleKeys {
    static func value(_ key: String) -> String? {
        ConfiguredKey.usable(Bundle.main.object(forInfoDictionaryKey: key) as? String)
    }

    static var tmdb: String? { value("FlowTMDBAPIKey") }
    static var traktClientID: String? { value("FlowTraktClientID") }
    static var traktClientSecret: String? { value("FlowTraktClientSecret") }
    static var simklClientID: String? { value("FlowSimklClientID") }
    static var tvdb: String? { value("FlowTVDBAPIKey") }
    /// The Marquee Accounts Worker's host, from `FLOW_ACCOUNT_SERVER_HOST` in Config/Secrets.xcconfig; nil when the build names none.
    static var accountServerHost: String? { value("FlowAccountServerHost") }
}

#if os(iOS)
/// Draws switches with a colour of their own: the theme's action colour, which the system's green would otherwise replace.
struct FlowSwitchStyle: ToggleStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.switch).tint(tint)
    }
}
#endif

extension View {
    /// Switches turn on in the theme's action colour (`Theme.Palette.spot`).
    @ViewBuilder
    func switchTint() -> some View {
        #if os(iOS)
        self.toggleStyle(FlowSwitchStyle(tint: Theme.Palette.spot))
        #else
        self
        #endif
    }
}

extension SubtitleColor {
    var color: Color {
        switch self {
        case .white: return .white
        case .yellow: return .yellow
        case .cyan: return .cyan
        case .green: return .green
        }
    }
}

extension View {
    /// Applies a modifier only on platforms where it exists.
    @ViewBuilder
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// A sheet's Cancel or Close button. tvOS leaves it out: the remote's Back button dismisses every
    /// sheet, and a text item in that spot draws white on the white glass of Flow's accent.
    @ViewBuilder
    func sheetDismissButton(_ title: String = "Cancel", action: @escaping () -> Void) -> some View {
        #if os(tvOS)
        self
        #else
        toolbar { ToolbarItem(placement: .cancellationAction) { Button(title, action: action) } }
        #endif
    }

    /// A sheet's Done. tvOS leaves it out for the same reasons as Cancel: Back closes the sheet.
    @ViewBuilder
    func sheetDoneButton(_ title: String = "Done", action: @escaping () -> Void) -> some View {
        #if os(tvOS)
        self
        #else
        toolbar { ToolbarItem(placement: .confirmationAction) { Button(title, action: action) } }
        #endif
    }

    /// A sheet's Save. On tvOS a toolbar item draws white on white and focus rarely reaches it, so the
    /// button sits under the form instead, where swiping down lands on it.
    @ViewBuilder
    func sheetSaveButton(_ title: String = "Save", disabled: Bool = false, action: @escaping () -> Void) -> some View {
        #if os(tvOS)
        safeAreaInset(edge: .bottom) {
            Button(title, action: action)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(disabled)
                .padding(.vertical, Theme.Space.m)
        }
        #else
        toolbar { ToolbarItem(placement: .confirmationAction) { Button(title, action: action).disabled(disabled) } }
        #endif
    }

    @ViewBuilder
    func largeNavigationTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.large)
        #else
        self
        #endif
    }

    /// A bar that stays clear over a page's artwork, then fills in with the page's title once
    /// the title on the page itself has scrolled away beneath it.
    func collapsingNavigationTitle(_ title: String, state: CollapsingTitle) -> some View { modifier(CollapsingTitleBar(title: title, state: state)) }

    @ViewBuilder
    fileprivate func collapsingTitleBar(_ title: String, collapsed: Bool) -> some View {
        #if os(iOS)
        self
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title)
                        .font(Theme.Typeface.rowTitle)
                        .lineLimit(1)
                        .opacity(collapsed ? 1 : 0)
                        .offset(y: collapsed ? 0 : 6)
                        .accessibilityHidden(!collapsed)
                }
            }
            .collapsingBarBackground(collapsed)
        #else
        self
        #endif
    }

    #if os(iOS)
    /// On iOS 26 and later the bar has no background of its own; the system's scroll edge effect
    /// blurs whatever runs under it, and pages that start under the bar show it even before
    /// scrolling. Hold it back until the title collapses. It is the hard edge, not the soft one:
    /// a title page's synopsis scrolled up under the soft edge still read through the collapsed
    /// title, two lines of text on top of each other.
    @ViewBuilder
    private func collapsingBarBackground(_ collapsed: Bool) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.toolbarBackground(.hidden, for: .navigationBar)
                .scrollEdgeEffectStyle(.hard, for: .top)
                .scrollEdgeEffectHidden(!collapsed, for: .top)
        } else {
            self.toolbarBackground(collapsed ? .visible : .hidden, for: .navigationBar)
        }
        #else
        self.toolbarBackground(collapsed ? .visible : .hidden, for: .navigationBar)
        #endif
    }
    #endif

    /// A settings page's bar on iOS 26: the hard scroll edge, as a title page's collapsed bar has, so a footer scrolled up
    /// under the page's name doesn't read through it (the soft edge left two lines of text on top of each other).
    @ViewBuilder
    func settingsBarEdge() -> some View {
        #if os(iOS) && compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectStyle(.hard, for: .top).modifier(BarFollowsScheme())
        } else {
            self.modifier(BarFollowsScheme())
        }
        #elseif os(iOS)
        self.modifier(BarFollowsScheme())
        #else
        self
        #endif
    }

    /// Hides the navigation bar background so content can run under it (iOS only).
    @ViewBuilder
    func transparentNavigationBar() -> some View {
        #if os(iOS)
        self.toolbarBackground(.hidden, for: .navigationBar)
        #else
        self
        #endif
    }
}

// MARK: - iOS 27

// Xcode 27 ships Swift 6.4. Everything here is behind `#if compiler(>=6.4)` and `#available(... 27 ...)`, so Xcode 16.4
// and 26.3 never see it and older systems get exactly what they had.
extension View {
    /// iOS 27: the navigation bar slides away while a long page scrolls down, and returns on the way back.
    @ViewBuilder
    func flowMinimizingToolbar() -> some View {
        #if os(iOS) && compiler(>=6.4)
        if #available(iOS 27.0, *) {
            self.toolbarMinimizationBehavior(.onScrollDown, for: .navigationBar)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// iOS 27: swipe an item in a ScrollView for its quick actions (Mark Watched, Remove). Nothing earlier.
    @ViewBuilder
    func flowSwipeActions<Actions: View>(@ViewBuilder _ actions: () -> Actions) -> some View {
        #if os(iOS) && compiler(>=6.4)
        if #available(iOS 27.0, *) {
            self.swipeActions(edge: .trailing, allowsFullSwipe: false) { actions() }
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// iOS 27: the container that lets the swipe actions above work on views outside a List.
    @ViewBuilder
    func flowSwipeActionsContainer() -> some View {
        #if os(iOS) && compiler(>=6.4)
        if #available(iOS 27.0, *) {
            self.swipeActionsContainer()
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// iOS 27, iPad and Mac: the blue and red go quiet in a window that isn't the active one.
    @ViewBuilder
    func flowDimsWhenInactive() -> some View {
        #if (os(iOS) || os(macOS)) && compiler(>=6.4)
        if #available(iOS 27.0, macOS 27.0, *) {
            self.modifier(InactiveWindowDimming())
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if (os(iOS) || os(macOS)) && compiler(>=6.4)
@available(iOS 27.0, macOS 27.0, *)
private struct InactiveWindowDimming: ViewModifier {
    @Environment(\.appearsActive) private var appearsActive

    func body(content: Content) -> some View {
        content.saturation(appearsActive ? 1 : 0.3).opacity(appearsActive ? 1 : 0.7)
    }
}
#endif

/// Whether this system asks "Remove?" with an item-bound confirmation dialog (iOS 27); earlier systems remove straight away.
enum ItemDialogs {
    static var available: Bool {
        #if os(iOS) && compiler(>=6.4)
        if #available(iOS 27.0, *) { return true }
        #endif
        return false
    }
}

extension View {
    /// iOS 27: a confirmation dialog bound to the item it is about; nothing earlier (callers check `ItemDialogs.available`).
    @ViewBuilder
    func flowConfirmationDialog<Item: Identifiable, Actions: View>(_ title: String, item: Binding<Item?>,
                                                                   @ViewBuilder actions: @escaping (Item) -> Actions) -> some View {
        #if os(iOS) && compiler(>=6.4)
        if #available(iOS 27.0, *) {
            self.confirmationDialog(Text(title), item: item) { entry in actions(entry) }
        } else {
            self
        }
        #else
        self
        #endif
    }
}

/// The toolbar's one always-visible action: Settings, pinned to the trailing edge on iOS 27, a primary action before.
struct SettingsToolbarItem: ToolbarContent {
    let action: () -> Void

    var body: some ToolbarContent {
        // The primary action on every version: iOS 27's pinned trailing place drew nothing on Home, which left no way into
        // Settings there.
        ToolbarItem(placement: .primaryAction) { button }
    }

    private var button: some View {
        // Ink on the toolbar: blue is for the next action, not for chrome.
        Button(action: action) { Image(systemName: "gearshape") }
            .accessibilityLabel("Settings")
            .tint(Theme.Palette.text)
    }
}

// MARK: - Forms on the film ground

extension View {
    /// The film ground behind a Form or List: the system's grey is hidden and the warm base shows through.
    @ViewBuilder
    func filmGround() -> some View {
        #if os(tvOS)
        // tvOS has no content background to hide: its forms already sit on the screen's own ground.
        background(PageGround())
        #else
        scrollContentBackground(.hidden)
            .background(PageGround())
        #endif
    }

    /// The space between a settings page's groups. Apple TV has no such setting, only Title Case section titles like iOS (the
    /// system capitalises them) and rows as tall as they need.
    @ViewBuilder
    fileprivate func tvListRhythm() -> some View {
        #if os(tvOS)
        textCase(nil).environment(\.defaultMinListRowHeight, 0)
        #elseif os(iOS)
        // The system leaves 35 points between groups, which was room for the explanations most of them no longer have.
        listSectionSpacing(.custom(20))
        #else
        self
        #endif
    }

    /// Rows on the quiet surface in rounded groups with faint hairlines between them. Apple TV keeps the system's own row
    /// and focus look, which a custom row background would replace.
    @ViewBuilder
    fileprivate func filmRows() -> some View {
        #if os(tvOS)
        // Close enough that a page shows most of its settings at once, with a little air between the focus platters. The
        // section headers uppercase themselves inside the list, so the case reset has to be set on the sections, not
        // outside the Form.
        listRowInsets(EdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 20))
            .textCase(nil)
        #else
        listRowBackground(Theme.Palette.tint1)
            .listRowSeparatorTint(Theme.Palette.separator)
        #endif
    }
}

/// Whether a page's title has moved up into the bar. An object of its own, read by the bar alone: as state of the page, the
/// moment the title left the screen built the whole page again, and the scroll that caused it stuttered there.
@MainActor @Observable
final class CollapsingTitle {
    var collapsed = false
}

private struct CollapsingTitleBar: ViewModifier {
    let title: String
    let state: CollapsingTitle

    func body(content: Content) -> some View { content.collapsingTitleBar(title, collapsed: state.collapsed) }
}

/// A settings footer. On Apple TV the system's footer is small and dim for a screen read from a sofa, so it is set
/// larger, in secondary paper; elsewhere it is the system's own footer. Every Section footer in
/// the settings pages goes through this, so the ten-foot sizing lives in one place.
struct FilmFooter<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        // Muted mono, sentence case: the small print under a group.
        content
            .font(Theme.Typeface.caption)
            .foregroundStyle(Theme.Palette.muted)
            .textCase(nil)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A settings section header: the group's name in bold system type, title case, ink, as a shelf's title but a step
/// smaller so it sits with its rows. The Form's own header would uppercase and recolour a plain string, so the casing and
/// styling live here. Every settings Section header goes through this (or `Section(film:)`).
struct FilmSectionHeader: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        // Inside a stack the header stays a custom view; a bare Text goes to the system's header label, which
        // capitalises it whatever textCase says.
        // A Spacer beside the words keeps this a stack of two: a stack holding only a Text is handed to the system's header
        // label, which capitalises it on Apple TV.
        HStack(spacing: 0) {
            Text(title)
                .font(Theme.Typeface.rowTitle)
                .foregroundStyle(Theme.Palette.fg)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(.top, Platform.isTV || Platform.isMac ? Theme.Space.s : Theme.Space.xxs)
        .padding(.bottom, Platform.isTV ? 0 : Theme.Space.xxs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textCase(nil)
    }
}

extension Section where Parent == FilmSectionHeader, Content: View, Footer == EmptyView {
    /// A titled section whose header is a `FilmSectionHeader`, in place of the string initialiser.
    init(film title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { FilmSectionHeader(title) })
    }
}

extension View {
    /// Sheets with a lot in them (sources, settings) open as a small centred form on iPad, which cramps their lists.
    /// From iOS 18 they take the full page size; iPhone, Mac and earlier systems keep the system's sheet.
    @ViewBuilder
    func largeSheetOnPad() -> some View {
        #if os(iOS) && compiler(>=6.0)
        if #available(iOS 18.0, *) {
            if Platform.isPad { presentationSizing(.page) } else { self }
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// A pushed page's title. Apple TV draws the system's title dim and centred, so it reads as disabled: there the
    /// navigation bar is hidden and the page sets its own large title in paper, lined up with its content (`inset`
    /// is the content's leading padding). Everywhere else this is the ordinary navigation title.
    @ViewBuilder
    func flowPageTitle(_ title: String, inset: CGFloat = Theme.Space.s) -> some View {
        #if os(tvOS)
        toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                // The page scrolls under the title as focus moves down, so the title sits on paper with a soft fade edge.
                PageTitle(title)
                    .padding(.horizontal, inset)
                    .padding(.top, Theme.Space.s)
                    .padding(.bottom, TitleGround.fade)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(alignment: .top) { TitleGround() }
            }
        #else
        navigationTitle(title)
        #endif
    }
}

#if os(tvOS)
/// The stretch of the page's ground behind its title: laid out for the whole screen and moved to where the title is, so that leather or
/// marble runs on from the page around it.
private struct TitleGround: View {
    /// Under the letters, not across them: what scrolls away was still half there beside the foot of the title.
    static let fade = Theme.Space.m

    var body: some View {
        GeometryReader { proxy in
            let place = proxy.frame(in: .global)
            let screen = UIScreen.main.bounds.size
            PageGround()
                .frame(width: screen.width, height: screen.height)
                .offset(x: -place.minX, y: -place.minY)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .clipped()
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                    }
                }
        }
        .ignoresSafeArea(edges: [.top, .horizontal])
    }
}

/// A toggle as a row with its value on the right. The system draws a toggle in the app's tint on Apple TV, so unfocused
/// rows read blue; this draws the label in ink and the value in muted, and flips both to on-blue when the row is focused,
/// so blue stays for the focus and nothing else.
struct FilmToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: { FilmToggleRow(configuration: configuration) }
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

private struct FilmToggleRow: View {
    let configuration: ToggleStyleConfiguration

    var body: some View {
        // Primary and secondary ink, which the list flips for the focused row as it does for Settings' own rows. Inside a
        // list row the label never saw itself focused, so colours chosen by focus stayed light on the light focused row
        // and every focused switch in Settings read as a blank bar.
        HStack {
            configuration.label.foregroundStyle(.primary)
            Spacer(minLength: Theme.Space.m)
            Text(configuration.isOn ? "On" : "Off")
                .font(Theme.Typeface.control)
                .foregroundStyle(.secondary)
        }
    }
}
#else
/// A round switch in the theme's colours: a capsule track (the action colour when on, the quiet tint when off) and a round
/// knob. The system's switch takes only a tint, so settings rows draw their own; the whole row is the button, as with
/// the system's.
struct FilmToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        FilmSwitchRow(configuration: configuration)
    }
}

private struct FilmSwitchRow: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let on = configuration.isOn
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: Theme.Space.m) {
                configuration.label
                    .frame(maxWidth: .infinity, alignment: .leading)
                ZStack(alignment: on ? .trailing : .leading) {
                    Capsule().fill(on ? Theme.Palette.blue : Theme.Palette.tint3)
                    Circle()
                        .fill(on ? Theme.Palette.onBlue : Color.white)
                        .frame(width: 24, height: 24)
                        .padding(3)
                }
                .frame(width: 50, height: 30)
                .animation(Theme.Motion.state, value: on)
                .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(on ? "On" : "Off")
    }
}
#endif

extension ButtonRole {
    /// A settings row that deletes something. Red on most screens; on Apple TV the system draws a focused red row as pale
    /// pink on white, which can't be read, so the row is plain there and the question it asks carries the red.
    static var destructiveRow: ButtonRole? {
        #if os(tvOS)
        nil
        #else
        .destructive
        #endif
    }
}

/// A Picker whose chosen value is quiet secondary text. A menu picker draws its value in the tint, which would make
/// every setting look like the next action; the accent is kept for toggles that are on.
struct FilmPicker<SelectionValue: Hashable, Content: View>: View {
    let title: LocalizedStringKey
    @Binding var selection: SelectionValue
    let content: Content

    init(_ title: LocalizedStringKey, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.title = title
        self._selection = selection
        self.content = content()
    }

    var body: some View {
        #if os(tvOS)
        // A tvOS form draws a menu picker as its value alone: "Up to 4K", with nothing to say what it sets.
        HStack(spacing: Theme.Space.m) {
            Text(title)
            Spacer(minLength: Theme.Space.m)
            Picker(title, selection: $selection) { content }
                .pickerStyle(.menu)
                .labelsHidden()
                // The system's own value stays white when its platter turns white under the remote.
                .buttonStyle(GlassButtonStyle(compact: true))
                .fixedSize()
        }
        // The value's own button is taller than a line of text, so the row adds almost nothing round it.
        .listRowInsets(EdgeInsets(top: 2, leading: 20, bottom: 2, trailing: 20))
        #else
        #if os(iOS) && compiler(>=6.0)
        if #available(iOS 18.0, *) {
            row
        } else {
            Picker(title, selection: $selection) { content }.tint(Theme.Palette.muted)
        }
        #else
        Picker(title, selection: $selection) { content }
            .tint(Theme.Palette.muted)
        #endif
        #endif
    }

    #if os(iOS) && compiler(>=6.0)
    /// iOS draws a menu picker's value in its own typeface at its own size, larger than the row it is in, and takes no font
    /// for it. So the row is drawn here, value and all, and only the menu is the system's.
    @available(iOS 18.0, *)
    private var row: some View {
        Menu {
            Picker(title, selection: $selection) { content }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: Theme.Space.xs) {
                Text(title).foregroundStyle(Theme.Palette.fg)
                Spacer(minLength: Theme.Space.m)
                HStack(spacing: Theme.Space.xxs) {
                    chosen.lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.caption).accessibilityHidden(true)
                }
                .foregroundStyle(Theme.Palette.muted)
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// The choice that is ticked, as the list of them names it.
    @available(iOS 18.0, *)
    private var chosen: some View {
        ForEach(subviews: content) { choice in
            if choice.containerValues.tag(for: SelectionValue.self) == selection { choice }
        }
    }
    #endif
}

/// A Form on paper with ruled rows and mono labels. A row background belongs to the rows and can't be set from
/// outside the form, so every settings page builds its form with this instead of the system Form.
struct FilmForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        #if os(tvOS)
        // Apple TV's Form puts each row on a card and its headers in capitals, so half the settings pages looked unlike the
        // other half, which are lists. They are all lists there.
        FilmList { content }
        #else
        Form { content.filmRows() }
            .tvListRhythm()
            .settingsBarEdge()
            #if os(macOS)
            // Grouped panels like System Settings, rather than the Mac's default two-column form.
            .formStyle(.grouped)
            #endif
            .filmGround()
            .font(Theme.Typeface.body)
            .toggleStyle(FilmToggleStyle())
        #endif
    }
}

/// The same for a List: the settings pages that list things (servers, shelves, sources).
struct FilmList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        List { content.filmRows() }
            .tvListRhythm()
            .settingsBarEdge()
            .filmGround()
            .font(Theme.Typeface.body)
            .toggleStyle(FilmToggleStyle())
    }
}

#if os(iOS)
/// UIKit controls SwiftUI can't restyle: segmented controls sit on the quiet surface with the selected segment solid
/// ink, as `SegmentedTabs` draws them.
enum FilmAppearance {
    static func install() {
        let control = UISegmentedControl.appearance()
        control.backgroundColor = Theme.Tones.tint2.ui
        control.selectedSegmentTintColor = Theme.Tones.spot.ui
        let label = UIFont(name: Theme.Typeface.cut(13, .semibold), size: 13) ?? .systemFont(ofSize: 13, weight: .semibold)
        control.setTitleTextAttributes([.foregroundColor: Theme.Tones.fg.ui, .font: label], for: .normal)
        control.setTitleTextAttributes([.foregroundColor: Theme.Tones.onSpot.ui, .font: label], for: .selected)
        let bar = UINavigationBar.appearance()
        if let title = UIFont(name: Theme.Typeface.cut(17, .semibold), size: 17) { bar.titleTextAttributes = [.font: title] }
        if let large = UIFont(name: Theme.Typeface.cut(34, .bold), size: 34) {
            bar.largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: large, maximumPointSize: 44)]
        }
    }
}
#endif

extension View {
    /// On Apple TV, focus coming from above or below lands in here even when nothing in it lies straight ahead.
    @ViewBuilder
    func tvFocusSection() -> some View {
        #if os(tvOS)
        focusSection()
        #else
        self
        #endif
    }

    /// Apple TV moves focus only between things that take it, so a page that only shows text has nowhere for focus to be:
    /// the remote can't scroll it, and Back goes straight to tvOS, which leaves the app. This lets a block of text take
    /// focus, lit faintly, so a page of reading scrolls a block at a time and Back returns to the page before. Elsewhere it
    /// does nothing.
    @ViewBuilder
    func focusableOnTV() -> some View {
        #if os(tvOS)
        modifier(FocusableReading())
        #else
        self
        #endif
    }
}

#if os(tvOS)
private struct FocusableReading: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .padding(.vertical, Theme.Space.xs)
            .padding(.horizontal, Theme.Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(focused ? Theme.Palette.tint2 : Color.clear, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .focusable()
            .focused($focused)
            .animation(Theme.Motion.hover, value: focused)
    }
}

/// A settings row that opens a menu (move a category, add a rule), drawn like the rows around it. Left to the system it is a
/// grey capsule among plain rows, and on tvOS 27 its words stay white when the remote turns the capsule white.
private struct TVMenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { TVMenuRowBody(configuration: configuration) }
}

private struct TVMenuRowBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The platter reaches past the words on both sides, as the system's does on a plain row.
        let reach: CGFloat = 20
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.icon + Theme.Space.xs, style: .continuous)
        configuration.label
            .foregroundStyle(focused ? Theme.Palette.onHighlight : Theme.Palette.fg)
            .padding(.horizontal, reach)
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
            .background(focused ? (configuration.isPressed ? Theme.Palette.highlightPressed : Theme.Palette.highlight) : .clear, in: shape)
            .contentShape(shape)
            .padding(.horizontal, -reach)
            .animation(reduceMotion ? .easeOut(duration: 0.12) : Theme.Motion.snappySpring, value: focused)
    }
}

extension View {
    /// Draws a `Menu` in a settings list like the rows around it.
    func tvMenuRow() -> some View {
        buttonStyle(TVMenuRowStyle()).listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
    }
}

/// The words of a `tvMenuRow`: its name, and quieter on the right what it is set to. Quieter by opacity, so both
/// take the colour the row gives them.
struct TVMenuRowLabel: View {
    let title: String
    var value: String?

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Text(title)
            Spacer(minLength: 0)
            if let value { Text(value).opacity(0.6) }
        }
    }
}

/// Asks for the remote until it has come to stay. A request reads as granted the moment it is made, and is dropped a moment
/// later when the page behind the player can't take it yet, so one good answer isn't enough: it has to hold.
@MainActor
func returnFocus(landed: () -> Bool, ask: () -> Void) async {
    var held = 0
    for _ in 0..<50 {
        if landed() {
            held += 1
            if held >= 3 { return }
        } else {
            held = 0
            ask()
        }
        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
    }
}

/// The page behind the player is disabled, so the remote leaves it, and when the player closes tvOS puts it on the tab bar,
/// where one more Back leaves the app. The control it was last on takes it back instead.
private struct ReturnsFocusAfterPlaying: ViewModifier {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .onChange(of: focused) { _, now in if now { model.playedControl = id } }
            // A page that has gone has no say over a film played from somewhere else.
            .onDisappear { if model.playedControl == id { model.playedControl = nil } }
            .task(id: model.returnedToControl == id) {
                guard model.returnedToControl == id else { return }
                await returnFocus { focused } ask: { focused = true }
                if model.returnedToControl == id { model.returnedToControl = nil }
            }
    }
}
#endif

extension View {
    /// On Apple TV, for a control that plays something: the remote is back on it once the player closes.
    @ViewBuilder
    func returnsFocusAfterPlaying() -> some View {
        #if os(tvOS)
        modifier(ReturnsFocusAfterPlaying())
        #else
        self
        #endif
    }

    /// Where the remote starts on a screen that has just opened. A full-screen cover on Apple TV can drop a request made while
    /// it is still arriving, and then nothing is focused and the remote does nothing until something redraws. So it is asked
    /// for again until it lands, or the viewer has moved somewhere themselves.
    func openingFocus<Value: Hashable>(_ focus: FocusState<Value?>.Binding, _ value: Value) -> some View {
        defaultFocus(focus, value)
            .task {
                var settled = 0
                for _ in 0..<20 {
                    if focus.wrappedValue == value {
                        settled += 1
                        if settled >= 2 { return }
                    } else if focus.wrappedValue == nil {
                        focus.wrappedValue = value
                    } else {
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                    if Task.isCancelled { return }
                }
            }
    }
}

extension View {
    /// Light, dark or the system's, for the whole window. On iPhone and iPad it is set on the window itself:
    /// `preferredColorScheme` doesn't reach a sheet that is already up, so choosing Light in Settings left its title white on
    /// white, and going back to System left it light until it was closed.
    @ViewBuilder
    func appearance(_ choice: AppearanceChoice) -> some View {
        #if os(iOS)
        background(WindowAppearance(style: choice.colorScheme.map { UIUserInterfaceStyle($0) } ?? .unspecified).accessibilityHidden(true))
        #else
        preferredColorScheme(choice.colorScheme)
        #endif
    }
}

#if os(iOS)
/// The bar over a settings page holds on to the colours it was first drawn in, so choosing Light there lost the page's name.
private struct BarFollowsScheme: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.toolbarColorScheme(scheme, for: .navigationBar)
    }
}

private struct WindowAppearance: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ view: Probe, context: Context) {
        view.style = style
    }

    /// The window isn't known until the view is in it.
    final class Probe: UIView {
        var style = UIUserInterfaceStyle.unspecified { didSet { apply() } }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        private func apply() {
            guard let window, window.overrideUserInterfaceStyle != style else { return }
            window.overrideUserInterfaceStyle = style
        }
    }
}
#endif
