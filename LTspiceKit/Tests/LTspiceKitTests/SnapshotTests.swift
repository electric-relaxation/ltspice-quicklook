import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LTspiceKit

/// Renders every calibration fixture and compares it with an approved PNG in Snapshots/.
/// The approved images were checked against LTspice screenshots (scripts/overlay.py).
/// Re-record with: RECORD_SNAPSHOTS=1 make test
@Suite struct SnapshotTests {
    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let snapshots = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Snapshots")
    static let library = SymbolResolver.defaultLibraryRoots()[0]

    static var fixtures: [URL] {
        let calibration = repository.appendingPathComponent("Fixtures/calibration")
        let enumerator = FileManager.default.enumerator(at: calibration, includingPropertiesForKeys: nil)
        return (enumerator?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "asc" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: library.path), "needs the LTspice symbol library"),
          arguments: fixtures)
    func matchesApprovedRender(fixture: URL) throws {
        let renderer = try SchematicRendering.renderer(for: fixture, resolver: SymbolResolver(), style: .standard)
        let image = try #require(Self.render(renderer))
        try Self.compare(image, named: fixture.deletingPathExtension().lastPathComponent)
    }

    /// Compares with Snapshots/<name>.png, recording it when missing or when RECORD_SNAPSHOTS is set.
    static func compare(_ image: CGImage, named name: String) throws {
        let reference = snapshots.appendingPathComponent(name + ".png")
        if ProcessInfo.processInfo.environment["RECORD_SNAPSHOTS"] != nil || !FileManager.default.fileExists(atPath: reference.path) {
            try FileManager.default.createDirectory(at: snapshots, withIntermediateDirectories: true)
            let destination = try #require(CGImageDestinationCreateWithURL(reference as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            #expect(CGImageDestinationFinalize(destination))
            return
        }
        let source = try #require(CGImageSourceCreateWithURL(reference as CFURL, nil))
        let expected = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(expected.width == image.width && expected.height == image.height, "size changed")
        guard expected.width == image.width, expected.height == image.height else { return }
        let differing = differingPixelFraction(pixels(expected), pixels(image))
        #expect(differing < 0.002, "\(name): \(String(format: "%.2f", differing * 100))% of pixels differ")
    }

    static func render(_ renderer: SchematicRenderer) -> CGImage? {
        let page = renderer.pageSize(zoom: 1)
        guard let context = CGContext(data: nil, width: Int(page.width), height: Int(page.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        renderer.draw(in: context, zoom: 1)
        return context.makeImage()
    }

    static func pixels(_ image: CGImage) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return data
    }

    static func differingPixelFraction(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var differing = 0
        for i in stride(from: 0, to: min(a.count, b.count), by: 4) {
            let delta = abs(Int(a[i]) - Int(b[i])) + abs(Int(a[i + 1]) - Int(b[i + 1])) + abs(Int(a[i + 2]) - Int(b[i + 2]))
            if delta > 48 { differing += 1 }
        }
        return Double(differing) / Double(max(a.count / 4, 1))
    }
}
