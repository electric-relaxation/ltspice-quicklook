import CoreGraphics
import Foundation
import ImageIO
import LTspiceKit
import UniformTypeIdentifiers

func usage() -> Never {
    FileHandle.standardError.write(Data("""
    usage: ltrender <file.asc|file.raw|file.plt> -o <out.png|out.pdf> [--zoom Z] [--scale S] [--fit WxH] [--default-colors] [--info]
      --zoom Z          points per schematic unit (default: fit to 1400x1000, max 1.35)
      --scale S         pixels per point for PNG output (default 2)
      --fit WxH         fit inside this many points instead of 1400x1000
      --default-colors  ignore the user's LTspice color preferences
      --info            print page geometry as JSON after rendering

    """.utf8))
    exit(2)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var input: String?
var output: String?
var zoom: CGFloat?
var scale: CGFloat = 2
var fit = CGSize(width: 1400, height: 1000)
var defaultColors = false
var printInfo = false
@MainActor func nextArgument() -> String {
    if arguments.isEmpty { usage() }
    return arguments.removeFirst()
}
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "-o": output = nextArgument()
    case "--zoom": zoom = Double(nextArgument()).map { CGFloat($0) }
    case "--scale": scale = CGFloat(Double(nextArgument()) ?? 2)
    case "--fit":
        let parts = nextArgument().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { usage() }
        fit = CGSize(width: parts[0], height: parts[1])
    case "--default-colors": defaultColors = true
    case "--info": printInfo = true
    default:
        if argument.hasPrefix("-") || input != nil { usage() }
        input = argument
    }
}
guard let input, let output else { usage() }

let inputURL = URL(fileURLWithPath: input)
let outputURL = URL(fileURLWithPath: output)
let started = Date()
/// Page size in points and a drawing closure for either kind of file.
let page: CGSize
let drawPage: (CGContext) -> Void
var pageZoom: CGFloat = 1
var schematic: SchematicRenderer?
do {
    if ["raw", "plt"].contains(inputURL.pathExtension.lowercased()) {
        let renderer = try WaveformRendering.preview(for: inputURL,
                                                      style: defaultColors ? .standard : .fromPreferences(),
                                                      pageSize: ProcessInfo.processInfo.environment["LTRENDER_PAGE"]
                                                          .flatMap { text -> CGSize? in
                                                              let parts = text.split(separator: "x").compactMap { Double($0) }
                                                              return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : nil
                                                          })
        page = renderer.pageSize
        drawPage = { renderer.draw(in: $0) }
    } else {
        let style = defaultColors ? SchematicStyle.standard : SchematicStyle.fromPreferences()
        if ProcessInfo.processInfo.environment["LTRENDER_TIMING"] != nil {
            let t0 = Date()
            let document = try ASCParser.parse(contentsOf: inputURL)
            let t1 = Date()
            let resolver = SymbolResolver()
            _ = SchematicScene.build(document: document, schematicURL: inputURL, resolver: resolver)
            let t2 = Date()
            _ = SchematicScene.build(document: document, schematicURL: inputURL, resolver: resolver)
            let t3 = Date()
            FileHandle.standardError.write(Data(String(format: "parse %.0f ms, scene (cold) %.0f ms, scene (warm) %.0f ms\n",
                t1.timeIntervalSince(t0) * 1000, t2.timeIntervalSince(t1) * 1000, t3.timeIntervalSince(t2) * 1000).utf8))
        }
        let renderer = try SchematicRendering.renderer(for: inputURL, resolver: SymbolResolver(), style: style)
        for name in Set(renderer.scene.missingSymbols).sorted() {
            FileHandle.standardError.write(Data("ltrender: missing symbol \(name)\n".utf8))
        }
        pageZoom = zoom ?? renderer.fitZoom(in: fit)
        page = renderer.pageSize(zoom: pageZoom)
        let finalZoom = pageZoom
        drawPage = { renderer.draw(in: $0, zoom: finalZoom) }
        schematic = renderer
    }
} catch {
    FileHandle.standardError.write(Data("ltrender: \(error.localizedDescription)\n".utf8))
    exit(1)
}

if outputURL.pathExtension.lowercased() == "pdf" {
    var mediaBox = CGRect(origin: .zero, size: page)
    guard let context = CGContext(outputURL as CFURL, mediaBox: &mediaBox, nil) else { exit(1) }
    context.beginPDFPage(nil)
    drawPage(context)
    context.endPDFPage()
    context.closePDF()
} else {
    let width = Int(page.width * scale), height = Int(page.height * scale)
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
    context.scaleBy(x: scale, y: scale)
    drawPage(context)
    guard let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { exit(1) }
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
}
if printInfo, let renderer = schematic {
    let content = renderer.contentRect, geometry = renderer.scene.geometryBounds
    print("{\"zoom\": \(pageZoom), \"scale\": \(scale), \"content\": [\(content.minX), \(content.minY), \(content.maxX), \(content.maxY)], "
          + "\"geometry\": [\(geometry.minX), \(geometry.minY), \(geometry.maxX), \(geometry.maxY)]}")
    exit(0)
}
let elapsed = Date().timeIntervalSince(started)
print(String(format: "%@: %.0fx%.0f pt, zoom %.3f, %.0f ms", outputURL.lastPathComponent, page.width, page.height,
             pageZoom, elapsed * 1000))
