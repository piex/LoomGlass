import AppKit
import XCTest
@_spi(LoomTools) import LoomCore
@testable import LoomGlass
import LoomGlassGallery
@_spi(LoomTools) import LoomUI

final class GlassCarouselTests: XCTestCase {
    private var carousel = GlassCarousel(count: 7, page: 1, interval: 3)
    private var now = 1.0

    private func send(_ event: String, _ amount: Double = 0, after t: Double = 0, reduced: Bool = false) {
        now += t
        carousel.handle(event, amount, pitch: 324, dimension: 740, now: now, reduced: reduced)
        // Round trip through the actual Loom representation, just like display ticks.
        carousel = GlassCarousel(carousel.value)
    }
    private func frames(_ count: Int, reduced: Bool = false) {
        for _ in 0..<count { send("tick", 1.0/120, after: 1.0/120, reduced: reduced) }
    }

    func testArrivalAndGlideAreSeparateFromTheIndicatorMorph() {
        frames(24)
        XCTAssertGreaterThan(carousel.rise.x, 0.15)
        XCTAssertEqual(carousel.body.x, 0)
        frames(15)
        XCTAssertGreaterThan(carousel.body.x, 0)
        XCTAssertEqual(carousel.bud.x, 0)
        frames(19)
        XCTAssertGreaterThan(carousel.bud.x, 0)
        XCTAssertLessThan(carousel.bud.x, carousel.body.x)
        frames(200)
        XCTAssertTrue(carousel.arrived)
        XCTAssertFalse(carousel.moving)
        send("tap", 162)  // Gap
        XCTAssertEqual(carousel.page, 1)
        send("tap", 286)
        frames(24)
        XCTAssertEqual(carousel.page, 2)
        XCTAssertEqual(carousel.position, 2 - 2 / exp(1.0), accuracy: 0.0001)
        XCTAssertEqual(carousel.dots[2], 0.516875, accuracy: 0.00002)
        let speed = carousel.speed
        let widths = carousel.dots
        send("page", 0)
        XCTAssertEqual(carousel.speed, speed)
        XCTAssertEqual(carousel.dots, widths)
        frames(27)
        XCTAssertEqual(carousel.dots.reduce(0, +), 1, accuracy: 1e-6)
        frames(300)
        XCTAssertEqual(carousel.position, 0)
        XCTAssertFalse(carousel.moving)
    }

    func testIdleGlideMeasuresGapBeforeMovingAndAnInterruptPreservesVelocity() {
        frames(260)
        send("page", 4)
        XCTAssertTrue(carousel.primeGlide)
        frames(1)
        XCTAssertEqual(carousel.position, 1, accuracy: 1e-9)
        XCTAssertGreaterThan(carousel.dots[4], 0)
        frames(24)
        XCTAssertEqual(carousel.position, 4 - 6 / exp(1.0), accuracy: 1e-5)
        let speed = carousel.speed, before = carousel.position
        send("previous")
        XCTAssertFalse(carousel.primeGlide)
        XCTAssertEqual(carousel.speed, speed, accuracy: 1e-7)
        frames(1)
        XCTAssertGreaterThan(carousel.position, before)
        send("page", 6, reduced: true)
        XCTAssertEqual(carousel.position, 6)
        XCTAssertFalse(carousel.primeGlide)
    }

    func testDelayedOpeningTickConsumesOnlyOneRefreshForMeasurement() {
        frames(260)
        send("page", 5)
        let period = 1.0 / 120.0
        var interrupted = carousel
        interrupted.handle("tick", 3 * period, pitch: 324, dimension: 740,
                           now: now + 3 * period, reduced: false, displayPeriod: period)
        frames(3)
        XCTAssertEqual(interrupted.position, carousel.position, accuracy: 0.00001)
        XCTAssertEqual(interrupted.speed, carousel.speed, accuracy: 0.00001)
        XCTAssertEqual(interrupted.dots[5], carousel.dots[5], accuracy: 0.00001)
    }

    func testGlideAccountsForElapsedTimeBeyondASingleCappedAnimationTick() {
        frames(260)
        send("page", 4)
        let period = 1.0 / 120.0
        var late = carousel
        late.handle("tick", 1.0 / 30.0, pitch: 324, dimension: 740, now: now + 6 * period,
                    reduced: false, displayPeriod: period)
        frames(6)
        XCTAssertEqual(late.position, carousel.position, accuracy: 1e-7)
        XCTAssertEqual(late.speed, carousel.speed, accuracy: 1e-7)
        XCTAssertEqual(late.dots[4], carousel.dots[4], accuracy: 1e-7)
    }

    func testAutoRotationUpdatesTheDotBeforeAdvancingTheSlide() {
        frames(260)
        send("play")
        frames(359)
        send("tick", 0.012, after: 0.012)
        XCTAssertEqual(carousel.page, 2)
        XCTAssertEqual(carousel.position, 1, accuracy: 1e-9)
        XCTAssertTrue(carousel.primeGlide)
        XCTAssertEqual(carousel.elapsed, 0.012-1.0/120, accuracy: 1e-8)
        frames(1)
        XCTAssertEqual(carousel.position, 1, accuracy: 1e-9)
        XCTAssertGreaterThan(carousel.dots[2], 0)
        frames(1)
        XCTAssertGreaterThan(carousel.position, 1)
    }

    func testDraggedDistanceUsesSlopAndHoldingCancelsVelocity() {
        send("down")
        send("drag", 3, after: 0.01)
        XCTAssertEqual(carousel.position, 1)
        for i in 1...18 { send("drag", Double(i)*11, after: 0.02) }
        XCTAssertEqual((1-carousel.position)*324, 194, accuracy: 1e-6)
        XCTAssertEqual(carousel.fingerSpeed(at: now), 0.55, accuracy: 1e-6)
        send("up", after: 0.195)
        send("release")
        XCTAssertEqual(carousel.page, 0)
        XCTAssertEqual(carousel.speed, 0)
        XCTAssertEqual(carousel.mode, .snap)
        frames(90)
        XCTAssertEqual(carousel.position, 0, accuracy: 0.001)
        send("down")
        send("drag", 204, after: 0.15)
        XCTAssertEqual(carousel.position*324, -110/(1+110.0/740), accuracy: 1e-6)
        send("cancel")
        frames(90)
        XCTAssertEqual(carousel.position, 0, accuracy: 0.001)
    }

    func testFlickAndScrollStopAtSnapPoints() {
        send("down")
        for i in 1...5 { send("drag", -10 * Double(i), after: 0.01) }
        send("release", after: 0.01)
        XCTAssertEqual(carousel.page, 2)
        XCTAssertEqual(carousel.mode, .fling)
        XCTAssertEqual(carousel.speed * 324, 1000, accuracy: 0.001)
        frames(120)
        XCTAssertEqual(carousel.position, 2)
        send("scroll", 222)
        XCTAssertEqual(carousel.position, 2 + 222.0/324, accuracy: 0.0001)
        frames(120)
        XCTAssertEqual(carousel.position, 3)
        XCTAssertEqual(carousel.page, 3)
    }

    func testAutoRotationHonorsHoverAndWrapsOnlyOnTimer() {
        send("page", 6, reduced: true)
        send("next")
        XCTAssertEqual(carousel.page, 6)
        send("play")
        frames(144)
        send("hover", 1)
        frames(360)
        XCTAssertEqual(carousel.elapsed, 1.2, accuracy: 1e-6)
        XCTAssertFalse(carousel.moving)
        send("hover")
        frames(218)
        XCTAssertEqual(carousel.page, 0)
        XCTAssertTrue(carousel.playing)
        send("next")
        XCTAssertFalse(carousel.playing)
        send("page", 3, reduced: true)
        frames(20, reduced: true)
        XCTAssertEqual(carousel.position, 3)
        XCTAssertEqual(carousel.dots[3], 1)
        XCTAssertFalse(carousel.moving)
    }

    func testWindowKeyboardMovesFocusAndKeepsRowsIndependent() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "carousel", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        window.makeFirstResponder(view)
        func key(_ code: UInt16, flags: NSEvent.ModifierFlags = []) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
            window.sendEvent(event)
            app.settle()
        }
        func read(_ index: Int) throws -> GlassCarousel {
            let pair = try XCTUnwrap(view.runtime.value(of: "carousels")?.asList)
            return GlassCarousel(pair[index])
        }
        let item = try XCTUnwrap(view.element(id: "stage-carousel-viewport"))
        app.scrollMain(toOffset: view.rect(of: item).midY - 460)
        app.stepFrames(2)
        view.focus(try XCTUnwrap(view.element(id: "stage-carousel-dot-1")),showingRing:true,preventScroll:true)
        try key(119) // End
        XCTAssertEqual(view.focused?.style.id, "stage-carousel-dot-6")
        XCTAssertEqual(try read(0).page, 6)
        try key(125)
        XCTAssertEqual(view.focused?.style.id, "stage-carousel-dot-0")
        XCTAssertEqual(try read(0).page, 0)
        try key(123)
        XCTAssertEqual(view.focused?.style.id, "stage-carousel-dot-6")
        try key(115) // Home
        XCTAssertEqual(try read(0).page, 0)
        view.focus(try XCTUnwrap(view.element(id: "stage-carousel-viewport")),showingRing:true,preventScroll:true)
        try key(126)
        XCTAssertEqual(try read(0).page, 0) // A viewport clamps at the edges.
        try key(125)
        XCTAssertEqual(try read(0).page, 1)
        view.focus(try XCTUnwrap(view.element(id: "row-carousel-viewport")),showingRing:true)
        try key(124)
        XCTAssertEqual(try read(1).page, 2)
        XCTAssertEqual(try read(0).page, 1)
        try key(123)
        XCTAssertEqual(try read(1).page, 1)
    }

    func testWindowWheelUsesOnlyTheTrackUnderThePointer() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "carousel", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        let element = try XCTUnwrap(view.element(id: "stage-carousel-viewport"))
        app.scrollMain(toOffset: view.rect(of: element).midY - 460)
        app.stepFrames(2)
        let rect = view.rect(of: try XCTUnwrap(view.element(id: "stage-carousel-viewport")))
        let p = view.convert(NSPoint(x: rect.midX, y: rect.midY),to:nil)
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil,units:.pixel,wheelCount:2,
                                      wheel1:-144,wheel2:0,wheel3:0))
        cg.location = CGPoint(x:p.x,y:(NSScreen.screens.first?.frame.height ?? 0) - p.y)
        let event = try XCTUnwrap(NSEvent(cgEvent:cg))
        XCTAssertTrue(rect.contains(view.convert(event.locationInWindow, from:nil)))
        window.sendEvent(event)
        app.settle()
        let pair = try XCTUnwrap(view.runtime.value(of: "carousels")?.asList)
        let state = GlassCarousel(pair[0])
        XCTAssertEqual(state.mode,.scrolling)
        XCTAssertGreaterThan(state.position,1)
        XCTAssertLessThanOrEqual(state.position,6)
        XCTAssertFalse(state.playing)
        XCTAssertNotEqual(GlassCarousel(pair[1]).mode,.scrolling)
        app.stepFrames(95)
        let settled = GlassCarousel(try XCTUnwrap(view.runtime.value(of: "carousels")?.asList?[0]))
        XCTAssertEqual(settled.mode,.rest)
        XCTAssertEqual(settled.position,Double(settled.page),accuracy:0.0001)
    }
}
