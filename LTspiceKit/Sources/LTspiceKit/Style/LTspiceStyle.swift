import CoreGraphics
import CoreText
import Foundation

/// Reads LTspice's colors (stored as Windows COLORREF 0x00BBGGRR in the app's preferences).
public enum LTspicePreferences {
    public static let domainName = "com.analog.LTspice.App"

    public static func integer(_ key: String) -> Int? {
        guard let value = CFPreferencesCopyAppValue(key as CFString, domainName as CFString) else { return nil }
        return (value as? NSNumber)?.intValue
    }

    static func color(_ key: String, default fallback: Int) -> CGColor {
        colorFromCOLORREF(integer(key) ?? fallback)
    }

    static func colorFromCOLORREF(_ value: Int) -> CGColor {
        let r = CGFloat(value & 0xFF) / 255
        let g = CGFloat((value >> 8) & 0xFF) / 255
        let b = CGFloat((value >> 16) & 0xFF) / 255
        // LTspice builds device-RGB colors, which macOS displays as sRGB.
        return CGColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }
}

/// Colors, fonts and line settings for drawing schematics.
public struct SchematicStyle: @unchecked Sendable {
    public enum Role: Int, CaseIterable {
        case wire = 0, junction, componentBody, flagGraphic, componentFill, componentText, flagText
        case directiveText, commentText, unconnectedPin, highlight, grid, background
    }

    /// LTspice 17.2.4 built-in defaults (from the binary), as COLORREF.
    public static let defaultColorRefs: [Int] = [
        0xFF0000, 0xFF0000, 0xFF0000, 0xFF0000, 0xC0FFFF, 0x000000, 0x000000,
        0x000000, 0xC80000, 0xFF0000, 0x00FFFF, 0x000000, 0xC0C0C0,
    ]

    public var colors: [CGColor]
    /// Screen line width in points (LTspice "SchPenWidth"); lines stay this wide at any zoom.
    /// "Wide" shapes are drawn at the same width.
    public var penWidth: CGFloat
    public var fontName = "Geneva"

    public init(colors: [CGColor], penWidth: CGFloat) {
        self.colors = colors
        self.penWidth = penWidth
    }

    public static var standard: SchematicStyle {
        SchematicStyle(colors: defaultColorRefs.map(LTspicePreferences.colorFromCOLORREF), penWidth: 1)
    }

    /// The user's LTspice colors, falling back to the defaults for missing keys.
    public static func fromPreferences() -> SchematicStyle {
        let colors = defaultColorRefs.enumerated().map { index, fallback in
            LTspicePreferences.color("SchematicColor\(index)", default: fallback)
        }
        let pen = LTspicePreferences.integer("SchPenWidth").map { CGFloat(max(1, $0)) } ?? 1
        return SchematicStyle(colors: colors, penWidth: pen)
    }

    public func color(_ role: Role) -> CGColor { colors[role.rawValue] }

    /// Font size in schematic units for an LTspice size index (index 2 is the default, 22 units).
    public static func fontSize(index: Int) -> CGFloat {
        let multipliers: [CGFloat] = [0.625, 1, 1.5, 2, 2.5, 3.5, 5, 7]
        let clamped = min(max(index, 0), multipliers.count - 1)
        return 22 * multipliers[clamped] * 2 / 3
    }

    public func font(sizeIndex: Int) -> CTFont {
        CTFontCreateWithName(fontName as CFString, Self.fontSize(index: sizeIndex), nil)
    }

    /// Dash patterns in screen points for line styles 1–4.
    public static func dashPattern(style: Int) -> [CGFloat]? {
        switch style {
        case 1: [8, 3]
        case 2: [3, 3]
        case 3: [8, 3, 3, 3]
        case 4: [8, 3, 3, 3, 3, 3]
        default: nil
        }
    }
}
