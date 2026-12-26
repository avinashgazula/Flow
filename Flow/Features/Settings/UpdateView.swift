#if !APP_STORE
import SwiftUI
import FlowKit

/// A newer version: what is in it, and how to get it here.
struct UpdateView: View {
    let update: AppUpdate
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var unopened: String?

    var body: some View {
        NavigationStack {
            FilmList {
                getSection
                Section {
                    Button("Skip This Version") {
                        model.updates.skip(update)
                        dismiss()
                    }
                } footer: {
                    Text("Marquee tells you about the next one.")
                }
                notesSection
            }
            .flowPageTitle("\(update.name) Is Out")
            .sheetDismissButton("Later") { dismiss() }
        }
        .switchTint()
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
        #if os(tvOS)
        .background(Theme.Palette.canvas.ignoresSafeArea())
        #endif
    }

    @ViewBuilder
    private var getSection: some View {
        #if os(iOS)
        let stores = model.updates.stores(for: update)
        Section {
            ForEach(stores, id: \.store) { entry in
                Button("Update with \(entry.store.title)") { open(entry.link, in: entry.store) }
            }
            Button("Download the App File") { openURL(update.file) }
            Button("Open the Release Page") { openURL(update.page) }
        } footer: {
            if let unopened {
                Text("\(unopened) didn't open. Download the app file instead.")
            } else if stores.contains(where: { !$0.store.takesFile }) {
                Text("AltStore and SideStore open on Marquee's source. Add it if it isn't there yet, then update Marquee under My Apps.")
            } else if stores.isEmpty {
                Text("Install the file with the app you used to install Marquee. Your settings and library stay.")
            }
        }
        #elseif os(tvOS)
        Section {
            VStack(spacing: Theme.Space.m) {
                if let code = QRCode.image(for: update.page.absoluteString) {
                    code.interpolation(.none).resizable().scaledToFit()
                        .frame(width: 280, height: 280)
                        .padding(Theme.Space.s)
                        .background(.white)
                        .accessibilityHidden(true)
                }
                Text("Apple TV can't install it by itself. Scan the code for the release page, download Marquee-tvOS.ipa, and install it the way you installed Marquee.")
                    .font(Theme.Typeface.reading)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 900)
            }
            .frame(maxWidth: .infinity)
            .padding()
            .focusableOnTV()
        }
        #else
        Section {
            Button("Download") { openURL(update.macFile) }
            Button("Open the Release Page") { openURL(update.page) }
        } footer: {
            Text("Unzip it, quit Marquee, and move the new one to Applications in place of this one. Your settings and library stay.")
        }
        #endif
    }

    @ViewBuilder
    private var notesSection: some View {
        if !model.updates.notes.isEmpty {
            Section(film: "What's New") {
                ForEach(Array(ReleaseNote.grouped(model.updates.notes, atMost: Platform.isTV ? 3 : .max).enumerated()), id: \.offset) { _, group in
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        if let title = group.title {
                            Text(title).font(Theme.Typeface.rowTitle).accessibilityAddTraits(.isHeader)
                        }
                        ForEach(group.lines, id: \.self) { Text(Self.styled($0)).font(Theme.Typeface.reading) }
                    }
                    .padding(.vertical, Theme.Space.xxs)
                    .focusableOnTV()
                }
            }
        }
    }

    /// The brand face has a cut for each weight, which Markdown's bold doesn't find by itself.
    private static func styled(_ text: String) -> AttributedString {
        guard var styled = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(text) }
        for run in styled.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            styled[run.range].font = Theme.Typeface.readingStrong
        }
        return styled
    }

    #if os(iOS)
    private func open(_ link: URL, in store: UpdateStore) {
        openURL(link) { opened in
            unopened = opened ? nil : store.title
        }
    }
    #endif
}

/// In About: whether there is a newer version, and whether to look by itself.
struct UpdateSettingsSection: View {
    @Environment(AppModel.self) private var model
    @State private var showing: AppUpdate?

    var body: some View {
        @Bindable var updates = model.updates
        Section {
            if let update = updates.available {
                Button("\(update.name) Is Out") { showing = update }
                    // On the row, not the section: a list gives a section's modifiers to every row in it, and the sheets they
                    // each opened closed Settings.
                    .flowModal(item: $showing) { update in
                        UpdateView(update: update).environment(model).largeSheetOnPad()
                    }
            } else {
                Button(updates.look == .looking ? "Looking for Updates…" : "Check for Updates") {
                    Task { await updates.lookNow() }
                }
                .disabled(updates.look == .looking)
            }
            Toggle("Check Automatically", isOn: $updates.reminder.looksByItself)
        } header: {
            FilmSectionHeader("Updates")
        } footer: {
            switch updates.look {
            case .upToDate: Text("This is the newest version.")
            case .failed: Text("Marquee couldn't find out what the newest version is. Check your connection and try again.")
            case .notYet, .looking: Text("Marquee looks once a day and tells you when there is a new version. It asks GitHub, where the releases are, and sends nothing about you.")
            }
        }
    }
}
#endif
