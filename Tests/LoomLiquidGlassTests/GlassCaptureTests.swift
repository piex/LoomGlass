import AppKit
import XCTest
import LoomCompiler
@_spi(LoomTools) @testable import LoomCore
@_spi(LoomTools) @testable import LoomUI
import LoomGlass
import LoomGlassGallery

final class GlassCaptureTests: XCTestCase {
    func testKeyboardRingMatchesButtonShapeTracksScrollingAndLeavesTheTrigger() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "dialog", attachOffscreenWindow: true)
        let view = app.view
        let trigger = try XCTUnwrap(view.element(id: "stage-dialog-trigger"))
        let offset = view.rect(of: trigger).midY - 460
        app.scrollMain(toOffset: offset)
        view.focus(trigger)
        let ring = view.focusRing
        func check(_ item: Element, radius: CGFloat) {
            XCTAssertFalse(ring.isHidden)
            let frame = view.rect(of: item).insetBy(dx: -4, dy: -4)
            XCTAssertEqual(ring.frame, frame)
            XCTAssertEqual(ring.cornerRadius, radius + 4)
            XCTAssertEqual(ring.borderWidth, 2)
            XCTAssertEqual(ring.borderColor, LoomTheme.rgb(0x3291ff))
        }
        check(trigger, radius: 24)
        app.scrollMain(toOffset: offset + 50)
        check(trigger, radius: 24)
        app.scrollMain(toOffset: 1100)
        XCTAssertTrue(ring.isHidden)
        app.scrollMain(toOffset: offset)
        check(trigger, radius: 24)
        XCTAssertTrue(view.automationTap(trigger))
        app.stepFrames(40)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(view.focusedFieldId, "stage-dialog-name")
        XCTAssertTrue(ring.isHidden)
        let save = try XCTUnwrap(view.element(id: "stage-dialog-save"))
        view.focus(save)
        check(save, radius: 24)
        view.handle("key", [.string("escape")])
        app.stepFrames(16)
        app.openSlug("button")
        let project = try XCTUnwrap(view.element(id: "button-corners-new"))
        view.focus(project)
        app.settle()
        check(project, radius: 16)
    }

    func testVisibleDropletHasBlueGlassBeforeTheFirstDrawableAndOnlyOneCover() throws {
        _ = NSApplication.shared
        try LiquidGlassHostProfile.install()
        try XCTSkipUnless(LoomShaders.isAvailable, "Requires Metal")
        let source = """
        ZStack {
            Rect().fill("#ececee").frame(width: 320,height: 128)
        }.frame(width: 320,height: 128)
            .layerEffect("lg_surface",[130,64,96,24],[999,4,1,1],"#0a6cff",
                [0,0,0.12,0],[262,64,24,0],[0,0.04,0,0],[0,0,0,0],[0.6,-0.7,1,0])
            .id("launch")
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let size = NSRect(x: 0, y: 0, width: 320, height: 128)
        let view = LoomView(document: document, theme: .light, frame: size, trust: .app)
        let window = NSWindow(contentRect: size, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil }
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "launch")?.renderObject as? LoomLayer)
        let state = try XCTUnwrap(layer.shader)
        let root = try XCTUnwrap(view.layer)
        XCTAssertEqual(state.draws, 0)
        state.installInitialCover(in: root)
        let cover = try XCTUnwrap(layer.sublayers?.first(where: { $0 is LoomShaderSource && $0.contents != nil }))
        let image = cover.contents as! CGImage
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 320, height: 128, bitsPerComponent: 8,
                                         bytesPerRow: 1280, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: size)
        let p = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        for x in [130, 262] {
            let index = (64 * 320 + x) * 4
            XCTAssertGreaterThan(Int(p[index+2]) - Int(p[index]), 120)
            XCTAssertEqual(p[index+3], 255)
        }
        state.installInitialCover(in: root)
        XCTAssertEqual(layer.sublayers?.filter { $0 is LoomShaderSource && $0.contents != nil }.count, 1)
        let end = Date().addingTimeInterval(1)
        while state.draws == 0 && Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        XCTAssertGreaterThan(state.draws, 0)
        XCTAssertNil(cover.superlayer)
        state.installInitialCover(in: root)
        XCTAssertFalse(layer.sublayers?.contains(where: { $0 is LoomShaderSource && $0.contents != nil }) == true)
    }

    func testButtonHandoffKeepsThreeLightsInOneRowAndClearsThemOnIdle() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "button", attachOffscreenWindow: true)
        try XCTSkipUnless(LoomShaders.isAvailable, "Requires Metal")
        let view = app.view
        let window = try XCTUnwrap(view.window)
        func center(_ i: Int) throws -> CGPoint {
            let rect = view.rect(of: try XCTUnwrap(view.element(id: "pull-ruler-\(i)")))
            return CGPoint(x: rect.midX, y: rect.midY)
        }
        app.scrollMain(toOffset: try center(0).y - 460)
        let point = try center(1)
        func row() throws -> LoomShaderState {
            var shaders = [LoomShaderState]()
            view.runtime.root.forEachDescendant { element in
                if let layer = element.renderObject as? LoomLayer, let effect = layer.shader,
                   effect.name == "lg_pill_row", view.rect(of: element).contains(point) {
                    shaders.append(effect)
                }
            }
            XCTAssertEqual(shaders.count, 1, "A previous press must not mount a second backdrop")
            return try XCTUnwrap(shaders.first)
        }
        func press(_ i: Int) throws {
            let p = view.convert(try center(i), to: nil)
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            view.mouseDown(with: try event(.leftMouseDown))
            app.stepFrames(5)
            view.mouseUp(with: try event(.leftMouseUp))
            app.stepFrames(2)
        }
        let surface = try row()
        guard surface.args.count == 72 else { return XCTFail("Expected 8 base and 10 light vectors") }
        XCTAssertTrue(surface.args.dropFirst(32).allSatisfy { $0 == 0 })
        try press(0)
        try press(2)
        try press(1)
        XCTAssertTrue(try row() === surface)
        XCTAssertEqual(surface.args[20], 2)
        for i in [0, 2] {
            XCTAssertGreaterThan(surface.args[32+4*i+2], 0)
            XCTAssertGreaterThan(surface.args[32+4*i+3], 0)
            XCTAssertGreaterThan(surface.args[52+4*i], 0)
            XCTAssertEqual(surface.args[52+4*i+2], 48)
            XCTAssertEqual(surface.args[52+4*i+3], 1)
        }
        for i in [1, 3, 4] { XCTAssertEqual(surface.args[52+4*i+3], 0) }
        try press(0)
        XCTAssertEqual(surface.args[20], 1)
        XCTAssertEqual(surface.args[55], 0, "Re-grab must move the old light back to the pressed slot")
        XCTAssertEqual(surface.args[59], 1)
        app.stepFrames(180)
        XCTAssertTrue(try row() === surface)
        XCTAssertTrue(surface.args.dropFirst(32).allSatisfy { $0 == 0 })
    }

    func testOnlyOptedInShadersHaveTrailingVectorsAndPadding() throws {
        try LiquidGlassHostProfile.install()
        let vector = Value.list([1, 2, 3, 4])
        let head = Array(repeating: vector, count: 7)
        let regular = LoomShaderState.pack(head + [vector], theme: .light)
        XCTAssertEqual(regular.count, 32)
        let padded = LoomShaderState.pack(head + [vector], theme: .light, effect: "lg_pill_row")
        XCTAssertEqual(padded, regular + [Float](repeating: 0, count: 40))
        let extra = Value.list([vector] + Array(repeating: Value.list([5,6,7,8]), count: 14))
        let packed = LoomShaderState.pack(head + [extra], theme: .light, effect: "lg_pill_row")
        XCTAssertEqual(packed.count, 72)
        XCTAssertEqual(Array(packed.prefix(32)), regular)
        XCTAssertEqual(Array(packed.suffix(4)), [5,6,7,8])
    }

    func testPendingTransitionReusesOneCoverAndKeepsItImmutableForTheLivePage() throws {
        _ = NSApplication.shared
        try LiquidGlassHostProfile.install()
        try XCTSkipUnless(LoomShaders.isAvailable, "Requires Metal")
        let source = """
        state prepared = false
        state changed = false
        state energy = 0.0
        ZStack {
            Rect().fill(changed ? "#0000ff" : "#ff0000").frame(width: 128,height: 64)
        }.frame(width: 128,height: 64)
            .layerEffect(prepared ? "lg_sweep_wave" : "",[64,32,0.2,1],[energy,32,24,0.28]).id("page")
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let size = NSRect(x: 0, y: 0, width: 128, height: 64)
        let wasKeeping = LoomShaderState.keepsCaptures
        LoomShaderState.keepsCaptures = true
        defer { LoomShaderState.keepsCaptures = wasKeeping }

        func pixel(_ image: CGImage?) throws -> [UInt8] {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                             bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(try XCTUnwrap(image), in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let p = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
            return [p[0], p[1], p[2], p[3]]
        }
        for pending in [true, false] {
            let view = LoomView(document: document, theme: .light, frame: size, trust: .app)
            let window = NSWindow(contentRect: size, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            defer { window.contentView = nil }
            view.updateNow()
            CATransaction.flush()
            let layer = try XCTUnwrap(view.element(id: "page")?.renderObject as? LoomLayer)
            view.runtime.set("prepared", .bool(true))
            if !pending {
                view.runtime.set("energy", .double(1))
                view.runtime.set("changed", .bool(true))
            }
            view.updateNow()
            let state = try XCTUnwrap(layer.shader)
            func waitForDraw(_ count: Int) {
                let end = Date().addingTimeInterval(1)
                while state.draws < count && Date() < end {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.005))
                }
                XCTAssertGreaterThanOrEqual(state.draws, count)
            }
            waitForDraw(1)
            XCTAssertEqual(state.captures, pending ? 0 : 1)
            let prior = try XCTUnwrap(state.previousTexture)
            let old = try pixel(LoomShaders.readBack(prior))
            XCTAssertGreaterThan(old[0], 200)
            XCTAssertLessThan(old[2], 80)
            if pending {
                view.runtime.set("changed", .bool(true))
                view.runtime.set("energy", .double(1))
                view.updateNow()
                waitForDraw(2)
            }
            let live = try pixel(state.lastCapture)
            XCTAssertGreaterThan(live[2], 200)
            XCTAssertLessThan(live[0], 80)
            XCTAssertTrue(state.previousTexture === prior)
            XCTAssertEqual(try pixel(LoomShaders.readBack(prior)), old)
        }
    }

    // Like a carousel slide, the face is half opaque, can overlap its old
    // position, and moves across a transparent layer before refraction.
    func testCarouselRecaptureClearsTransparentPixelsBeforeEachFrame() throws {
        _ = NSApplication.shared
        try LiquidGlassHostProfile.install()
        try XCTSkipUnless(LoomShaders.isAvailable, "Requires Metal")
        let wasKeeping = LoomShaderState.keepsCaptures
        LoomShaderState.keepsCaptures = true
        defer { LoomShaderState.keepsCaptures = wasKeeping }
        let source = """
        state travel = -24.0
        ZStack {
            Rect().fill("#ffffff").frame(width: 48,height: 24).opacity(0.5).offset(x: travel)
        }.frame(width: 128,height: 48)
            .layerEffect("lg_carousel_bend",[0.0,128.0,48.0,48.0+travel*0.02]).id("slides")
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let size = NSRect(x: 0, y: 0, width: 128, height: 48)
        let view = LoomView(document: document, theme: .light, frame: size, trust: .app)
        let window = NSWindow(contentRect: size, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil }
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "slides")?.renderObject as? LoomLayer)
        let state = try XCTUnwrap(layer.shader)
        for (number, shift) in [-24, -8, 8, 24].enumerated() {
            let start = state.captures
            if number > 0 {
                view.runtime.set("travel", .double(Double(shift)))
                view.updateNow()
            }
            let end = Date().addingTimeInterval(1)
            while (state.captures <= start || state.draws < number+1) && Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            }
            if number > 0 { XCTAssertGreaterThan(state.captures, start) }
            let image = try XCTUnwrap(state.lastCapture)
            let ctx = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width*4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let p = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
            for x in stride(from: 4, to: 128, by: 16) {
                let alpha = p[((image.height/2)*image.width+x*image.width/128)*4+3]
                XCTAssertEqual(Double(alpha), abs(x-64-shift) < 24 ? 128 : 0,
                               accuracy: 1, "frame \(number), x \(x)")
            }
        }
    }
}
