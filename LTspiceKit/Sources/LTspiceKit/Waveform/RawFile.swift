import Foundation

/// An LTspice simulation output (`.raw`) file.
///
/// Layout (verified against LTspice 17 files):
/// - The header is UTF-16LE without a BOM (ASCII in old files) and ends with `Binary:` or `Values:`.
/// - Binary "real" data: per point, the first variable is a float64 and the rest are float32
///   (all float64 with the `double` flag). `complex` data stores every value as two float64s.
///   `fastaccess` stores whole columns one after another instead of point by point.
/// - Transient time values may be negative; their absolute value is the real time.
public struct RawFile: Sendable {
    public struct Variable: Sendable, Equatable {
        public var index: Int
        public var name: String
        public var type: String
    }

    public enum RawError: Error, LocalizedError {
        case notLTspice, truncated, unsupported(String)

        public var errorDescription: String? {
            switch self {
            case .notLTspice: "Not an LTspice raw file"
            case .truncated: "The raw file is truncated"
            case let .unsupported(detail): "Unsupported raw file: \(detail)"
            }
        }
    }

    public var title = ""
    public var date = ""
    public var plotName = ""
    public var flags: Set<String> = []
    public var command = ""
    public var variables: [Variable] = []
    public var pointCount = 0
    /// Point ranges of each `.step` run (a single range when not stepped).
    public var steps: [Range<Int>] = []

    public var isComplex: Bool { flags.contains("complex") }
    public var isStepped: Bool { flags.contains("stepped") }
    public var isLogX: Bool { flags.contains("log") }

    private let storage: Storage

    /// Quick check of the first bytes: "Title:" in UTF-16LE or ASCII.
    public static func looksLikeLTspice(_ prefix: Data) -> Bool {
        let utf16 = Data("Title:".utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        return prefix.starts(with: utf16) || prefix.starts(with: Data("Title:".utf8))
    }

    public init(contentsOf url: URL) throws {
        // Map large files; iCloud placeholders can refuse mapping, so fall back to a normal read.
        let data = try (try? Data(contentsOf: url, options: .alwaysMapped)) ?? Data(contentsOf: url)
        try self.init(data: data)
    }

    /// Whether the file at `url` is an LTspice raw file (".raw" is also a camera-RAW extension).
    public static func isLTspiceFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return looksLikeLTspice((try? handle.read(upToCount: 12)) ?? Data())
    }

    public init(data: Data) throws {
        guard Self.looksLikeLTspice(data.prefix(12)) else { throw RawError.notLTspice }
        let utf16 = data.count > 1 && data[data.startIndex + 1] == 0
        let (header, dataOffset, isBinary) = try Self.readHeader(data, utf16: utf16)

        var inVariables = false
        for line in header.split(separator: "\n", omittingEmptySubsequences: true) {
            if inVariables, line.first == "\t" || line.first == " " {
                let parts = line.split(whereSeparator: { $0 == "\t" || $0 == " " })
                if parts.count >= 3, let index = Int(parts[0]) {
                    variables.append(Variable(index: index, name: String(parts[1]), type: String(parts[2])))
                }
                continue
            }
            inVariables = false
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "title": title = value
            case "date": date = value
            case "plotname": plotName = value
            case "flags": flags = Set(value.lowercased().split(separator: " ").map(String.init))
            case "no. points": pointCount = Int(value) ?? 0
            case "command": command = value
            case "variables": inVariables = true
            default: break
            }
        }
        guard !variables.isEmpty else { throw RawError.unsupported("no variables") }

        if isBinary {
            storage = try .binary(BinaryStorage(data: data, offset: dataOffset, variableCount: variables.count,
                                                pointCount: pointCount, flags: flags))
        } else {
            let text = String(decoding: data[(data.startIndex + dataOffset)...], as: UTF8.self)
            storage = .values(try ValueStorage(text: text, variableCount: variables.count, complex: flags.contains("complex")))
            pointCount = min(pointCount, storage.pointCount)
        }
        steps = Self.findSteps(axis: storage.real(0, count: pointCount).map(abs), stepped: isStepped)
    }

    /// Real values (or real parts) of a variable, one per point.
    public func values(_ variable: Int) -> [Double] {
        let raw = storage.real(variable, count: pointCount)
        return variable == 0 && !isComplex ? raw.map(abs) : raw
    }

    /// Imaginary parts (zero for real data).
    public func imaginary(_ variable: Int) -> [Double] {
        storage.imaginary(variable, count: pointCount)
    }

    public func variableIndex(named name: String) -> Int? {
        variables.firstIndex { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    // MARK: - Header

    private static func readHeader(_ data: Data, utf16: Bool) throws -> (String, Int, Bool) {
        for (marker, binary) in [("Binary:\n", true), ("Values:\n", false), ("Binary:\r\n", true), ("Values:\r\n", false)] {
            let bytes = utf16 ? Data(marker.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }) : Data(marker.utf8)
            if let range = data.range(of: bytes, in: data.startIndex..<min(data.endIndex, data.startIndex + 1_000_000)) {
                let headerData = data[data.startIndex..<range.lowerBound]
                let header = (utf16 ? String(data: headerData, encoding: .utf16LittleEndian)
                                    : String(data: headerData, encoding: .isoLatin1)) ?? ""
                return (header.replacingOccurrences(of: "\r", with: ""), range.upperBound - data.startIndex, binary)
            }
        }
        throw RawError.truncated
    }

    /// Splits the axis into `.step` runs where it jumps back to its starting value.
    static func findSteps(axis: [Double], stepped: Bool) -> [Range<Int>] {
        guard stepped, axis.count > 1 else { return [0..<axis.count] }
        var ranges: [Range<Int>] = []
        var start = 0
        let first = axis[0]
        for i in 1..<axis.count where axis[i] == first && axis[i - 1] != first {
            ranges.append(start..<i)
            start = i
        }
        ranges.append(start..<axis.count)
        return ranges
    }
}

private enum Storage: Sendable {
    case binary(BinaryStorage)
    case values(ValueStorage)

    var pointCount: Int {
        switch self {
        case let .binary(storage): storage.pointCount
        case let .values(storage): storage.real.first?.count ?? 0
        }
    }

    func real(_ variable: Int, count: Int) -> [Double] {
        switch self {
        case let .binary(storage): storage.column(variable, imaginary: false)
        case let .values(storage): Array(storage.real[variable].prefix(count))
        }
    }

    func imaginary(_ variable: Int, count: Int) -> [Double] {
        switch self {
        case let .binary(storage): storage.column(variable, imaginary: true)
        case let .values(storage): Array(storage.imaginary[variable].prefix(count))
        }
    }
}

/// Random access into the memory-mapped binary block; only requested columns are read.
private struct BinaryStorage: @unchecked Sendable {
    let data: Data
    let offset: Int
    let variableCount: Int
    let pointCount: Int
    let complex: Bool
    let allDouble: Bool
    let fastAccess: Bool

    init(data: Data, offset: Int, variableCount: Int, pointCount: Int, flags: Set<String>) throws {
        self.data = data
        self.offset = offset
        self.variableCount = variableCount
        complex = flags.contains("complex")
        allDouble = flags.contains("double") || complex
        fastAccess = flags.contains("fastaccess")
        let bytesPerPoint = complex ? 16 * variableCount : (allDouble ? 8 * variableCount : 8 + 4 * (variableCount - 1))
        let available = (data.count - offset) / max(bytesPerPoint, 1)
        self.pointCount = min(pointCount, available)
    }

    private var valueSize: Int { complex ? 16 : (allDouble ? 8 : 4) }
    private var rowSize: Int { complex ? 16 * variableCount : (allDouble ? 8 * variableCount : 8 + 4 * (variableCount - 1)) }

    /// Byte offset of (point, variable) and whether that value is a float64.
    private func location(point: Int, variable: Int) -> (Int, Bool) {
        if fastAccess {
            let firstColumn = (complex ? 16 : 8) * pointCount
            if variable == 0 { return (offset + point * (complex ? 16 : 8), true) }
            return (offset + firstColumn + (variable - 1) * valueSize * pointCount + point * valueSize, allDouble)
        }
        if complex || allDouble {
            return (offset + point * rowSize + variable * (complex ? 16 : 8), true)
        }
        return (offset + point * rowSize + (variable == 0 ? 0 : 8 + 4 * (variable - 1)), variable == 0)
    }

    func column(_ variable: Int, imaginary: Bool) -> [Double] {
        guard !imaginary || complex else { return [Double](repeating: 0, count: pointCount) }
        return data.withUnsafeBytes { buffer -> [Double] in
            var result = [Double](repeating: 0, count: pointCount)
            for point in 0..<pointCount {
                var (byte, isDouble) = location(point: point, variable: variable)
                if imaginary { byte += 8 }
                result[point] = isDouble ? buffer.loadUnaligned(fromByteOffset: byte, as: Double.self)
                                         : Double(buffer.loadUnaligned(fromByteOffset: byte, as: Float.self))
            }
            return result
        }
    }
}

/// ASCII `Values:` data: "index<TAB>value" for the first variable, then "<TAB>value" lines.
private struct ValueStorage: Sendable {
    var real: [[Double]]
    var imaginary: [[Double]]

    init(text: String, variableCount: Int, complex: Bool) throws {
        real = Array(repeating: [], count: variableCount)
        imaginary = Array(repeating: [], count: variableCount)
        var variable = 0
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: { $0 == "\t" || $0 == " " })
            guard let field = fields.last else { continue }
            if fields.count >= 2 { variable = 0 }
            guard variable < variableCount else { continue }
            let parts = field.split(separator: ",")
            real[variable].append(Double(parts.first ?? "") ?? 0)
            imaginary[variable].append(parts.count > 1 ? Double(parts[1]) ?? 0 : 0)
            variable += 1
        }
    }
}
