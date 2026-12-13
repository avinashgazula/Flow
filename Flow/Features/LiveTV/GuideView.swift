import SwiftUI
import FlowKit

/// Timeline programme guide: channels down the side, time across the top, programmes as rounded tiles on the quiet
/// surface (what is on now is solid ink) and a line in the mark colour for "now". `header` scrolls with it, above the grid.
struct GuideView<Header: View>: View {
    let channels: [Channel]
    let epg: EPG
    let onPlay: (Channel) -> Void
    @ViewBuilder var header: Header

    @State private var pageIndex = 0
    @State private var inspecting: GuideSelection?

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
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                header
                if page.last > 0 { navigation(page) }
                HStack(alignment: .top, spacing: 0) {
                    channelsColumn(rows)
                    ScrollView(.horizontal, showsIndicators: false) {
                        ZStack(alignment: .topLeading) {
                            // The window advances every half hour. Each row updates at its own programme boundaries.
                            LazyVStack(alignment: .leading, spacing: 0) {
                                timeHeader(start: start)
                                ForEach(rows) { channel in
                                    programmeRow(channel, start: start)
                                        .frame(height: rowHeight)
                                        .ruledRow()
                                }
                            }
                            TimelineView(.periodic(from: .now, by: 60)) { context in
                                nowLine(context.date, start: start)
                                    .onChange(of: Self.roundedNow(context.date)) { _, next in
                                        if windowStart != next { windowStart = next }
                                    }
                            }
                            // Behind the tiles: it shows between the rows and in its dot, and never runs through a programme's
                            // name. Each programme on now has its own bar, which ends where the line passes.
                            .zIndex(-1)
                        }
                        .frame(width: timelineWidth, alignment: .leading)
                    }
                    .scrollClipDisabled()
                }
                .padding(.leading, Theme.Space.gutter)
                if page.last > 0 { navigation(page) }
            }
            .padding(.bottom, Theme.Space.xl)
        }
        .scrollIndicators(.hidden)
        .id(page.index)
        // Another group starts at its top. All and its first group begin with the same channel, so the first alone can't tell.
        .onChange(of: [channels.first?.id, channels.last?.id, String(channels.count)]) { _, _ in pageIndex = 0 }
        .sheet(item: $inspecting) { selection in
            ProgrammeSheet(selection: selection) { onPlay(selection.channel) }
        }
    }

    private func navigation(_ page: LiveGuidePage) -> some View {
        HStack(spacing: Theme.Space.m) {
            Button("Previous") { pageIndex = page.index - 1 }
                .disabled(page.index == 0)
            Text("\((page.range.lowerBound + 1).formatted())–\(page.range.upperBound.formatted()) of \(channels.count.formatted())")
                .font(Theme.Typeface.caption.monospacedDigit())
            Button("Next") { pageIndex = page.index + 1 }
                .disabled(page.index == page.last)
        }
        .buttonStyle(GlassButtonStyle(compact: true))
        .padding(.horizontal, Theme.Space.gutter)
    }

    // MARK: Parts

    private func channelsColumn(_ rows: ArraySlice<Channel>) -> some View {
        LazyVStack(spacing: 0) {
            // Fixed width: a bare Color.clear is greedy and would take half the row from the timeline.
            Color.clear.frame(width: channelColumn, height: headerHeight)
            ForEach(rows) { channel in
                Button { onPlay(channel) } label: {
                    VStack(spacing: 4) {
                        ChannelBadge(channel: channel, size: rowHeight * 0.42)
                        if !Platform.isPhone {
                            Text(channel.name)
                                .font(Theme.Typeface.micro)
                                .rowInk(Theme.Palette.muted)
                                .lineLimit(1)
                                .padding(.horizontal, Theme.Space.xxs)
                        }
                    }
                    .frame(width: channelColumn, height: rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(GuideChannelStyle())
                .accessibilityLabel("Play \(channel.name)")
            }
        }
        // A lazy stack takes all the width it's offered; pinned, the timeline starts right beside it.
        .frame(width: channelColumn)
        .background(Theme.Palette.bg)
        .zIndex(1)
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
                    .overlay(alignment: .leading) { Rectangle().fill(Theme.Palette.separator).frame(width: Theme.Rule.thin) }
            }
        }
        .frame(height: headerHeight, alignment: .center)
    }

    private func programmeRow(_ channel: Channel, start: Date) -> some View {
        let end = start.addingTimeInterval(hours * 3600)
        let programmes = epg.schedule(for: channel.epgID, from: start, hours: hours)
        // Start and end times may fall between the ruler's half-hour marks, including gaps.
        let boundaries = [start] + programmes.flatMap { [$0.start, $0.end] }.filter { $0 > start }.sorted()
        return TimelineView(.explicit(boundaries)) { context in
            programmeTiles(programmes, channel: channel, start: start, end: end, now: context.date)
        }
    }

    private func programmeTiles(_ programmes: [Programme], channel: Channel, start: Date, end: Date, now: Date) -> some View {
        let tilePad: CGFloat = Platform.isTV ? 4 : 2
        let radius = Theme.Radius.control
        return ZStack(alignment: .leading) {
            if programmes.isEmpty {
                Text("No guide information")
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.Palette.faint)
                    .padding(.leading, 12)
                    .frame(width: timelineWidth - tilePad * 2, height: rowHeight - tilePad * 2, alignment: .leading)
                    .background(Theme.Palette.tint1, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .padding(tilePad)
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
                    VStack(alignment: .leading, spacing: 2) {
                        Text(programme.title).font(Theme.Typeface.control).lineLimit(1)
                        Text("\(programme.start.formatted(date: .omitted, time: .shortened)) – \(programme.end.formatted(date: .omitted, time: .shortened))")
                            .font(Theme.Typeface.micro.monospacedDigit()).rowInk(Theme.Palette.muted).lineLimit(1)
                    }
                    .padding(.horizontal, 10 * Theme.scale)
                    .frame(width: max(2, width - tilePad * 2), height: rowHeight - tilePad * 2, alignment: .leading)
                    .overlay(alignment: .bottom) {
                        if live {
                            GuideLiveBar(programme: programme, from: start, to: end)
                                .padding(.horizontal, 8)
                                .padding(.bottom, 5)
                        }
                    }
                }
                .buttonStyle(GuideCellStyle(live: live))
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
    private func nowLine(_ now: Date, start: Date) -> some View {
        let x = CGFloat(now.timeIntervalSince(start) / 60) * pointsPerMinute
        return VStack(spacing: 0) {
            Circle().fill(Theme.Palette.red).frame(width: 9, height: 9)
            Rectangle().fill(Theme.Palette.red).frame(width: 2)
        }
        .offset(x: x - 4, y: headerHeight - 9)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A programme tile: the quiet surface; solid ink when it is on now; the action colour while hovered or focused. On Apple TV
/// the solid tile means focus, so there a programme on now is only a lighter surface, marked by its progress line: a column of
/// white tiles hid which one the remote was on.
private struct GuideCellStyle: ButtonStyle {
    let live: Bool

    func makeBody(configuration: Configuration) -> some View {
        GuideCellBody(configuration: configuration, live: live)
    }
}

private struct GuideLiveBar: View {
    @Environment(\.rowLit) private var lit
    let programme: Programme
    /// What the guide shows, so the bar ends at the line for now.
    let from: Date
    let to: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let progress = programme.progress(at: context.date, shownFrom: from, to: to)
            let height = 3 * Theme.scale
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    // The tile can be solid ink (white in the dark), where a white track can't be seen, so it takes the text's colour.
                    Capsule().fill((lit ? Theme.Palette.onHighlight : Theme.Palette.fg).opacity(0.2))
                    Capsule().fill(Theme.Palette.red)
                        .frame(width: max(progress > 0 ? height : 0, proxy.size.width * progress))
                }
                .clipShape(Capsule())
            }
            .frame(height: height)
        }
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
        let inverted = lit || (live && !Platform.isTV)
        let resting = !live ? Theme.Palette.tint1 : Platform.isTV ? Theme.Palette.tint2 : Theme.Palette.fg
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        configuration.label
            .environment(\.rowLit, inverted)
            .foregroundStyle(inverted ? Theme.Palette.onHighlight : Theme.Palette.fg)
            .background(lit ? Theme.Palette.highlight : resting, in: shape)
            .contentShape(shape)
            .modifier(FocusLift(scale: 1.02, ring: false))
            .animation(reduceMotion ? .easeOut(duration: 0.12) : (Platform.isTV ? Theme.Motion.snappySpring : Theme.Motion.hover), value: lit)
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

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

/// Channel logo, or its initials, on a rounded tile of the quiet surface, 1.6 times as wide as tall.
struct ChannelBadge: View {
    let channel: Channel
    let size: CGFloat

    var body: some View {
        Group {
            if channel.logoURL != nil {
                RemoteImage(url: channel.logoURL, contentMode: .fit, maxPixel: 300)
                    .padding(6)
                    .background(Theme.Palette.tint2)
            } else {
                Theme.Palette.tint2
                    .overlay {
                        Text(Self.initials(channel.name))
                            .font(Theme.Typeface.fixed(size * 0.38))
                            .foregroundStyle(Theme.Palette.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
            }
        }
        .frame(width: size * 1.6, height: size)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.icon, style: .continuous))
        .accessibilityHidden(true)
    }

    private static func initials(_ name: String) -> String {
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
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
                        HStack(spacing: Theme.Space.s) {
                            ChannelBadge(channel: selection.channel, size: Platform.isTV ? 64 : 36)
                            SectionLabel(selection.channel.name)
                            if live {
                                Text("Live")
                                    .font(Theme.Typeface.micro)
                                    .foregroundStyle(Theme.Palette.bg)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Theme.Palette.red, in: Capsule())
                            }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(programme.title).font(Theme.Typeface.title)
                            if let subtitle = programme.subtitle, !subtitle.isEmpty {
                                Text(subtitle).font(Theme.Typeface.body).foregroundStyle(Theme.Palette.muted)
                            }
                        }
                        Text(timing(at: context.date))
                            .font(Theme.Typeface.facts.monospacedDigit())
                            .foregroundStyle(Theme.Palette.muted)
                        if live {
                            RedBar(value: programme.progress(at: context.date))
                        }
                        if let category = programme.category, !category.isEmpty {
                            Text(category)
                                .font(Theme.Typeface.micro)
                                .foregroundStyle(Theme.Palette.red)
                        }
                        if let description = programme.description, !description.isEmpty {
                            Text(description).font(Theme.Typeface.reading)
                        }
                        if live {
                            Button {
                                dismiss()
                                watch()
                            } label: { Label("Watch Now", systemImage: "play.fill").frame(maxWidth: .infinity) }
                            .buttonStyle(PrimaryButtonStyle())
                            .padding(.top, Theme.Space.s)
                        }
                    }
                    .frame(maxWidth: 640, alignment: .leading)
                    .padding(Theme.Space.gutter)
                }
            }
            .background(Theme.Palette.bg.ignoresSafeArea())
            .inlineNavigationTitle()
            .sheetDoneButton { dismiss() }
        }
        .presentationDetents([.medium, .large])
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
