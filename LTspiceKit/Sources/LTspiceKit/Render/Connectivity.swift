import Foundation

/// Works out where LTspice draws junction squares and the open squares on unconnected pins and flags.
public struct Connectivity {
    public var junctions: [Point] = []
    public var unconnectedPins: [Point] = []

    public init(wires: [Wire], pins: [Point], flags: [Point]) {
        var wireEnds: [Point: Int] = [:]
        for wire in wires where wire.a != wire.b {
            wireEnds[wire.a, default: 0] += 1
            wireEnds[wire.b, default: 0] += 1
        }
        var pinCounts: [Point: Int] = [:]
        for pin in pins { pinCounts[pin, default: 0] += 1 }
        let flagSet = Set(flags)
        let index = WireIndex(wires)

        // A point lying inside a wire (not at its ends) connects to both halves of it.
        var candidates = Set(wireEnds.keys)
        candidates.formUnion(pinCounts.keys)
        for point in candidates {
            let count = wireEnds[point, default: 0] + pinCounts[point, default: 0] + 2 * index.interiorHits(point)
            if count >= 3 { junctions.append(point) }
        }
        junctions.sort { ($0.y, $0.x) < ($1.y, $1.x) }

        for (pin, count) in pinCounts {
            let connected = count > 1 || wireEnds[pin] != nil || flagSet.contains(pin) || index.interiorHits(pin) > 0
            if !connected { unconnectedPins.append(pin) }
        }
        // Flags that touch nothing get the same open square.
        for flag in flagSet where wireEnds[flag] == nil && pinCounts[flag] == nil && index.interiorHits(flag) == 0 {
            unconnectedPins.append(flag)
        }
        unconnectedPins.sort { ($0.y, $0.x) < ($1.y, $1.x) }
    }
}

/// Buckets wires so "is this point inside a wire?" is cheap.
struct WireIndex {
    private var horizontal: [Int: [(Int, Int)]] = [:]
    private var vertical: [Int: [(Int, Int)]] = [:]
    private var diagonal: [Wire] = []

    init(_ wires: [Wire]) {
        for wire in wires where wire.a != wire.b {
            if wire.a.y == wire.b.y {
                horizontal[wire.a.y, default: []].append((min(wire.a.x, wire.b.x), max(wire.a.x, wire.b.x)))
            } else if wire.a.x == wire.b.x {
                vertical[wire.a.x, default: []].append((min(wire.a.y, wire.b.y), max(wire.a.y, wire.b.y)))
            } else {
                diagonal.append(wire)
            }
        }
    }

    /// Whether `p` lies strictly inside a vertical wire.
    func liesOnVerticalWire(_ p: Point) -> Bool {
        (vertical[p.x] ?? []).contains { lo, hi in lo < p.y && p.y < hi }
    }

    /// Number of wires passing through `p` strictly between their endpoints.
    func interiorHits(_ p: Point) -> Int {
        var hits = 0
        for (lo, hi) in horizontal[p.y] ?? [] where lo < p.x && p.x < hi { hits += 1 }
        for (lo, hi) in vertical[p.x] ?? [] where lo < p.y && p.y < hi { hits += 1 }
        for wire in diagonal where wire.a != p && wire.b != p {
            let cross = (wire.b.x - wire.a.x) * (p.y - wire.a.y) - (wire.b.y - wire.a.y) * (p.x - wire.a.x)
            guard cross == 0 else { continue }
            let within = min(wire.a.x, wire.b.x) <= p.x && p.x <= max(wire.a.x, wire.b.x)
                && min(wire.a.y, wire.b.y) <= p.y && p.y <= max(wire.a.y, wire.b.y)
            if within { hits += 1 }
        }
        return hits
    }
}
