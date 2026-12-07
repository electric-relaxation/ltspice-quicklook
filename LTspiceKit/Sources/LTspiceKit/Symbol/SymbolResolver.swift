import Foundation

/// Finds and caches `.asy` symbols the way LTspice does:
/// 1. next to the schematic (by path, then by basename)
/// 2. in the LTspice symbol library by path (case-insensitive)
/// 3. anywhere in the library by basename: the first match in directory-enumeration (readdir) order,
///    which is how LTspice 17 picks between duplicates (verified against 10 ambiguous names)
public final class SymbolResolver: @unchecked Sendable {
    public let libraryRoots: [URL]
    private let lock = NSLock()
    private var definitions: [String: SymbolDefinition] = [:]
    /// Located symbol files by "schematic directory|name" (nil = not found).
    private var locations: [String: URL?] = [:]
    /// Directory listings keyed by path: lowercased entry name → actual name.
    private var listings: [String: [String: String]] = [:]
    private var basenameIndex: [String: URL]?

    public init(libraryRoots: [URL] = SymbolResolver.defaultLibraryRoots()) {
        self.libraryRoots = libraryRoots
    }

    public static func defaultLibraryRoots() -> [URL] {
        if let override = ProcessInfo.processInfo.environment["LTSPICE_SYM"] {
            return [URL(fileURLWithPath: override, isDirectory: true)]
        }
        let library = RealHome.url.appendingPathComponent("Library/Application Support/LTspice/lib/sym", isDirectory: true)
        return [library]
    }

    /// Resolves a SYMBOL name (already normalized to "/" separators).
    public func resolve(_ name: String, schematicDirectory: URL?) -> SymbolDefinition? {
        guard let url = locate(name, schematicDirectory: schematicDirectory) else { return nil }
        let key = url.standardizedFileURL.path
        lock.lock()
        if let cached = definitions[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        guard let data = try? Data(contentsOf: url) else { return nil }
        let definition = ASYParser.parse(data: data)
        lock.lock()
        definitions[key] = definition
        lock.unlock()
        return definition
    }

    public func locate(_ name: String, schematicDirectory: URL?) -> URL? {
        let key = (schematicDirectory?.path ?? "") + "|" + name
        lock.lock()
        if let cached = locations[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        let url = uncachedLocate(name, schematicDirectory: schematicDirectory)
        lock.lock()
        locations[key] = url
        lock.unlock()
        return url
    }

    private func uncachedLocate(_ name: String, schematicDirectory: URL?) -> URL? {
        let isAbsoluteWindowsPath = name.count > 1 && name.dropFirst().hasPrefix(":")
        let components = name.split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "." }
        guard let basename = components.last else { return nil }
        let relative = isAbsoluteWindowsPath ? [basename] : components

        if let directory = schematicDirectory {
            if let url = findFile(relative, in: directory) { return url }
            if relative.count > 1, let url = findFile([basename], in: directory) { return url }
        }
        if name.hasPrefix("/"), FileManager.default.fileExists(atPath: name + ".asy") {
            return URL(fileURLWithPath: name + ".asy")
        }
        for root in libraryRoots {
            if let url = findFile(relative, in: root) { return url }
        }
        return indexedLookup(basename)
    }

    /// Looks for `components.asy` below `directory`, falling back to a case-insensitive match
    /// per path segment (needed on case-sensitive volumes and for Windows-written paths).
    private func findFile(_ components: [String], in directory: URL) -> URL? {
        guard let last = components.last else { return nil }
        let fileName = last.lowercased().hasSuffix(".asy") ? last : last + ".asy"
        let segments = components.dropLast() + [fileName]
        let direct = segments.reduce(directory) { $0.appendingPathComponent($1) }
        if FileManager.default.fileExists(atPath: direct.path) { return direct }
        // On case-insensitive volumes (the macOS default) the direct check already ignored case.
        guard Self.isCaseSensitive(directory) else { return nil }

        var current = directory
        for segment in segments {
            guard let match = listing(of: current)[segment.lowercased()] else { return nil }
            current = current.appendingPathComponent(match)
        }
        return current
    }

    static func isCaseSensitive(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?.volumeSupportsCaseSensitiveNames ?? false
    }

    private func listing(of directory: URL) -> [String: String] {
        lock.lock()
        if let cached = listings[directory.path] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let listing = Dictionary(entries.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        lock.lock()
        listings[directory.path] = listing
        lock.unlock()
        return listing
    }

    private func indexedLookup(_ basename: String) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        if basenameIndex == nil {
            basenameIndex = buildIndex()
        }
        return basenameIndex?[basename.lowercased()]
    }

    /// Lowercased basename → first `.asy` in enumeration order (about 80 ms for LTspice's 15k symbols).
    private func buildIndex() -> [String: URL] {
        var index: [String: URL] = [:]
        for root in libraryRoots {
            guard let enumerator = FileManager.default.enumerator(atPath: root.path) else { continue }
            for case let relative as String in enumerator where relative.lowercased().hasSuffix(".asy") {
                let key = String((relative as NSString).lastPathComponent.dropLast(4)).lowercased()
                if index[key] == nil {
                    index[key] = root.appendingPathComponent(relative)
                }
            }
        }
        return index
    }
}

/// The user's real home folder (inside the sandbox `NSHomeDirectory()` points at the container).
public enum RealHome {
    public static let url: URL = {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }()
}
