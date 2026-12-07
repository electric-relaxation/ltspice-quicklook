import Foundation

public struct Wire: Sendable, Equatable {
    public var a: Point
    public var b: Point
}

/// FLAG: a net label at a point. The name "0" is ground.
public struct Flag: Sendable, Equatable {
    public var position: Point
    public var name: String
}

/// IOPIN: marks the FLAG at the same point as a port.
public struct IOPin: Sendable, Equatable {
    public enum Direction: String, Sendable { case input = "In", output = "Out", bidirectional = "BiDir" }
    public var position: Point
    public var direction: Direction
}

public struct SymbolInstance: Sendable {
    /// Symbol path as written in the file, with separators normalized to "/".
    public var name: String
    public var position: Point
    public var orientation: Orientation
    /// WINDOW overrides from the `.asc` (these replace the `.asy` defaults with the same number).
    public var windows: [Int: WindowSpec] = [:]
    public var attributes: [String: String] = [:]
}

public struct SchematicText: Sendable, Equatable {
    public enum Kind: Sendable { case directive, comment }
    public var position: Point
    public var justification: Justification
    public var size: Int
    /// Lines of text (a literal "\n" in the file separates lines).
    public var lines: [String]
    public var kind: Kind
}

public struct DataFlag: Sendable, Equatable {
    public var position: Point
    public var expression: String
}

/// Parsed `.asc` schematic.
public struct ASCDocument: Sendable {
    public var version = "4"
    public var sheetSize: Point?
    public var wires: [Wire] = []
    public var flags: [Flag] = []
    public var ioPins: [IOPin] = []
    public var symbols: [SymbolInstance] = []
    public var texts: [SchematicText] = []
    public var shapes: [Shape] = []
    public var dataFlags: [DataFlag] = []
    public var busTaps: [Wire] = []

    public init() {}
}
