import CoreGraphics
import Foundation
import Testing
@testable import LTspiceKit

/// Behaviors measured from LTspice 17.2.4 screenshots (see docs/rendering-notes.md).
@Suite struct SceneTests {
    func scene(_ text: String, symbols: [String: String] = [:]) throws -> SchematicScene {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("scene-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, body) in symbols {
            try Data(body.utf8).write(to: directory.appendingPathComponent(name + ".asy"))
        }
        let url = directory.appendingPathComponent("test.asc")
        try Data(text.utf8).write(to: url)
        return SchematicScene.build(document: try ASCParser.parse(contentsOf: url), schematicURL: url,
                                    resolver: SymbolResolver(libraryRoots: []))
    }

    func label(_ scene: SchematicScene, _ name: String) -> TextItem? {
        scene.texts.first { $0.lines == [name] }
    }

    @Test func netLabelsRunAwayFromTheirWire() throws {
        let s = try scene("""
            WIRE 64 32 160 32
            FLAG 64 32 LEFTOF
            WIRE 0 0 64 0
            FLAG 64 0 RIGHTOF
            WIRE 224 0 224 64
            FLAG 224 64 BELOW
            WIRE 300 0 300 64
            FLAG 300 0 ABOVE
            FLAG 400 32 FREE
            WIRE 0 128 160 128
            FLAG 96 128 MIDH
            WIRE 500 0 500 160
            FLAG 500 80 MIDV
            """)
        #expect(label(s, "LEFTOF")?.justification == .right)
        #expect(label(s, "RIGHTOF")?.justification == .left)
        #expect(label(s, "BELOW")?.justification == .vRight)
        #expect(label(s, "ABOVE")?.justification == .vLeft)
        #expect(label(s, "FREE")?.justification == .bottom)
        #expect(label(s, "MIDH")?.justification == .bottom)
        #expect(label(s, "MIDV")?.justification == .vBottom)
        #expect(label(s, "LEFTOF")?.anchor == CGPoint(x: 64, y: 32))
        // Only the free flag touches nothing.
        #expect(s.unconnectedPoints == [Point(400, 32)])
    }

    @Test func labelOnPinPointsAwayFromSymbolBody() throws {
        let s = try scene("""
            SYMBOL r 0 0 R0
            FLAG 16 16 TOP
            """, symbols: ["r": "LINE Normal 16 16 16 96\nPIN 16 16 NONE 0\nPIN 16 96 NONE 0\n"])
        #expect(label(s, "TOP")?.justification == .vLeft)
        #expect(s.unconnectedPoints == [Point(16, 96)])
    }

    @Test func microSignInComponentValuesOnly() {
        #expect(SchematicScene.displayValue("10u") == "10µ")
        #expect(SchematicScene.displayValue("10uF") == "10µF")
        #expect(SchematicScene.displayValue("1u5") == "1µ5")
        #expect(SchematicScene.displayValue("10U") == "10µ")
        #expect(SchematicScene.displayValue("u1") == "u1")
        #expect(SchematicScene.displayValue("Ru0") == "Ru0")
    }

    @Test func onlySubcircuitRectanglesAreFilled() throws {
        let box = "RECTANGLE Normal 0 0 32 32\nPIN 0 16 NONE 0\n"
        let s = try scene("SYMBOL plain 0 0 R0\nSYMBOL sub 100 0 R0\n",
                          symbols: ["plain": box, "sub": box + "SYMATTR Prefix X\n"])
        #expect(s.shapes.filter { $0.fill == .componentFill }.count == 1)
    }

    @Test func logosReplaceText() throws {
        let s = try scene("SYMBOL ic 0 0 R90\n", symbols: ["ic": "TEXT 0 0 Center 2 LT\nTEXT 0 40 Center 2 ADI\nTEXT 0 80 Left 2 X\n"])
        #expect(s.shapes.filter { $0.fillColor != nil }.count == 2)
        #expect(s.texts.map(\.lines) == [["X"]])
    }

    @Test func emptyDataFlagShowsQuestionMarks() throws {
        let s = try scene("DATAFLAG 352 304 \"\"\n")
        #expect(s.texts.first?.lines == ["???"])
        #expect(s.texts.first?.role == .wire)
    }

    @Test func groundPointsAwayFromWire() throws {
        let s = try scene("WIRE 256 32 320 32\nFLAG 256 32 0\n")
        let box = try #require(s.shapes.last).path.boundingBoxOfPath
        #expect(box == CGRect(x: 242, y: 18, width: 14, height: 28))
    }
}
