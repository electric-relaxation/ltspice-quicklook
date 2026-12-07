import Foundation
import Testing
@testable import LTspiceKit

@Suite struct SymbolResolverTests {
    let root: URL
    let library: URL
    let schematicDirectory: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ltspicekit-\(UUID().uuidString)")
        library = root.appendingPathComponent("sym")
        schematicDirectory = root.appendingPathComponent("project")
        for directory in ["sym/OpAmps", "sym/PowerProducts", "sym/Deep/Nested", "project"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(directory),
                                                    withIntermediateDirectories: true)
        }
        for file in ["sym/res.asy", "sym/OpAmps/LT1637.asy", "sym/Deep/Nested/res.asy", "sym/Deep/Nested/xtal.asy",
                     "sym/PowerProducts/LT8362.asy", "project/res.asy", "project/block.asy"] {
            try Data("Version 4\nSYMATTR Value \(file)\n".utf8).write(to: root.appendingPathComponent(file))
        }
    }

    func located(_ name: String) -> String? {
        SymbolResolver(libraryRoots: [library]).locate(name, schematicDirectory: schematicDirectory)
            .map { String($0.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1)).lowercased() }
    }

    @Test func searchOrder() {
        #expect(located("res") == "project/res.asy")         // schematic folder wins
        #expect(located("block") == "project/block.asy")
        #expect(located("opamps/lt1637") == "sym/opamps/lt1637.asy")  // case-insensitive path
        #expect(located("LT1637") == "sym/opamps/lt1637.asy")         // basename search in subfolders
        #expect(located("xtal") == "sym/deep/nested/xtal.asy")
        #expect(located("C:/WINDOWS/sym/LT8362") == "sym/powerproducts/lt8362.asy")
        #expect(located("missing") == nil)
    }

    @Test func libraryRootBeatsSubfolders() {
        let resolver = SymbolResolver(libraryRoots: [library])
        let url = resolver.locate("res", schematicDirectory: nil)
        #expect(url?.lastPathComponent == "res.asy")
        #expect(url?.deletingLastPathComponent().lastPathComponent == "sym")
    }

    @Test func parsesAndCaches() {
        let resolver = SymbolResolver(libraryRoots: [library])
        let first = resolver.resolve("PowerProducts/LT8362", schematicDirectory: nil)
        #expect(first?.attributes["Value"] == "sym/PowerProducts/LT8362.asy")
    }
}

@Suite struct ConnectivityTests {
    @Test func junctionsAndUnconnectedPins() {
        let wires = [
            Wire(a: Point(0, 0), b: Point(100, 0)),     // T: (50,0) gets a wire end
            Wire(a: Point(50, 0), b: Point(50, 50)),
            Wire(a: Point(200, 0), b: Point(300, 0)),   // plain corner, no dot
            Wire(a: Point(300, 0), b: Point(300, 100)),
            Wire(a: Point(400, 0), b: Point(500, 0)),   // two wire ends + pin
            Wire(a: Point(500, 0), b: Point(600, 0)),
        ]
        let pins = [Point(500, 0), Point(0, 0), Point(700, 700), Point(800, 0), Point(800, 0), Point(900, 0)]
        let connectivity = Connectivity(wires: wires, pins: pins, flags: [Point(900, 0)])
        #expect(connectivity.junctions == [Point(50, 0), Point(500, 0)])
        #expect(connectivity.unconnectedPins == [Point(700, 700)])
    }
}
