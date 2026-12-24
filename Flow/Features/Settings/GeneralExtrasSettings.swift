import SwiftUI
import FlowKit
#if canImport(UIKit)
import UIKit
#endif

// Self-contained sections of Settings → General: app icon, navigation and notifications.

#if os(iOS) || os(tvOS)
/// Switches between the bundled app icons. Icons can't be loaded as images, so the tiles use
/// the previews in the asset catalog (regenerate both with scripts/render-icons.py).
@MainActor
enum AppIconSwitcher {
    /// The icon's name in the asset catalog; nil is the primary icon. `AppIcon-Light` keeps the name it had before the icons were
    /// named after their materials, because an installed app remembers its icon by it.
    static func name(_ choice: AppIconChoice) -> String? {
        #if os(tvOS)
        // Layered pictures, so they can't share the phone's names in the one catalog.
        return choice == .dark ? nil : "App Icon \(choice.title)"
        #else
        switch choice {
        case .dark: return nil
        case .light: return "AppIcon-Light"
        case .blackMarble, .whiteMarble, .sherbet, .lavender, .pistachio, .peach: return "AppIcon-" + choice.title.filter { $0 != " " }
        }
        #endif
    }

    static func preview(_ choice: AppIconChoice) -> String {
        switch choice {
        case .dark: return "IconPreviewBlackLeather"
        case .light: return "IconPreviewWhiteLeather"
        case .blackMarble, .whiteMarble, .sherbet, .lavender, .pistachio, .peach: return "IconPreview" + choice.title.filter { $0 != " " }
        }
    }

    /// Applies `choice`; false when the system refused.
    static func apply(_ choice: AppIconChoice) async -> Bool {
        let app = UIApplication.shared
        guard app.supportsAlternateIcons else { return false }
        do {
            try await app.setAlternateIconName(name(choice))
            return true
        } catch {
            return false
        }
    }

    /// Brings the icon in line with the setting, e.g. after it arrived from iCloud.
    static func sync(_ choice: AppIconChoice) async {
        if UIApplication.shared.alternateIconName != name(choice) { _ = await apply(choice) }
    }
}

struct AppIconSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section(film: "App Icon") {
            // Four across, or fewer where the names wouldn't fit under them.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Platform.isTV ? 200 : 110), spacing: Platform.isTV ? Theme.Space.xl : Theme.Space.m)], spacing: Theme.Space.l) {
                ForEach(AppIconChoice.allCases) { tile($0) }
            }
            .padding(.vertical, Platform.isTV ? Theme.Space.l : Theme.Space.xs)
            #if os(tvOS)
            // The form would draw its own row, lit as one, behind them all.
            .listRowBackground(Color.clear)
            .focusSection()
            #endif
        }
    }

    private func tile(_ choice: AppIconChoice) -> some View {
        let selected = model.settings.general.appIcon == choice
        return Button { select(choice) } label: {
            VStack(spacing: Theme.Space.xs) {
                Image(AppIconSwitcher.preview(choice))
                    .resizable()
                    .aspectRatio(Platform.isTV ? 5 / 3 : 1, contentMode: .fit)
                    .frame(width: Platform.isTV ? 200 : 72)
                    // The white icons are nearly the page's own colour; the faint edge keeps its shape.
                    .artworkShape(radius: 16)
                    .overlay(alignment: .bottomTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Theme.Palette.onSpot, Theme.Palette.spot)
                                .font(.system(size: 22))
                                .background(Circle().fill(Theme.Palette.tint1).padding(-2))
                                .offset(x: 7, y: 7)
                        }
                    }
                    .modifier(FocusLift(radius: 16, gap: Theme.Rule.focus + 4))
                Text(choice.title).font(Theme.Typeface.caption)
            }
        }
        #if os(tvOS)
        .buttonStyle(IconTileStyle())
        #else
        .buttonStyle(.plain)
        #endif
        .accessibilityLabel("\(choice.title) icon")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func select(_ choice: AppIconChoice) {
        let previous = model.settings.general.appIcon
        guard choice != previous else { return }
        model.settings.general.appIcon = choice
        Task { @MainActor in
            if await !AppIconSwitcher.apply(choice) { model.settings.general.appIcon = previous }
        }
    }
}

#if os(tvOS)
/// Nothing of its own: the icon itself lifts and takes the ring.
private struct IconTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.8 : 1)
    }
}
#endif
#endif

/// The colour theme, as rows that each show their own four colours: a menu can't draw swatches. The change applies at
/// once because every colour token reads the choice (`ThemeState`). Appearance still chooses between a theme's light and
/// dark sides.
struct ThemeSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            ForEach(ThemeChoice.allCases) { row($0) }
        } header: {
            FilmSectionHeader("Theme")
        }
    }

    private func row(_ choice: ThemeChoice) -> some View {
        let selected = model.settings.general.themeChoice == choice
        return Button { model.settings.general.themeChoice = choice } label: { ThemeRow(choice: choice, selected: selected) }
        #if !os(tvOS)
        .buttonStyle(.plain)
        #endif
        .id("theme-\(choice.rawValue)")
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// One theme: its paper, ink, mark and action colours in a ruled strip, then its name. Apple TV draws a button's label in
/// the app's tint, so the row sets ink itself and flips to on-spot when focused, as `TypefaceRow` does.
private struct ThemeRow: View {
    let choice: ThemeChoice
    let selected: Bool
    @Environment(\.isFocused) private var focused
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tokens = ThemePalette.tokens(choice, dark: colorScheme == .dark)
        HStack(spacing: Theme.Space.m) {
            HStack(spacing: 0) {
                // By position: Matinee's ink and action are one colour, so the values aren't unique.
                ForEach(Array([tokens.bg, tokens.fg, tokens.mark, tokens.spot].enumerated()), id: \.offset) { _, hex in
                    Color(hex: hex).frame(width: 14 * Theme.scale)
                }
            }
            .frame(height: 24 * Theme.scale)
            // The paper swatch is nearly the page's own colour; the faint edge keeps the strip's shape.
            .artworkShape(radius: Theme.Radius.icon)
            .accessibilityHidden(true)
            Text(choice.title)
                .font(Theme.Typeface.interface(.regular, 15, .subheadline))
                #if os(tvOS)
                .foregroundStyle(.primary)
                #endif
            Spacer()
            if selected {
                Image(systemName: "checkmark").foregroundStyle(Platform.isTV ? Color.primary : Theme.Palette.spot)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Where the app opens and how its tabs are arranged.
struct NavigationSettingsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Section {
            FilmPicker("Opening Tab", selection: $model.settings.general.startTab) {
                ForEach(model.settings.general.orderedTabs) { Text($0.title).tag($0) }
            }
            NavigationLink("Tab Order") { TabOrderView() }
        } header: {
            FilmSectionHeader("Navigation")
        }
    }
}

/// Drag to reorder (always in edit mode on iPhone and iPad); Apple TV and the Mac also get Move Up / Move Down.
struct TabOrderView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let tabs = model.settings.general.orderedTabs
        FilmList {
            Section {
                ForEach(tabs) { tab in
                    row(tab, in: tabs)
                }
                .onMove { from, to in
                    var moved = tabs
                    moved.move(fromOffsets: from, toOffset: to)
                    model.settings.general.tabOrder = moved
                }
            }
            Section {
                Button("Reset to Default") { model.settings.general.tabOrder = AppTab.allCases }
                    .disabled(tabs == AppTab.allCases)
            }
        }
        .flowPageTitle("Tab Order")
        #if os(iOS)
        .environment(\.editMode, .constant(.active))
        #endif
    }

    @ViewBuilder
    private func row(_ tab: AppTab, in tabs: [AppTab]) -> some View {
        #if os(iOS)
        Text(tab.title)
        #elseif os(tvOS)
        Menu {
            if tabs.first != tab { Button("Move Up", systemImage: "arrow.up") { move(tab, by: -1, in: tabs) } }
            if tabs.last != tab { Button("Move Down", systemImage: "arrow.down") { move(tab, by: 1, in: tabs) } }
        } label: {
            TVMenuRowLabel(title: tab.title)
        }
        .tvMenuRow()
        #else
        Button { } label: { Text(tab.title) }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Move Up", systemImage: "arrow.up") { move(tab, by: -1, in: tabs) }
                    .disabled(tabs.first == tab)
                Button("Move Down", systemImage: "arrow.down") { move(tab, by: 1, in: tabs) }
                    .disabled(tabs.last == tab)
            }
        #endif
    }

    #if !os(iOS)
    private func move(_ tab: AppTab, by offset: Int, in tabs: [AppTab]) {
        guard let index = tabs.firstIndex(of: tab), tabs.indices.contains(index + offset) else { return }
        var moved = tabs
        moved.swapAt(index, index + offset)
        model.settings.general.tabOrder = moved
    }
    #endif
}

#if !os(tvOS)
/// Local notifications for new episodes and followed teams' matches. Each switch asks for permission the first time.
struct NotificationsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            Toggle("Episode Notifications", isOn: binding(\.episodeNotifications))
            Toggle("Match Starting", isOn: binding(\.matchStartNotifications))
            Toggle("Match Results", isOn: binding(\.matchResultNotifications))
        } header: {
            FilmSectionHeader("Notifications")
        } footer: { FilmFooter {
            Text("Match Starting alerts you 10 minutes before a followed team plays. Match Results arrive only while Marquee is running.")
        } }
    }

    /// Turning one on asks for permission; if it's refused the switch goes back off.
    private func binding(_ keyPath: WritableKeyPath<GeneralSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { model.settings.general[keyPath: keyPath] },
            set: { on in
                model.settings.general[keyPath: keyPath] = on
                guard on else { return }
                Task { @MainActor in
                    if await NotificationScheduler.requestAuthorization() {
                        model.scheduleNotificationRefresh(force: true)
                    } else {
                        model.settings.general[keyPath: keyPath] = false
                        model.showToast("Allow notifications for Marquee in Settings to turn this on")
                    }
                }
            }
        )
    }
}
#endif
