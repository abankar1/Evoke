import SwiftUI

/// How a reminder marked done in the list leaves it. Chosen in Settings.
enum DoneAnimation: String, CaseIterable, Identifiable {
    /// A tick is drawn into the circle, a line strikes the title through, and the row slides off the list.
    case strikeOff
    /// The circle ticks, and the row tips back and fades, as if falling away behind the list.
    case fallAway

    var id: Self { self }

    var name: String {
        switch self {
        case .strikeOff: "Strike Off"
        case .fallAway: "Fall Away"
        }
    }

    /// What it looks like, for the note under the setting.
    var note: String {
        switch self {
        case .strikeOff:
            "A tick is drawn in the circle and a line strikes through the reminder, then it slides off the list. Reminders under Done are shown struck through."
        case .fallAway:
            "The circle ticks, then the reminder tips back and fades out of the list."
        }
    }
}

/// How far a row has got in being struck off the list.
enum StrikePhase {
    /// The circle fills and the tick is drawn in.
    case ticked
    /// A line is drawn through the title.
    case struck
    /// It slides on the way the line went, and fades.
    case gone
    /// Out of sight while the list moves it, already looking as it will where it lands.
    case landing

    /// Whether the tick has been drawn so far. Nil once it's landing, when it looks however it does where it lands.
    var isTicked: Bool? { self == .landing ? nil : true }
    /// Whether the line has been drawn so far. Nil once it's landing, as above.
    var isStruck: Bool? {
        switch self {
        case .ticked: false
        case .struck, .gone: true
        case .landing: nil
        }
    }
}

enum StrikeOff {
    /// Plays a row's part in being struck off, handing on each step as it's reached, and returns once the row has gone.
    /// The line starts across the title as the tick is finishing, so it reads as one stroke of the pen.
    @MainActor static func play(_ step: (StrikePhase) -> Void) async {
        withAnimation(.linear(duration: TickCircle.duration)) { step(.ticked) }
        try? await Task.sleep(for: .milliseconds(330))
        withAnimation(.easeInOut(duration: 0.35)) { step(.struck) }
        // Long enough to see it struck through before it goes.
        try? await Task.sleep(for: .milliseconds(570))
        withAnimation(.easeIn(duration: 0.25)) { step(.gone) }
        try? await Task.sleep(for: .milliseconds(250))
    }
}

/// The circle at the start of a reminder's row, open or ticked. Struck off, the tick is drawn in by hand. Falling
/// away, it's just there.
struct DoneCircle: View {
    let style: DoneAnimation
    let isTicked: Bool

    var body: some View {
        switch style {
        case .strikeOff: TickCircle(progress: isTicked ? 1 : 0)
        case .fallAway: Image(systemName: isTicked ? "checkmark.circle.fill" : "circle")
        }
    }
}

/// The circle a reminder is ticked in. As `progress` goes from 0 to 1, the circle fills from the middle, swelling a
/// little past its ring and settling back, then the tick is drawn in, short stroke first, the way a pen would.
///
/// It's drawn with the system's own symbols, so it's exactly `circle` at 0 and `checkmark.circle.fill` at 1. In
/// between, the filled circle is laid over the ticked one, and the tick is uncovered along the path a pen would take.
struct TickCircle: View, Animatable {
    static let duration = 0.45

    var progress: Double

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        // Always the same views, shown or hidden, so nothing fades in or out as the progress passes 0 or 1.
        Image(systemName: "circle")
            .opacity(progress < 1 ? 1 : 0)
            .overlay {
                ZStack {
                    Image(systemName: "checkmark.circle.fill")
                    Image(systemName: "circle.fill")
                        .mask { Self.untickedPart(drawn: Self.tickDrawn(progress)) }
                        .opacity(progress < 1 ? 1 : 0)
                }
                // One picture before it fades in. Faded separately, the tick would show through the filled circle.
                .compositingGroup()
                .scaleEffect(Self.fillScale(progress))
                .opacity(progress > 0 ? min(progress / 0.12, 1) : 0)
            }
    }

    /// Everything but the part of the tick drawn so far. A line a little wider than the tick, so it uncovers the
    /// whole of it.
    private static func untickedPart(drawn: Double) -> some View {
        Rectangle()
            .overlay {
                GeometryReader { proxy in
                    TickPath()
                        .trim(from: 0, to: drawn)
                        .stroke(style: StrokeStyle(
                            lineWidth: proxy.size.width * TickPath.width * 1.6, lineCap: .round, lineJoin: .round))
                        // Nothing at all before the pen touches down: a round cap on an empty line would be a dot.
                        .opacity(drawn > 0 ? 1 : 0)
                        .blendMode(.destinationOut)
                }
            }
            .compositingGroup()
    }

    /// How big the filling circle is: it grows from a dot, swells a little past the ring and settles back.
    static func fillScale(_ progress: Double) -> Double {
        let t = min(max(progress / 0.45, 0), 1) - 1
        let overshoot = 1.70158
        return 0.3 + 0.7 * (1 + (overshoot + 1) * t * t * t + overshoot * t * t)
    }

    /// How much of the tick is drawn. It starts as the circle is filling, and eases in and out.
    static func tickDrawn(_ progress: Double) -> Double {
        let t = min(max((progress - 0.3) / 0.6, 0), 1)
        return t * t * (3 - 2 * t)
    }
}

/// The middle of the tick in `checkmark.circle.fill`, from its short end through the bottom to its long end, in
/// proportions of the symbol's frame, measured from the symbol itself.
struct TickPath: Shape {
    /// The tick's thickness, as a proportion of the frame's width.
    static let width = 0.068

    func path(in rect: CGRect) -> Path {
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: point(0.335, 0.525))
        path.addLine(to: point(0.456, 0.675))
        path.addLine(to: point(0.658, 0.349))
        return path
    }
}

/// Draws text with a line through it as far as `progress` has got: along the first line, then the next.
@available(iOS 18.0, *)
struct StrikeThrough: TextRenderer {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let total = layout.reduce(0) { $0 + $1.typographicBounds.width }
        var left = total * min(max(progress, 0), 1)
        for line in layout {
            context.draw(line)
            let bounds = line.typographicBounds
            let length = min(left, bounds.width)
            left -= length
            guard length > 0 else { continue }
            // Through the middle of the small letters, a little heavier than a typed strikethrough, like a pen.
            let thickness = max(1.5, bounds.ascent * 0.09)
            let middle = bounds.origin.y - bounds.ascent * 0.3
            // Right to left, the line starts at the right.
            let rightToLeft = line.first?.layoutDirection == .rightToLeft
            let x = rightToLeft ? bounds.origin.x + bounds.width - length : bounds.origin.x
            let stroke = CGRect(x: x, y: middle - thickness / 2, width: length, height: thickness)
            context.fill(Path(roundedRect: stroke, cornerRadius: thickness / 2), with: .foreground)
        }
    }
}

extension Text {
    /// The line through a done reminder, drawn along the text as it's struck. iOS 17 can't draw it bit by bit, so
    /// there it's a plain strikethrough that fades in.
    @ViewBuilder func struck(_ isStruck: Bool) -> some View {
        if #available(iOS 18.0, *) {
            textRenderer(StrikeThrough(progress: isStruck ? 1 : 0))
        } else {
            strikethrough(isStruck)
        }
    }
}

/// A row struck off the list slides on the way the line went and fades. It stays out of sight while the list moves
/// it, until it fades in where it lands.
struct StrikeAway: ViewModifier {
    let phase: StrikePhase?

    func body(content: Content) -> some View {
        content
            .offset(x: phase == .gone ? 40 : 0)
            .opacity(phase == .gone || phase == .landing ? 0 : 1)
    }
}

/// A row marked done drops down and back, as if falling away behind the list, and fades out. A reopened one starts
/// there and rises back.
struct FallAway: ViewModifier {
    static let duration = 0.45
    let isFalling: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(isFalling ? 0.85 : 1, anchor: .top)
            .rotation3DEffect(.degrees(isFalling ? 35 : 0), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.6)
            .offset(y: isFalling ? 24 : 0)
            .opacity(isFalling ? 0 : 1)
    }
}
