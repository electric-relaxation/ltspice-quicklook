import Foundation

/// Decodes LTspice text files, which come in several encodings:
/// - macOS LTspice 17 writes UTF-16LE without a BOM when the file contains non-ASCII text
/// - Windows-era files and most library symbols are CP1252 (µ is the single byte 0xB5)
/// - a few library symbols are UTF-8
public enum TextDecoding {
    public static func decode(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(4))
        var text: String?
        if bytes.starts(with: [0xFF, 0xFE]) {
            text = String(data: data.dropFirst(2), encoding: .utf16LittleEndian)
        } else if bytes.starts(with: [0xFE, 0xFF]) {
            text = String(data: data.dropFirst(2), encoding: .utf16BigEndian)
        } else if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            text = String(data: data.dropFirst(3), encoding: .utf8)
        } else if bytes.count >= 2, bytes[1] == 0 {
            text = String(data: data, encoding: .utf16LittleEndian)
        }
        if text == nil {
            text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .windowsCP1252)
                ?? String(data: data, encoding: .isoLatin1)
        }
        return (text ?? "").replacingOccurrences(of: "\r", with: "")
    }

    /// Splits decoded text into non-empty lines.
    public static func lines(_ data: Data) -> [Substring] {
        decode(data).split(separator: "\n", omittingEmptySubsequences: true)
    }
}

/// Splits an LTspice command line into whitespace-separated tokens.
struct LineScanner {
    let line: Substring
    let tokens: [Substring]

    init(_ line: Substring) {
        self.line = line
        tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
    }

    var command: String { tokens.first.map { $0.uppercased() } ?? "" }

    func int(_ index: Int) -> Int? {
        guard index < tokens.count else { return nil }
        if let value = Int(tokens[index]) { return value }
        // Some hand-edited files contain decimal coordinates.
        return Double(tokens[index]).map { Int($0.rounded()) }
    }

    func string(_ index: Int) -> String? {
        index < tokens.count ? String(tokens[index]) : nil
    }

    /// Everything after the first `count` tokens, with the original spacing preserved.
    func rest(after count: Int) -> String {
        var remaining = line[...]
        for _ in 0..<count {
            remaining = remaining.drop(while: { $0 == " " || $0 == "\t" })
            remaining = remaining.drop(while: { $0 != " " && $0 != "\t" })
        }
        if let first = remaining.first, first == " " || first == "\t" {
            remaining = remaining.dropFirst()
        }
        return String(remaining)
    }
}
