import CoreGraphics

/// Integer point in LTspice schematic units (y grows downward).
public struct Point: Hashable, Sendable {
    public var x: Int
    public var y: Int

    public init(_ x: Int, _ y: Int) {
        self.x = x
        self.y = y
    }

    public static func + (a: Point, b: Point) -> Point { Point(a.x + b.x, a.y + b.y) }

    public var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

/// Symbol placement: R = rotate (clockwise on screen), M = rotate then mirror x.
public enum Orientation: String, CaseIterable, Sendable {
    case r0 = "R0", r90 = "R90", r180 = "R180", r270 = "R270"
    case m0 = "M0", m90 = "M90", m180 = "M180", m270 = "M270"

    public init?(token: String) {
        self.init(rawValue: token.uppercased())
    }

    public var isMirrored: Bool {
        switch self {
        case .m0, .m90, .m180, .m270: true
        default: false
        }
    }

    /// Linear part as (a, b, c, d) mapping (x, y) → (a·x + b·y, c·x + d·y).
    private var matrix: (Int, Int, Int, Int) {
        switch self {
        case .r0: (1, 0, 0, 1)        // (x, y)
        case .r90: (0, -1, 1, 0)      // (−y, x)
        case .r180: (-1, 0, 0, -1)    // (−x, −y)
        case .r270: (0, 1, -1, 0)     // (y, −x)
        case .m0: (-1, 0, 0, 1)       // (−x, y)
        case .m90: (0, 1, 1, 0)       // (y, x)
        case .m180: (1, 0, 0, -1)     // (x, −y)
        case .m270: (0, -1, -1, 0)    // (−y, −x)
        }
    }

    public func apply(_ p: Point) -> Point {
        let (a, b, c, d) = matrix
        return Point(a * p.x + b * p.y, c * p.x + d * p.y)
    }

    public func apply(_ p: CGPoint) -> CGPoint {
        let (a, b, c, d) = matrix
        return CGPoint(x: CGFloat(a) * p.x + CGFloat(b) * p.y, y: CGFloat(c) * p.x + CGFloat(d) * p.y)
    }

    /// Transform taking symbol-local coordinates to schematic coordinates for a symbol at `origin`.
    public func transform(origin: Point) -> CGAffineTransform {
        let (a, b, c, d) = matrix
        return CGAffineTransform(a: CGFloat(a), b: CGFloat(c), c: CGFloat(b), d: CGFloat(d),
                                 tx: CGFloat(origin.x), ty: CGFloat(origin.y))
    }
}
