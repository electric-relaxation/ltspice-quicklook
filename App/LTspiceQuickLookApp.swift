import AppKit
import LTspiceKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct LTspiceQuickLookApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 640, minHeight: 480)
        }
    }
}

/// Something the viewer can draw: a schematic or a waveform page.
struct Drawing {
    var pageSize: (CGFloat) -> CGSize
    var fitZoom: (CGSize) -> CGFloat
    var draw: (CGContext, CGFloat) -> Void

    init(_ renderer: SchematicRenderer) {
        pageSize = { renderer.pageSize(zoom: $0) }
        fitZoom = { renderer.fitZoom(in: $0, maxZoom: 4, minZoom: 0.01) }
        draw = { renderer.draw(in: $0, zoom: $1) }
    }

    init(_ renderer: any WaveformPreview) {
        let page = renderer.pageSize
        pageSize = { CGSize(width: page.width * $0, height: page.height * $0) }
        fitZoom = { min($0.width / page.width, $0.height / page.height) }
        draw = { context, zoom in
            context.scaleBy(x: zoom, y: zoom)
            renderer.draw(in: context)
        }
    }
}

/// Explains the extension and doubles as a debug viewer using the same renderers as Quick Look.
struct ContentView: View {
    @State private var drawing: Drawing?
    @State private var fileName = ""
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LTspice Quick Look").font(.title2.bold())
                    Text("Select an .asc, .raw, or .plt file in Finder and press Space. If no preview appears, enable \"LTspice Preview\" in System Settings › General › Login Items & Extensions › Quick Look.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Open…", action: openFile)
            }
            if drawing != nil || !message.isEmpty {
                Text(message.isEmpty ? fileName : message)
                    .font(.callout)
                    .foregroundStyle(message.isEmpty ? Color.secondary : Color.red)
            }
            DrawingView(drawing: drawing)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(.separator))
        }
        .padding()
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { DispatchQueue.main.async { load(url) } }
            }
            return true
        }
    }

    private func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["asc", "raw", "plt"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url {
            load(url)
        }
    }

    private func load(_ url: URL) {
        do {
            if ["raw", "plt"].contains(url.pathExtension.lowercased()) {
                drawing = Drawing(try WaveformRendering.preview(for: url, style: .fromPreferences()))
                fileName = url.lastPathComponent
            } else {
                let renderer = try SchematicRendering.renderer(for: url, resolver: SymbolResolver(),
                                                               style: SchematicStyle.fromPreferences())
                drawing = Drawing(renderer)
                let missing = Set(renderer.scene.missingSymbols).sorted()
                fileName = url.lastPathComponent + (missing.isEmpty ? "" : " — missing symbols: " + missing.joined(separator: ", "))
            }
            message = ""
        } catch {
            drawing = nil
            message = "Could not open \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }
}

struct DrawingView: NSViewRepresentable {
    var drawing: Drawing?

    func makeNSView(context: Context) -> DrawingNSView { DrawingNSView() }

    func updateNSView(_ view: DrawingNSView, context: Context) {
        view.drawing = drawing
        view.needsDisplay = true
    }
}

final class DrawingNSView: NSView {
    var drawing: Drawing?

    override func draw(_ dirtyRect: NSRect) {
        guard let drawing, let context = NSGraphicsContext.current?.cgContext else { return }
        let zoom = drawing.fitZoom(bounds.size)
        let page = drawing.pageSize(zoom)
        context.saveGState()
        context.translateBy(x: ((bounds.width - page.width) / 2).rounded(), y: ((bounds.height - page.height) / 2).rounded())
        drawing.draw(context, zoom)
        context.restoreGState()
    }
}
