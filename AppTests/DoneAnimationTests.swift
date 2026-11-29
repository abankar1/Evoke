import SwiftUI
import Testing
@testable import Evoke

@MainActor
struct DoneAnimationTests {
    /// A view drawn large in black, as how opaque each pixel is.
    private struct Picture: Equatable {
        let width: Int
        let height: Int
        let alpha: [UInt8]

        /// The share of pixels that are clearly different, not just softened differently at an edge.
        func difference(from other: Picture) -> Double {
            guard width == other.width, height == other.height else { return 1 }
            let different = zip(alpha, other.alpha).count { abs(Int($0) - Int($1)) > 128 }
            return Double(different) / Double(alpha.count)
        }
    }

    private func picture(_ view: some View) throws -> Picture {
        let renderer = ImageRenderer(content: view.font(.system(size: 200)).foregroundStyle(.black))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        var alpha = [UInt8](repeating: 0, count: image.width * image.height)
        let drawn = alpha.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        try #require(drawn)
        return Picture(width: image.width, height: image.height, alpha: alpha)
    }

    @Test func theCircleStartsOpenAndEndsAsTheSystemsTickedCircle() throws {
        #expect(try picture(TickCircle(progress: 0)).difference(from: picture(Image(systemName: "circle"))) == 0)
        #expect(try picture(TickCircle(progress: 1)).difference(from: picture(Image(systemName: "checkmark.circle.fill"))) == 0)
    }

    /// The pen's path is measured from the symbol, so once it has drawn the whole tick, it has uncovered all of the
    /// symbol's tick and no more. Otherwise the tick would jump as the drawing gives way to the symbol.
    @Test func theDrawnTickLandsExactlyOnTheSymbolsTick() throws {
        let ticked = try picture(Image(systemName: "checkmark.circle.fill"))
        #expect(try picture(TickCircle(progress: 0.95)).difference(from: ticked) < 0.001)
    }

    @Test func halfwayTheTickIsPartlyDrawn() throws {
        let halfway = try picture(TickCircle(progress: 0.6))
        #expect(try halfway.difference(from: picture(Image(systemName: "checkmark.circle.fill"))) > 0.005)
        #expect(try halfway.difference(from: picture(Image(systemName: "circle.fill"))) > 0.005)
    }

    @Test func theCircleSwellsALittlePastItsRingThenSettles() {
        let sizes = stride(from: 0.0, through: 1, by: 0.01).map(TickCircle.fillScale)
        #expect(abs((sizes.first ?? 0) - 0.3) < 1e-9)
        #expect(abs((sizes.last ?? 0) - 1) < 1e-9)
        #expect((1.04...1.1).contains(sizes.max() ?? 0))
        #expect(TickCircle.tickDrawn(0.3) == 0)
        #expect(TickCircle.tickDrawn(0.9) == 1)
    }

    /// Every iOS shows a struck title with a line through it: drawn by StrikeThrough from iOS 18, and as a plain
    /// strikethrough before that.
    @Test func aStruckTitleHasALineThroughIt() throws {
        let title = Text("Water the plants")
        #expect(try picture(title.struck(true)).difference(from: try picture(title.struck(false))) > 0)
    }

    @available(iOS 18.0, *)
    @Test func aLineThroughTheTitleIsntThereUntilItStarts() throws {
        let title = Text("Water the plants")
        let plain = try picture(title)
        #expect(try picture(title.textRenderer(StrikeThrough(progress: 0))) == plain)
        let halfway = try picture(title.textRenderer(StrikeThrough(progress: 0.5)))
        let struck = try picture(title.textRenderer(StrikeThrough(progress: 1)))
        #expect(halfway.difference(from: plain) > 0)
        #expect(struck.difference(from: halfway) > 0)
    }
}
