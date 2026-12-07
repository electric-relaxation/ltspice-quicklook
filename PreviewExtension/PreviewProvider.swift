import CoreGraphics
import ImageIO
import LTspiceKit
import OSLog
import PDFKit
import QuickLookUI

/// Shows one page at its natural size, fitted to the content area Finder actually grants.
final class PreviewProvider: NSViewController, QLPreviewingController {
    private let pageView: PDFView = {
        let view = PDFView()
        view.displayMode = .singlePage
        view.displaysPageBreaks = false
        view.autoScales = true
        return view
    }()

    override func loadView() {
        view = pageView
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let started = ContinuousClock.now
        do {
            let data = try await PreviewDocument.make(for: url)
            try Task.checkCancellation()
            guard let document = PDFDocument(data: data), let page = document.page(at: 0) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let pageSize = page.bounds(for: .mediaBox).size
            preferredContentSize = url.pathExtension.lowercased() == "asc" ? schematicPreviewSize(for: pageSize) : pageSize
            pageView.document = document
            pageView.autoScales = true
            PreviewDocument.logger.notice("""
                Previewed \(url.lastPathComponent, privacy: .public) in \(ContinuousClock.now - started, privacy: .public); \
                LTspice prefs: \(LTspicePreferences.integer("SchematicColor12") != nil ? "read" : "unavailable", privacy: .public)
                """)
        } catch {
            PreviewDocument.logger.error("Failed to preview \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    private func schematicPreviewSize(for pageSize: CGSize) -> CGSize {
        // The extension may be preparing its first page before it has a hosting window.
        let screen = pageView.window?.screen ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.main
        guard let screen else { return pageSize }

        // Finder caps the two axes independently. Allow room for the panel frame and desktop
        // margins (112 pt per dimension measured on macOS), then request an aspect-fitted page.
        let available = screen.visibleFrame.insetBy(dx: 56, dy: 56)
        guard available.width > 0, available.height > 0 else { return pageSize }
        let scale = min(1, available.width / pageSize.width, available.height / pageSize.height)
        return CGSize(width: (pageSize.width * scale).rounded(), height: (pageSize.height * scale).rounded())
    }
}

/// Parse and render off the view controller's main actor. The PDF keeps text and paths sharp at any zoom.
private enum PreviewDocument {
    static let logger = Logger(subsystem: "com.jmatlick.LTspiceQuickLook", category: "preview")
    private static let resolver = SymbolResolver()

    static func make(for url: URL) async throws -> Data {
        switch url.pathExtension.lowercased() {
        case "raw" where !RawFile.isLTspiceFile(url):
            return try cameraRaw(url)
        case "raw", "plt":
            let renderer = try WaveformRendering.preview(for: url, style: .fromPreferences())
            return try pdf(size: renderer.pageSize, draw: renderer.draw(in:))
        default:
            let renderer = try SchematicRendering.renderer(for: url, resolver: resolver, style: .fromPreferences())
            let missing = Set(renderer.scene.missingSymbols).sorted()
            if !missing.isEmpty {
                logger.notice("Missing symbols in \(url.lastPathComponent, privacy: .public): \(missing.joined(separator: ", "), privacy: .public)")
            }
            let zoom = renderer.fitZoom(in: CGSize(width: 1400, height: 1000))
            return try pdf(size: renderer.pageSize(zoom: zoom)) { renderer.draw(in: $0, zoom: zoom) }
        }
    }

    /// ".raw" is also Panasonic's camera RAW extension; keep those previews working.
    private static func cameraRaw(_ url: URL) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3000,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let size = CGSize(width: image.width, height: image.height)
        return try pdf(size: size) { $0.draw(image, in: CGRect(origin: .zero, size: size)) }
    }

    private static func pdf(size: CGSize, draw: (CGContext) -> Void) throws -> Data {
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.beginPDFPage(nil)
        draw(context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}
