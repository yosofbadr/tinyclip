import CoreGraphics
import Testing
@testable import TinyClipApp

struct PanelLayoutTests {
    let area = CGRect(x: 100, y: 50, width: 800, height: 340)
    let size = CGSize(width: 300, height: 100)

    @Test func stacksUpwardsFromTheCornerThenStartsAColumn() {
        let frames = PanelLayout.arrange(Array(repeating: (size, nil), count: 5), in: area)
        #expect(frames.map(\.origin) == [
            CGPoint(x: 600, y: 50), CGPoint(x: 600, y: 162), CGPoint(x: 600, y: 274),
            CGPoint(x: 288, y: 50), CGPoint(x: 288, y: 162),
        ])
    }

    @Test func panelsStayPutAndGapsAreFilledByNewOnes() {
        let frames = PanelLayout.arrange([(size, CGPoint(x: 600, y: 162)), (size, nil)], in: area)
        #expect(frames.map(\.origin) == [CGPoint(x: 600, y: 162), CGPoint(x: 600, y: 50)])
    }

    @Test func aPanelThatGrowsMovesTheOneAbove() {
        let tall = CGSize(width: 300, height: 150)
        let frames = PanelLayout.arrange([(tall, CGPoint(x: 600, y: 50)), (size, CGPoint(x: 600, y: 162))], in: area)
        #expect(frames.map(\.origin) == [CGPoint(x: 600, y: 50), CGPoint(x: 600, y: 212)])
    }

    @Test func panelsFollowWhenTheScreenChanges() {
        let frames = PanelLayout.arrange([(size, CGPoint(x: 2000, y: 900))], in: area)
        #expect(frames.map(\.origin) == [CGPoint(x: 600, y: 50)])
    }
}
