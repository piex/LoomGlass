import AppKit
import XCTest
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI
@testable import LoomGlass
import LoomGlassGallery

final class GlassReflectionTests: XCTestCase {
    func testPointerRotatesTheButtonRimWithoutMovingTheCaption() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(dark: true, initialSlug: "button", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        func box() throws -> NSRect { view.rect(of: try XCTUnwrap(view.element(id: "pull-ruler-1"))) }
        app.scrollMain(toOffset: try box().midY - 460)
        let face = try box()
        func event(_ dy: CGFloat) throws -> NSEvent {
            let point = CGPoint(x: face.midX, y: face.midY + dy)
            return try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: view.convert(point, to: nil),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
        }
        func sample(_ dy: CGFloat) throws -> (top: CGFloat, bottom: CGFloat) {
            view.mouseMoved(with: try event(dy))
            app.stepFrames(66)
            XCTAssertEqual(view.runtime.value(of: "controlLightMix")?.asDouble, 1)
            XCTAssertEqual(try box(), face)
            let png = try XCTUnwrap(app.snapshotPNG(scale: 2))
            let image = try XCTUnwrap(NSBitmapImageRep(data: png))
            func rim(_ y: CGFloat) throws -> CGFloat {
                var sum: CGFloat = 0
                for x in -12...12 {
                    let c = try XCTUnwrap(image.colorAt(x: Int(face.midX*2)+x, y: Int(y*2)))
                    sum += c.greenComponent
                }
                return sum / 25
            }
            return (try rim(face.minY+1.0), try rim(face.maxY-1.5))
        }
        let above = try sample(-105)
        let below = try sample(105)
        XCTAssertGreaterThan(above.top, below.top + 0.01)
        XCTAssertGreaterThan(below.bottom, above.bottom + 0.01)
        view.mouseExited(with: try event(150))
        app.stepFrames(1)
        let fading = try XCTUnwrap(view.runtime.value(of: "controlLightMix")?.asDouble)
        XCTAssertEqual(fading, 0.9, accuracy: 0.001)
        app.stepFrames(65)
        XCTAssertEqual(view.runtime.value(of: "controlLightMix")?.asDouble, 0)
    }

    func testClearestBadgeReflectsTheParentWithoutItsInkAndPopupCapturesItsKick() throws {
        var u = [Float](repeating: 0, count: 36)
        u[0] = 108
        u[1] = 56
        u[6] = 48
        u[7] = 11
        u[9] = 5
        u[24] = 82
        XCTAssertNil(GlassReflection.regions(.surface, uniforms: u)[0])
        u[35] = 1
        let badge = try XCTUnwrap(GlassReflection.regions(.surface, uniforms: u)[0])
        XCTAssertEqual(badge.width, 78)
        XCTAssertEqual(badge.height, 52)
        XCTAssertEqual(badge.origin, SIMD2(-24,-24))
        XCTAssertEqual(badge.fields.w, 82)
        u[9] = 8
        u[11] = 0.6
        u[20...23] = [199,179,178,133]
        let popup = try XCTUnwrap(GlassReflection.regions(.surface, uniforms: u)[0])
        XCTAssertEqual(popup.width, 116)
        XCTAssertEqual(popup.height, 93)
        XCTAssertEqual(popup.origin.y, 179-26.4, accuracy: 0.001)
        u[27] = 1
        XCTAssertNil(GlassReflection.regions(.surface, uniforms: u)[0])
    }

    func testTintedMarqueeStaysOverBothColourFields() throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            let app = try LiquidGlassRuntimeController(dark: dark, initialSlug: "badge", attachOffscreenWindow: true)
            let view = app.view
            func box(_ id: String) throws -> NSRect { view.rect(of: try XCTUnwrap(view.element(id: id))) }
            app.scrollMain(toOffset: try box("badge-tint").midY - 460)
            app.stepFrames(3)
            let card = try box("badge-tint")
            let badge = try box("badge-lens-12")
            XCTAssertEqual(badge.midX-card.minX, 20 + 48, accuracy: 0.25)
            XCTAssertEqual(badge.midY-card.minY, 20 + 11, accuracy: 0.25)
            let image = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(app.snapshotPNG(scale: 2))))
            func darkest(_ key: KeyPath<NSColor, CGFloat>, above offset: CGFloat) throws -> CGFloat {
                let x = Int((badge.midX + offset) * 2)
                let y = Int(badge.midY * 2)
                var low: CGFloat = 1
                for dx in -6...6 {
                    for dy in -7...7 {
                        let c = try XCTUnwrap(image.colorAt(x: x+dx, y: y+dy))
                        low = min(low, c[keyPath: key])
                    }
                }
                return low
            }
            // The lightest colour channel of each field is 1.0. Ink and
            // dots move, but the 35% black coating always darkens both sides.
            XCTAssertLessThan(try darkest(\.blueComponent, above: -31), 0.8)
            XCTAssertLessThan(try darkest(\.redComponent, above: 35), 0.8)
        }
    }

    func testEachClearFaceOwnsItsPictureAtHalfATexelPerPoint() throws {
        // Sizes from the WebGL uAroundBox in the Button tint demo.
        let vectors: [[Float]] = [
            [576,88,0,2],
            [144,44,40,24], [234,44,40,24], [324,44,40,24], [414,44,40,24],
            [20,21,22,23], [0,0,0,0], [0,0,-48,0], [504,44,40,24],
        ]
        var packed = vectors.flatMap { $0 }
        let regions = GlassReflection.regions(.row, uniforms: packed)
        for i in 0..<4 {
            let picture = try XCTUnwrap(regions[i])
            XCTAssertEqual(picture.width, 75)
            XCTAssertEqual(picture.height, 77)
            XCTAssertEqual(picture.origin.x, Float(144+90*i)-74.4, accuracy: 0.001)
            XCTAssertEqual(picture.origin.y, 44-60.4, accuracy: 0.001)
        }
        XCTAssertNil(regions[4], "A tint of 1 has no reflection")
        packed[20] = 9
        packed[3] = 1
        let oneX = GlassReflection.regions(.row, uniforms: packed)
        XCTAssertNil(oneX[0], "Solid green has no reflection")
        XCTAssertEqual(oneX[1...], regions[1...], "Backing scale does not move a neighbour")
    }

    func testAlarmReflectionIsAnchoredToTheTrackAsTheThumbMoves() throws {
        var u = [Float](repeating: 0, count: 36)
        u[5] = 192
        u[30] = 3
        u[32] = 184
        u[34] = 144
        for x: Float in [88, 167.5, 254, 280] {
            u[4] = x
            let p = try XCTUnwrap(GlassReflection.regions(.confirmation, uniforms: u)[0])
            XCTAssertEqual(p.width, 287)
            XCTAssertEqual(p.height, 165)
            XCTAssertEqual(p.origin.x, 184-286.4, accuracy: 0.001)
            XCTAssertEqual(p.origin.y, 192-128.4, accuracy: 0.001)
        }
        u[11] = 1
        XCTAssertNil(GlassReflection.regions(.confirmation, uniforms: u)[0])
        u[11] = 0
        u[30] = 2
        XCTAssertNil(GlassReflection.regions(.confirmation, uniforms: u)[0])
    }

    func testNearbyColourReachesOnlyTheFacingRimOnAClearThumb() throws {
        _ = NSApplication.shared
        try LiquidGlassMetalShaders.registerIfNeeded()
        let size = CGSize(width: 368, height: 276)
        // The orange neighbour ends above the rail and is never directly
        // behind the lens. A disabled mirror should lose its colour.
        for scale: CGFloat in [1,2] {
            let context = try XCTUnwrap(CGContext(data: nil, width: Int(size.width*scale),
                height: Int(size.height*scale), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.scaleBy(x: scale, y: scale)
            context.setFillColor(gray: 0.925, alpha: 1)
            context.fill(CGRect(origin: .zero, size: size))
            context.setFillColor(red: 1, green: 105/255, blue: 0, alpha: 1)
            context.fill(CGRect(x: 40, y: size.height - 132, width: 288, height: 96))
            let content = try XCTUnwrap(context.makeImage())
            func colour(_ mirror: Bool, y: CGFloat) throws -> Double {
                let vectors: [[Double]] = [
                    [184,192,49,49], [999,61.38,36.63,0], [0,0,0,0.12], [0,0.55,0.12,0.08],
                    [0,0,0,0], [0,0,0,0], [0.12,0,mirror ? 3 : 2,0], [184,48,144,0]
                ]
                let cg = try XCTUnwrap(LoomShaders.renderImage("lg_control_lens", content: content,
                    size: size, scale: scale, args: vectors.map { .list($0.map(Value.double)) }))
                let b = NSBitmapImageRep(cgImage: cg)
                let c = try XCTUnwrap(b.colorAt(x: Int(scale*184), y: Int(scale*y)))
                return c.redComponent - c.blueComponent
            }
            XCTAssertGreaterThan(try colour(true, y:153), 0.12)
            XCTAssertLessThan(abs(try colour(false, y:153)), 0.05)
            XCTAssertLessThan(abs(try colour(true, y:231)), 0.05)
        }
    }
}
