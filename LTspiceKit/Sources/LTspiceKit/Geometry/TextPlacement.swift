import CoreGraphics

/// LTspice text justification. The V* variants are vertical text reading bottom-to-top.
public enum Justification: String, CaseIterable, Sendable {
    case left = "Left", right = "Right", center = "Center", top = "Top", bottom = "Bottom"
    case vLeft = "VLeft", vRight = "VRight", vCenter = "VCenter", vTop = "VTop", vBottom = "VBottom"
    case invisible = "Invisible"

    public init?(token: String) {
        let lowered = token.lowercased()
        guard let match = Justification.allCases.first(where: { $0.rawValue.lowercased() == lowered }) else {
            return nil
        }
        self = match
    }

    public var isVertical: Bool {
        switch self {
        case .vLeft, .vRight, .vCenter, .vTop, .vBottom: true
        default: false
        }
    }

    /// Position of the anchor along the reading direction.
    enum Along { case start, middle, end }
    /// Position of the anchor across the reading direction.
    enum Across { case up, middle, down }

    var along: Along {
        switch self {
        case .left, .vLeft: .start
        case .right, .vRight: .end
        default: .middle
        }
    }

    var across: Across {
        switch self {
        case .top, .vTop: .up
        case .bottom, .vBottom: .down
        default: .middle
        }
    }

    static func make(vertical: Bool, along: Along, across: Across) -> Justification {
        switch (along, across) {
        case (.start, _): vertical ? .vLeft : .left
        case (.end, _): vertical ? .vRight : .right
        case (.middle, .up): vertical ? .vTop : .top
        case (.middle, .down): vertical ? .vBottom : .bottom
        case (.middle, .middle): vertical ? .vCenter : .center
        }
    }

    /// Direction (in the unrotated frame) in which the text box extends away from its anchor.
    /// Pin labels are offset from the pin along this direction.
    var extensionDirection: Point {
        switch self {
        case .left: Point(1, 0)
        case .right: Point(-1, 0)
        case .top: Point(0, 1)
        case .bottom: Point(0, -1)
        case .vLeft: Point(0, -1)
        case .vRight: Point(0, 1)
        case .vTop: Point(1, 0)
        case .vBottom: Point(-1, 0)
        case .center, .vCenter, .invisible: Point(0, 0)
        }
    }

    /// Justification after placing the text in a symbol with `orientation`.
    ///
    /// LTspice never draws text upside down or mirrored. The text keeps the screen area the
    /// rotated text would cover, but is redrawn either horizontal (left-to-right) or vertical
    /// (bottom-to-top), with the justification flipped to match.
    public func placed(in orientation: Orientation) -> Justification {
        if self == .invisible { return self }
        let reading = isVertical ? Point(0, -1) : Point(1, 0)
        let up = isVertical ? Point(-1, 0) : Point(0, -1)
        let newReading = orientation.apply(reading)
        let newUp = orientation.apply(up)
        let vertical = newReading.x == 0
        let targetReading = vertical ? Point(0, -1) : Point(1, 0)
        let targetUp = vertical ? Point(-1, 0) : Point(0, -1)
        let flipReading = newReading.x * targetReading.x + newReading.y * targetReading.y < 0
        let flipUp = newUp.x * targetUp.x + newUp.y * targetUp.y < 0

        var along = along
        if flipReading {
            along = along == .start ? .end : (along == .end ? .start : .middle)
        }
        var across = across
        if flipUp {
            across = across == .up ? .down : (across == .down ? .up : .middle)
        }
        return Justification.make(vertical: vertical, along: along, across: across)
    }
}

/// Pin label justification from `.asy` PIN lines (NONE hides the label).
public enum PinJustification: Sendable, Equatable {
    case none
    case text(Justification)

    public init(token: String) {
        let lowered = token.lowercased()
        if lowered == "none" {
            self = .none
        } else if let justification = Justification(token: lowered), justification != .invisible,
                  justification != .center, justification != .vCenter {
            self = .text(justification)
        } else {
            self = .none
        }
    }
}
