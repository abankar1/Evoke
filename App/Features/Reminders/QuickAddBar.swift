import ReminderCore
import SwiftUI
import TipKit

/// What the Reminders screen shares with its quick reminder toolbar. It's kept out of the screen's own state, so the
/// toolbar opening, closing and growing redraws only the toolbar and the layer that closes it, never the list.
@MainActor @Observable
final class QuickAddModel {
    /// A quick reminder is being typed: the toolbar is open and the keyboard is up.
    var isActive = false
    /// Where the toolbar is on screen, which the layer that puts it away leaves open.
    var panelFrame: CGRect = .zero
}

/// The quick reminder toolbar and its tip, at the bottom of the Reminders screen, unless it's turned off in Settings.
struct QuickAddArea: View {
    let model: QuickAddModel
    let tip: QuickAddTip
    let onAdd: (String, LocalDateTime) -> Void
    let onPick: (String) -> Void

    @Environment(AppSettings.self) private var settings

    var body: some View {
        if settings.showsQuickReminder {
            // A bar lays its children on top of each other, so these need a stack to sit one above the other.
            VStack(spacing: 8) {
                if !model.isActive {
                    TipView(tip)
                        .glassTip()
                        .padding(.horizontal)
                }
                QuickAddBar(model: model, onAdd: onAdd, onPick: onPick)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.panelFrame = $0 }
            }
            .onChange(of: model.isActive) { _, isTyping in
                // Using the toolbar is what the tip asks for, so it has done its job. Once the toolbar has opened,
                // so the bookkeeping doesn't hold up its first frames.
                guard isTyping else { return }
                Task {
                    try? await Task.sleep(for: .milliseconds(600))
                    tip.invalidate(reason: .actionPerformed)
                }
            }
        }
    }
}

/// Add a reminder in a couple of taps: type, then pick a time.
struct QuickAddBar: View {
    let model: QuickAddModel
    let onAdd: (String, LocalDateTime) -> Void
    let onPick: (String) -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(ReminderStore.self) private var store
    @State private var title = ""
    @FocusState private var isFocused: Bool
    /// How far it's been pulled down, for the swipe that puts it away.
    @State private var pull: CGFloat = 0

    var body: some View {
        VStack(spacing: 10) {
            if isFocused {
                ChipFlow(spacing: 8) {
                    ForEach(times) { time in
                        Button(time.label) { add(at: time) }
                    }
                    Button("Pick…") {
                        let text = title
                        finish()
                        onPick(text)
                    }
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                // A tap beside the chips, rather than on one, puts it all away.
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { finish() }
                .padding([.horizontal, .top], 12)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            TextField("Quick reminder", text: $title)
                .focused($isFocused)
                .submitLabel(.done)
                .onSubmit { addWithDefaultTime() }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        // One pane of glass: the field on its own, which grows upward to hold the times while typing.
        .floatingGlass(in: .rect(cornerRadius: Theme.Radius.panel), interactive: true)
        .padding(.horizontal)
        .padding(.top, isFocused ? 12 : 0)
        .padding(.bottom, 8)
        .animation(.spring(duration: 0.35, bounce: 0.15), value: isFocused)
        // The space around the chips and field takes the swipe too, not just what's drawn there.
        .contentShape(Rectangle())
        .offset(y: pull)
        // While typing, a swipe down on the field or the times above it puts it all away without adding anything.
        // Ahead of the list's scrolling, which would otherwise take the drag. A tap on a chip still goes to the chip,
        // since a tap never travels far enough to start this.
        .highPriorityGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { drag in
                    guard isFocused else { return }
                    pull = max(0, drag.translation.height)
                }
                .onEnded { drag in
                    guard isFocused else { return }
                    let isAway = drag.translation.height > 50 || drag.predictedEndTranslation.height > 120
                    withAnimation(.spring(duration: 0.3)) {
                        pull = 0
                        if isAway { finish() }
                    }
                },
            isEnabled: isFocused)
        .accessibilityAction(.escape) { finish() }
        .onChange(of: isFocused) { _, focused in model.isActive = focused }
        // Put away from somewhere else on the screen.
        .onChange(of: model.isActive) { _, active in
            if !active, isFocused { withAnimation { finish() } }
        }
    }

    /// The times on offer right now. Cheap enough to work out on each draw, which keeps "10 min" true to the clock.
    private var times: [QuickTime] {
        QuickTimes.options(
            now: .now, calendar: store.calendar, morningHour: settings.morningHour, eveningHour: settings.eveningHour)
    }

    private func add(at time: QuickTime) {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // From the clock now, not when the chip was drawn, in case the toolbar sat open for a while.
        let start = times.first { $0.id == time.id }?.start ?? time.start
        finish()
        onAdd(text, start)
    }

    /// Return with nothing typed just closes the keyboard.
    private func addWithDefaultTime() {
        let times = times
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, times.count > 1 else {
            finish()
            return
        }
        add(at: times[1])
    }

    private func finish() {
        title = ""
        isFocused = false
    }
}

/// While a quick reminder is being typed, covers the screen, header included, apart from the toolbar itself. A tap or
/// a swipe down on it puts the quick reminder away instead of doing what it would otherwise.
struct QuickAddPutAway: View {
    let model: QuickAddModel

    var body: some View {
        if model.isActive {
            PutAwayLayer(opening: model.panelFrame) { model.isActive = false }
        }
    }
}

/// Holds the list still while a quick reminder is being typed, so a swipe down on the toolbar puts it away rather
/// than scrolling what's behind it.
struct QuickAddScrollLock: ViewModifier {
    let model: QuickAddModel

    func body(content: Content) -> some View {
        content.scrollDisabled(model.isActive)
    }
}

private struct PutAwayLayer: View {
    let opening: CGRect
    let putAway: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            let hole = opening.offsetBy(dx: -origin.x, dy: -origin.y)
            Color.clear
                .contentShape(Hole(rect: hole), eoFill: true)
                .onTapGesture(perform: putAway)
                .gesture(
                    DragGesture(minimumDistance: 10).onEnded { drag in
                        if drag.translation.height > 40 || drag.predictedEndTranslation.height > 100 { putAway() }
                    })
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private struct Hole: Shape {
        let rect: CGRect
        func path(in bounds: CGRect) -> Path {
            var path = Path(bounds)
            path.addRoundedRect(in: rect, cornerSize: CGSize(width: 24, height: 24))
            return path
        }
    }
}

/// Chips in rows, wrapping when the next one won't fit. A horizontal scroll view is the obvious home for these, but
/// it drops quick taps for up to a second after typing, which is exactly when they get tapped.
struct ChipFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let frames = Self.frames(for: subviews.map { $0.sizeThatFits(.unspecified) }, width: width, spacing: spacing)
        return CGSize(
            width: proposal.width ?? frames.map(\.maxX).max() ?? 0,
            height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        for (subview, frame) in zip(subviews, Self.frames(for: sizes, width: bounds.width, spacing: spacing)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    static func frames(for sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var origin = CGPoint.zero
        var rowHeight: CGFloat = 0
        for size in sizes {
            if origin.x > 0 && origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + rowHeight + spacing)
                rowHeight = 0
            }
            frames.append(CGRect(origin: origin, size: CGSize(width: min(size.width, width), height: size.height)))
            origin.x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return frames
    }
}
