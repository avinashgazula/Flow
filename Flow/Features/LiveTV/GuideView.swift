import SwiftUI
import FlowKit

/// Timeline programme guide: channels down the side, time across the top, programmes as rounded tiles on the quiet
/// surface (what is on now is solid ink) and a line in the mark colour for "now". `header` scrolls with it, above the grid.
struct GuideView<Header: View>: View {
    let channels: [Channel]
    let epg: EPG
    let guideRevision: Int
    let loadingChannels: Bool
    let loadingGuide: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onPlay: (Channel) -> Void
    /// Shared with the list, so both start again at the top when the group, language or search changes.
    @Binding var pageIndex: Int
    /// Return the remote to the channel whose player has just closed.
    @Binding var focusRequest: Channel.ID?
    @ViewBuilder var header: Header

    // The horizontal scroll view proposes the full page height to its stack.
    // Keep the space for all channels, but build tiles only near the vertical viewport.
    @State private var programmeWindow = 0..<12
    @State private var prepared = LiveGuideWindow()
    @State private var pagerRequest: ChannelPager.Direction?
    @State private var inspecting: GuideSelection?
    /// Chosen in the programme's sheet, and played once that has gone: a player opened over a sheet still leaving may never show.
    @State private var watchNext: Channel?
    #if os(tvOS)
    /// One for the column rather than one in every cell: the guide has hundreds. Only read while handing the remote back.
    @FocusState private var focusedChannel: Channel.ID?
    @FocusState private var focusedProgramme: String?
    @State private var presented: GuideSelection?
    @State private var restore: GuideSelection?
    #endif

    private let hours: Double = 6
    private var pointsPerMinute: CGFloat { Platform.isTV ? 12 : (Platform.isPhone ? 4.2 : 6) }
    private var rowHeight: CGFloat { Platform.isTV ? 120 : 64 }
    private var channelColumn: CGFloat { Platform.isTV ? 260 : (Platform.isPhone ? 92 : 150) }
    private var timelineWidth: CGFloat { CGFloat(hours * 60) * pointsPerMinute }
    private var headerHeight: CGFloat { 34 * Theme.scale }

    static func roundedNow(_ date: Date = Date()) -> Date {
        let now = date.timeIntervalSince1970
        return Date(timeIntervalSince1970: (now / 1800).rounded(.down) * 1800 - 1800)
    }

    @State private var windowStart = Self.roundedNow(Date())

    var body: some View {
        let start = windowStart
        let page = LiveGuidePage(count: channels.count, index: pageIndex, paged: Platform.isTV)
        let rows = channels[page.range]
        ChannelPageScroll(request: pagerRequest) {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                header
                if page.last > 0 { ChannelPager(page: page, count: channels.count, request: $pagerRequest) { turn(to: $0) } }
                if loadingChannels {
                    guidePlaceholder
                } else if channels.isEmpty {
                    BrowseEmpty(title: "No Channels", message: "Try another group or search.")
                } else {
                    grid(rows: rows, start: start)
                }
                if page.last > 0 { ChannelPager(page: page, count: channels.count, request: $pagerRequest, bottom: true) { turn(to: $0) } }
            }
            .padding(.bottom, Theme.Space.xl)
            .animation(reduceMotion ? nil : Theme.Motion.fade, value: loadingChannels)
        }
        .scrollIndicators(.hidden)
        #if os(tvOS)
        .onChange(of: inspecting?.id) { _, _ in
            if let inspecting { presented = inspecting }
        }
        .task(id: restore?.id) {
            guard let selection = restore else { return }
            let channel = selection.channel
            // Focus never waits for a network request. The channel remains available if
            // the old programme has rolled off the timeline or its slice is still preparing.
            let schedule = prepared.row(for: channel, start: windowStart)
            if schedule?.programmes.contains(where: { $0.id == selection.programme.id }) == true {
                await returnFocus { focusedProgramme == selection.id } ask: { focusedProgramme = selection.id }
            } else {
                // The programme may have rolled off the left edge while the sheet was open.
                focusRequest = channel.id
            }
            if !Task.isCancelled { restore = nil }
        }
        .task(id: focusRequest) {
            guard let wanted = focusRequest else { return }
            await returnFocus { focusedChannel == wanted } ask: { focusedChannel = wanted }
            if !Task.isCancelled, focusRequest == wanted { focusRequest = nil }
        }
        #endif
        .sheet(item: $inspecting, onDismiss: {
            #if os(tvOS)
            if watchNext == nil { restore = presented }
            presented = nil
            #endif
            guard let channel = watchNext else { return }
            watchNext = nil
            onPlay(channel)
        }) { selection in
            ProgrammeSheet(selection: selection) { watchNext = selection.channel }
        }
    }

    private var guidePlaceholder: some View {
        VStack(spacing: 0) {
            GhostWords(font: Theme.Typeface.caption, share: 0.35)
                .padding(.leading, channelColumn)
                .frame(height: headerHeight)
            ForEach(0..<10, id: \.self) { _ in
                HStack(spacing: 0) {
                    GhostWords(font: Theme.Typeface.control, share: 0.75).frame(width: channelColumn)
                    emptySchedule
                }
                .frame(height: rowHeight)
            }
        }
        .padding(.leading, Theme.Space.gutter)
        .shimmering()
        .loadingLabel("Loading TV guide")
    }

    private var emptySchedule: some View {
        HStack(spacing: 0) {
            ForEach(0..<6, id: \.self) { _ in
                RoundedRectangle(cornerRadius: Theme.Radius.artwork).fill(Theme.Palette.tint2)
                    .padding(Platform.isTV ? 4 : 2)
                    .frame(width: timelineWidth / 6, height: rowHeight)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
        .accessibilityHidden(true)
    }

    private func grid(rows: ArraySlice<Channel>, start: Date) -> some View {
        let window = programmeWindow.clamped(to: 0..<rows.count)
        let visible = rows.dropFirst(window.lowerBound).prefix(window.count)
        let request = LiveGuideWindow.Request(rows: visible, revision: guideRevision, start: start, hours: hours)
        // Said, not measured: a lazy stack guesses its height until every row is drawn, and with a couple of channels (a small
        // group on iPad) the two columns kept answering each other with a new guess, and the app never came back.
        let height = headerHeight + CGFloat(rows.count) * rowHeight
        return HStack(alignment: .top, spacing: 0) {
            channelsColumn(rows)
                .frame(height: height, alignment: .top)
            ScrollView(.horizontal, showsIndicators: false) {
                ZStack(alignment: .topLeading) {
                    // The window advances every half hour. Each row updates at its own programme boundaries.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        timeHeader(start: start)
                        Color.clear.frame(height: CGFloat(window.lowerBound) * rowHeight)
                        ForEach(visible) { channel in
                            programmeRow(channel, start: start)
                                .frame(height: rowHeight)
                        }
                        Color.clear.frame(height: CGFloat(rows.count - window.upperBound) * rowHeight)
                    }
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        nowLine(context.date, start: start, height: height)
                            .onChange(of: Self.roundedNow(context.date)) { _, next in
                                if windowStart != next { windowStart = next }
                            }
                    }
                    // Behind the tiles: it shows between the rows and in its dot, and never runs through a programme's
                    // name. Each programme on now has its own bar, which ends where the line passes.
                    .zIndex(-1)
                }
                .frame(width: timelineWidth, height: height, alignment: .topLeading)
            }
            // Cut off at the channels' edge, so that they need no block of colour behind them to cover it and lie on the page's own ground.
            .frame(height: height)
        }
        #if os(tvOS)
        // Channels with no guide information leave nothing to focus on under the middle of the pager above, and Down from there
        // went past every one of them to the pager at the bottom.
        .focusSection()
        #endif
        .task(id: request) {
            guard let result = try? await prepared.preparing(request, guide: epg), !Task.isCancelled else { return }
            prepared = result
        }
        .onGeometryChange(for: Range<Int>.self) { [rowHeight, headerHeight] proxy in
            guard let viewport = proxy.bounds(of: .scrollView(axis: .vertical)) else { return 0..<12 }
            let first = Int(((viewport.minY - headerHeight) / rowHeight).rounded(.down))
            let end = Int(((viewport.maxY - headerHeight) / rowHeight).rounded(.up))
            return max(0, first - 3)..<max(0, end + 3)
        } action: { programmeWindow = $0 }
        .padding(.leading, Theme.Space.gutter)
        .arrivalFade(while: loadingGuide)
    }

    private func turn(to index: Int) {
        pageIndex = index
        #if os(tvOS)
        focusRequest = nil
        #endif
    }

    // MARK: Parts

    private func channelsColumn(_ rows: ArraySlice<Channel>) -> some View {
        LazyVStack(spacing: 0) {
            // Fixed width: a bare Color.clear is greedy and would take half the row from the timeline.
            Color.clear.frame(width: channelColumn, height: headerHeight)
            ForEach(rows) { channel in
                Button { onPlay(channel) } label: {
                    // The logo says which channel it is; one without a logo is named.
                    Group {
                        if channel.logoURL != nil {
                            ChannelLogo(channel: channel, size: rowHeight * 0.5)
                        } else {
                            Text(channel.name)
                                .font(Theme.Typeface.control)
                                .lineLimit(2)
                                .minimumScaleFactor(0.8)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, Platform.isTV ? Theme.Space.s : 0)
                                .padding(.trailing, Theme.Space.xs)
                        }
                    }
                    .frame(width: channelColumn, height: rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(GuideChannelStyle())
                #if os(tvOS)
                .focused($focusedChannel, equals: channel.id)
                #endif
                .accessibilityLabel("Play \(channel.name)")
            }
        }
        // A lazy stack takes all the width it's offered; pinned, the timeline starts right beside it.
        .frame(width: channelColumn)
    }

    private func timeHeader(start: Date) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<Int(hours * 2), id: \.self) { i in
                let date = start.addingTimeInterval(Double(i) * 1800)
                Text(date.formatted(date: .omitted, time: .shortened))
                    .font(Theme.Typeface.micro.monospacedDigit())
                    .foregroundStyle(Theme.Palette.muted)
                    .lineLimit(1)
                    .padding(.leading, 6)
                    .frame(width: 30 * pointsPerMinute, alignment: .leading)
                    .frame(height: headerHeight)
            }
        }
        .frame(height: headerHeight, alignment: .center)
    }

    @ViewBuilder
    private func programmeRow(_ channel: Channel, start: Date) -> some View {
        if let row = prepared.row(for: channel, start: start) {
            TimelineView(.explicit(row.boundaries)) { context in
                programmeTiles(row.programmes, channel: channel, start: start,
                               end: start.addingTimeInterval(hours * 3600), now: context.date)
            }
        } else {
            emptySchedule
        }
    }

    private func programmeTiles(_ programmes: [Programme], channel: Channel, start: Date, end: Date, now: Date) -> some View {
        let tilePad: CGFloat = Platform.isTV ? 4 : 2
        return ZStack(alignment: .leading) {
            if programmes.isEmpty && loadingGuide {
                emptySchedule
            } else if programmes.isEmpty {
                let words = channel.link == .page ? "Web Channel" : "No guide information"
                #if os(tvOS)
                // Something for the remote to land on: with only words here, Down from a programme above went past every channel
                // without a guide, as far as the pager at the bottom.
                Button { onPlay(channel) } label: {
                    Text(words)
                        .font(Theme.Typeface.caption)
                        .padding(.leading, 12)
                        .frame(width: timelineWidth - tilePad * 2, height: rowHeight - tilePad * 2, alignment: .leading)
                }
                .buttonStyle(GuideEmptyStyle())
                .accessibilityLabel("\(channel.name), \(words)")
                .accessibilityIdentifier("guide-tile")
                .padding(tilePad)
                #else
                Text(words)
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.Palette.faint)
                    .padding(.leading, 12)
                    .frame(width: timelineWidth - tilePad * 2, height: rowHeight - tilePad * 2, alignment: .leading)
                    .padding(tilePad)
                #endif
            }
            ForEach(programmes) { programme in
                let visibleStart = max(programme.start, start)
                let visibleEnd = min(programme.end, end)
                let x = CGFloat(visibleStart.timeIntervalSince(start) / 60) * pointsPerMinute
                let width = max(2, CGFloat(visibleEnd.timeIntervalSince(visibleStart) / 60) * pointsPerMinute)
                let live = programme.isAiring(at: now)
                Button {
                    if programme.isAiring(at: Date()) { onPlay(channel) }
                    else { inspecting = GuideSelection(channel: channel, programme: programme) }
                } label: {
                    // When it starts is where it starts, under the hours; the exact times are in its details.
                    Text(programme.title).font(Theme.Typeface.control).lineLimit(1)
                    .padding(.horizontal, 10 * Theme.scale)
                    .frame(width: max(2, width - tilePad * 2), height: rowHeight - tilePad * 2, alignment: .leading)
                }
                .buttonStyle(GuideCellStyle(live: live))
                #if os(tvOS)
                .focused($focusedProgramme, equals: GuideSelection(channel: channel, programme: programme).id)
                #endif
                .accessibilityLabel("\(channel.name), \(programme.title)")
                .accessibilityIdentifier("guide-tile")
                .accessibilityValue(Text(programme.start, style: .time))
                .padding(tilePad)
                .contextMenu {
                    if live { Button { onPlay(channel) } label: { Label("Watch Now", systemImage: "play.fill") } }
                    Button { inspecting = GuideSelection(channel: channel, programme: programme) } label: { Label("Details", systemImage: "info.circle") }
                }
                .offset(x: x)
            }
        }
        .frame(width: timelineWidth, alignment: .leading)
    }

    /// A line in the mark colour down the grid at the current time, with a dot at its head.
    private func nowLine(_ now: Date, start: Date, height: CGFloat) -> some View {
        let x = CGFloat(now.timeIntervalSince(start) / 60) * pointsPerMinute
        return VStack(spacing: 0) {
            Circle().fill(Theme.Palette.red).frame(width: 9, height: 9)
            Rectangle().fill(Theme.Palette.red).frame(width: 2)
        }
        // From its dot, in the hours, to the last channel.
        .frame(height: max(9, height - headerHeight + 9))
        .offset(x: x - 4, y: headerHeight - 9)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A programme tile: the quiet surface, a lighter one when it is on now, the action colour while hovered or focused. A column
/// of solid tiles shouted over the programme names and, on Apple TV, hid which one the remote was on. The line for now shows
/// how far through each one is, so a tile has no bar of its own.
private struct GuideCellStyle: ButtonStyle {
    let live: Bool

    func makeBody(configuration: Configuration) -> some View {
        GuideCellBody(configuration: configuration, live: live)
    }
}

private struct GuideCellBody: View {
    let configuration: ButtonStyleConfiguration
    let live: Bool
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let lit = focused || hovering || configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        configuration.label
            .environment(\.rowLit, lit)
            .foregroundStyle(lit ? Theme.Palette.onHighlight : Theme.Palette.fg)
            .background(lit ? Theme.Palette.highlight : live ? Theme.Palette.tint2 : Theme.Palette.tint1, in: shape)
            .contentShape(shape)
            .modifier(FocusLift(scale: 1.02, ring: false))
            .animation(reduceMotion ? .easeOut(duration: 0.12) : (Platform.isTV ? Theme.Motion.snappySpring : Theme.Motion.hover), value: lit)
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

#if os(tvOS)
/// The space of a channel without a guide: only its words, until the remote is on it.
private struct GuideEmptyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { EmptyBody(configuration: configuration) }

    private struct EmptyBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var focused

        var body: some View {
            let lit = focused || configuration.isPressed
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
            configuration.label
                .foregroundStyle(lit ? Theme.Palette.onHighlight : Theme.Palette.faint)
                .background(lit ? Theme.Palette.highlight : Color.clear, in: shape)
                .contentShape(shape)
        }
    }
}
#endif

/// A channel cell in the guide's fixed column: paper, the action colour while hovered, pressed or focused.
private struct GuideChannelStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        GuideChannelBody(configuration: configuration)
    }
}

private struct GuideChannelBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let lit = focused || hovering || configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        configuration.label
            .environment(\.rowLit, lit)
            .foregroundStyle(lit ? Theme.Palette.onHighlight : Theme.Palette.fg)
            .background(lit ? Theme.Palette.highlight : Color.clear, in: shape)
            .contentShape(shape)
            .modifier(FocusLift(scale: 1.02, ring: false))
            .animation(reduceMotion ? .easeOut(duration: 0.12) : (Platform.isTV ? Theme.Motion.snappySpring : Theme.Motion.hover), value: lit)
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

/// A channel's logo in a box 1.6 times as wide as tall, empty for a channel without one.
struct ChannelLogo: View {
    let channel: Channel
    let size: CGFloat

    var body: some View {
        Group {
            if channel.logoURL != nil { RemoteImage(url: channel.logoURL, contentMode: .fit, maxPixel: 300) } else { Color.clear }
        }
        .frame(width: size * 1.6, height: size)
        .accessibilityHidden(true)
    }
}

struct GuideSelection: Identifiable {
    let channel: Channel
    let programme: Programme
    var id: String { "\(channel.id)-\(programme.id)" }
}

/// One programme's details: what it is, when, and a way in if it's on now.
private struct ProgrammeSheet: View {
    let selection: GuideSelection
    let watch: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var programme: Programme { selection.programme }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let live = programme.isAiring(at: context.date)
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(programme.title).font(Theme.Typeface.title)
                            if let subtitle = programme.subtitle, !subtitle.isEmpty {
                                Text(subtitle).font(Theme.Typeface.body).foregroundStyle(Theme.Palette.muted)
                            }
                        }
                        Text(selection.channel.name + " · " + timing(at: context.date))
                            .font(Theme.Typeface.facts.monospacedDigit())
                            .foregroundStyle(Theme.Palette.muted)
                        #if !os(tvOS)
                        about
                        #endif
                        // On Apple TV the button comes first and is always there: the remote needs something to land on, and what a
                        // channel shows later is a fair reason to turn to it now.
                        if live || Self.alwaysOffersChannel {
                            Button {
                                watch()
                                dismiss()
                            } label: { Label(live ? "Watch Now" : "Watch Channel", systemImage: "play.fill").frame(maxWidth: Self.alwaysOffersChannel ? nil : .infinity) }
                            .buttonStyle(PrimaryButtonStyle())
                            .padding(.top, Theme.Space.s)
                        }
                        #if os(tvOS)
                        about.padding(.horizontal, -Theme.Space.s)
                        #endif
                    }
                    .frame(maxWidth: Self.alwaysOffersChannel ? .infinity : 640, alignment: .leading)
                    .padding(Theme.Space.gutter)
                }
            }
            .background(PageGround())
            .inlineNavigationTitle()
            .sheetDoneButton { dismiss() }
        }
        .presentationDetents([.medium, .large])
        #if os(tvOS)
        .frame(width: 1100, height: 720)
        #endif
    }

    #if os(tvOS)
    private static let alwaysOffersChannel = true
    #else
    private static let alwaysOffersChannel = false
    #endif

    @ViewBuilder
    private var about: some View {
        if let description = programme.description, !description.isEmpty {
            Text(description).font(Theme.Typeface.reading).focusableOnTV()
        }
    }

    private func timing(at now: Date) -> String {
        let day = Calendar.current.isDateInToday(programme.start) ? "" : programme.start.formatted(.dateTime.weekday(.wide)) + " · "
        let range = "\(programme.start.formatted(date: .omitted, time: .shortened)) – \(programme.end.formatted(date: .omitted, time: .shortened))"
        let minutes = Int(programme.end.timeIntervalSince(programme.start) / 60)
        if programme.start > now {
            let until = Int(programme.start.timeIntervalSince(now) / 60)
            let starts = until < 60 ? "Starts in \(max(1, until)) min" : "Starts in \(until / 60) h \(until % 60) min"
            return day + range + " · " + starts
        }
        if programme.end <= now { return day + range + " · Ended" }
        let left = Int(programme.end.timeIntervalSince(now) / 60)
        return range + " · \(max(1, left)) min left of \(minutes)"
    }
}

/// Moving focus to an offscreen button does not finish scrolling before the next Down press.
struct ChannelPageScroll<Content: View>: View {
    let request: ChannelPager.Direction?
    @ViewBuilder let content: Content

    var body: some View {
        #if os(tvOS)
        ScrollViewReader { proxy in
            ScrollView { content }
                .onChange(of: request) { _, direction in
                    if direction != nil { proxy.scrollTo("channel-page-start", anchor: .top) }
                }
        }
        #else
        ScrollView { content }
        #endif
    }
}

/// Moves between the pages a long lineup is split into on Apple TV.
struct ChannelPager: View {
    let page: LiveGuidePage
    let count: Int
    enum Direction: Hashable { case previous, next }
    @Binding var request: Direction?
    var bottom = false
    let turn: (Int) -> Void
    @FocusState private var focused: Direction?

    private func move(to index: Int) {
        let forward = index > page.index
        turn(index)
        // At the bottom, continue reading from the first row of the new page.
        // On the first and last pages only one direction is available.
        if bottom || index == 0 || index == page.last {
            request = index == 0 || (forward && index < page.last) ? .next : .previous
        }
    }

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Button("Previous") { move(to: page.index - 1) }
                .focused($focused, equals: .previous)
                .disabled(page.index == 0)
            Text("\((page.range.lowerBound + 1).formatted())–\(page.range.upperBound.formatted()) of \(count.formatted())")
                .font(Theme.Typeface.caption.monospacedDigit())
            Button("Next") { move(to: page.index + 1) }
                .focused($focused, equals: .next)
                .accessibilityIdentifier(bottom ? "pager-bottom-next" : "pager-top-next")
                .disabled(page.index == page.last)
        }
        .buttonStyle(GlassButtonStyle(compact: true))
        .padding(.horizontal, Theme.Space.gutter)
        #if os(tvOS)
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
        .id(bottom ? "channel-page-end" : "channel-page-start")
        .onChange(of: request) { _, direction in
            guard !bottom, let direction else { return }
            focused = direction
            request = nil
        }
        #endif
    }
}
