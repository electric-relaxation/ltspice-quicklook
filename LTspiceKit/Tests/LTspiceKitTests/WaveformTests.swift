import CoreGraphics
import Foundation
import Testing
@testable import LTspiceKit

/// Uses the small simulations in Fixtures/waveforms (generated with `LTspice -b <name>.cir`).
@Suite struct WaveformTests {
    static let directory = SnapshotTests.repository.appendingPathComponent("Fixtures/waveforms")

    func raw(_ name: String) throws -> RawFile {
        try RawFile(contentsOf: Self.directory.appendingPathComponent(name))
    }

    @Test func transientSteps() throws {
        let file = try raw("step_rc.raw")
        #expect(file.plotName == "Transient Analysis")
        #expect(file.isStepped)
        #expect(file.variables.map(\.name).prefix(3) == ["time", "V(in)", "V(out)"])
        #expect(file.steps.count == 3)
        let time = file.values(0)
        #expect(time.allSatisfy { $0 >= 0 })
        for run in file.steps {
            #expect(time[run.lowerBound] == 0)
            #expect(abs(time[run.upperBound - 1] - 0.006) < 1e-9)
        }
    }

    @Test func acIsComplexAndLogarithmic() throws {
        let file = try raw("ac_rc.raw")
        #expect(file.isComplex && file.isLogX)
        let frequency = file.values(0)
        #expect(abs(frequency.first! - 10) < 1e-9 && abs(frequency.last! - 1e6) < 1e-3)
        // Single-pole RC (1k, 100n): |V(out)| = 1/sqrt(1+(f/fc)^2) for the first stage alone is not exact
        // because the second RC loads it, but the response must fall monotonically from ~1.
        let out = try TraceExpression(raw: file).evaluate("V(out)")
        let magnitude = zip(out.real, out.imaginary!).map { hypot($0, $1) }
        #expect(abs(magnitude.first! - 1) < 0.01)
        #expect(zip(magnitude, magnitude.dropFirst()).allSatisfy { $0 >= $1 - 1e-12 })
    }

    @Test func expressions() throws {
        let file = try raw("dc_diode.raw")
        let evaluator = TraceExpression(raw: file)
        let a = try evaluator.evaluate("V(a)")
        let k = try evaluator.evaluate("V(k)")
        let difference = try evaluator.evaluate("V(a,k)")
        let current = try evaluator.evaluate("(V(a)-V(k))/100")
        let diode = try evaluator.evaluate("I(D1)")
        #expect(zip(difference.real, zip(a.real, k.real)).allSatisfy { abs($0 - ($1.0 - $1.1)) < 1e-9 })
        // Current through the 100 Ω resistor equals the diode current.
        #expect(zip(current.real, diode.real).allSatisfy { abs($0 - $1) < 1e-6 })
        #expect(try evaluator.evaluate("-2*V(a)").real.last == -2 * a.real.last!)
        #expect(try evaluator.evaluate("1k").real.first == 1000)
        #expect(throws: (any Error).self) { try evaluator.evaluate("I(nothere)") }
        #expect(TraceExpression.unit(of: "-V(in)*I(V1)") == "W")
        #expect(TraceExpression.unit(of: "V(AMP_OUT,N005)/I(R5)") == "Ω")
        #expect(TraceExpression.unit(of: "I(L2)") == "A")
    }

    @Test func operatingPoint() throws {
        let plot = WaveformPlot.build(raw: try raw("step_rc.op.raw"), plt: nil)
        let rows = try #require(plot.operatingPoint)
        #expect(rows.map(\.name).prefix(2) == ["r", "V(in)"])  // a stepped .op lists the step parameter first
        #expect(rows.contains { $0.type == "device_current" })
    }

    @Test func pltSectionsSurviveTrailingGarbage() {
        let plt = PltFile(text: """
            [Transient Analysis]
            {
               Npanes: 2
               Active Pane: 1
               {
                  traces: 2 {268959753,0,"V(en)"} {268959746,0,"V(out)"}
                  X: ('m',2,0.00344,2e-05,0.0036)
                  Y[0]: (' ',0,-5,5,45)
                  Y[1]: ('_',0,1e+308,0,-1e+308)
                  Log: 0 0 0
               },
               {
                  traces: 1 {524294,1,"V(AMP_OUT,N005)/I(R5)"}
                  X: ('m',2,0.00344,2e-05,0.0036)
                  Y[1]: ('M',0,0,1e+06,1.1e+07)
                  Units: "ohm" ('M',0,0,0,0,1e+06,1.1e+07)
                  GridStyle: 1
               }
            }
            [rnin nlss { tae:2{6994,,Vs)}
            """)
        #expect(plt.sections.count == 1)
        let section = try! #require(plt.section(for: "Transient Analysis"))
        #expect(section.activePane == 1)
        #expect(section.panes.count == 2)
        #expect(section.panes[0].traces.map(\.expression) == ["V(en)", "V(out)"])
        #expect(section.panes[0].traces.map(\.colorIndex) == [9, 2])
        #expect(section.panes[0].x == PltFile.AxisSettings(prefix: "m", decimals: 2, min: 0.00344, step: 2e-05, max: 0.0036))
        #expect(section.panes[0].y[1]?.isValid == false)
        #expect(section.panes[1].traces.first?.axis == 1)
        #expect(section.panes[1].units == ["ohm"])
        #expect(section.panes[1].grid)
    }

    @Test func labelFormatting() {
        let x = WaveformPlot.Axis(min: 0.00344, max: 0.0036, step: 2e-05, prefix: "m", decimals: 2, unit: "s")
        #expect(WaveformPlot.format(0.00344, axis: x) == "3.44ms")
        let amps = WaveformPlot.Axis(min: -0.2, max: 1.6, step: 0.2, prefix: " ", decimals: 1, unit: "A")
        #expect(WaveformPlot.format(-0.2, axis: amps) == "-0.2A")
        #expect(WaveformPlot.format(-0.0001, axis: amps) == "0.0A")
        let log = WaveformPlot.Axis(min: 10, max: 1e6, step: 0, prefix: "K", decimals: 0, unit: "Hz", log: true)
        #expect(WaveformPlot.format(1000, axis: log) == "1KHz")
        #expect(WaveformPlot.format(10, axis: log) == "10Hz")
    }

    @Test func plotSettingsWithoutSimulationData() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let settings = folder.appendingPathComponent("filter.v2.PLT")
        try FileManager.default.copyItem(at: Self.directory.appendingPathComponent("ac_rc.plt"), to: settings)
        let preview = try WaveformRendering.preview(for: settings, style: .standard)
        let file = try #require(preview as? PlotSettingsFilePreview)
        #expect(file.url == settings)

        // A corrupt companion must report the read error instead of showing the missing-file note.
        try Data("invalid data".utf8).write(to: folder.appendingPathComponent("filter.v2.RAW"))
        #expect(throws: RawFile.RawError.self) { try WaveformRendering.preview(for: settings, style: .standard) }
    }

    /// Selecting either file of a pair must produce the same approved plot.
    @Test(arguments: ["ac_rc.raw", "step_rc.raw", "dc_diode.raw", "step_rc.op.raw"])
    func matchesApprovedRender(name: String) throws {
        let raw = Self.directory.appendingPathComponent(name)
        let image = try render(raw)
        try SnapshotTests.compare(image, named: "waveform-" + name.replacingOccurrences(of: ".", with: "-"))
        if name != "step_rc.op.raw" {
            let settings = raw.deletingPathExtension().appendingPathExtension("plt")
            let settingsImage = try render(settings)
            #expect(SnapshotTests.pixels(settingsImage) == SnapshotTests.pixels(image))
        }
    }

    private func render(_ url: URL) throws -> CGImage {
        let renderer = try WaveformRendering.preview(for: url, style: .standard,
                                                     pageSize: CGSize(width: 724, height: 560))
        let size = renderer.pageSize
        let context = try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        renderer.draw(in: context)
        return try #require(context.makeImage())
    }
}
