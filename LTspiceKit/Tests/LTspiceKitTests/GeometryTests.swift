import CoreGraphics
import Testing
@testable import LTspiceKit

@Suite struct OrientationTests {
    @Test(arguments: [
        (Orientation.r0, Point(3, 5)), (.r90, Point(-5, 3)), (.r180, Point(-3, -5)), (.r270, Point(5, -3)),
        (.m0, Point(-3, 5)), (.m90, Point(5, 3)), (.m180, Point(3, -5)), (.m270, Point(-5, -3)),
    ])
    func mapsLocalPoint(orientation: Orientation, expected: Point) {
        #expect(orientation.apply(Point(3, 5)) == expected)
        let transformed = CGPoint(x: 3, y: 5).applying(orientation.transform(origin: Point(100, 200)))
        #expect(transformed == CGPoint(x: expected.x + 100, y: expected.y + 200))
    }
}

@Suite struct UprightTextTests {
    typealias J = Justification
    /// Expected results for sources [Left, Right, Top, Bottom, Center, VLeft, VRight, VTop, VBottom, VCenter].
    static let table: [(Orientation, [J])] = [
        (.r0, [.left, .right, .top, .bottom, .center, .vLeft, .vRight, .vTop, .vBottom, .vCenter]),
        (.r90, [.vRight, .vLeft, .vBottom, .vTop, .vCenter, .left, .right, .top, .bottom, .center]),
        (.r180, [.right, .left, .bottom, .top, .center, .vRight, .vLeft, .vBottom, .vTop, .vCenter]),
        (.r270, [.vLeft, .vRight, .vTop, .vBottom, .vCenter, .right, .left, .bottom, .top, .center]),
        (.m0, [.right, .left, .top, .bottom, .center, .vLeft, .vRight, .vBottom, .vTop, .vCenter]),
        (.m90, [.vRight, .vLeft, .vTop, .vBottom, .vCenter, .right, .left, .top, .bottom, .center]),
        (.m180, [.left, .right, .bottom, .top, .center, .vRight, .vLeft, .vTop, .vBottom, .vCenter]),
        (.m270, [.vLeft, .vRight, .vBottom, .vTop, .vCenter, .left, .right, .bottom, .top, .center]),
    ]
    static let sources: [J] = [.left, .right, .top, .bottom, .center, .vLeft, .vRight, .vTop, .vBottom, .vCenter]

    @Test(arguments: table)
    func matchesLTspice(orientation: Orientation, expected: [J]) {
        #expect(Self.sources.map { $0.placed(in: orientation) } == expected)
    }

    @Test func invisibleStaysInvisible() {
        #expect(J.invisible.placed(in: .r90) == .invisible)
    }

    @Test func pinLabelOffsetsPointIntoTheBox() {
        #expect(J.left.extensionDirection == Point(1, 0))
        #expect(J.top.extensionDirection == Point(0, 1))
        #expect(J.vLeft.extensionDirection == Point(0, -1))
        #expect(J.vTop.extensionDirection == Point(1, 0))
    }
}

@Suite struct TextLayoutTests {
    /// Geneva 22: ascent 22, descent 5.5. LTspice centers Left text's line box on the anchor.
    @Test func anchorsFollowFontBox() {
        func layout(_ justification: Justification) -> TextLayout {
            TextLayout(item: TextItem(lines: ["R1"], anchor: CGPoint(x: 100, y: 200), justification: justification,
                                      sizeIndex: 2, role: .componentText), fontName: "Geneva")
        }
        let left = layout(.left)
        #expect(abs(left.bounds.midY - 200) < 0.01)
        #expect(abs(left.bounds.minX - 100) < 0.01)
        #expect(abs(layout(.top).bounds.minY - 200) < 0.01)
        #expect(abs(layout(.bottom).bounds.maxY - 200) < 0.01)
        #expect(abs(layout(.right).bounds.maxX - 100) < 0.01)
        let vertical = layout(.vLeft)
        #expect(abs(vertical.bounds.maxY - 200) < 0.01)
        // LTspice draws vertical text half a descent (2.75 units) right of the box-centered position.
        #expect(abs(vertical.bounds.midX - 102.75) < 0.01)
        #expect(vertical.bounds.height > vertical.bounds.width)
    }
}
