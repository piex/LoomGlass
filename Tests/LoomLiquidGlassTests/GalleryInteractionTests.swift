import AppKit
import XCTest
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI
import LoomGlassGallery

extension LoomLiquidGlassTests {
    func testReelAccumulatesPreciseScrollingUntilIdleWithReducedMotion() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "date-reel", attachOffscreenWindow: true)
        let view = app.view
        let wheel = try XCTUnwrap(view.element(id: "date-wheel-0"))
        app.scrollMain(toOffset: view.rect(of: wheel).midY - 420)
        app.stepFrames(180)
        func scroll(_ dy: Int32) throws {
            let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                           wheel1: dy, wheel2: 0, wheel3: 0))
            let rect = view.rect(of: wheel)
            view.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: cg)), at: CGPoint(x: rect.midX, y: rect.midY))
            view.updateNow()
        }
        func month(_ name: String) throws -> Value {
            try XCTUnwrap(view.runtime.value(of: name)?.asList?.first)
        }
        for (hz, dy, count) in [(60, Int32(-18), 2), (120, -15, 4)] {
            let dt = 1.0 / Double(hz)
            for reduced in [true, false] {
                view.runtime.set("reducedMotion", .bool(reduced))
                for (i, entry) in [(2, 2028), (0, 1), (1, 31)] {
                    view.handle("reelEntry", [.int(i), .int(entry)])
                }
                app.stepFrames(100)
                let january = view.runtime.value(of: "reelSummary")
                for tick in 1...count {
                    try scroll(dy)
                    app.stepFrames(1, dt: dt)
                    let target = -Double(dy) * Double(tick) / 60
                    XCTAssertEqual(try month("reelModes").text, "wheel")
                    XCTAssertEqual(try XCTUnwrap(month("reelTargets").asDouble), target, accuracy: 1e-9)
                    if reduced { XCTAssertEqual(try month("reelPositions").asDouble, target.rounded()) }
                    XCTAssertEqual(try month("reelValues").asDouble, 0)
                }
                app.stepFrames(hz / 10, dt: dt)
                XCTAssertEqual(view.runtime.value(of: "reelSummary"), january)
                XCTAssertTrue(try month("reelCommits").isTruthy)
                app.stepFrames(reduced ? hz / 12 : hz, dt: dt)
                XCTAssertEqual(try month("reelModes").text, "rest")
                XCTAssertFalse(try month("reelCommits").isTruthy)
                XCTAssertEqual(try month("reelValues").asDouble, 1)
                XCTAssertEqual(view.runtime.value(of: "reelValues")?.asList?[1].asDouble, 28)
                XCTAssertTrue(view.runtime.value(of: "reelSummary")?.text.contains("February 29") == true)
                let landing = view.runtime.value(of: "reelSummary")
                app.stepFrames(30, dt: dt)
                XCTAssertEqual(view.runtime.value(of: "reelSummary"), landing)
            }
        }
    }

    func testSearchDividerFadesIndependentlyAndReversesForAnActiveLayer() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "search", attachOffscreenWindow: true)
        let view = app.view
        let id = "stage-search-input"
        let input = try XCTUnwrap(view.element(id: id))
        app.scrollMain(toOffset: view.rect(of: input).midY - 320)
        func search(_ text: String, layer: String = "all") {
            view.runtime.set("searchQuery", .string(text))
            view.runtime.set("searchLayer", .string(layer))
            view.handle("fieldFocus", [.string(id)])
            view.updateNow()
        }
        func opacity() throws -> Double {
            try XCTUnwrap(view.element(id: id + ".divider")).style.opacity
        }
        view.runtime.set("reducedMotion", .bool(false))
        view.runtime.set("quickTempo", .bool(false))
        search("Not")
        app.stepFrames(100)
        XCTAssertEqual(try opacity(), 1)
        search("")
        app.stepFrames(6)
        XCTAssertGreaterThan(try opacity(), 0)
        XCTAssertLessThan(try opacity(), 0.1)
        app.stepFrames(6)
        XCTAssertEqual(try opacity(), 0)
        XCTAssertGreaterThan(try XCTUnwrap(view.runtime.value(of: "searchClipHeight")?.asDouble), 1)
        search("Not")
        app.stepFrames(18)
        search("")
        app.stepFrames(2)
        let fading = try opacity()
        XCTAssertLessThan(fading, 1)
        search("", layer: "apps")
        XCTAssertEqual(try opacity(), fading)
        app.stepFrames(1)
        XCTAssertGreaterThan(try opacity(), fading)
        app.stepFrames(12)
        XCTAssertEqual(try opacity(), 1)
        view.runtime.set("reducedMotion", .bool(true))
        search("")
        app.stepFrames(1)
        XCTAssertEqual(view.element(id: id + ".divider")?.style.opacity ?? 0, 0)
        app.stepFrames(2)
        XCTAssertNil(view.element(id: id + ".divider"))
    }
}
