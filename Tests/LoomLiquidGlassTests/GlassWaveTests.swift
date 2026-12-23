import AppKit
import XCTest
@_spi(LoomTools) @testable import LoomCore
@testable import LoomGlass
import LoomGlassGallery
@_spi(LoomTools) @testable import LoomUI

final class GlassWaveTests: XCTestCase {
    private func sample(_ direction: GlassWave.Direction, _ seconds: Double, dark: Bool = true) -> GlassWave {
        let profile: GlassWave.Profile = direction == .center ? .ring : .side
        let x: Double = direction == .left ? 0 : direction == .right ? 1440 : 720
        let y: Double = direction == .top ? 0 : direction == .bottom ? 920 : 460
        return GlassWave(direction: direction, progress: seconds / profile.duration, width: 1440, height: 920,
                         x: x, y: y, sourceRadius: 24, dark: dark)
    }

    // Reference numbers from the actual v3.4.17 waveFront and particleAt functions
    // (329e7e77). The 1440 × 920 CSS viewport has a centred 162 × 48 host.
    func testReferenceFrontAndFirstParticle() throws {
        let checks: [(GlassWave.Direction, Bool, Double, [Double])] = [
            (.center, true, 0.60, [253.0608176,0.4080009,1,0,1,0.6,-57.6769630,-193.7343102,1.9857585,-353.0410901,0.5264692,1.5912890]),
            (.left, false, 0.29, [41.3373440,0,0,14.8554240,0.0612786,0,-316.300468,-323,209.7154599,-243.1248455,0.2760695,1.5912890]),
            (.left, false, 0.86, [588.0859281,0.5750785,1,0,1,0.492,-138.9999751,-302.627746,1129.1034688,209.6350979,0.6795434,1.5912890]),
            (.bottom, true, 1.015, [658.0435844,0.7243121,0.9844092,0,0.9844092,0.82,-65.4702377,-270.3945457,368.6854462,-1274.2603233,0.6953882,1.5912890]),
            (.center, false, 1.64, [555.6423044,0.9202665,0.3716575,0,0.3716575,0.36,483.3950332,-75.8418963,9.6274128,-803.1336706,0.6517298,1.5912890])
        ]
        for (direction, dark, time, expected) in checks {
            let wave = sample(direction, time, dark: dark)
            let dot = try XCTUnwrap(wave.dots.first)
            let current = [wave.radius,wave.moved,wave.energy,wave.gravity,wave.glow,wave.rim,
                           wave.clearRadius,wave.hairClearRadius,dot.x,dot.y,dot.opacity,dot.size]
            for i in current.indices {
                XCTAssertEqual(current[i], expected[i], accuracy: 0.000001, "\(direction) at \(time), value \(i)")
            }
        }
    }

    func testMirroredEdgesAndEndOfGlow() {
        XCTAssertEqual(GlassWave.Profile.ring.duration, 4.18, accuracy: 1e-8)
        XCTAssertEqual(GlassWave.Profile.side.duration, 3.62, accuracy: 1e-8)
        XCTAssertTrue(sample(.center, 0.24).dots.isEmpty)
        XCTAssertEqual(sample(.center, 0.26).dots.count, 89)
        XCTAssertEqual(sample(.left, 0.42).dots.count, 64)
        for time in [0.18, 0.49, 0.63, 0.88, 2.8] {
            let right = sample(.right, time)
            let left = sample(.left, time)
            XCTAssertEqual(left.radius, right.radius, accuracy: 0.00001)
            for (a,b) in zip(left.dots,right.dots) {
                XCTAssertEqual(a.x, -b.x)
                XCTAssertEqual(a.y, b.y)
            }
            for (a,b) in zip(sample(.top, time).dots,sample(.bottom, time).dots) {
                XCTAssertEqual(a.y, -b.y)
                XCTAssertEqual(a.x, b.x)
            }
        }
        for direction in [GlassWave.Direction.center,.left,.bottom] {
            let last = sample(direction, 5)
            XCTAssertEqual(last.energy + last.gravity + last.glow + last.rim, 0, accuracy: 1e-8)
            XCTAssertTrue(last.dots.allSatisfy { $0.opacity < 0.002 })
        }
    }

    func testBlurSurfacesRespectTheReferenceUnitAndCoalesceLightLevels() throws {
        let one = GlassWaveBlur.levels(width: 1440, height: 920, pixelsPerUnit: 2, ring: true, dark: true)
        XCTAssertEqual(one.map(\.width), [480, 360])
        XCTAssertEqual(one.map(\.height), [307, 230])
        XCTAssertEqual(one[0].sigma, 14.0 / 3, accuracy: 1e-5)
        XCTAssertEqual(one[1].sigma, 21.6 / 4, accuracy: 1e-5)
        let two = GlassWaveBlur.levels(width: 2880, height: 1840, pixelsPerUnit: 4, ring: false, dark: true)
        XCTAssertEqual(two.map(\.width), [480, 206])
        XCTAssertEqual(two.map(\.height), [307, 131])
        XCTAssertEqual(two[1].sigma, 72.0 / 14, accuracy: 1e-5)
        for ring in [true,false] {
            XCTAssertEqual(GlassWaveBlur.levels(width: 1440, height: 920, pixelsPerUnit: 2,
                                                ring: ring, dark: false), [one[0]])
        }
    }

    func testWaveProgressivelyBlendsGaussianLevelsAcrossAnEdge() throws {
        _ = NSApplication.shared
        try LiquidGlassMetalShaders.registerIfNeeded()
        let size = CGSize(width: 393, height: 852)
        let source = try XCTUnwrap(CGContext(data: nil, width: 393, height: 852, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        source.setFillColor(gray: 0, alpha: 1)
        source.fill(CGRect(origin: .zero, size: size))
        source.setFillColor(gray: 1, alpha: 1)
        source.fill(CGRect(x: 190, y: 0, width: 203, height: 852))
        let page = try XCTUnwrap(source.makeImage())
        for energy in [0.0, 0.45, 0.6, 0.8, 1.0] {
            let inputs: [[Double]] = [
                [100.5,426.5,100,0], [energy,24,24,0],
                [0,0,0,1],[0,0,0,1],[0,0,0,1],[0,0,0,1],
                [0,0,0,1],[1,0,0,0]
            ]
            let image = try XCTUnwrap(LoomShaders.renderImage("lg_sweep_wave",content:page,size:size,scale:1,
                args:inputs.map { .list($0.map(Value.double)) }))
            let pixel = try XCTUnwrap(NSBitmapImageRep(cgImage:image).colorAt(x:200,y:426))
            // Exactly at the crest in a 1:1 reference viewport, the radial
            // displacement is 20.4 pt times energy. A Gaussian applied to
            // a step has the known normal CDF as its edge response.
            let x = 200.5 - energy*20.4 - 190.0
            func response(_ sigma: Double) -> Double {
                (1.0 + erf(x / (sigma * sqrt(2)))) * 0.5
            }
            func smooth(_ k: Double) -> Double {
                let t = min(1,max(0,k))
                return t*t*(3-2*t)
            }
            let a = smooth(energy*10.8/7)
            let b = smooth((energy*10.8-7)/3.8)
            let mix = (x >= 0 ? 1.0-a : 0.0) + a*response(7)
            let expected = (1-b)*mix + b*response(10.8)
            XCTAssertEqual(Double(pixel.greenComponent), expected, accuracy: 0.035, "energy \(energy)")
        }
    }

    func testWaveExcludesOnlySnapshotControlsAndReturnsThemWhenClear() throws {
        _ = NSApplication.shared
        try LiquidGlassMetalShaders.registerIfNeeded()
        let size = CGSize(width: 360, height: 240)
        let source = try XCTUnwrap(CGContext(data: nil,width: 360,height: 240,bitsPerComponent: 8,
            bytesPerRow: 0,space: CGColorSpaceCreateDeviceRGB(),bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        source.setFillColor(red: 1,green: 0,blue: 0,alpha: 1)
        source.fill(CGRect(origin: .zero,size:size))
        let page = try XCTUnwrap(source.makeImage())
        func render(_ gravity: Double, ring: Bool = false, kind: Double = 72) throws -> NSBitmapImageRep {
            let inputs: [[Double]] = [
                ring ? [180,120,1,0] : [0,120,1,3],
                ring ? [0,72,24,0] : [0,180,120,0],
                [0,0,0,1],[0,0,0,1],[0,0,0,1],[0,0,0,1],
                [gravity,0,0,0],[kind,0,0,0]
            ]
            let image = try XCTUnwrap(LoomShaders.renderImage("lg_sweep_wave",content:page,size:size,scale:1,
                args:inputs.map { .list($0.map(Value.double)) }))
            return NSBitmapImageRep(cgImage:image)
        }
        // A side wave refracts the grid under both the trigger and the four
        // native colour wells. Surrounding document content remains visible.
        let bent = try render(10)
        for x in [114,158,202,246] {
            XCTAssertGreaterThan(try XCTUnwrap(bent.colorAt(x:x,y:54)).greenComponent,0.7)
        }
        XCTAssertGreaterThan(try XCTUnwrap(bent.colorAt(x:180,y:120)).greenComponent,0.7)
        // The button casts a shadow past its 24 pt half-height. Exclude that
        // shadow without erasing the page caption 58 pt below the centre.
        XCTAssertGreaterThan(try XCTUnwrap(bent.colorAt(x:180,y:153)).greenComponent,0.7)
        XCTAssertLessThan(try XCTUnwrap(bent.colorAt(x:180,y:178)).greenComponent,0.05)
        XCTAssertLessThan(try XCTUnwrap(bent.colorAt(x:300,y:120)).greenComponent,0.05)
        let clear = try render(0)
        XCTAssertLessThan(try XCTUnwrap(clear.colorAt(x:180,y:120)).greenComponent,0.05)
        let ring = try render(10,ring:true)
        XCTAssertLessThan(try XCTUnwrap(ring.colorAt(x:180,y:120)).greenComponent,0.05)
        // A 10 unit pull here samples the 66.5 pt underline from y=181.
        // Exclude that rule from the ring snapshot, leaving the caption
        // glyphs and the live page above and below the wave unchanged.
        let link = try render(10,ring:true,kind:-55)
        XCTAssertGreaterThan(try XCTUnwrap(link.colorAt(x:180,y:181)).greenComponent,0.7)
        XCTAssertLessThan(try XCTUnwrap(link.colorAt(x:180,y:174)).greenComponent,0.05)
        XCTAssertLessThan(try XCTUnwrap(link.colorAt(x:270,y:184)).greenComponent,0.05)
        let paid = try render(0,ring:true,kind:-55)
        XCTAssertLessThan(try XCTUnwrap(paid.colorAt(x:180,y:186)).greenComponent,0.05)
    }

    func testWaveNeverRefractsTheInsideOfADisplacedButton() throws {
        _ = NSApplication.shared
        try LiquidGlassMetalShaders.registerIfNeeded()
        let size = CGSize(width: 360, height: 240)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 360, height: 240, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(gray: 0.92, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.setFillColor(red: 0, green: 0.75, blue: 1, alpha: 1)
        ctx.addPath(CGPath(roundedRect: CGRect(x: 104, y: 90, width: 152, height: 60),
                           cornerWidth: 30, cornerHeight: 30, transform: nil))
        ctx.fillPath()
        let page = try XCTUnwrap(ctx.makeImage())
        // +36 puts the former hard cut at y=130. Test the opposite scroll
        // and a horizontal window resize as well, at both backing scales.
        for (x, y, scale) in [(180.0,84.0,2.0), (180,156,1), (248,120,2)] {
            let parameters: [[Double]] = [[x,y,50,0], [1,76,30,0],
                [0,0,1,1], [1,1,1,1], [0,0,1,1], [1,1,1,1], [10,1,1,0]]
            func vector(_ values: [Double]) -> Value { .list(values.map(Value.double)) }
            let args = parameters.map(vector) + [.list([vector([1,0.4,0.1,0]), vector([180,120,1,2])])]
            let result = try XCTUnwrap(LoomShaders.renderImage("lg_sweep_wave", content: page, size: size,
                scale: scale, args: args))
            let pixels = NSBitmapImageRep(cgImage: result)
            for row in 100...140 {
                for col in stride(from: 125, through: 235, by: 5) {
                    let pixel = try XCTUnwrap(pixels.colorAt(x: col * Int(scale), y: row * Int(scale)))
                    guard pixel.redComponent < 0.02 && pixel.blueComponent > 0.98 else {
                        return XCTFail("Wave crossed the glass at (\(col), \(row)) at \(scale)×")
                    }
                }
            }
        }
    }

    func testRefractingAUniformStageDoesNotDuplicateThePressedShadow() throws {
        _ = NSApplication.shared
        try LiquidGlassMetalShaders.registerIfNeeded()
        let size = CGSize(width: 393, height: 852)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 393, height: 852, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(red: 236/255, green: 236/255, blue: 238/255, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: size))
        let stage = try XCTUnwrap(ctx.makeImage())
        func vector(_ values: [Double]) -> Value { .list(values.map(Value.double)) }
        for pressure in [0.0, 0.5, 1.0] {
            let button: [[Double]] = [[196.5,426.5,76,30], [999,4,1,1], [0.04,0.42,1,1],
                [0,0,0.12,0], [0,0,0,0], [0,0.04,0,0], [0,0,0,0], [0.6,-0.7,1,pressure]]
            let page = try XCTUnwrap(LoomShaders.renderImage("lg_surface", content: stage, size: size,
                scale: 1, args: button.map(vector)))
            let original = NSBitmapImageRep(cgImage: page)
            // A moving lens over a flat field with no glow has no pattern
            // to bend. The kept shadow must stay exactly under its caster.
            let lens: [[Double]] = [[196.5,426.5,68,0], [1,76,30,0],
                [0,0,1,1], [0,0,1,1], [0,0,1,1], [0,0,1,1], [0,0,0,0]]
            let args = lens.map(vector) + [.list([vector([1,0.4,0.1,0]), vector([196.5,426.5,pressure,2])])]
            let output = try XCTUnwrap(LoomShaders.renderImage("lg_sweep_wave", content: page, size: size,
                scale: 1, args: args))
            let swept = NSBitmapImageRep(cgImage: output)
            var maximum: CGFloat = 0
            for row in 462...496 {
                let expected = try XCTUnwrap(original.colorAt(x: 196, y: row)).greenComponent
                let actual = try XCTUnwrap(swept.colorAt(x: 196, y: row)).greenComponent
                maximum = max(maximum, abs(expected - actual))
            }
            XCTAssertLessThanOrEqual(maximum, 3.0/255, "Shadow moved at pressure \(pressure)")
        }
    }

    func testWaveKeepsTheLiveButtonWhenItsPageMoves() throws {
        _ = NSApplication.shared
        try XCTSkipUnless(LoomShaders.isAvailable, "Requires Metal")
        for (slug, id, delay) in [
            ("action-button", "stage-action-btn", 1.4),
            ("introduction", "grid-action-btn", 1.4),
            ("introduction", "grid-sweep-pay", 0.6),
            ("sweep", "stage-sweep-pay", 0.6),
            ("sweep", "sweep-play", 0.3)
        ] {
            let app = try LiquidGlassRuntimeController(initialSlug: slug, attachOffscreenWindow: true)
            let v = app.view
            func rect() throws -> CGRect { v.rect(of: try XCTUnwrap(v.element(id: id))) }
            let offset = try rect().midY - 438
            app.scrollMain(toOffset: offset)
            let pressed = try rect()
            XCTAssertTrue(v.automationTap(try XCTUnwrap(v.element(id: id))), id)
            app.stepFrames(1, dt: delay - 0.12)
            // The gallery used to be wrong even without scrolling. On the
            // article page reproduce the same displacement while pending.
            let moved = slug != "introduction"
            if moved { app.scrollMain(toOffset: offset - 36) }
            app.stepFrames(1, dt: 0.13)
            func check(detached: Bool) throws {
                var waves = [[Float]]()
                v.runtime.root.forEachDescendant { node in
                    if let effect = (node.renderObject as? LoomLayer)?.shader, effect.name == "lg_sweep_wave" {
                        waves.append(effect.args)
                    }
                }
                let args = try XCTUnwrap(waves.first, id)
                let box = try rect()
                guard args.count == 36 else { return XCTFail("Expected independent live host parameters") }
                XCTAssertEqual(CGFloat(args[32]), box.midX, accuracy: 0.6, id)
                XCTAssertEqual(CGFloat(args[33]), box.midY, accuracy: 0.6, id)
                if args[3] == 0 {
                    XCTAssertEqual(CGFloat(args[0]), pressed.midX, accuracy: 0.6, id)
                    XCTAssertEqual(CGFloat(args[1]), pressed.midY, accuracy: 0.6, id)
                }
                XCTAssertEqual(args[35], detached ? 2 : 1, id)
            }
            XCTAssertEqual(try rect().midY, pressed.midY + (moved ? 36 : 0), accuracy: 0.6, id)
            try check(detached: moved)
            app.scrollMain(toOffset: offset + 24.5)
            app.stepFrames(3)
            try check(detached: true)
            app.scrollMain(toOffset: offset)
            app.stepFrames(3)
            try check(detached: true)
            try XCTUnwrap(v.window).setContentSize(NSSize(width: 1304, height: 920))
            app.stepFrames(3)
            try check(detached: true)
        }
    }

    func testWorkIsIndependentOfAnticipationAndDoesNotLoseSubframeTime() throws {
        _ = NSApplication.shared
        for (slug, target, delay, progress, activity) in [
            ("action-button","stage-action-btn",1.4,"actionSweepProg","actionSweepEnergy"),
            ("sweep","stage-sweep-pay",0.6,"sweepProg","sweepEnergy"),
            ("sweep","sweep-play",0.3,"sweepProg","sweepEnergy")
        ] {
            let app = try LiquidGlassRuntimeController(initialSlug: slug, attachOffscreenWindow: true)
            let v = app.view
            let button = try XCTUnwrap(v.element(id: target))
            if target == "sweep-play" { app.scrollMain(toOffset: v.rect(of: button).midY - 460) }
            XCTAssertTrue(v.automationTap(try XCTUnwrap(v.element(id: target))),target)
            app.stepFrames(1,dt:delay - 0.01)
            XCTAssertEqual(v.runtime.value(of: activity)?.asDouble, 0)
            app.stepFrames(1,dt:0.03)
            XCTAssertEqual(v.runtime.value(of: activity)?.asDouble, 1)
            if target == "sweep-play" {
                XCTAssertEqual(try XCTUnwrap(v.runtime.value(of:"previewSwapAge")?.asDouble),0.02,accuracy:0.000001)
                let anchor = v.rect(of: try XCTUnwrap(v.element(id: target)))
                guard case .record(let source) = v.runtime.value(of:"sweepSource") else {
                    return XCTFail("Missing preview origin")
                }
                XCTAssertEqual(try XCTUnwrap(source["buttonX"]?.asDouble),anchor.midX,accuracy:1)
                XCTAssertEqual(try XCTUnwrap(source["buttonY"]?.asDouble),anchor.midY,accuracy:1)
            }
            let duration = target == "sweep-play" ? 3.62 : 4.18
            XCTAssertEqual(try XCTUnwrap(v.runtime.value(of: progress)?.asDouble), 0.02 / duration, accuracy: 0.000001)
            app.stepFrames(1,dt:duration - 0.03)
            XCTAssertEqual(v.runtime.value(of: activity)?.asDouble, 1)
            app.stepFrames(1,dt:0.02)
            XCTAssertEqual(v.runtime.value(of: activity)?.asDouble, 0)
        }
    }
}
