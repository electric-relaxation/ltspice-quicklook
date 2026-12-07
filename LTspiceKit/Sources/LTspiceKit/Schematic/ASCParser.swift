import Foundation

public enum ASCParser {
    public static func parse(contentsOf url: URL) throws -> ASCDocument {
        parse(data: try Data(contentsOf: url, options: .mappedIfSafe))
    }

    public static func parse(data: Data) -> ASCDocument {
        var document = ASCDocument()
        for line in TextDecoding.lines(data) {
            let scanner = LineScanner(line)
            switch scanner.command {
            case "VERSION":
                document.version = scanner.string(1) ?? document.version
            case "SHEET":
                if let width = scanner.int(2), let height = scanner.int(3) {
                    document.sheetSize = Point(width, height)
                }
            case "WIRE":
                if let wire = parseSegment(scanner) { document.wires.append(wire) }
            case "BUSTAP":
                if let tap = parseSegment(scanner) { document.busTaps.append(tap) }
            case "FLAG":
                guard let x = scanner.int(1), let y = scanner.int(2) else { continue }
                document.flags.append(Flag(position: Point(x, y), name: scanner.rest(after: 3)))
            case "IOPIN":
                guard let x = scanner.int(1), let y = scanner.int(2) else { continue }
                let direction: IOPin.Direction = switch scanner.string(3)?.lowercased() {
                case "in", "i": .input
                case "out", "o": .output
                default: .bidirectional
                }
                document.ioPins.append(IOPin(position: Point(x, y), direction: direction))
            case "SYMBOL":
                if let symbol = parseSymbol(scanner) { document.symbols.append(symbol) }
            case "WINDOW":
                guard !document.symbols.isEmpty, let (id, spec) = ASYParser.parseWindow(scanner) else { continue }
                document.symbols[document.symbols.count - 1].windows[id] = spec
            case "SYMATTR":
                guard !document.symbols.isEmpty, let key = scanner.string(1) else { continue }
                var value = scanner.rest(after: 2)
                if value == "\"\"" { value = "" }
                document.symbols[document.symbols.count - 1].attributes[key] = value
            case "TEXT":
                if let text = parseText(scanner) { document.texts.append(text) }
            case "LINE", "RECTANGLE", "CIRCLE", "ARC":
                if let shape = Shape.parse(scanner) { document.shapes.append(shape) }
            case "DATAFLAG":
                guard let x = scanner.int(1), let y = scanner.int(2) else { continue }
                var expression = scanner.rest(after: 3)
                if expression.count >= 2, expression.hasPrefix("\""), expression.hasSuffix("\"") {
                    expression = String(expression.dropFirst().dropLast())
                }
                document.dataFlags.append(DataFlag(position: Point(x, y), expression: expression))
            default:
                break
            }
        }
        return document
    }

    static func parseSegment(_ scanner: LineScanner) -> Wire? {
        guard let x1 = scanner.int(1), let y1 = scanner.int(2),
              let x2 = scanner.int(3), let y2 = scanner.int(4) else { return nil }
        return Wire(a: Point(x1, y1), b: Point(x2, y2))
    }

    /// `SYMBOL <name> x y orientation`; the name may itself contain spaces.
    static func parseSymbol(_ scanner: LineScanner) -> SymbolInstance? {
        let tokens = scanner.tokens
        guard tokens.count >= 5,
              let x = scanner.int(tokens.count - 3), let y = scanner.int(tokens.count - 2) else { return nil }
        let orientation = Orientation(token: String(tokens[tokens.count - 1])) ?? .r0
        let rawName = tokens[1..<(tokens.count - 3)].joined(separator: " ")
        return SymbolInstance(name: normalizeSymbolName(rawName), position: Point(x, y), orientation: orientation)
    }

    /// Converts Windows (`\\` or `\`) separators to "/" and unescapes `\ ` spaces.
    public static func normalizeSymbolName(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\\ ", with: " ")
            .replacingOccurrences(of: "\\\\", with: "/")
            .replacingOccurrences(of: "\\", with: "/")
    }

    static func parseText(_ scanner: LineScanner) -> SchematicText? {
        guard let x = scanner.int(1), let y = scanner.int(2),
              let justification = scanner.string(3).flatMap(Justification.init(token:)),
              let size = scanner.int(4) else { return nil }
        var body = Substring(scanner.rest(after: 5))
        let kind: SchematicText.Kind
        if body.hasPrefix("!") {
            kind = .directive
            body = body.dropFirst()
        } else {
            kind = .comment
            if body.hasPrefix(";") { body = body.dropFirst() }
        }
        let lines = body.components(separatedBy: "\\n")
        return SchematicText(position: Point(x, y), justification: justification, size: size,
                             lines: lines, kind: kind)
    }
}
