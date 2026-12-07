import Foundation
import Testing
@testable import LTspiceKit

@Suite struct TextDecodingTests {
    @Test func asciiAndCRLF() {
        #expect(TextDecoding.decode(Data("Version 4\r\nSHEET 1 880 680\r\n".utf8)) == "Version 4\nSHEET 1 880 680\n")
    }

    @Test func cp1252Micro() {
        let data = Data("SYMATTR Value 1".utf8) + Data([0xB5]) + Data("\n".utf8)
        #expect(TextDecoding.decode(data) == "SYMATTR Value 1µ\n")
    }

    @Test func utf16LittleEndianWithoutBOM() {
        let data = "Version 4\nSYMATTR Value 4.7µ\n".data(using: .utf16LittleEndian)!
        #expect(data.prefix(2) == Data([0x56, 0x00]))
        #expect(TextDecoding.decode(data) == "Version 4\nSYMATTR Value 4.7µ\n")
    }

    @Test func utf8AndBOMs() {
        #expect(TextDecoding.decode(Data("TEXT 0 0 Left 2 ;10Ω\n".utf8)) == "TEXT 0 0 Left 2 ;10Ω\n")
        #expect(TextDecoding.decode(Data([0xEF, 0xBB, 0xBF]) + Data("WIRE".utf8)) == "WIRE")
        #expect(TextDecoding.decode(Data([0xFF, 0xFE]) + "WIRE".data(using: .utf16LittleEndian)!) == "WIRE")
    }
}

@Suite struct ASCParserTests {
    func parse(_ text: String) -> ASCDocument { ASCParser.parse(data: Data(text.utf8)) }

    @Test func symbolWithWindowsAndAttributes() {
        let document = parse("""
            Version 4
            SHEET 1 880 680
            WIRE 256 -64 256 -80
            SYMBOL Res 560 272 R90
            WINDOW 0 0 56 VBottom 2
            WINDOW 3 32 56 VTop 2
            SYMATTR InstName R4
            SYMATTR Value 11.5k
            SYMATTR SpiceLine ""
            FLAG 256 304 0
            """)
        #expect(document.sheetSize == Point(880, 680))
        #expect(document.wires == [Wire(a: Point(256, -64), b: Point(256, -80))])
        let symbol = try! #require(document.symbols.first)
        #expect(symbol.name == "Res")
        #expect(symbol.position == Point(560, 272))
        #expect(symbol.orientation == .r90)
        #expect(symbol.windows[0] == WindowSpec(position: Point(0, 56), justification: .vBottom, size: 2))
        #expect(symbol.windows[3]?.justification == .vTop)
        #expect(symbol.attributes["InstName"] == "R4")
        #expect(symbol.attributes["Value"] == "11.5k")
        #expect(symbol.attributes["SpiceLine"] == "")
        #expect(document.flags == [Flag(position: Point(256, 304), name: "0")])
    }

    @Test func symbolNamesWithPathsAndSpaces() {
        let document = parse("""
            SYMBOL opamps\\\\LT1637 144 224 R0
            SYMBOL PowerProducts/LT8362 208 352 M90
            SYMBOL nmos\\ robin 0 0 R270
            SYMBOL my part 16 32 M0
            """)
        #expect(document.symbols.map(\.name) == ["opamps/LT1637", "PowerProducts/LT8362", "nmos robin", "my part"])
        #expect(document.symbols.map(\.orientation) == [.r0, .m90, .r270, .m0])
        #expect(document.symbols[3].position == Point(16, 32))
    }

    @Test func textKindsAndLines() {
        let document = parse("""
            TEXT -184 120 Left 2 !.tran 10m
            text -184 96 VLeft 0 ;Simple RC\\ncircuit
            TEXT 0 0 Bottom 2 !;.step param R 1 2 1\\n.param Rc=47k
            TEXT 1 2 Center 3 old style comment
            """)
        #expect(document.texts.count == 4)
        #expect(document.texts[0].kind == .directive)
        #expect(document.texts[0].lines == [".tran 10m"])
        #expect(document.texts[1].kind == .comment)
        #expect(document.texts[1].justification == .vLeft)
        #expect(document.texts[1].size == 0)
        #expect(document.texts[1].lines == ["Simple RC", "circuit"])
        #expect(document.texts[2].kind == .directive)
        #expect(document.texts[2].lines == [";.step param R 1 2 1", ".param Rc=47k"])
        #expect(document.texts[3].kind == .comment)
        #expect(document.texts[3].lines == ["old style comment"])
    }

    @Test func shapesPortsAndDataFlags() {
        let document = parse("""
            LINE Normal 0 0 64 0 2
            RECTANGLE Wide -16 -16 16 16
            CIRCLE Normal -2400 -272 -3088 -624 2
            ARC Normal -16 36 48 100 32 40 0 40
            IOPIN 16 32 In
            IOPIN 16 48 BiDir
            DATAFLAG 100 200 ""
            BUSTAP 0 0 16 16
            """)
        #expect(document.shapes.count == 4)
        #expect(document.shapes[0] == Shape(kind: .line(Point(0, 0), Point(64, 0)), wide: false, lineStyle: 2))
        #expect(document.shapes[1].wide)
        #expect(document.shapes[2].lineStyle == 2)
        #expect(document.shapes[3].kind == .arc(Point(-16, 36), Point(48, 100), start: Point(32, 40), end: Point(0, 40)))
        #expect(document.ioPins.map(\.direction) == [.input, .bidirectional])
        #expect(document.dataFlags == [DataFlag(position: Point(100, 200), expression: "")])
        #expect(document.busTaps.count == 1)
    }
}

@Suite struct ASYParserTests {
    @Test func pinsWindowsAndText() {
        let symbol = ASYParser.parse(data: Data("""
            Version 4
            SymbolType CELL
            RECTANGLE Normal -160 -208 160 208
            TEXT 0 0 Center 2 LT
            WINDOW 0 0 -96 Center 2
            SYMATTR Value LT8362
            PIN -160 -144 LEFT 8
            PINATTR PinName EN/UVLO
            PINATTR SpiceOrder 1
            PIN 0 208 BOTTOM 8
            PIN 16 16 NONE 0
            PINATTR PinName A
            """.utf8))
        #expect(symbol.symbolType == "CELL")
        #expect(symbol.shapes.count == 1)
        #expect(symbol.texts == [SymbolText(position: Point(0, 0), justification: .center, size: 2, text: "LT")])
        #expect(symbol.windows[0]?.justification == .center)
        #expect(symbol.attributes["Value"] == "LT8362")
        #expect(symbol.pins.count == 3)
        #expect(symbol.pins[0].name == "EN/UVLO")
        #expect(symbol.pins[0].spiceOrder == 1)
        #expect(symbol.pins[0].justification == .text(.left))
        #expect(symbol.pins[0].offset == 8)
        #expect(symbol.pins[1].name == "")
        #expect(symbol.pins[1].justification == .text(.bottom))
        #expect(symbol.pins[2].justification == PinJustification.none)
    }
}
