import AppKit

public protocol WaveformPreview: Sendable {
    var pageSize: CGSize { get }
    func draw(in context: CGContext)
}

/// Quick Look cannot annotate its generic document preview. Draw the file's icon and metadata
/// alongside the explanation when the selected plot settings have no simulation data.
struct PlotSettingsFilePreview: WaveformPreview {
    let pageSize = CGSize(width: 600, height: 320)
    let url: URL
    let details: String
    let modified: String?
    static let note = "A matching .raw file is required in this folder to preview the plot."

    init(url: URL) throws {
        self.url = url
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = values.fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
        details = ["LTspice Plot Settings", size].compactMap { $0 }.joined(separator: " – ")
        modified = values.contentModificationDate.map { "Modified " + $0.formatted(date: .abbreviated, time: .shortened) }
    }

    func draw(in context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }

        NSColor.windowBackgroundColor.setFill()
        NSBezierPath.fill(CGRect(origin: .zero, size: pageSize))
        let iconRect = CGRect(x: (pageSize.width - 96) / 2, y: 184, width: 96, height: 96)
        NSWorkspace.shared.icon(forFile: url.path).draw(in: iconRect)

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingMiddle
        func label(_ text: String, y: CGFloat, font: NSFont, color: NSColor) {
            let rect = CGRect(x: 20, y: y, width: pageSize.width - 40, height: ceil(font.pointSize * 1.6))
            (text as NSString).draw(in: rect, withAttributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: paragraph,
            ])
        }
        label(url.lastPathComponent, y: 142, font: .systemFont(ofSize: 20, weight: .semibold), color: .labelColor)
        label(details, y: 120, font: .systemFont(ofSize: 13), color: .secondaryLabelColor)
        if let modified {
            label(modified, y: 99, font: .systemFont(ofSize: 13), color: .secondaryLabelColor)
        }
        label(Self.note, y: 48, font: .systemFont(ofSize: 15), color: .labelColor)
    }
}
