import AppKit
import XCTest
@_spi(LoomTools) import LoomCore
import LoomCompiler
@testable import LoomGlass
import LoomGlassGallery
import LoomTools
@_spi(LoomTools) import LoomUI

final class LoomLiquidGlassTests: XCTestCase {
    func testBadgeAnchorsToInnerCardBorderInBothLayouts() throws {
        _ = NSApplication.shared
        for (slug,prefix) in [("badge","stage"),("introduction","grid")] {
            let app = try LiquidGlassRuntimeController(initialSlug: slug, attachOffscreenWindow: true)
            let view = app.view
            func bounds(_ id: String) throws -> NSRect {
                view.rect(of: try XCTUnwrap(view.element(id: id),id))
            }
            let hostID = prefix + "-badge-card"
            app.scrollMain(toOffset: max(0, try bounds(hostID).midY - 460))
            app.stepFrames(3)
            let host = try bounds(hostID)
            let lens = try bounds("badge-lens-0")
            let anchor = try bounds(prefix + "-badge-new")
            XCTAssertEqual(anchor.size, CGSize(width: 64, height: 22))
            XCTAssertEqual(lens.midX, anchor.midX, accuracy: 0.01)
            XCTAssertEqual(lens.midY, anchor.midY, accuracy: 0.01)
            // Absolute -top-2.5 -right-2.5 is measured inside the 1 pt border.
            XCTAssertEqual(anchor.maxX-host.maxX, 9, accuracy: 0.5)
            XCTAssertEqual(host.minY-anchor.minY, 9, accuracy: 0.5)
        }
    }

    func testBundledTypefacesAndAlarmBaselineInBothAppearances() throws {
        _ = NSApplication.shared
        for theme in [LiquidGlassHostProfile.lightTheme, LiquidGlassHostProfile.darkTheme] {
            for (token, family, size) in [
                ("display", "Cal Sans", 40), ("badgeMonth", "Cal Sans", 24),
                ("alarmPrompt", "Geist", 18), ("alarmDisplay", "Cal Sans", 18),
                ("waveCode", "Geist Mono", 12), ("sectionTitle", "Geist", 22)
            ] {
                let font = try XCTUnwrap(theme.nativeFonts[token], token)
                XCTAssertEqual(font.familyName, family, token)
                XCTAssertEqual(font.pointSize, CGFloat(size), token)
            }
        }
        let app = try LiquidGlassRuntimeController(initialSlug: "slide-to-confirm", attachOffscreenWindow: true)
        for dark in [false, true] {
            app.setDarkTheme(dark)
            app.stepFrames(3)
            var fragments: [String: CGRect] = [:]
            app.view.runtime.root.forEachDescendant { node in
                if node.kind == .text, ["Time to", "wake up"].contains(node.style.text) {
                    fragments[node.style.text] = app.view.rect(of: node)
                }
            }
            let lead = try XCTUnwrap(fragments["Time to"])
            let title = try XCTUnwrap(fragments["wake up"])
            // DOM span advances from the two production web fonts at 18 px.
            XCTAssertEqual(lead.width, 60.25, accuracy: 1)
            XCTAssertEqual(title.width, 68.109, accuracy: 1)
            XCTAssertEqual(title.minX - lead.maxX, 4.5, accuracy: 0.5)
            XCTAssertEqual(lead.midY, title.midY, accuracy: 1)
            XCTAssertEqual(lead.height, 28, accuracy: 0.5)
            XCTAssertEqual(title.height, 28, accuracy: 0.5)
        }
    }

    func testBadgeFillsItsPaddedSnapshotWithTheNearestParentColor() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "badge", attachOffscreenWindow: true)
        for dark in [false, true] {
            if dark { app.setDarkTheme(true) }
            app.stepFrames(2)
            let panel: UInt32 = dark ? 0x262626ff : 0xffffffff
            let samples: [(Int, UInt32, CGFloat)] = [
                (1, 0xffd60aff, 76), (2, 0xff375fff, 76), (3, 0x0a84ffff, 76),
                (4, panel, 76), (11, panel, 76), (13, panel, 84)
            ]
            for (index, rgba, width) in samples {
                let badge = try XCTUnwrap(app.view.element(id: "badge-lens-\(index)"))
                var colors = [ColorRef]()
                badge.forEachDescendant { e in
                    if e.frame.size == CGSize(width: width, height: 56), let color = e.style.background {
                        colors.append(color)
                    }
                }
                // The host can overhang a rounded tile. Even the overhanging
                // part must refract the same base color underneath the tint.
                XCTAssertEqual(colors.first, .rgba(rgba), "badge \(index), dark \(dark)")
            }
        }
    }

    func testBadgeAndWidgetCaptionsFollowGeistTrackingAndTabularPrices() throws {
        _ = NSApplication.shared
        for slug in ["badge", "card"] {
            let app = try LiquidGlassRuntimeController(initialSlug: slug, attachOffscreenWindow: true)
            let view = app.view
            app.stepFrames(3)
            func label(_ text: String) throws -> Element {
                var result: Element?
                view.runtime.root.forEachDescendant {
                    if $0.kind == .text && $0.style.text == text { result = $0 }
                }
                return try XCTUnwrap(result, text)
            }
            if slug == "badge" {
                // Chromium DOM widths at the desktop breakpoint with Geist loaded.
                for (text, expected) in [("Night Drive LP",109.2), ("Starter",55.11),
                                         ("$26",27.44), ("$18",28.58), ("$0",24.61)] {
                    let node = try label(text)
                    let size = view.textSystem.measureText(node, maxWidth: 384)
                    XCTAssertEqual(Double(size.width), expected, accuracy: 1, text)
                    XCTAssertLessThan(size.height, 30, text)
                }
                let lens = try XCTUnwrap(view.element(id: "badge-lens-13"))
                let team = try label("Team")
                XCTAssertEqual(view.rect(of: lens).midX - 36 - view.rect(of: team).maxX, 10, accuracy: 0.5)
                XCTAssertEqual(view.rect(of: lens).midY, view.rect(of: team).midY, accuracy: 0.5)
                // CSS top-5 left-5 positions the 96 × 22 lens inside a 230.5 pt
                // cover. Do not round its origin while centering the source.
                let cover = view.rect(of: try XCTUnwrap(view.element(id: "badge-tint")))
                let sold = view.rect(of: try XCTUnwrap(view.element(id: "badge-lens-12")))
                XCTAssertEqual(sold.midX - 48 - cover.minX, 20, accuracy: 0.01)
                XCTAssertEqual(sold.midY - 11 - cover.minY, 20, accuracy: 0.01)
                XCTAssertEqual(try XCTUnwrap(label("Colour Fields").effectiveFont.letterSpacing), -0.6, accuracy: 0.001)
            } else {
                for (text, spacing) in [("16°", -1.76), ("420", -0.78), ("MOVE · KCAL", 0.275),
                                         ("NOW PLAYING", 0.275), ("Slow Liquid", -0.17)] {
                    let actual = try XCTUnwrap(label(text).effectiveFont.letterSpacing)
                    XCTAssertEqual(Double(actual), spacing, accuracy: 0.001, text)
                }
            }
        }
    }

    func testBadgeHoverOnlyAcceleratesItsOwnTileAndDecaysAfterExit() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "badge", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        let tile = try XCTUnwrap(view.element(id: "badge-colour-0"))
        app.scrollMain(toOffset: view.rect(of: tile).midY - 440)
        let target = view.rect(of: try XCTUnwrap(view.element(id: "badge-colour-0")))
        func move(_ point: NSPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved,
                location: view.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 0, pressure: 0))
            window.sendEvent(event)
            view.mouseMoved(with: event)
        }
        func rate(_ i: Int) throws -> Double {
            try XCTUnwrap(view.runtime.value(of: "badgeSampleRate")?.asList?[i].asDouble)
        }
        try move(NSPoint(x: target.midX, y: target.midY))
        app.stepFrames(60)
        // The badge is near the upper right of its tile. The entire tile
        // controls the flow, while the cursor lights each lens independently.
        let aim = try XCTUnwrap(view.runtime.value(of: "controlAim")?.asList)
        for i in 0..<3 {
            let lens = view.rect(of: try XCTUnwrap(view.element(id: "badge-lens-\(i + 1)")))
            let vector = try XCTUnwrap(aim[18+i].asList)
            XCTAssertEqual(try XCTUnwrap(vector.first?.asDouble), target.midX - lens.midX, accuracy: 0.01)
            XCTAssertEqual(try XCTUnwrap(vector.last?.asDouble), target.midY - lens.midY, accuracy: 0.01)
        }
        XCTAssertGreaterThan(try XCTUnwrap(view.runtime.value(of: "controlLightMix")?.asDouble), 0.99)
        XCTAssertEqual(try rate(0), 3.5 - 2.5 * pow(1 - 1.6/60, 60), accuracy: 0.06)
        XCTAssertEqual(try rate(1), 1, accuracy: 0.001)
        try move(NSPoint(x: 261, y: 265))
        app.stepFrames(6)
        XCTAssertGreaterThan(try rate(0), 2.4)
        app.stepFrames(114)
        XCTAssertEqual(try rate(0), 1, accuracy: 0.10)
    }

    func testCardBackdropHasACommonLoopAndWidgetsAreStationary() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "card", attachOffscreenWindow: true)
        let view = app.view
        let stage = view.rect(of: try XCTUnwrap(view.element(id: "stage-card-stage")))
        app.scrollMain(toOffset: stage.midY - 460)
        func phase() throws -> Double {
            try XCTUnwrap(view.runtime.value(of: "cardPhase")?.asDouble)
        }
        let start = try phase()
        app.step(dt: 0.5)
        XCTAssertEqual(try phase(), start + 0.5, accuracy: 0.001)
        app.step(dt: 239.5)
        XCTAssertEqual(try phase(), start, accuracy: 0.001)
        let widgets = view.rect(of: try XCTUnwrap(view.element(id: "card-wallpaper-widgets")))
        let panel = view.rect(of: try XCTUnwrap(view.element(id: "preview-glass-card-widgets.loom")))
        XCTAssertEqual(panel.width, 740, accuracy: 0.5)
        XCTAssertEqual(panel.height, 566, accuracy: 0.5)
        XCTAssertEqual(widgets.width, panel.width - 2 * 48, accuracy: 0.5)
        XCTAssertEqual(widgets.midX, panel.midX, accuracy: 0.5)
        XCTAssertEqual(widgets.midY, panel.midY, accuracy: 0.5)
        XCTAssertEqual(widgets.height, 470, accuracy: 0.5)
        // scrollMain takes an absolute offset. Only the initial rect is in unscrolled coordinates.
        app.scrollMain(toOffset: stage.maxY)
        let hidden = view.rect(of: try XCTUnwrap(view.element(id: "stage-card-stage")))
        XCTAssertLessThanOrEqual(hidden.maxY, 0.5)
        let visible = view.rect(of: try XCTUnwrap(view.element(id: "card-wallpaper-widgets")))
        XCTAssertGreaterThan(visible.minY, 64)
        XCTAssertLessThan(visible.maxY, 920)
        let offscreen = try phase()
        app.step(dt: 0.25)
        XCTAssertEqual(try phase(), offscreen, accuracy: 0.001)
    }

    func testAccordionReversesInPlaceAndEscapeRestoresFocus() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(dark: true, initialSlug: "accordion", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        func button(_ id: String) throws -> Element {
            try XCTUnwrap(view.element(id: "stage-acc-" + id))
        }
        func row(_ name: String, _ index: Int) throws -> Double {
            try XCTUnwrap(view.runtime.value(of: name)?.asList?[index].asDouble)
        }
        let center = try button("zakat")
        app.scrollMain(toOffset: view.rect(of: center).midY - 460)
        XCTAssertTrue(view.automationTap(try button("shahada")))
        app.stepFrames(6)
        let alpha = try XCTUnwrap(view.runtime.value(of: "accNavAlpha")?.asDouble)
        XCTAssertGreaterThan(alpha, 0)
        XCTAssertLessThan(alpha, 1)
        XCTAssertEqual(try row("accBody", 0), 0)
        app.stepFrames(30)
        let card = view.rect(of: try button("shahada"))
        XCTAssertEqual(card.width, 400, accuracy: 0.5)
        XCTAssertEqual(card.height, 128, accuracy: 0.5)
        XCTAssertTrue(view.automationTap(try button("prev")))
        XCTAssertEqual(view.runtime.value(of: "accOpenIdx")?.asInt, 0)
        XCTAssertTrue(view.automationTap(try button("next")))
        app.stepFrames(12)
        let progress = try row("accRows", 1)
        let content = try row("accBody", 1)
        XCTAssertGreaterThan(progress, 0.1)
        XCTAssertLessThan(progress, 0.6)
        XCTAssertGreaterThan(content, 0)
        XCTAssertTrue(view.automationTap(try button("prev")))
        app.stepFrames(1)
        XCTAssertLessThan(try row("accRows", 1), progress)
        XCTAssertLessThanOrEqual(try row("accBody", 1), content)
        app.stepFrames(38)
        window.makeFirstResponder(view)
        view.focus(try button("close"))
        window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)))
        app.stepFrames(36)
        XCTAssertEqual(view.runtime.value(of: "accOpenIdx")?.asInt, -1)
        XCTAssertEqual(view.focused?.style.id, "stage-acc-shahada")
        XCTAssertNil(view.element(id: "stage-acc-close"))
        XCTAssertEqual(try row("accRows", 0), 0, accuracy: 0.001)
    }

    func testAccordionFAQHeightOvershootsWhileAnswerClears() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "accordion", attachOffscreenWindow: true)
        let view = app.view
        let block = try XCTUnwrap(view.element(id: "stage-accordion-tiles"))
        app.scrollMain(toOffset: view.rect(of: block).midY - 460)
        func progress(_ i: Int) throws -> Double {
            try XCTUnwrap(view.runtime.value(of: "tileRows")?.asList?[i].asDouble)
        }
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "stage-tile-excused"))))
        app.stepFrames(14)
        XCTAssertGreaterThan(try progress(1), 1.06)
        XCTAssertLessThan(try progress(0), -0.06)
        app.stepFrames(40)
        XCTAssertEqual(try progress(1), 1, accuracy: 0.002)
        XCTAssertEqual(view.runtime.value(of: "tileAnswerAlpha")?.asList?[1].asDouble, 1)
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "stage-tile-excused"))))
        app.stepFrames(54)
        XCTAssertEqual(view.runtime.value(of: "tileOpenIdx")?.asInt, -1)
        XCTAssertEqual(try progress(1), 0, accuracy: 0.002)
    }

    func testDeployPressStartsMergeBeforeActivationAndReleasesOnCancel() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "action-button", attachOffscreenWindow: true)
        let view = app.view
        let button = try XCTUnwrap(view.element(id: "stage-action-btn"))
        let frame = view.rect(of: button)
        let window = try XCTUnwrap(view.window)
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type,
                location: view.convert(NSPoint(x: x, y: frame.midY), to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        func spring(_ name: String, _ index: Int) throws -> Double {
            try XCTUnwrap(view.runtime.value(of: name)?.asList?[index].asList?.first?.asDouble)
        }
        view.mouseDown(with: try mouse(.leftMouseDown, frame.midX))
        app.stepFrames(7)
        XCTAssertEqual(view.runtime.value(of: "actionPhase")?.asInt, 0)
        XCTAssertGreaterThan(try spring("actionMerge", 2), 0.1)
        guard case .record(let lamp) = view.runtime.value(of: "actionLights")?.asList?[2] else {
            return XCTFail("Missing deploy light")
        }
        XCTAssertGreaterThan(try XCTUnwrap(lamp["glow"]?.asDouble), 0.5)
        XCTAssertEqual(try spring("actionMerge", 3), 0)
        view.mouseDragged(with: try mouse(.leftMouseDragged, frame.maxX + 90))
        view.mouseUp(with: try mouse(.leftMouseUp, frame.maxX + 90))
        app.stepFrames(100)
        XCTAssertEqual(view.runtime.value(of: "actionPhase")?.asInt, 0)
        XCTAssertEqual(try spring("actionMerge", 2), 0, accuracy: 0.01)
    }

    func testTrackedAmountUsesTheSameTabularFiguresAndTightSpacingAsTheDOM() throws {
        _ = NSApplication.shared
        try LiquidGlassHostProfile.install()
        let libraries = LiquidGlassHostProfile.makeLibraries()
        func positions(_ text: String, _ token: String, _ spacing: Double) throws -> [Double] {
            let run = libraries.callPure("lg.trackedLabel",[.string(text),.string(token),.double(spacing)])
            return try XCTUnwrap(run.asList).map { try XCTUnwrap($0.asDouble) }
        }
        for (label, width) in [("$48.00",116.171875),("Paid",71.796875)] {
            let run = try positions(label,"orderPrice",-0.9)
            XCTAssertEqual(run.count,label.count+1)
            XCTAssertEqual(run[0],width,accuracy:0.1)
            let normal = try positions(label,"orderPrice",0)
            XCTAssertEqual(normal[0]-run[0],Double(label.count)*0.9,accuracy:0.0001)
        }
        // Zero tracking still requests the width. Animated centres for the
        // same token must not be returned from the tracked-run cache.
        _ = try positions("Paid","dialogButton",0)
        XCTAssertEqual(libraries.callPure("lg.buttonLetterCenters",[.string("Paid")]).asList?.count,4)
    }

    func testSweepResetHasTheMeasuredCaptionBoxAndClearsHover() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug:"sweep",attachOffscreenWindow:true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        let pay = try XCTUnwrap(view.element(id:"stage-sweep-pay"))
        let center = view.rect(of:pay)
        XCTAssertTrue(view.automationTap(pay))
        app.stepFrames(1,dt:6)
        app.stepFrames(35,dt:1.0/30)
        let reset = try XCTUnwrap(view.element(id:"stage-sweep-reset"))
        let box = view.rect(of:reset)
        // CSS text-sm in the first line of a 40 pt row after a 24 pt gap.
        XCTAssertEqual(box.width,111.516,accuracy:0.6)
        XCTAssertEqual(box.height,20,accuracy:0.1)
        XCTAssertEqual(box.midX,center.midX,accuracy:0.5)
        XCTAssertEqual(box.midY,center.midY+58,accuracy:0.5)
        let hover = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,
            location:view.convert(NSPoint(x:box.midX,y:box.midY),to:nil),modifierFlags:[],
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
            context:nil,eventNumber:1,clickCount:0,pressure:0))
        window.sendEvent(hover)
        view.mouseMoved(with:hover)
        app.stepFrames(2)
        XCTAssertEqual(view.runtime.value(of:"sweepResetHovered"),.bool(true))
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id:"stage-sweep-reset"))))
        app.stepFrames(2)
        XCTAssertEqual(view.runtime.value(of:"sweepResetHovered"),.bool(false))
        XCTAssertEqual(view.runtime.value(of:"sweepPaid"),.bool(false))
    }

    func testActionSizerMatchesTheObservedLabelAndIconSlots() throws {
        _ = NSApplication.shared
        // The sizer measures the unbroken word. The check occupies the smaller
        // merged slot until the user explicitly resets the action.
        for (slug,control,reset,idle,pending,success) in [
            ("sweep","stage-sweep-pay","stage-sweep-reset",162.0,115.0,97.0),
            ("action-button","stage-action-btn","stage-action-reset",252.0,138.0,134.0)
        ] {
            let app = try LiquidGlassRuntimeController(initialSlug:slug,attachOffscreenWindow:true)
            let view = app.view
            func width() throws -> Double {
                view.rect(of:try XCTUnwrap(view.element(id:control))).width
            }
            func tap(_ id: String) throws {
                XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id:id))),id)
            }
            XCTAssertEqual(try width(),idle,accuracy:0.25)
            try tap(control)
            app.stepFrames(29)
            // The host is already at its measured width while the nod still
            // scales both axes. Check layout and presentation separately.
            let host = try XCTUnwrap(view.element(id:control))
            XCTAssertEqual(host.frame.width,pending,accuracy:0.01)
            let rect = view.rect(of:host)
            XCTAssertGreaterThan(rect.width,pending)
            XCTAssertEqual(rect.width / pending,rect.height / 48,accuracy:0.001)
            // Jump over multiple rendering deadlines, as after a window is hidden.
            app.stepFrames(1,dt:2)
            app.stepFrames(28,dt:1.0/30)
            XCTAssertEqual(try width(),success,accuracy:0.3)
            app.stepFrames(1,dt:5)
            try tap(reset)
            app.stepFrames(30,dt:1.0/30)
            XCTAssertEqual(try width(),idle,accuracy:0.3)
        }
    }

    func testActionWordsKeepTheirLeadingInsetWhileTheTrailingSlotAndLabelResize() throws {
        _ = NSApplication.shared
        for (slug, id, index) in [("action-button", "stage-action-btn", 2), ("sweep", "stage-sweep-pay", 3)] {
            let app = try LiquidGlassRuntimeController(initialSlug: slug, attachOffscreenWindow: true)
            let view = app.view
            let host = try XCTUnwrap(view.element(id: id))
            let wordBox = try XCTUnwrap(view.element(id: "glass-action-word-\(index)"))
            var caption: Element?
            wordBox.forEachDescendant { if $0.kind == .text { caption = $0 } }
            let text = try XCTUnwrap(caption)
            XCTAssertEqual(text.style.text, index == 2 ? "Deploy to production" : "Pay now")
            XCTAssertEqual(text.style.lineLimit, 1)
            XCTAssertLessThanOrEqual(text.frame.height, 22)
            XCTAssertGreaterThanOrEqual(text.frame.width, ceil(wordBox.frame.width))
            XCTAssertTrue(view.automationTap(host))
            var widths = [CGFloat]()
            // The label is left-aligned in the changing box, even in the frame
            // where the previous word still determines the width.
            for _ in 0..<20 {
                let button = view.rect(of: try XCTUnwrap(view.element(id: id)))
                let word = view.rect(of: try XCTUnwrap(view.element(id: "glass-action-word-\(index)")))
                XCTAssertEqual((word.minX-button.minX)*48/button.height, 24, accuracy: 0.15, id)
                XCTAssertEqual(word.midY, button.midY, accuracy: 0.1, id)
                widths.append(button.width*48/button.height)
                app.stepFrames(1, dt: 1.0/60)
            }
            XCTAssertLessThan(widths[1], widths[0], "The pending label starts contracting on the first frame")
            XCTAssertGreaterThan(try XCTUnwrap(widths.first), try XCTUnwrap(widths.last) + 40)
            XCTAssertTrue(zip(widths, widths.dropFirst()).allSatisfy { $0 + 0.01 >= $1 })
        }
    }

    func testPaymentTurnStartsPulseAtCompletionThenPresentsAndMeasuresThePaidLabel() throws {
        _ = NSApplication.shared
        for rate in [60,120] {
            let app = try LiquidGlassRuntimeController(initialSlug: "sweep", attachOffscreenWindow: true)
            let view = app.view
            func box() throws -> NSRect { view.rect(of: try XCTUnwrap(view.element(id: "stage-sweep-pay"))) }
            let dt = 1.0/Double(rate)
            XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "stage-sweep-pay"))))
            app.stepFrames(rate*3/5, dt: dt)
            XCTAssertEqual(view.runtime.value(of: "sweepPaid"), .bool(true))
            func tint() throws -> Double { try XCTUnwrap(view.runtime.value(of: "paymentTint")?.asDouble) }
            XCTAssertEqual(try tint(), 0, accuracy: 0.0001)
            let onTurn = try box()
            // The previous nod can still be settling. Separate its scale from
            // the new pulse, which has consumed zero time at the boundary.
            XCTAssertEqual(onTurn.width*48/onTurn.height, 115, accuracy: 0.05)
            let phases = try XCTUnwrap(view.runtime.value(of: "actionPressure")?.asList)
            XCTAssertEqual(try XCTUnwrap(phases[3].asList?[0].asDouble), 0, accuracy: 0.0001)
            app.stepFrames(3, dt: dt)
            // React's colour transition follows the previous frame at 14/s.
            XCTAssertEqual(try tint(), 1 - pow(1 - 14 * dt, 3), accuracy: 0.0001)
            let measured = try box()
            XCTAssertEqual(measured.width*48/measured.height, 115, accuracy: 0.05)
            app.stepFrames(1, dt: dt)
            let contracting = try box()
            XCTAssertLessThan(contracting.width*48/contracting.height, 114)
            app.stepFrames(rate/10-4, dt: dt)
            let shown = try box()
            // Seven tenths of a second after the click, React at 60 Hz
            // has advanced the spring six frames and the measured width three.
            if rate == 60 {
                XCTAssertEqual(shown.width, 109.22, accuracy: 0.25)
                XCTAssertEqual(shown.height, 50.36, accuracy: 0.12)
            }
            app.stepFrames(rate, dt: dt)
            // The .54 s check plus .60 s hold keeps the glass swollen.
            XCTAssertEqual(try box().width, 97 * 1.08, accuracy: 0.15)
            app.stepFrames(rate, dt: dt)
            XCTAssertEqual(try box().width, 97, accuracy: 0.12)
            XCTAssertEqual(try tint(), 1)
            XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "stage-sweep-reset"))))
            XCTAssertEqual(try tint(), 1)
            app.stepFrames(2, dt: dt)
            XCTAssertEqual(try tint(), pow(1 - 14 * dt, 2), accuracy: 0.0001)
            app.stepFrames(rate, dt: dt)
            XCTAssertEqual(try tint(), 0)
        }
    }

    func testActionLabelKeepsWordSpacingAndUsesQuickTempo() throws {
        _ = NSApplication.shared
        try LiquidGlassHostProfile.install()
        let libraries = LiquidGlassHostProfile.makeLibraries()
        func centers(_ label: String) throws -> [Double] {
            let positions = libraries.callPure("lg.buttonLetterCenters", [.string(label)])
            return try XCTUnwrap(positions.asList).map { try XCTUnwrap($0.asDouble) }
        }
        let label = "Deploy to production"
        let offsets = try centers(label)
        XCTAssertEqual(offsets.count, label.count)
        XCTAssertEqual(offsets, offsets.sorted())
        XCTAssertEqual(try centers(label), offsets)
        let spaced = try centers("A A")
        XCTAssertEqual(spaced[0], -spaced[2], accuracy: 0.1)
        XCTAssertGreaterThan(spaced[2], try centers("AA")[1])
        XCTAssertEqual(try centers("A👋🏽B").count, 3)
        let mid = try XCTUnwrap(libraries.callPure("lg.quickEase", [.double(0.5)]).asDouble)
        XCTAssertEqual(mid, 0.966, accuracy: 0.002)
    }

    func testActionHostsPullOutsideReleaseAndSettleWithoutActivation() throws {
        _ = NSApplication.shared
        for (slot, id) in ["example-action-cart", "example-action-fail", "stage-action-btn", "stage-sweep-pay"].enumerated() {
            let app = try LiquidGlassRuntimeController(initialSlug: slot == 3 ? "sweep" : "action-button", attachOffscreenWindow: true)
            let view = app.view
            let window = try XCTUnwrap(view.window)
            func rect() throws -> NSRect { view.rect(of: try XCTUnwrap(view.element(id: id))) }
            app.scrollMain(toOffset: try rect().midY - 460)
            app.stepFrames(3)
            let start = try rect()
            func event(_ type: NSEvent.EventType, _ dx: CGFloat, _ dy: CGFloat) throws -> NSEvent {
                let point = NSPoint(x: start.midX + dx, y: start.midY + dy)
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            view.mouseDown(with: try event(.leftMouseDown, 0, 0))
            view.mouseDragged(with: try event(.leftMouseDragged, 30, 5))
            app.stepFrames(16)
            XCTAssertEqual(try rect().midX, start.midX, accuracy: 0.1, id)
            view.mouseDragged(with: try event(.leftMouseDragged, 204, 85))
            app.stepFrames(45)
            let held = try rect()
            XCTAssertGreaterThan(held.midX - start.midX, 6, id)
            XCTAssertGreaterThan(held.midY - start.midY, 6, id)
            XCTAssertGreaterThan(held.height - start.height, 4, id)
            XCTAssertEqual(view.runtime.value(of: "actionPressed")?.asList?[slot].isTruthy, false, id)
            XCTAssertEqual(view.runtime.value(of: "actionHeld")?.asList?[slot].isTruthy, true, id)
            view.mouseUp(with: try event(.leftMouseUp, 204, 85))
            app.stepFrames(2)
            XCTAssertEqual(view.runtime.value(of: "actionPhase")?.asInt, 0)
            XCTAssertEqual(view.runtime.value(of: "sweepBusy")?.isTruthy, false)
            if slot < 2 { XCTAssertEqual(view.runtime.value(of: "examplePhase")?.asList?[slot].asInt, 0) }
            app.stepFrames(100)
            XCTAssertEqual(try rect().midX, start.midX, accuracy: 0.05, id)
            XCTAssertEqual(try rect().midY, start.midY, accuracy: 0.05, id)
            XCTAssertEqual(try rect().height, start.height, accuracy: 0.05, id)
        }
    }

    func testSweepCustomColorIsAppliedOnPlayAndIndependentOfPayment() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "sweep", attachOffscreenWindow: true)
        let view = app.view
        let play = try XCTUnwrap(view.element(id: "sweep-play"))
        app.scrollMain(toOffset: view.rect(of: play).midY - 460)
        func tap(_ id: String) throws {
            XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: id))), id)
            app.stepFrames(1)
        }
        func picker(in parent: NSView) -> LoomColorPickerView? {
            if let picker = parent as? LoomColorPickerView { return picker }
            for child in parent.subviews {
                if let found = picker(in: child) { return found }
            }
            return nil
        }
        func stops(_ name: String) throws -> [String] {
            try XCTUnwrap(view.runtime.value(of: name)?.asList).map(\.text)
        }
        for (index, side) in ["top","bottom","left","right","center"].enumerated() {
            try tap("sweep-direction-" + side)
            XCTAssertEqual(view.runtime.value(of: "sweepChoice")?.asInt, index)
        }
        try tap("sweep-direction-left")
        try tap("sweep-set-Sunset")
        let sunset = try stops("waveColors")
        XCTAssertEqual(sunset.first, "#ffc233")
        try tap("sweep-stop-0")
        let editor = try XCTUnwrap(picker(in: view))
        let window = try XCTUnwrap(editor.window)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type,
                location: editor.convert(NSPoint(x: 40, y: 45), to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { editor.mouseDown(with: event) } else { editor.mouseUp(with: event) }
        }
        app.stepFrames(2)
        let custom = try stops("waveColors")
        XCTAssertNotEqual(custom.first, sunset.first)
        XCTAssertEqual(custom.dropFirst(), sunset.dropFirst())
        XCTAssertEqual(view.runtime.value(of: "wavePreset")?.asInt, -1)
        try tap("sweep-color-done")
        XCTAssertEqual(view.runtime.value(of: "sweepRunning"), .bool(false))
        try tap("sweep-play")
        XCTAssertEqual(view.runtime.value(of: "sweepDirMode")?.asInt, 3)
        XCTAssertEqual(view.runtime.value(of: "sweepRunning"), .bool(true))
        try tap("sweep-set-Sunset")
        XCTAssertEqual(try stops("waveColors"), sunset)
        XCTAssertEqual(try stops("sweepTones"), custom)
        // The preview waits 300 ms and a side wave gathers for 500 ms.
        // Sample after launch, while the wave is still crossing the viewport.
        app.stepFrames(60)
        XCTAssertEqual(view.runtime.value(of: "sweepTurned"), .bool(true))
        XCTAssertEqual(view.runtime.value(of: "sweepPaid"), .bool(false))
        XCTAssertGreaterThan(try XCTUnwrap(view.runtime.value(of: "sweepEnergy")?.asDouble), 0)
        XCTAssertGreaterThan(try XCTUnwrap(view.runtime.value(of: "sweepProg")?.asDouble), 0)
    }

    func testDocsCompilesWithZeroWarningsAndAllMetalShadersRegister() throws {
        var warnings: [CompileError] = []
        let doc = try LiquidGlassHostProfile.compileDocsDocument { warnings.append($0) }
        XCTAssertTrue(warnings.isEmpty, "Expected 0 warnings, got: \(warnings.map(\.message))")
        XCTAssertGreaterThanOrEqual(doc.state.count, 50)
        XCTAssertEqual(LiquidGlassMetalShaders.shaderNames.count, 9)
    }

    func testGalleryBytecodeMatchesSourceAndSymbolsAreIsolated() throws {
        let doc = try LiquidGlassHostProfile.compileDocsDocument()
        let symbols = try XCTUnwrap(doc.symbols)
        let sites = symbols.nodeSites
        XCTAssertFalse(sites.isEmpty)
        symbols.nodeSites.removeAll()
        let next = try LiquidGlassHostProfile.compileDocsDocument()
        XCTAssertEqual(next.symbols?.nodeSites, sites)
        XCTAssertEqual(try Document(data: doc.encoded(), limits: .bundled), next)
    }

    func testPageUsesNativeLayersUntilAnOverlayNeedsTheBackdrop() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(attachOffscreenWindow: true)
        let view = controller.view
        func pageEffects() throws -> [String] {
            var node: Element? = try XCTUnwrap(view.element(id: "main-scroll"))
            var effects: [String] = []
            while let element = node {
                if case let .record(shader) = element.style.shader,
                   let name = shader["value"]?.asString, !name.isEmpty { effects.append(name) }
                node = element.parent
            }
            return effects
        }
        XCTAssertEqual(try pageEffects(), [])
        controller.openSlug("menu")
        let trigger = try XCTUnwrap(view.element(id: "stage-menu-trigger"))
        XCTAssertTrue(view.automationTap(trigger))
        controller.stepFrames(60)
        XCTAssertEqual(try pageEffects(), ["lg_surface"])
        view.handle("key", [.string("escape")])
        controller.stepFrames(120)
        XCTAssertEqual(try pageEffects(), [])
    }

    func testSpringPhysicsAndHostLibraryMath() {
        var spring = LiquidGlassSpringState(x: 0, v: 0)
        for _ in 0..<120 {
            spring.step(to: 1.0, spec: .press, dt: 1.0 / 60.0)
        }
        XCTAssertEqual(spring.x, 1.0, accuracy: 1e-3)

        let rb = LiquidGlassPhysics.rubberBand(offset: 100.0, limit: 12.0, resistance: 0.55)
        XCTAssertGreaterThan(rb, 0.0)
        XCTAssertLessThan(rb, 12.0)

        let pull = LiquidGlassPhysics.pullTransform(dx: 32.0, dy: -12.0, width: 138.0, height: 64.0)
        XCTAssertGreaterThan(pull.tx, 0.0)
        XCTAssertLessThan(pull.ty, 0.0)
        XCTAssertGreaterThan(pull.sx, 1.0)

        let cohMelted = LiquidGlassPhysics.cohesionSoftness(height: 44.0, gap: 3.0)
        let cohApart = LiquidGlassPhysics.cohesionSoftness(height: 44.0, gap: 12.0)
        XCTAssertGreaterThan(cohMelted, 3.0)
        XCTAssertEqual(cohApart, 0.0)

        let restLens = LiquidGlassPhysics.pressedLens(press: 0.0, restW: 28, restH: 20, lensW: 48, lensH: 32, frostAtRest: 0.95)
        let heldLens = LiquidGlassPhysics.pressedLens(press: 1.0, restW: 28, restH: 20, lensW: 48, lensH: 32, frostAtRest: 0.95)
        XCTAssertGreaterThan(heldLens.hx, restLens.hx)
        XCTAssertLessThan(heldLens.frost, restLens.frost)
        XCTAssertGreaterThan(heldLens.refract, restLens.refract)

        let slotCenter = LiquidGlassPhysics.drumSlot(deltaRows: 0.0)
        let slotEdge = LiquidGlassPhysics.drumSlot(deltaRows: 3.0)
        XCTAssertEqual(slotCenter.opacity, 1.0, accuracy: 1e-4)
        XCTAssertLessThan(slotEdge.opacity, slotCenter.opacity)
    }

    func testLoomFixtureSuitePassesInLightAndDarkScenarios() throws {
        try LiquidGlassHostProfile.install()
        let packageRoot = LiquidGlassHostProfile.docsScreenURL()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let tools = LoomDeveloperTools(root: packageRoot, profile: LiquidGlassHostProfile.profile, trust: .app)
        let lightReport = try tools.test(LiquidGlassHostProfile.docsTestURL(), scenario: "light")
        for res in lightReport.tests where !res.passed {
            XCTFail("Light fixture failed: \(res.name): \(res.error ?? "unknown")")
        }
        XCTAssertEqual(lightReport.failed, 0)
        XCTAssertEqual(lightReport.passed, 13)

        let darkReport = try tools.test(LiquidGlassHostProfile.docsTestURL(), scenario: "dark")
        for res in darkReport.tests where !res.passed {
            XCTFail("Dark fixture failed: \(res.name): \(res.error ?? "unknown")")
        }
        XCTAssertEqual(darkReport.failed, 0)
        XCTAssertEqual(darkReport.passed, 13)
        XCTAssertEqual(lightReport.tests.map(\.name), darkReport.tests.map(\.name))
    }

    func testArticleAndPlayButtonFollowWindowAcrossContentsRailBreakpoint() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "button", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        // Preview bounds measured in the site's CSS grid. At 1279 the
        // article is limited to 760 pt and both margins expand equally.
        let sizes: [(Int, CGFloat, CGFloat)] = [
            (1440, 366, 740), (1120, 314, 756), (1279, 392.5, 758),
            (1280, 330, 652), (1320, 330, 692), (1368, 330, 740)
        ]
        for dark in [false, true] {
            if dark { app.setDarkTheme(true) }
            for (width, x, w) in dark ? Array(sizes.reversed()) : sizes {
                window.setContentSize(NSSize(width: width, height: 920))
                app.settle()
                let preview = view.rect(of: try XCTUnwrap(view.element(id: "preview-glass-button-clear.loom")))
                let play = view.rect(of: try XCTUnwrap(view.element(id: "stage-play-btn")))
                XCTAssertEqual(preview.minX, x, accuracy: 0.5, "width \(width)")
                XCTAssertEqual(preview.width, w, accuracy: 0.5, "width \(width)")
                XCTAssertEqual(play.midX, x + w / 2, accuracy: 0.55, "width \(width)")
            }
        }
    }

    func testSplitGroupMetricsAndWrapping() throws {
        _ = NSApplication.shared
        // Chrome bounds of the five bodies, including the passive branch name.
        let widths = [150.4375, 208.35, 166.03125, 188.96, 219.875]
        // Upstream flex-wrap at the actual inner widths after preview
        // padding. At 1280 the contents rail appears and the group wraps.
        let samples: [(Int, [CGFloat])] = [
            (700, [332,396,476,528,588]),
            (900, [388,388,472,472,532]),
            (1120, [416,416,504,504,504]),
            (1280, [388,388,472,472,532]),
            (1320, [388,388,472,472,532]),
            (1440, [416,416,504,504,504])
        ]
        for (width, expected) in samples {
            let app = try LiquidGlassRuntimeController(
                frame: NSRect(x: 0, y: 0, width: width, height: 920),
                initialSlug: "button-group", attachOffscreenWindow: true)
            let view = app.view
            let stage = try XCTUnwrap(view.element(id: "stage-group-split"))
            app.scrollMain(toOffset: view.rect(of: stage).midY - 460)
            let bodies = try (0..<5).map { i in
                view.rect(of: try XCTUnwrap(view.element(id: "split-body-\(i)")))
            }
            // Loom snaps the bounds to the nearest physical pixel.
            let scale = try XCTUnwrap(view.window).backingScaleFactor
            for (body, expected) in zip(bodies, widths) {
                XCTAssertEqual(body.width, (expected * scale).rounded() / scale, accuracy: 0.01)
            }
            for (i, body) in bodies.enumerated() {
                XCTAssertEqual(body.midY, expected[i], accuracy: 0.55, "width \(width) group \(i)")
            }
            let lines = Set(expected).sorted().map { y in expected.indices.filter { expected[$0] == y } }
            var previousBottom = -CGFloat.infinity
            for line in lines {
                let bounds = line.reduce(CGRect.null) { $0.union(bodies[$1]) }
                XCTAssertEqual(bounds.midX, view.rect(of: stage).midX, accuracy: 0.55, "width \(width) row \(line)")
                XCTAssertGreaterThan(bounds.minY, previousBottom)
                for i in line { XCTAssertEqual(bodies[i].midY, bounds.midY, accuracy: 0.01) }
                previousBottom = bounds.maxY
            }
        }
    }

    func testSplitGlassCoversBothEndsOfEachButtonRow() throws {
        _ = NSApplication.shared
        for width in [1280, 1440] {
            let app = try LiquidGlassRuntimeController(
                frame: NSRect(x: 0, y: 0, width: width, height: 920),
                initialSlug: "button-group", attachOffscreenWindow: true)
            let view = app.view
            let stage = try XCTUnwrap(view.element(id: "stage-group-split"))
            app.scrollMain(toOffset: view.rect(of: stage).midY - 460)
            for dark in [false, true] {
                app.setDarkTheme(dark)
                let png = try XCTUnwrap(app.snapshotPNG(scale: 1))
                let bitmap = try XCTUnwrap(NSBitmapImageRep(data: png))
                for row in 0..<5 {
                    let body = try XCTUnwrap(view.element(id: "split-body-\(row)"))
                    let rect = view.rect(of: body)
                    // Sample inside each end cap. On the tall pills avoid the diagonal
                    // specular highlight where the 24 pt radius bends into the rim.
                    let inset: CGFloat = rect.height >= 40 ? 10 : 6
                    for x in [rect.minX + 10, rect.maxX - 10] {
                        for y in [rect.minY + inset, rect.maxY - inset] {
                            let color = try XCTUnwrap(bitmap.colorAt(x: Int(x), y: Int(y))?.usingColorSpace(.sRGB))
                            let message = "row \(row), dark \(dark), width \(width), point \(x), \(y)"
                            if row == 1 {
                                if dark { XCTAssertGreaterThan(color.redComponent, 0.65, message) }
                                else { XCTAssertLessThan(color.redComponent, 0.45, message) }
                            } else {
                                let channel = row == 0 ? color.blueComponent : color.greenComponent
                                XCTAssertGreaterThan(channel - color.redComponent, 0.09, message)
                            }
                        }
                    }
                }
            }
        }
    }

    func testToolbarLabelsCollapseIndependentlyOfLensGeometry() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "button-group", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        func move(_ point: NSPoint) throws {
            view.mouseMoved(with: try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved,
                location: view.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 0, pressure: 0)))
            app.stepFrames(26)
        }
        for (name, width, slot) in [("back", 42.375, 28), ("snooze", 57.796875, 30)] {
            let id = "stage-bg-" + name
            func check(_ progress: CGFloat) throws {
                let label = try XCTUnwrap(view.element(id: id + "-label"))
                XCTAssertTrue(label.style.clip)
                XCTAssertEqual(label.style.opacity, progress, accuracy: 0.01, id)
                // rect(of:) includes the parent host's independent hover spring.
                let scale = try XCTUnwrap(view.runtime.value(of: "propsContentScale")?.asList?[slot].asDouble)
                XCTAssertEqual(view.rect(of: label).width, width * progress * scale, accuracy: 0.6, id)
            }
            try check(0)
            let start = view.rect(of: try XCTUnwrap(view.element(id: id)))
            try move(NSPoint(x: start.midX, y: start.midY))
            try check(1)
            try move(NSPoint(x: start.midX, y: start.midY + 90))
            try check(0)
        }
    }

    func testToolbarArrowKeysStayInTheFocusedButtonGroup() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "button-group", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        window.makeFirstResponder(view)
        func key(_ code: UInt16, _ expected: String) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
            window.sendEvent(event)
            XCTAssertEqual(view.focused?.style.id, expected)
        }
        view.focus(try XCTUnwrap(view.element(id: "stage-bg-back")))
        try key(124, "stage-bg-archive")
        try key(119, "stage-bg-more")
        try key(124, "stage-bg-back")
        try key(123, "stage-bg-more")
        try key(115, "stage-bg-back")
        view.focus(try XCTUnwrap(view.element(id: "split-item-3-0")))
        try key(123, "split-item-3-2")
        try key(124, "split-item-3-0")
        view.focus(try XCTUnwrap(view.element(id: "map-zoom-in")))
        try key(126, "map-location")
        try key(125, "map-zoom-in")
    }

    func testPlaySeparatesThePressLightFromTheStackingFlash() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "button", attachOffscreenWindow: true)
        let view = controller.view
        let window = try XCTUnwrap(view.window)
        let button = try XCTUnwrap(view.element(id: "stage-play-btn"))
        XCTAssertEqual(button.style.pressOpacity, 1, "Glass supplies the press feedback. Keep the label opaque.")
        let bounds = view.rect(of: button)
        let point = view.convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        func value(_ key: String) throws -> Double { try XCTUnwrap(view.runtime.value(of: key)?.asDouble) }

        view.mouseDown(with: try mouse(.leftMouseDown))
        controller.stepFrames(6)
        XCTAssertGreaterThan(try value("propsLight"), 0.6)
        XCTAssertLessThan(try value("btnPropsGlow"), 0.94)
        view.mouseUp(with: try mouse(.leftMouseUp))
        controller.stepFrames(10)
        XCTAssertLessThan(try value("propsLight"), 0.45)
        XCTAssertGreaterThan(try value("btnPropsGlow"), 0.8)
        // Pressing again during decay adds to the remaining light, capped at three.
        for _ in 0..<4 {
            view.mouseDown(with: try mouse(.leftMouseDown))
            controller.stepFrames(9)
            XCTAssertGreaterThan(try value("btnPropsGlow"), 1.4)
            XCTAssertLessThanOrEqual(try value("propsGlowLevel"), 3)
            view.mouseUp(with: try mouse(.leftMouseUp))
            controller.stepFrames(2)
        }
        XCTAssertEqual(try value("propsGlowLevel"), 3, accuracy: 0.0001)
        controller.stepFrames(180)
        XCTAssertEqual(try value("btnPropsGlow"), 0, accuracy: 0.001)
        XCTAssertEqual(try value("propsLight"), 0, accuracy: 0.001)
    }

    func testPlayHoverReturnsAfterDraggingOffAndReentering() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "button", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        let playIndex = try XCTUnwrap(view.runtime.value(of: "playSlot")?.asInt)
        let button = try XCTUnwrap(view.element(id: "stage-play-btn"))
        let frame = view.rect(of: button)
        func mouse(_ type: NSEvent.EventType, _ dx: CGFloat) throws -> NSEvent {
            let p = view.convert(NSPoint(x: frame.midX + dx, y: frame.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        view.mouseMoved(with: try mouse(.mouseMoved, 0))
        app.stepFrames(22)
        XCTAssertEqual(view.runtime.value(of: "propsHoverIndex")?.asInt, playIndex)
        view.mouseDown(with: try mouse(.leftMouseDown, 0))
        view.mouseDragged(with: try mouse(.leftMouseDragged, 160))
        app.stepFrames(24)
        XCTAssertEqual(view.runtime.value(of: "propsHoverIndex")?.asInt, -1)
        XCTAssertEqual(view.runtime.value(of: "propsHeld")?.isTruthy, true)
        view.mouseUp(with: try mouse(.leftMouseUp, 160))
        app.stepFrames(45)
        view.mouseMoved(with: try mouse(.mouseMoved, 0))
        app.stepFrames(22)
        XCTAssertEqual(view.runtime.value(of: "propsHoverIndex")?.asInt, playIndex)
        XCTAssertGreaterThan(try XCTUnwrap(view.runtime.value(of: "propsHoverY")?.asList?[playIndex].asDouble), 0.85)
    }

    func testFixedButtonReleasesOnExitEvenBeforeMouseUp() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "button", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        let fixed = try XCTUnwrap(view.element(id: "button-prop-pull-1"))
        XCTAssertEqual(fixed.style.pressOpacity, 1)
        app.scrollMain(toOffset: view.rect(of: fixed).midY - 460)
        let rect = view.rect(of: try XCTUnwrap(view.element(id: "button-prop-pull-1")))
        func mouse(_ type: NSEvent.EventType, _ dx: CGFloat) throws -> NSEvent {
            let point = view.convert(NSPoint(x: rect.midX + dx, y: rect.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        view.mouseDown(with: try mouse(.leftMouseDown, 0))
        app.stepFrames(28)
        XCTAssertEqual(view.runtime.value(of: "propsHeld")?.isTruthy, true)

        view.mouseDragged(with: try mouse(.leftMouseDragged, 12))
        XCTAssertEqual(view.runtime.value(of: "propsReleasedOutside")?.isTruthy, false)
        view.mouseDragged(with: try mouse(.leftMouseDragged, 102))
        XCTAssertEqual(view.runtime.value(of: "propsReleasedOutside")?.isTruthy, true)
        app.stepFrames(32)
        XCTAssertEqual(try largestPull(view,"x"), 0)
        let settled = view.rect(of: try XCTUnwrap(view.element(id: "button-prop-pull-1")))
        XCTAssertEqual(settled.width, rect.width, accuracy: 1)
        XCTAssertGreaterThan(try XCTUnwrap(view.runtime.value(of: "btnPropsGlow")?.asDouble), 0.9)
        view.mouseDragged(with: try mouse(.leftMouseDragged, 0))
        XCTAssertEqual(view.runtime.value(of: "propsReleasedOutside")?.isTruthy, true)
        view.mouseUp(with: try mouse(.leftMouseUp, 0))
        XCTAssertEqual(view.runtime.value(of: "propsHeld")?.isTruthy, false)
    }

    func testLinkDragCancelsPressAndKeepsTheArticleOpen() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "button", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        let link = try XCTUnwrap(view.element(id: "scene-pill-53"))
        XCTAssertEqual(link.style.pressOpacity, 1)
        app.scrollMain(toOffset: view.rect(of: link).midY - 460)
        let rect = view.rect(of: try XCTUnwrap(view.element(id: "scene-pill-53")))
        func mouse(_ type: NSEvent.EventType, _ dx: CGFloat) throws -> NSEvent {
            let point = view.convert(NSPoint(x: rect.midX + dx, y: rect.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        view.mouseDown(with: try mouse(.leftMouseDown, 0))
        app.stepFrames(28)
        XCTAssertEqual(view.runtime.value(of: "propsHeld")?.isTruthy, true)
        view.mouseDragged(with: try mouse(.leftMouseDragged, 130))
        app.stepFrames(30)
        XCTAssertEqual(view.runtime.value(of: "propsHeld")?.isTruthy, false)
        XCTAssertEqual(try largestPull(view,"x"), 0)
        XCTAssertLessThan(try XCTUnwrap(view.runtime.value(of: "btnPropsGlow")?.asDouble), 0.3)
        view.mouseUp(with: try mouse(.leftMouseUp, 130))
        XCTAssertEqual(view.runtime.value(of: "activeSlug")?.text, "button")
        view.mouseDown(with: try mouse(.leftMouseDown, 0))
        view.mouseUp(with: try mouse(.leftMouseUp, 0))
        XCTAssertEqual(view.runtime.value(of: "activeSlug")?.text, "introduction")
    }

    func testScrimCaptionAndTitleUseTheSameTrackingForMeasurementAndWrapping() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "button", attachOffscreenWindow: true)
        let view = app.view
        let button = try XCTUnwrap(view.element(id: "scene-pill-54"))
        app.scrollMain(toOffset: view.rect(of: button).midY - 596)
        let caption = try XCTUnwrap(view.element(id: "scrim-eyebrow"))
        let title = try XCTUnwrap(view.element(id: "scrim-title"))
        XCTAssertEqual(try XCTUnwrap(caption.effectiveFont.letterSpacing), 2.16, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(title.effectiveFont.letterSpacing), -0.9, accuracy: 0.001)
        let small = view.textSystem.measureText(caption, maxWidth: 384)
        let large = view.textSystem.measureText(title, maxWidth: 384)
        // Chromium Range.getClientRects with the same bundled Geist file.
        XCTAssertEqual(small.width, 206.22, accuracy: 1.5)
        XCTAssertEqual(small.height, 16, accuracy: 0.1)
        XCTAssertEqual(large.width, 314.64, accuracy: 1.5)
        XCTAssertEqual(large.height, 75.6, accuracy: 0.5)
        let medium = view.textSystem.measureText(title, maxWidth: 240)
        XCTAssertEqual(medium.width, 239.875, accuracy: 1.5)
        XCTAssertEqual(medium.height, 75.6, accuracy: 0.5)
        let narrow = view.textSystem.measureText(title, maxWidth: 210)
        XCTAssertEqual(narrow.width, 166.14, accuracy: 1.5)
        XCTAssertEqual(narrow.height, 113.4, accuracy: 0.5)
        XCTAssertNil(button.effectiveFont.letterSpacing)
    }

    func testButtonMetricsAndCenterStayIndependentOfTheLens() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "button", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        let library = LiquidGlassHostProfile.makeLibraries()
        // Chrome reference advances for the four size tokens with no border or icon.
        for (name, height, width) in [("sm",32,50.664), ("md",40,61.008), ("lg",48,61.648), ("xl",64,79.852)] {
            let shaped = library.callPure("lg.buttonTextWidth", [.string(name), .int(height)])
            XCTAssertEqual(try XCTUnwrap(shaped.asDouble) + Double(height), width, accuracy: 0.01, name)
        }
        func rect(_ id: String) throws -> NSRect {
            view.rect(of: try XCTUnwrap(view.element(id: "button-prop-" + id)))
        }
        app.scrollMain(toOffset: try rect("size-0").midY - 460)
        // Compare offsets to a fixed-width tint sample in the same stage.
        let left = try rect("tint-0").midX - 40
        let tolerance = 0.5 / window.backingScaleFactor + 0.035
        for (id, center, width) in [("material-0",44.336,88.672), ("material-1",140.445,83.547),
                                    ("icon-0",56.422,112.844), ("icon-1",176.914,108.141),
                                    ("pull-0",74.008,148.016), ("pull-1",217.188,118.344)] {
            let r = try rect(id)
            XCTAssertEqual(r.midX - left, center, accuracy: tolerance, id)
            XCTAssertEqual(r.width, width, accuracy: tolerance, id)
        }
        let resting = try rect("material-1")
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            let p = view.convert(NSPoint(x: resting.midX, y: resting.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        view.mouseMoved(with: try mouse(.mouseMoved))
        view.mouseDown(with: try mouse(.leftMouseDown))
        for _ in 0..<18 {
            app.stepFrames(1)
            let r = try rect("material-1")
            let scale = try XCTUnwrap(view.runtime.value(of: "propsContentScale")?.asList?[1].asDouble)
            XCTAssertEqual(r.midX, resting.midX, accuracy: 0.05)
            XCTAssertEqual(r.midY, resting.midY, accuracy: 0.05)
            XCTAssertEqual(r.width, resting.width * scale, accuracy: 0.05)
            XCTAssertEqual(r.height, resting.height * scale, accuracy: 0.05)
        }
        view.mouseUp(with: try mouse(.leftMouseUp))
    }

    func testButtonContentTracksTheGlassDuringPressAndPull() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "button", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        let library = LiquidGlassHostProfile.makeLibraries()
        func child(_ kind: NodeKind, in element: Element) -> Element? {
            if element.kind == kind { return element }
            for e in element.children {
                if let result = child(kind, in: e) { return result }
            }
            return nil
        }
        // Use the shaped line, not the text layer's integral backing width.
        for (i, label) in ["0", "0.25", "0.5", "0.75", "1"].enumerated() {
            let host = try XCTUnwrap(view.element(id: "button-prop-tint-\(i)"))
            let line = view.rect(of: try XCTUnwrap(child(.text, in: host)))
            let advance = try XCTUnwrap(library.callPure("lg.buttonTextWidth", [.string(label), .int(48)]).asDouble)
            XCTAssertEqual(line.minX + advance/2, view.rect(of: host).midX, accuracy: 0.05, label)
        }

        // Reference positions of the SVG view box center and text origin,
        // measured from the center of each untransformed button.
        for (id, iconX, textX, textY) in [("stage-play-btn", -23.715, -3.715, -0.5),
                                          ("button-prop-icon-0", -22.422, -5.422, 1.0),
                                          ("button-prop-icon-1", 21.07, -30.07, 1.0)] {
            app.scrollMain(toOffset: 0)
            let host = try XCTUnwrap(view.element(id: id))
            app.scrollMain(toOffset: view.rect(of: host).midY - 460)
            let rest = view.rect(of: host)
            XCTAssertTrue(view.bounds.contains(rest), id)
            func mouse(_ type: NSEvent.EventType, dx: Double = 0) throws -> NSEvent {
                let p = view.convert(NSPoint(x: rest.midX + dx, y: rest.midY), to: nil)
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            var grew = false
            for tick in 0...55 {
                if tick == 1 { view.mouseDown(with: try mouse(.leftMouseDown)) }
                if tick == 15 { view.mouseDragged(with: try mouse(.leftMouseDragged, dx: 135)) }
                if tick == 25 { view.mouseUp(with: try mouse(.leftMouseUp, dx: 135)) }
                app.step()
                let button = view.rect(of: host)
                let icon = view.rect(of: try XCTUnwrap(child(.rect, in: host)))
                let line = view.rect(of: try XCTUnwrap(child(.text, in: host)))
                let sx = button.width / rest.width, sy = button.height / rest.height
                grew = grew || sx > 1.01
                XCTAssertEqual((icon.midX-button.midX)/sx, iconX, accuracy: 0.28, id)
                XCTAssertEqual((icon.midY-button.midY)/sy, 0, accuracy: 0.1, id)
                XCTAssertEqual((line.minX-button.midX)/sx, textX, accuracy: 0.28, id)
                XCTAssertEqual((line.midY-button.midY)/sy, textY, accuracy: 0.1, id)
            }
            XCTAssertTrue(grew, id)
            // A pull from Back can end on Next. Let the hover spring return
            // before measuring the next button's untransformed width.
            view.mouseMoved(with: try mouse(.mouseMoved, dx: -225))
            app.stepFrames(84)
        }
    }

    func testSharedGlassMotionAcrossIndependentHosts() throws {
        _ = NSApplication.shared
        let hosts = [("button", "stage-play-btn"), ("toast", "stage-toast-notify"),
                     ("toast", "receive-message"), ("dialog", "stage-dialog-trigger"),
                     ("input", "stage-input-submit"), ("sweep", "sweep-play")]
        var reference = [Double]()
        var owners = Set<Int>()
        for (slug, id) in hosts {
            let app = try LiquidGlassRuntimeController(initialSlug: slug, attachOffscreenWindow: true)
            let view = app.view
            let window = try XCTUnwrap(view.window)
            let item = try XCTUnwrap(view.element(id: id), id)
            app.scrollMain(toOffset: max(0, view.rect(of: item).midY - 430))
            let rect = view.rect(of: try XCTUnwrap(view.element(id: id)))
            func mouse(_ type: NSEvent.EventType, _ dx: CGFloat = 0) throws -> NSEvent {
                let p = view.convert(NSPoint(x: rect.midX + dx, y: rect.midY), to: nil)
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            view.mouseMoved(with: try mouse(.mouseMoved))
            view.mouseDown(with: try mouse(.leftMouseDown))
            let index = try XCTUnwrap(view.runtime.value(of: "propsHoverIndex")?.asInt)
            XCTAssertEqual(view.runtime.value(of: "btnPropsPressedIdx")?.asInt, index + 1, id)
            guard index >= 0 else { return XCTFail("Missed glass host \(id)") }
            XCTAssertTrue(owners.insert(index).inserted, "Shared animation state for \(id)")
            func channel(_ name: String) throws -> Double {
                try XCTUnwrap(view.runtime.value(of: name)?.asList?[index].asDouble, id)
            }
            app.stepFrames(6)
            let sample = try [channel("propsHoverX"), channel("propsHoverY"), channel("propsPressure"),
                              XCTUnwrap(view.runtime.value(of: "propsLight")?.asDouble)]
            XCTAssertGreaterThan(sample[2], 0.25, id)
            XCTAssertNotEqual(sample[0], sample[1], id)
            if reference.isEmpty { reference = sample }
            for (value, expected) in zip(sample, reference) {
                XCTAssertEqual(value, expected, accuracy: 0.001, id)
            }
            view.mouseDragged(with: try mouse(.leftMouseDragged, 175))
            app.stepFrames(8)
            XCTAssertGreaterThan(try largestPull(view,"x"), 0, id)
            view.mouseUp(with: try mouse(.leftMouseUp, 175))
            view.mouseMoved(with: try mouse(.mouseMoved, 195))
            app.stepFrames(200)
            XCTAssertEqual(try channel("propsContentScale"), 1, accuracy: 0.001, id)
            XCTAssertEqual(try channel("propsPressure"), 0, accuracy: 0.001, id)
            XCTAssertEqual(view.runtime.value(of: "movingGlass")?.asList?.count, 0, id)
        }
    }

    private func largestPull(_ view: LoomView, _ axis: String, actions: Bool = false) throws -> Double {
        let values = try XCTUnwrap(view.runtime.value(of: actions ? "actionPulls" : "buttonPulls")?.asList)
        return try XCTUnwrap(values.map { host in
            guard case let .record(p) = host else { throw CocoaError(.coderInvalidValue) }
            return try XCTUnwrap(p[axis]?.asDouble)
        }.max(by: { abs($0) < abs($1) }))
    }

    func testNeighbourPressPreservesPullAndRegrabAtBothRefreshRates() throws {
        _ = NSApplication.shared
        for hz in [60,120] {
            let app = try LiquidGlassRuntimeController(initialSlug: "button", attachOffscreenWindow: true)
            let view = app.view
            let window = try XCTUnwrap(view.window)
            func center(_ i: Int) throws -> NSPoint {
                let box = view.rect(of: try XCTUnwrap(view.element(id: "pull-ruler-\(i)")))
                return NSPoint(x: box.midX, y: box.midY)
            }
            app.scrollMain(toOffset: try center(0).y - 460)
            let a = try center(0), b = try center(1)
            let far = NSPoint(x: a.x - 136, y: a.y + 68)
            func event(_ type: NSEvent.EventType, _ point: NSPoint) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            func advance(_ framesAt60: Int) {
                app.stepFrames(framesAt60 * hz / 60, dt: 1 / Double(hz))
            }
            view.mouseDown(with: try event(.leftMouseDown, a))
            view.mouseDragged(with: try event(.leftMouseDragged, far))
            advance(24)
            XCTAssertEqual(try center(0).x - a.x, -9.74, accuracy: 0.08)
            view.mouseUp(with: try event(.leftMouseUp, far))
            advance(2)
            let released = try center(0)
            view.mouseDown(with: try event(.leftMouseDown, b))
            XCTAssertEqual(try center(0).x, released.x, accuracy: 0.01)
            XCTAssertEqual(try center(0).y, released.y, accuracy: 0.01)
            advance(2)
            XCTAssertLessThan(try center(0).x - a.x, -6)
            XCTAssertGreaterThan(try center(0).y - a.y, 5)
            XCTAssertEqual(try center(1).x, b.x, accuracy: 0.01)
            view.mouseUp(with: try event(.leftMouseUp, b))
            let regrab = try center(0)
            view.mouseDown(with: try event(.leftMouseDown, regrab))
            advance(1)
            XCTAssertGreaterThan(try center(0).x, regrab.x)
            XCTAssertLessThan(try center(0).x, a.x - 3)
            view.mouseUp(with: try event(.leftMouseUp, regrab))
            advance(150)
            XCTAssertEqual(try center(0).x, a.x, accuracy: 0.001)
            XCTAssertEqual(try center(0).y, a.y, accuracy: 0.001)
            XCTAssertEqual(try largestPull(view,"x"), 0)
        }
    }

    func testConsecutiveButtonPressesPreserveEachFlashUntilItFades() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "button", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        let first = try XCTUnwrap(view.element(id: "button-prop-material-1"))
        app.scrollMain(toOffset: view.rect(of: first).midY - 200)
        func tap(_ id: String) throws {
            let rect = view.rect(of: try XCTUnwrap(view.element(id: "button-prop-" + id)))
            let point = view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            view.mouseDown(with: try mouse(.leftMouseDown))
            app.stepFrames(8)
            view.mouseUp(with: try mouse(.leftMouseUp))
            app.stepFrames(2)
        }
        func fading() -> [Int]? {
            view.runtime.value(of: "fadingButtons")?.asList?.compactMap { $0.asInt }
        }
        try tap("material-1")
        try tap("tint-2")
        XCTAssertEqual(fading(), [1])
        try tap("material-1")
        XCTAssertEqual(fading(), [7])
        XCTAssertGreaterThan(try XCTUnwrap(view.runtime.value(of: "propsGlowLevel")?.asDouble), 1.4)
        try tap("size-3")
        XCTAssertEqual(fading(), [7,1])
        app.stepFrames(200)
        XCTAssertEqual(fading(), [])
        XCTAssertEqual(view.runtime.value(of: "btnPropsPressedIdx")?.asInt, 0)
    }

    func testButtonDragStartsAtTheEdgeForLargeButtonsAndAtThePressForSmallOnes() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "button", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        let first = try XCTUnwrap(view.element(id: "button-prop-material-0"))
        app.scrollMain(toOffset: view.rect(of: first).midY - 155)
        for (id, small, fixed) in [("material-0", false, false), ("size-0", true, false), ("pull-1", false, true)] {
            let button = try XCTUnwrap(view.element(id: "button-prop-" + id))
            let rect = view.rect(of: button)
            let center = view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            func mouse(_ type: NSEvent.EventType, _ delta: Double) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type,
                    location: NSPoint(x: center.x + delta, y: center.y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            view.mouseDown(with: try mouse(.leftMouseDown, 0))
            view.mouseDragged(with: try mouse(.leftMouseDragged, 16))
            app.stepFrames(20)
            let withinEdge = try largestPull(view,"x")
            if small { XCTAssertGreaterThan(withinEdge, 1) } else { XCTAssertEqual(withinEdge, 0) }
            view.mouseDragged(with: try mouse(.leftMouseDragged, 80))
            app.stepFrames(20)
            let outside = try largestPull(view,"x")
            if fixed { XCTAssertEqual(outside, 0) } else { XCTAssertGreaterThan(outside, 1) }
            view.mouseUp(with: try mouse(.leftMouseUp, 80))
            app.stepFrames(150)
            XCTAssertEqual(try largestPull(view,"x"), 0)
        }
    }

    func testPullUsesWindowCoordinatesAfterHoverAndMidReturnGrab() throws {
        _ = NSApplication.shared
        for hz in [60, 120] {
            let app = try LiquidGlassRuntimeController(initialSlug: "button", attachOffscreenWindow: true)
            let view = app.view
            let window = try XCTUnwrap(view.window)
            func box() throws -> NSRect {
                view.rect(of: try XCTUnwrap(view.element(id: "pull-ruler-1")))
            }
            app.scrollMain(toOffset: try box().midY-460)
            let rest = try box()
            func event(_ type: NSEvent.EventType, _ dx: Double, _ dy: Double = 0) throws -> NSEvent {
                let point = NSPoint(x: rest.midX+dx,y: rest.midY+dy)
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point,to:nil),
                    modifierFlags: [],timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,context: nil,eventNumber: 1,clickCount: 1,pressure: 1))
            }
            func advance(_ frames: Int) {
                app.stepFrames(frames*hz/60, dt: 1/Double(hz))
            }
            // Measured offsets from glass-button-pull.tsx, scripts/button-gestures.json "edge".
            view.mouseMoved(with: try event(.mouseMoved,62))
            advance(18)
            XCTAssertGreaterThan(try box().width,rest.width+4)
            view.mouseDown(with: try event(.leftMouseDown,62))
            advance(13)
            view.mouseDragged(with: try event(.leftMouseDragged,77))
            advance(19)
            XCTAssertEqual(try box().midX-rest.midX,0.976,accuracy: 0.04)
            view.mouseDragged(with: try event(.leftMouseDragged,143,-35))
            advance(22)
            XCTAssertEqual(try box().midX-rest.midX,7.25,accuracy: 0.05)
            view.mouseUp(with: try event(.leftMouseUp,143,-35))
            advance(2)
            view.mouseMoved(with: try event(.mouseMoved,68))
            view.mouseDown(with: try event(.leftMouseDown,68))
            advance(6)
            view.mouseDragged(with: try event(.leftMouseDragged,81))
            advance(22)
            XCTAssertEqual(try box().midX-rest.midX,2.41,accuracy: 0.04)
            XCTAssertEqual(try box().midY-rest.midY,0,accuracy: 0.03)
            view.mouseDragged(with: try event(.leftMouseDragged,-92,29))
            advance(19)
            XCTAssertEqual(try box().midX-rest.midX,-4.56,accuracy: 0.06)
            XCTAssertEqual(try box().midY-rest.midY,2.10,accuracy: 0.06)
            view.mouseUp(with: try event(.leftMouseUp,-92,29))
        }
    }

    func testButtonPullFollowsPageScrollWithStationaryPointer() throws {
        _ = NSApplication.shared
        // The 48 pt circle follows immediately, the wide pill has a 24 pt
        // dead zone and the fixed sample should never move relative to its row.
        for (slug, id, near, far) in [("button", "pull-ruler-0", 4.926, 8.497),
                                      ("button", "pull-ruler-1", 0.0, 6.385),
                                      ("button", "button-prop-pull-1", 0.0, 0.0),
                                      ("action-button", "stage-action-btn", 0.0, 6.875)] {
            let app = try LiquidGlassRuntimeController(initialSlug: slug, attachOffscreenWindow: true)
            let view = app.view
            let window = try XCTUnwrap(view.window)
            let button = try XCTUnwrap(view.element(id: id))
            let offset = view.rect(of: button).midY - 460
            app.scrollMain(toOffset: offset)
            let rest = view.rect(of: button)
            let location = view.convert(NSPoint(x: rest.midX, y: rest.midY), to: nil)
            func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            func displacement() throws -> Double {
                try largestPull(view,"y",actions: slug == "action-button")
            }
            view.mouseDown(with: try mouse(.leftMouseDown))
            app.stepFrames(18)
            for (scroll, expected) in [(16.0, near), (64.0, far)] {
                app.scrollMain(toOffset: offset + scroll)
                app.stepFrames(32)
                XCTAssertEqual(try displacement(), expected, accuracy: 0.02, id)
                XCTAssertEqual(view.rect(of: button).midY + scroll - rest.midY, expected, accuracy: 0.1, id)
            }
            view.mouseUp(with: try mouse(.leftMouseUp))
            app.stepFrames(130)
            XCTAssertEqual(try displacement(), 0, accuracy: 0.001, id)
            XCTAssertEqual(view.runtime.value(of: "actionPhase")?.asInt, 0, id)
        }
    }

    func testConfirmationInkIsCentredOnEveryMetalDrawable() throws {
        _ = NSApplication.shared
        try LiquidGlassMetalShaders.registerIfNeeded()
        let size = CGSize(width: 368, height: 120)
        // Emulate a sequence of large displacements on the way back from
        // success. Inspect the actual fragment output, not a hit box.
        for (x, hx, hy) in [(280.0,44.0,44.0), (193.5,54.0,41.0), (104.0,49.0,42.0), (88.0,44.0,44.0)] {
            let vectors: [[Double]] = [
                [x,60,hx,hy],[999,36.96,0.36,1],[0,0,0,0],[1,0.55,0.066,0.08],
                [0,0,0,0],[0,0,0,0],[0,0,3,0],[184,48,144,0]
            ]
            let cg = try XCTUnwrap(LoomShaders.renderImage(
                "lg_control_lens", content: nil, size: size, scale: 2,
                args: vectors.map { .list($0.map(Value.double)) }
            ))
            let image = NSBitmapImageRep(cgImage: cg)
            var ink: [Double] = []
            for column in (Int(x*2)-48)..<(Int(x*2)+48) {
                let color = try XCTUnwrap(image.colorAt(x: column, y: 120))
                if color.redComponent < 0.5 { ink.append((Double(column) + 0.5) / 2) }
            }
            XCTAssertEqual(ink.count, 56, accuracy: 2)
            XCTAssertEqual((try XCTUnwrap(ink.first) + XCTUnwrap(ink.last)) / 2, x, accuracy: 0.25)
        }
    }

    func testConfirmationPressCancelsOnDeactivationAndCanBeRegrabbed() throws {
        _ = NSApplication.shared
        for id in ["stage-slide-track", "send-slide-track"] {
            let app = try LiquidGlassRuntimeController(initialSlug: "slide-to-confirm", attachOffscreenWindow: true)
            let view = app.view
            let window = try XCTUnwrap(view.window)
            let initial = try XCTUnwrap(view.element(id: id))
            app.scrollMain(toOffset: max(0, view.rect(of: initial).midY - 430))
            let stopping = id == "stage-slide-track"
            let threshold = view.dragThreshold
            func position() throws -> Double {
                let x = try XCTUnwrap(view.runtime.value(of: stopping ? "slideProg" : "sendX")?.asDouble)
                return x * (stopping ? 192 : 1)
            }
            func mouse(_ type: NSEvent.EventType, _ delta: Double) throws -> NSEvent {
                let box = view.rect(of: try XCTUnwrap(view.element(id: id)))
                let point = NSPoint(x: box.midX+delta, y: box.midY)
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            view.mouseDown(with: try mouse(.leftMouseDown, 0))
            XCTAssertEqual(view.dragThreshold, 0)
            view.mouseDragged(with: try mouse(.leftMouseDragged, -40))
            app.stepFrames(12)
            XCTAssertLessThan(try position(), -1)
            XCTAssertGreaterThan(try position(), -4)
            view.mouseDragged(with: try mouse(.leftMouseDragged, 125))
            app.stepFrames(14)
            XCTAssertGreaterThan(try position(), 100)
            window.resignKey()
            view.mouseUp(with: try mouse(.leftMouseUp, 0))
            XCTAssertEqual(view.dragThreshold, threshold)
            app.stepFrames(5)
            let caught = try position()
            XCTAssertGreaterThan(caught, 5)
            view.mouseDown(with: try mouse(.leftMouseDown, 0))
            view.mouseDragged(with: try mouse(.leftMouseDragged, 4))
            app.stepFrames(25)
            XCTAssertEqual(try position(), caught+4, accuracy: 0.6)
            window.resignKey()
            view.mouseUp(with: try mouse(.leftMouseUp, 0))
            app.stepFrames(110)
            XCTAssertEqual(try position(), 0)
            XCTAssertEqual(view.runtime.value(of: "slideConfirmed"), .bool(false))
            XCTAssertEqual(view.runtime.value(of: "sendPhase")?.text, "idle")
        }
    }

    func testConfirmationInkAndHaloReverseFromCurrentValue() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(dark: true, initialSlug: "slide-to-confirm", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        let thumb = try XCTUnwrap(view.element(id: "stage-slide-track"))
        app.scrollMain(toOffset: view.rect(of: thumb).midY - 460)
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            let box = view.rect(of: thumb)
            let point = view.convert(NSPoint(x: box.midX, y: box.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        func ink() throws -> Double {
            try XCTUnwrap(view.runtime.value(of: "confirmInk")?.asList?.first?.asList?.first?.asDouble)
        }
        func halo() throws -> Double {
            try XCTUnwrap(view.runtime.value(of: "confirmHalo")?.asList?.first?.asDouble)
        }
        view.mouseDown(with: try mouse(.leftMouseDown))
        for _ in 0..<6 { app.step(dt: 1.0/120) }
        let held = try ink()
        XCTAssertGreaterThan(held, try halo())
        XCTAssertGreaterThan(try halo(), 0)
        XCTAssertLessThan(held, 1)
        view.mouseUp(with: try mouse(.leftMouseUp))
        app.step(dt: 1.0/120)
        let fading = try ink()
        XCTAssertLessThan(fading, held)
        XCTAssertGreaterThan(fading, 0)
        view.mouseDown(with: try mouse(.leftMouseDown))
        app.step(dt: 1.0/120)
        XCTAssertGreaterThan(try ink(), fading)
        XCTAssertLessThan(try ink(), 1)
        app.stepFrames(16)
        XCTAssertEqual(try ink(), 1)
        XCTAssertEqual(try halo(), 1)
        view.mouseUp(with: try mouse(.leftMouseUp))
        app.stepFrames(16)
        XCTAssertEqual(try ink(), 0)
        XCTAssertEqual(try halo(), 0)
        XCTAssertEqual(view.runtime.value(of: "slideConfirmed"), .bool(false))
    }

    func testConfirmationClockStartsAtArrivalAndReversalKeepsTheLastInkSample() throws {
        _ = NSApplication.shared
        for hz in [60,120] {
            let app = try LiquidGlassRuntimeController(dark: true, initialSlug: "slide-to-confirm", attachOffscreenWindow: true)
            let view = app.view
            let dt = 1.0/Double(hz)
            view.handle("slideKey", [.string("end")])
            for _ in 0..<hz {
                app.step(dt: dt)
                if view.runtime.value(of: "slideArrived")?.isTruthy == true { break }
            }
            XCTAssertEqual(view.runtime.value(of: "slideArrived"), .bool(true))
            XCTAssertEqual(view.runtime.value(of: "slideSuccessAge")?.asDouble, 0)
            app.stepFrames(hz*26/10-1,dt:dt)
            XCTAssertEqual(view.runtime.value(of: "slideArrived"), .bool(true))
            app.step(dt:dt)
            XCTAssertEqual(view.runtime.value(of: "slideHoming"), .bool(true))
            XCTAssertEqual(view.runtime.value(of: "slideArrived"), .bool(false))
            var changes = 0
            var target = 0.0
            for _ in 0..<hz {
                app.step(dt: dt)
                let sample = try XCTUnwrap(view.runtime.value(of: "confirmInk")?.asList?.first?.asList)
                let next = try XCTUnwrap(sample[2].asDouble)
                if next != target {
                    changes += 1
                    XCTAssertEqual(sample[0].asDouble, sample[1].asDouble)
                    XCTAssertEqual(sample[3].asDouble, 0)
                    target = next
                }
            }
            XCTAssertGreaterThanOrEqual(changes, 2, "The icon lightens and darkens on the return")
            XCTAssertEqual(target, 0)
        }
    }

    func testConfirmHintAndSuccessSpring() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "slide-to-confirm", attachOffscreenWindow: true)
        let view = app.view
        let thumb = try XCTUnwrap(view.element(id: "stage-slide-track"))
        app.scrollMain(toOffset: max(0,view.rect(of: thumb).midY-410))
        app.stepFrames(258)
        XCTAssertGreaterThan(try XCTUnwrap(view.runtime.value(of: "slideProg")?.asDouble), 0)
        app.stepFrames(72)
        XCTAssertEqual(view.runtime.value(of: "slideProg")?.asDouble, 0)
        view.handle("slideKey", [.string("end")])
        var glow = 0.0
        var pulse = 0.0
        for _ in 0..<90 {
            app.step()
            let flash = try XCTUnwrap(view.runtime.value(of: "confirmFlash")?.asList?.first?.asDouble)
            let pop = try XCTUnwrap(view.runtime.value(of: "confirmPop")?.asList?.first?.asList?.first?.asDouble)
            glow = max(glow,flash)
            pulse = max(pulse,pop)
        }
        XCTAssertGreaterThan(glow, 0.8)
        XCTAssertGreaterThan(pulse, 0.7)
        XCTAssertEqual(view.runtime.value(of: "slideArrived"), .bool(true))
        app.stepFrames(210)
        XCTAssertEqual(view.runtime.value(of: "slideProg")?.asDouble, 0)
        XCTAssertEqual(view.runtime.value(of: "slideDissolve")?.asDouble, 0)
        XCTAssertEqual(view.runtime.value(of: "confirmFlash")?.asList?.first?.asDouble, 0)
    }

    func testSendSlideCancelsBeforeItsEndAndResetsAfterSuccess() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "slide-to-confirm", attachOffscreenWindow: true)
        let view = app.view
        let thumb = try XCTUnwrap(view.element(id: "send-slide-track"))
        app.scrollMain(toOffset: max(0, view.rect(of: thumb).midY - 400))
        view.handle("sendKey", [.string("hold")])
        app.stepFrames(15)
        let partial = try XCTUnwrap(view.runtime.value(of: "sendX")?.asDouble)
        XCTAssertGreaterThan(partial, 0)
        XCTAssertLessThan(partial, 160)
        view.handle("releaseSendKey", [])
        app.stepFrames(100)
        XCTAssertEqual(view.runtime.value(of: "sendPhase")?.asString, "idle")
        XCTAssertEqual(view.runtime.value(of: "sendX")?.asDouble, 0)
        view.handle("sendKey", [.string("end")])
        app.stepFrames(40)
        XCTAssertEqual(view.runtime.value(of: "sendPhase")?.asString, "pending")
        view.handle("sendKey", [.string("end")])
        app.stepFrames(85)
        XCTAssertEqual(view.runtime.value(of: "sendPhase")?.asString, "success")
        XCTAssertEqual(view.runtime.value(of: "slideConfirmed"), .bool(false))
        app.stepFrames(230)
        XCTAssertEqual(view.runtime.value(of: "sendPhase")?.asString, "idle")
        XCTAssertEqual(view.runtime.value(of: "sendX")?.asDouble, 0)
    }

    func testTabHoverUsesCssDurationAndCanReverse() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "tabs", attachOffscreenWindow: true)
        let view = controller.view
        let window = try XCTUnwrap(view.window)
        let target = try XCTUnwrap(view.element(id: "stage-tab-year"))
        controller.scrollMain(toOffset: max(0, view.rect(of: target).midY - 420))
        let rect = view.rect(of: target)
        func move(_ inside: Bool) throws {
            let point = NSPoint(x: rect.midX, y: rect.midY + (inside ? 0 : 62))
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved,
                location: view.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 0, pressure: 0))
            view.mouseMoved(with: event)
        }
        func level() throws -> Double {
            try XCTUnwrap(view.runtime.value(of: "tabInkLevel")?.asList?[0].asList?[3].asDouble)
        }
        try move(true)
        XCTAssertEqual(view.runtime.value(of: "tabHover")?.asList?[0].asInt, 3)
        controller.stepFrames(6)
        let half = try level()
        XCTAssertEqual(half, 0.776, accuracy: 0.025)
        try move(false)
        XCTAssertEqual(try level(), half, accuracy: 0.001)
        controller.stepFrames(3)
        XCTAssertGreaterThan(try level(), 0)
        XCTAssertLessThan(try level(), half)
        controller.stepFrames(10)
        XCTAssertEqual(try level(), 0, accuracy: 0.001)
        try move(true)
        controller.stepFrames(13)
        XCTAssertEqual(try level(), 1, accuracy: 0.001)
    }

    func testTabHoldAndCrossAxisCancellation() throws {
        _ = NSApplication.shared
        for (id, key, initial, k) in [("stage-tab-year", "tabIndex", 1, 0),
                                      ("layout-tab-rows", "layoutTabIndex", 1, 1),
                                      ("vertical-tab-layers", "vTabIndex", 0, 2)] {
            let controller = try LiquidGlassRuntimeController(initialSlug: "tabs", attachOffscreenWindow: true)
            let view = controller.view
            let window = try XCTUnwrap(view.window)
            let item = try XCTUnwrap(view.element(id: id))
            controller.scrollMain(toOffset: max(0, view.rect(of: item).midY - 420))
            let rect = view.rect(of: item)
            func mouse(_ type: NSEvent.EventType, outside: Bool = false) throws -> NSEvent {
                let pt = NSPoint(x: rect.midX + (outside && k == 2 ? 80 : 0),
                                 y: rect.midY + (outside && k != 2 ? 60 : 0))
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(pt, to: nil),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            func detached() -> Bool {
                if k == 2 { return view.runtime.value(of: "vTabApart") == .bool(true) }
                return view.runtime.value(of: "tabApart")?.asList?[k] == .bool(true)
            }
            view.mouseMoved(with: try mouse(.mouseMoved))
            XCTAssertEqual(view.runtime.value(of: "tabHover")?.asList?[k].asInt, k == 1 ? 2 : 3, id)
            view.mouseDown(with: try mouse(.leftMouseDown))
            controller.stepFrames(4)
            XCTAssertFalse(detached(), id)
            controller.stepFrames(16)
            XCTAssertTrue(detached(), id)
            XCTAssertEqual(view.runtime.value(of: key)?.asInt, initial, id)
            view.mouseDragged(with: try mouse(.leftMouseDragged, outside: true))
            XCTAssertEqual(view.runtime.value(of: "tabHover")?.asList?[k].asInt, -1, id)
            view.mouseUp(with: try mouse(.leftMouseUp, outside: true))
            controller.stepFrames(3)
            XCTAssertTrue(detached(), id)
            controller.stepFrames(36)
            XCTAssertFalse(detached(), id)
            XCTAssertEqual(view.runtime.value(of: key)?.asInt, initial, id)
            view.mouseDown(with: try mouse(.leftMouseDown))
            controller.stepFrames(18)
            view.mouseUp(with: try mouse(.leftMouseUp))
            XCTAssertEqual(view.runtime.value(of: key)?.asInt, k == 1 ? 2 : 3, id)
            XCTAssertFalse(detached(), id)
        }
    }

    func testVerticalTabLightsOnArrivalAndReturnsToRest() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "tabs", attachOffscreenWindow: true)
        let view = controller.view
        let layers = try XCTUnwrap(view.element(id: "vertical-tab-layers"))
        controller.scrollMain(toOffset: max(0, view.rect(of: layers).midY - 400))
        XCTAssertTrue(view.automationTap(layers))
        controller.stepFrames(5)
        let earlyCenter = try XCTUnwrap(view.runtime.value(of: "vTabCenter")?.asDouble)
        XCTAssertGreaterThan(earlyCenter, 24)
        XCTAssertLessThan(earlyCenter, 156)
        func verticalLight() throws -> Double {
            let lights = try XCTUnwrap(view.runtime.value(of: "tabLight")?.asList)
            return try XCTUnwrap(lights.dropFirst().first?.asDouble)
        }
        XCTAssertEqual(try verticalLight(), 0)
        var peakLight = 0.0
        for _ in 0..<180 {
            controller.step()
            peakLight = max(peakLight, try verticalLight())
        }
        XCTAssertGreaterThan(peakLight, 0.3)
        XCTAssertEqual(view.runtime.value(of: "vTabCenter")?.asDouble, 156)
        XCTAssertEqual(try verticalLight(), 0)
        XCTAssertEqual(view.runtime.value(of: "tabIndex")?.asInt, 1)
    }

    func testSliderScrubCancellationAndSmallDeltas() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "slider", attachOffscreenWindow: true)
        let view = controller.view
        let window = try XCTUnwrap(view.window)
        let thumb = try XCTUnwrap(view.element(id: "stage-slider"))
        controller.scrollMain(toOffset: max(0, view.rect(of: thumb).midY - 420))
        let rect = view.rect(of: thumb)
        let threshold = view.dragThreshold
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
            let pt = view.convert(NSPoint(x: rect.minX + x, y: rect.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: pt, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        func value() -> Int? { view.runtime.value(of: "sliderValues")?.asList?.first?.asInt }
        XCTAssertEqual(rect.width, 320, accuracy: 0.5)
        view.mouseDown(with: try mouse(.leftMouseDown, 128))
        XCTAssertEqual(view.dragThreshold, 0)
        controller.stepFrames(12)
        XCTAssertGreaterThan(try XCTUnwrap(view.runtime.value(of: "sliderGlow")?.asList?.first?.asDouble), 0.8)
        view.mouseDragged(with: try mouse(.leftMouseDragged, 130))
        XCTAssertEqual(value(), 41)
        view.mouseUp(with: try mouse(.leftMouseUp, 130))
        XCTAssertEqual(view.dragThreshold, threshold)
        controller.stepFrames(90)
        XCTAssertEqual(view.runtime.value(of: "sliderShown")?.asList?.first?.asInt, 41)

        // A canceled track click restores the old value until a real scrub starts.
        view.mouseDown(with: try mouse(.leftMouseDown, 256))
        XCTAssertEqual(value(), 80)
        view.mouseDragged(with: try mouse(.leftMouseDragged, 259))
        window.resignKey()
        view.mouseUp(with: try mouse(.leftMouseUp, 259))
        XCTAssertEqual(value(), 41)
        XCTAssertEqual(view.dragThreshold, threshold)
        view.mouseDown(with: try mouse(.leftMouseDown, 256))
        view.mouseDragged(with: try mouse(.leftMouseDragged, 240))
        window.resignKey()
        view.mouseUp(with: try mouse(.leftMouseUp, 240))
        XCTAssertEqual(value(), 75)
        controller.stepFrames(120)
        XCTAssertEqual(view.runtime.value(of: "sliderPress")?.asList?.first?.asDouble, 0)
        XCTAssertEqual(view.runtime.value(of: "sliderShown")?.asList?.first?.asDouble, 75)
        XCTAssertEqual(view.runtime.value(of: "sliderGlow")?.asList?.first?.asDouble, 0)
    }

    func testReelKeyboardEntryAndLeapDayClamping() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "date-reel", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        app.stepFrames(205)
        window.makeFirstResponder(view)
        func focus(_ index: Int) throws {
            view.focus(try XCTUnwrap(view.element(id: "date-wheel-\(index)")))
        }
        func type(_ text: String) throws {
            for c in text {
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: String(c), charactersIgnoringModifiers: String(c),
                    isARepeat: false, keyCode: 0))
                window.sendEvent(event)
            }
        }
        func target(_ i: Int) throws -> Int {
            Int(try XCTUnwrap(view.runtime.value(of: "reelTargets")?.asList?[i].asDouble))
        }
        try focus(0)
        try type("01312028")
        XCTAssertEqual(view.focused?.style.id, "date-wheel-3")
        app.stepFrames(100)
        XCTAssertEqual(try target(1), 30)
        try focus(0)
        try type("02")
        XCTAssertEqual(view.runtime.value(of: "reelDays")?.asInt, 29)
        XCTAssertEqual(try target(1), 28)
        XCTAssertTrue(view.runtime.value(of: "reelSummary")?.text.contains("February 29") == true)
        try focus(2)
        try type("20291115p")
        XCTAssertEqual(try target(1), 27)
        XCTAssertEqual(try target(5), 1)
        XCTAssertTrue(view.runtime.value(of: "reelSummary")?.text.contains("February 28 at 11:15 PM") == true)
        app.stepFrames(110)
        XCTAssertEqual(view.runtime.value(of: "reelTargets"), view.runtime.value(of: "reelPositions"))
        try type("a")
        XCTAssertEqual(try target(5), 0)
    }

    func testReelPublishesOneLandingWhileAnotherColumnIsHeld() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "date-reel", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        func wheel(_ index: Int) throws -> Element {
            try XCTUnwrap(view.element(id: "date-wheel-\(index)"))
        }
        app.scrollMain(toOffset: try view.rect(of: wheel(0)).midY - 420)
        app.stepFrames(230)
        for (i,entry) in [(2,2028),(0,1),(1,31),(3,9),(4,0),(5,0)] {
            view.handle("reelEntry",[.int(i),.int(entry)])
        }
        app.stepFrames(110)
        func press(_ i: Int, _ y: Double, _ type: NSEvent.EventType) throws -> NSEvent {
            let r = try view.rect(of: wheel(i))
            let point = view.convert(NSPoint(x:r.midX, y:r.midY+y),to:nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type,location:point,modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                context:nil,eventNumber:1,clickCount:1,pressure:1))
        }
        // Moving the month must clamp January 31 to leap day. Holding the
        // minute reel should neither delay the change nor publish its preview.
        view.mouseDown(with: try press(0,41,.leftMouseDown))
        view.mouseUp(with: try press(0,41,.leftMouseUp))
        view.mouseDown(with: try press(4,0,.leftMouseDown))
        view.mouseDragged(with: try press(4,-84,.leftMouseDragged))
        app.stepFrames(65)
        XCTAssertEqual(view.runtime.value(of:"reelModes")?.asList?[4].text,"drag")
        XCTAssertEqual(view.runtime.value(of:"reelDays")?.asInt,29)
        XCTAssertEqual(view.runtime.value(of:"reelPositions")?.asList?[1].asDouble,28)
        XCTAssertEqual(view.runtime.value(of:"reelValues")?.asList?[4].asDouble,0)
        XCTAssertEqual(view.runtime.value(of:"reelSummary")?.text,"Tuesday, February 29 at 9:00 AM")
        window.resignKey()
        app.stepFrames(80)
        XCTAssertEqual(view.runtime.value(of:"reelPositions")?.asList?[4].asDouble,0)
        XCTAssertEqual(view.runtime.value(of:"reelSummary")?.text,"Tuesday, February 29 at 9:00 AM")
    }

    func testReelDelayGlideAndPresetUseElapsedTimeAtBothDisplayRates() throws {
        _ = NSApplication.shared
        let calendar = Calendar(identifier: .gregorian)
        let date = try XCTUnwrap(calendar.date(from:
            DateComponents(year: 2026, month: 12, day: 12, hour: 21, minute: 12)))
        for hz in [60, 120] {
            let app = try LiquidGlassRuntimeController(attachOffscreenWindow: true, calendarDate: date)
            let view = app.view
            func read(_ key: String, _ index: Int) throws -> Double {
                try XCTUnwrap(view.runtime.value(of: key)?.asList?[index].asDouble)
            }
            let dt = 1 / Double(hz)
            view.handle("openSlug", [.string("date-reel")])
            app.stepFrames(1, dt: dt)
            for i in 0..<6 {
                XCTAssertEqual(try read("reelWaits", i), 0.12 + Double(i)*0.07 - dt, accuracy: 0.0001)
            }
            // The first wheel starts six rows away. The frame that spends
            // the last of the stagger delay does not advance the glide.
            app.stepFrames(hz-1, dt: dt)
            let elapsed = 1.0 - ceil(0.12 * Double(hz)) * dt
            let left = try read("reelTargets", 0) - read("reelPositions", 0)
            XCTAssertEqual(left, 6 * exp(-3 * elapsed), accuracy: 0.001)
            app.stepFrames(hz*3, dt: dt)
            let hour = try XCTUnwrap(view.element(id: "stage-reel-hour"))
            app.scrollMain(toOffset: view.rect(of: hour).midY - 540)
            XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "stage-reel-hour"))))
            let start = try read("reelPositions", 1)
            let target = try read("reelTargets", 1)
            XCTAssertNotEqual(start, target)
            app.stepFrames(hz/4, dt: dt)
            let t = 12.75 * 0.25
            XCTAssertEqual(try read("reelPositions", 1), target + (start-target)*(1+t)*exp(-t), accuracy: 0.001)
        }
    }

    func testReelControllerPublishesBeforeTheDrumsLand() throws {
        _ = NSApplication.shared
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from:
            DateComponents(year: 2026, month: 12, day: 12, hour: 21, minute: 12)))
        let app = try LiquidGlassRuntimeController(initialSlug: "date-reel", attachOffscreenWindow: true, calendarDate: date)
        XCTAssertEqual(app.view.runtime.value(of: "wallTime")?.asDouble, date.timeIntervalSince1970)
        let view = app.view
        app.stepFrames(210)
        let hour = try XCTUnwrap(view.element(id: "stage-reel-hour"))
        app.scrollMain(toOffset: view.rect(of: hour).midY - 540)
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "stage-reel-hour"))))
        let summary = try XCTUnwrap(view.runtime.value(of: "reelSummary")?.text)
        XCTAssertEqual(summary, "Saturday, December 12 at 10:00 PM")
        XCTAssertTrue(view.runtime.value(of: "reelModes")?.asList?.contains(.string("set")) == true)
        app.stepFrames(105)
        XCTAssertEqual(view.runtime.value(of: "reelSummary")?.text, summary)
        XCTAssertEqual(view.runtime.value(of: "reelTargets"), view.runtime.value(of: "reelPositions"))
        XCTAssertTrue(LiquidGlassPhysics.drumSlot(deltaRows: 4.4).visible)
        XCTAssertFalse(LiquidGlassPhysics.drumSlot(deltaRows: 4.5).visible)
    }

    func testSliderKeyboardUsesFocusedRow() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "slider", attachOffscreenWindow: true)
        let view = controller.view
        let window = try XCTUnwrap(view.window)
        let green = try XCTUnwrap(view.element(id: "color-slider-Green"))
        let orange = try XCTUnwrap(view.element(id: "color-slider-Orange"))
        controller.scrollMain(toOffset: max(0, view.rect(of: green).midY - 420))
        XCTAssertEqual(view.rect(of: orange).midY - view.rect(of: green).midY, 93, accuracy: 0.5)
        func press(_ code: UInt16) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
            window.sendEvent(event)
        }
        func values() -> [Int]? { view.runtime.value(of: "sliderValues")?.asList?.compactMap { $0.asInt } }
        window.makeFirstResponder(view)
        view.focus(green)
        try press(124)
        try press(116)
        XCTAssertEqual(values(), [40,30,56,60,75])
        view.focus(orange)
        try press(119)
        try press(121)
        XCTAssertEqual(values(), [40,30,56,90,75])
        try press(115)
        try press(123)
        XCTAssertEqual(values(), [40,30,56,0,75])
    }

    func testCancelledDragRestoresPreviewWithoutCommitting() throws {
        _ = NSApplication.shared
        for (slug, id, value, dx, dy) in [
            ("tabs", "stage-tab-year", "tabIndex", -12, 0),
            ("tabs", "vertical-tab-layers", "vTabIndex", 0, -12),
            ("sweep", "sweep-direction-left", "sweepChoice", 68, 0),
            ("date-reel", "stage-reel-hour", "reelTargets", 0, -84)
        ] {
            let app = try LiquidGlassRuntimeController(initialSlug: slug, attachOffscreenWindow: true)
            let view = app.view
            let window = try XCTUnwrap(view.window)
            let item = try XCTUnwrap(view.element(id: id))
            app.scrollMain(toOffset: max(0, view.rect(of: item).midY - 460))
            if slug == "date-reel" { app.stepFrames(220) }
            let original = try XCTUnwrap(view.runtime.value(of: value))
            let rect = view.rect(of: try XCTUnwrap(view.element(id: id)))
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                let start = type == .leftMouseDown
                let p = NSPoint(x: rect.midX + (start ? 0 : CGFloat(dx)), y: rect.midY + (start ? 0 : CGFloat(dy)))
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            view.mouseDown(with: try event(.leftMouseDown))
            view.mouseDragged(with: try event(.leftMouseDragged))
            app.stepFrames(10)
            XCTAssertTrue(view.pointerGestureActive, id)
            window.resignKey()
            XCTAssertFalse(view.pointerGestureActive, id)
            view.mouseUp(with: try event(.leftMouseUp))
            app.stepFrames(120)
            XCTAssertEqual(view.runtime.value(of: value), original, id)
            if slug == "date-reel" { XCTAssertEqual(view.runtime.value(of: "reelPositions"), original) }
            if slug == "tabs" {
                XCTAssertEqual(view.runtime.value(of: "vTabDragging"), .bool(false))
                XCTAssertEqual(view.runtime.value(of: "tabDragging")?.asList, [.bool(false), .bool(false)])
            }
            if slug == "sweep" { XCTAssertNil(view.runtime.value(of: "sweepDrag")?.asDouble) }
        }
    }

    func testCancelledGlassPressReleasesWithoutActivating() throws {
        _ = NSApplication.shared
        for (slug, id) in [("checkbox", "stage-checkbox-1"), ("action-button", "stage-action-btn"), ("button", "stage-play-btn")] {
            let controller = try LiquidGlassRuntimeController(initialSlug: slug, attachOffscreenWindow: true)
            let view = controller.view
            let window = try XCTUnwrap(view.window)
            let item = try XCTUnwrap(view.element(id: id))
            controller.scrollMain(toOffset: view.rect(of: item).midY - 460)
            let rect = view.rect(of: try XCTUnwrap(view.element(id: id)))
            func mouse(_ type: NSEvent.EventType, _ dx: CGFloat = 0) throws -> NSEvent {
                let point = view.convert(NSPoint(x: rect.midX + dx, y: rect.midY), to: nil)
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            func held() -> Bool? {
                if slug == "action-button" { return view.runtime.value(of: "actionHeld")?.asList?[2].isTruthy }
                if slug == "checkbox" { return view.runtime.value(of: "cbLit")?.asList?[0].isTruthy }
                return view.runtime.value(of: "propsHeld")?.isTruthy
            }
            for drag in [false, true] {
                view.mouseDown(with: try mouse(.leftMouseDown))
                if drag { view.mouseDragged(with: try mouse(.leftMouseDragged, 125)) }
                controller.stepFrames(6)
                XCTAssertEqual(held(), true, id)
                window.resignKey()
                XCTAssertEqual(held(), false, id)
                controller.stepFrames(100)
                XCTAssertEqual(try XCTUnwrap(view.runtime.value(of: "cbPress")?.asList?[0].asDouble), 0, accuracy: 0.001)
                XCTAssertEqual(try largestPull(view,"x",actions: slug == "action-button"), 0, accuracy: 0.001)
                // A late release back over the target must not commit a cancelled gesture.
                view.mouseUp(with: try mouse(.leftMouseUp))
                XCTAssertEqual(view.runtime.value(of: "cbOn")?.asList?[0], .bool(true), id)
                XCTAssertEqual(view.runtime.value(of: "actionPhase")?.asInt, 0, id)
            }
            view.mouseDown(with: try mouse(.leftMouseDown))
            view.mouseUp(with: try mouse(.leftMouseUp))
            if slug == "checkbox" { XCTAssertEqual(view.runtime.value(of: "cbOn")?.asList?[0], .bool(false)) }
            if slug == "action-button" { XCTAssertEqual(view.runtime.value(of: "actionPhase")?.asInt, 1) }
        }
    }

    func testSwitchSamplesSmallMovementAndCancelsOnWindowDeactivation() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "switch", attachOffscreenWindow: true)
        let view = controller.view
        let window = try XCTUnwrap(view.window)
        let knob = try XCTUnwrap(view.element(id: "stage-switch"))
        controller.scrollMain(toOffset: view.rect(of: knob).midY - 460)
        let rect = view.rect(of: knob)
        let threshold = view.dragThreshold
        func mouse(_ type: NSEvent.EventType, _ dx: CGFloat) throws -> NSEvent {
            let p = view.convert(NSPoint(x: rect.midX + 11 + dx, y: rect.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        let move = try mouse(.mouseMoved, 5)
        let forward = try XCTUnwrap(view.onPointerMotion)
        var moves = 0
        view.onPointerMotion = { point in
            moves += 1
            forward(point)
        }
        window.sendEvent(move)
        XCTAssertEqual(moves, 1)
        view.mouseMoved(with: move)
        XCTAssertEqual(moves, 1, "Window and view can receive the same mouse move")
        view.onPointerMotion = forward
        controller.stepFrames(70)
        let direction = try XCTUnwrap(view.runtime.value(of: "controlAim")?.asList?.first?.asList)
        XCTAssertEqual(direction.first?.asDouble, 16)
        XCTAssertEqual(view.runtime.value(of: "controlLightMix")?.asDouble, 1)
        view.mouseDown(with: try mouse(.leftMouseDown, 0))
        XCTAssertEqual(view.dragThreshold, 0)
        view.mouseDragged(with: try mouse(.leftMouseDragged, -2))
        XCTAssertEqual(view.runtime.value(of: "switchTrail")?.asList?.count, 2)
        XCTAssertEqual(view.runtime.value(of: "switchDragIndex")?.asInt, -1)
        view.mouseDragged(with: try mouse(.leftMouseDragged, -17))
        XCTAssertEqual(view.runtime.value(of: "switchDragIndex")?.asInt, 0)
        controller.stepFrames(12)
        XCTAssertLessThan(try XCTUnwrap(view.runtime.value(of: "switchPosition")?.asList?.first?.asDouble), 0.5)
        window.resignKey()
        view.mouseUp(with: try mouse(.leftMouseUp, -17))
        controller.stepFrames(100)
        XCTAssertEqual(view.dragThreshold, threshold)
        XCTAssertEqual(view.runtime.value(of: "switchOn")?.asList?.first, .bool(true))
        XCTAssertEqual(view.runtime.value(of: "switchPosition")?.asList?.first?.asDouble, 1)
        XCTAssertEqual(view.runtime.value(of: "controlLightMix")?.asDouble, 0)
        view.mouseDown(with: try mouse(.leftMouseDown, 0))
        view.mouseUp(with: try mouse(.leftMouseUp, 0))
        XCTAssertEqual(view.runtime.value(of: "switchOn")?.asList?.first, .bool(false))
        XCTAssertEqual(view.dragThreshold, threshold)
    }

    func testCheckboxColorColumnIsCenteredAndLabelsFit() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "checkbox", attachOffscreenWindow: true)
        let view = controller.view
        let box = view.rect(of: try XCTUnwrap(view.element(id: "stage-checkbox-1")))
        let label = view.rect(of: try XCTUnwrap(view.element(id: "stage-checkbox-1-label")))
        XCTAssertEqual(label.minX - box.maxX, 12, accuracy: 1)
        XCTAssertGreaterThanOrEqual(label.width, 135)
        XCTAssertEqual(label.height, 22, accuracy: 1)
        let blue = view.rect(of: try XCTUnwrap(view.element(id: "color-checkbox-Blue")))
        let pink = view.rect(of: try XCTUnwrap(view.element(id: "color-checkbox-Pink")))
        XCTAssertEqual(blue.midX - box.midX, 45.55, accuracy: 1)
        XCTAssertEqual(pink.midY - blue.midY, 126, accuracy: 1)
        XCTAssertEqual(pink.midX, blue.midX, accuracy: 1)
    }

    func testSwitchTravelsOnDisplayFramesAndSettles() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "switch", attachOffscreenWindow: true)
        defer { withExtendedLifetime(controller) {} }
        let view = controller.view
        let window = try XCTUnwrap(view.window)
        // Test runners may report their windows as occluded even with a display attached.
        let ignoreOcclusion = LoomView.framesIgnoreOcclusion
        LoomView.framesIgnoreOcclusion = true
        defer { LoomView.framesIgnoreOcclusion = ignoreOcclusion }
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        let knob = try XCTUnwrap(view.element(id: "stage-switch"))
        XCTAssertTrue(view.automationTap(knob))
        XCTAssertEqual(view.runtime.value(of: "switchOn")?.asList?.first, .bool(false))
        let finish = Date().addingTimeInterval(3)
        var sawTravel = false
        repeat {
            RunLoop.current.run(until: Date().addingTimeInterval(0.008))
            let position = view.runtime.value(of: "switchPosition")?.asList?.first?.asDouble ?? 1
            if position > 0.01 && position < 0.99 { sawTravel = true }
            if sawTravel && view.runtime.value(of: "frameRequested") == .bool(false) { break }
        } while Date() < finish
        XCTAssertTrue(sawTravel, "The renderer must display intermediate knob positions.")
        XCTAssertEqual(view.runtime.value(of: "switchPosition")?.asList?.first?.asDouble, 0)
        XCTAssertEqual(view.runtime.value(of: "frameRequested"), .bool(false))
    }

    func testPopupZoomKeepsTextInsideTheMovingCorners() {
        for (hx, hy, radius) in [(75.0, 28.0, 28.0), (118, 98, 96), (148, 120, 80), (144, 124.75, 26)] {
            let (x, y) = LiquidGlassPhysics.popupZoom(hx: hx, hy: hy, radius: radius,
                                                     width: 288, height: 249.5, padding: 16)
            let dx = max(0, 128 * x - hx + radius)
            let dy = max(0, 108.75 * y - hy + radius)
            XCTAssertLessThanOrEqual(hypot(dx, dy), radius + 0.501)
            XCTAssertGreaterThan(min(x, y), 0.1)
            if radius == 26 {
                XCTAssertEqual(x, 1, accuracy: 0.0001)
                XCTAssertEqual(y, 1, accuracy: 0.0001)
            }
        }
    }

    func testMorphCanvasCoversTheLabelDuringTheThrowButStretchRetainsIt() throws {
        _ = NSApplication.shared
        for (slug,id,label,kept) in [
            ("popover","stage-popover-trigger","Remind me",false),
            ("dropdown-menu","stage-dd-trigger","Options",false),
            ("dropdown-menu","dd-stretch-trigger","Actions",true),
        ] {
            let app = try LiquidGlassRuntimeController(initialSlug: slug,attachOffscreenWindow: true)
            let view = app.view
            let trigger = try XCTUnwrap(view.element(id: id))
            app.scrollMain(toOffset: max(0,view.rect(of: trigger).midY-460))
            func countCaption() -> Int {
                var count = 0
                view.runtime.root.forEachDescendant {
                    if $0.kind == .text && $0.style.text == label && $0.style.opacity > 0 && view.rect(of: $0).intersects(view.bounds) {
                        count += 1
                    }
                }
                return count
            }
            let before = countCaption()
            XCTAssertGreaterThan(before, 0, id)
            XCTAssertTrue(view.automationTap(trigger))
            // The width spring is still waiting for the 100 ms throw here.
            app.stepFrames(3,dt:1.0/60)
            XCTAssertEqual(countCaption(), before - (kept ? 0 : 1), id)
        }
    }

    func testPopupTriggersShareCappedGrowthAndPullOnlyWhileClosed() throws {
        _ = NSApplication.shared
        for (slug,id,flag) in [
            ("select","stage-select-trigger","selectOpen"),
            ("dropdown-menu","stage-dd-trigger","ddOpen"),
            ("popover","stage-popover-trigger","popOpen"),
            ("menu","stage-menu-trigger","menuOpen")
        ] {
            let app = try LiquidGlassRuntimeController(initialSlug:slug,attachOffscreenWindow:true)
            let view = app.view
            let window = try XCTUnwrap(view.window)
            func rect() throws -> NSRect { view.rect(of: try XCTUnwrap(view.element(id:id))) }
            app.scrollMain(toOffset: max(0,try rect().midY-460))
            let home = try rect()
            func mouse(_ type:NSEvent.EventType, _ dx:Double=0) throws -> NSEvent {
                let point = NSPoint(x:home.midX+dx,y:home.midY)
                return try XCTUnwrap(NSEvent.mouseEvent(with:type,location:view.convert(point,to:nil),
                    modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                    context:nil,eventNumber:1,clickCount:1,pressure:1))
            }
            view.mouseMoved(with:try mouse(.mouseMoved))
            app.stepFrames(30)
            XCTAssertEqual(try rect().width,home.width*1.04,accuracy:0.18,slug)
            view.mouseDown(with:try mouse(.leftMouseDown))
            app.stepFrames(36)
            XCTAssertEqual(try rect().width,home.width+min(12,home.width*0.08),accuracy:0.1,slug)
            view.mouseDragged(with:try mouse(.leftMouseDragged,190))
            app.stepFrames(26)
            XCTAssertGreaterThan(try rect().midX-home.midX,6,slug)
            view.mouseUp(with:try mouse(.leftMouseUp,190))
            app.stepFrames(100)
            XCTAssertEqual(try rect().midX,home.midX,accuracy:0.05,slug)
            XCTAssertEqual(view.runtime.value(of:flag),.bool(false),slug)
            view.mouseDown(with:try mouse(.leftMouseDown))
            view.mouseUp(with:try mouse(.leftMouseUp))
            app.stepFrames(36)
            XCTAssertEqual(view.runtime.value(of:flag),.bool(true),slug)
            XCTAssertEqual(try rect().midX,home.midX,accuracy:0.1,slug)
        }
    }

    func testPopupFlashFollowsTheStretchAndChoiceAndKeepsTheDarkCardHairline() throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            let app = try LiquidGlassRuntimeController(dark: dark, initialSlug: "select", attachOffscreenWindow: true)
            let view = app.view
            let window = try XCTUnwrap(view.window)
            func centre(_ id: String) throws -> CGPoint {
                let frame = view.rect(of: try XCTUnwrap(view.element(id: id)))
                return CGPoint(x: frame.midX, y: frame.midY)
            }
            func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1))
            }
            func uniform(_ index: Int, _ channel: Int) throws -> Double {
                var node = view.element(id: "main-scroll")
                while let element = node {
                    if case .record(let shader) = element.style.shader,
                       shader["value"]?.text == "lg_surface", let args = shader["args"]?.asList {
                        return try XCTUnwrap(args[index].asList?[channel].asDouble)
                    }
                    node = element.parent
                }
                return try XCTUnwrap(nil as Double?, "Missing upper surface")
            }
            let id = "stage-select-trigger"
            app.scrollMain(toOffset: try centre(id).y - 474)
            let p = try centre(id)
            view.mouseDown(with: try event(.leftMouseDown, p))
            app.stepFrames(5)
            view.mouseUp(with: try event(.leftMouseUp, p))
            app.stepFrames(6)
            XCTAssertEqual(try uniform(3, 3), dark ? 0.79 : 0.08, accuracy: 0.0001)
            let earlyY = try uniform(6, 1)
            let earlyRadius = abs(try uniform(6, 2))
            XCTAssertGreaterThan(try uniform(6, 3), 2.1)
            app.stepFrames(10)
            XCTAssertGreaterThan(try uniform(6, 1), earlyY + 40)
            XCTAssertGreaterThan(abs(try uniform(6, 2)), earlyRadius + 60)
            XCTAssertGreaterThan(try uniform(6, 3), 0.65)
            XCTAssertLessThan(try uniform(7, 2), 0.2)
            app.stepFrames(62)
            XCTAssertEqual(try uniform(6, 3), 0, accuracy: 0.0001)
            var option = try centre("stage-sel-express")
            option.x += 36
            view.mouseDown(with: try event(.leftMouseDown, option))
            app.stepFrames(6)
            XCTAssertEqual(try uniform(6, 0), 36, accuracy: 1)
            XCTAssertEqual(try uniform(6, 1), option.y - p.y, accuracy: 1)
            XCTAssertEqual(try uniform(6, 3), 3.55 * 0.45, accuracy: 0.09)
            view.mouseUp(with: try event(.leftMouseUp, option))
            app.stepFrames(85)
            XCTAssertEqual(view.runtime.value(of: "selectValue")?.text, "express")
            XCTAssertNil(view.element(id: "select-dismiss"))
        }
    }

    func testReminderChangesWidthAndKeyboardSkipsTheMotion() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "popover", attachOffscreenWindow: true)
        let view = controller.view
        let window = try XCTUnwrap(view.window)
        func press(_ code: UInt16) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
            window.sendEvent(event)
            controller.settle()
            RunLoop.current.run(until: Date().addingTimeInterval(0.035))
        }
        let trigger = try XCTUnwrap(view.element(id: "stage-popover-trigger"))
        controller.scrollMain(toOffset: view.rect(of: trigger).midY - 460)
        let initial = view.rect(of: trigger)
        XCTAssertEqual(initial.width, 144.77, accuracy: 0.5)
        XCTAssertTrue(view.automationTap(trigger))
        controller.stepFrames(70)
        let choice = try XCTUnwrap(view.element(id: "stage-reminder-tomorrow"))
        let row = view.rect(of: choice)
        XCTAssertEqual(row.midX, initial.midX, accuracy: 1)
        XCTAssertEqual(row.midY, initial.midY + 89, accuracy: 1)
        XCTAssertTrue(view.automationTap(choice))
        controller.stepFrames(9)
        XCTAssertEqual(view.runtime.value(of: "popAlpha")?.asDouble, 0)
        XCTAssertGreaterThan(try XCTUnwrap(view.runtime.value(of: "popProg")?.asDouble), 0)
        controller.stepFrames(80)
        XCTAssertEqual(view.runtime.value(of: "popPicked")?.text, "tomorrow")
        XCTAssertEqual(view.rect(of: trigger).width, 196.55, accuracy: 0.5)
        XCTAssertNil(view.element(id: "reminder-dismiss"))
        view.focus(trigger)
        try press(36)
        XCTAssertEqual(view.runtime.value(of: "popProg")?.asDouble, 1)
        XCTAssertEqual(view.focused?.style.id, "stage-reminder-hour")
        try press(48)
        XCTAssertEqual(view.focused?.style.id, "stage-reminder-tonight")
        try press(48)
        XCTAssertEqual(view.focused?.style.id, "stage-reminder-tomorrow")
        try press(48)
        XCTAssertEqual(view.focused?.style.id, "stage-popover-trigger")
        try press(48)
        XCTAssertEqual(view.focused?.style.id, "stage-reminder-hour")
        try press(53)
        XCTAssertEqual(view.runtime.value(of: "popProg")?.asDouble, 0)
        XCTAssertEqual(view.focused?.style.id, "stage-popover-trigger")
        XCTAssertEqual(view.runtime.value(of: "popPicked")?.text, "tomorrow")
        XCTAssertTrue(view.automationTap(trigger))
        controller.stepFrames(45)
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "reminder-dismiss"))))
        XCTAssertEqual(view.runtime.value(of: "popOpen"), .bool(false))
    }

    func testSelectSkipsDisabledOptionAndRestoresSelection() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "select", attachOffscreenWindow: true)
        let view = controller.view
        let trigger = try XCTUnwrap(view.element(id: "stage-select-trigger"))
        controller.scrollMain(toOffset: view.rect(of: trigger).midY - 474)
        XCTAssertTrue(view.automationTap(trigger))
        controller.stepFrames(70)
        let row = try XCTUnwrap(view.element(id: "stage-sel-express"))
        XCTAssertEqual(view.rect(of: row).midY, view.rect(of: trigger).midY + 102, accuracy: 1)
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "stage-sel-pickup"))))
        XCTAssertEqual(view.runtime.value(of: "selectOpen"), .bool(true))
        XCTAssertEqual(view.runtime.value(of: "selectValue")?.text, "")
        XCTAssertTrue(view.automationTap(row))
        controller.stepFrames(50)
        XCTAssertNil(view.element(id: "select-dismiss"))
        XCTAssertTrue(view.automationTap(trigger))
        view.handle("menuKeyboardOpen", [.bool(false)])
        XCTAssertEqual(view.runtime.value(of: "selectProg")?.asDouble, 1)
        XCTAssertEqual(view.runtime.value(of: "selectIndex")?.asInt, 1)
        view.handle("key", [.string("end")])
        XCTAssertEqual(view.runtime.value(of: "selectIndex")?.asInt, 2)
        view.handle("key", [.string("escape")])
        XCTAssertEqual(view.runtime.value(of: "selectClock")?.asDouble, 0)
        XCTAssertEqual(view.runtime.value(of: "selectValue")?.text, "express")
        view.handle("deliveryType", [.string("s"), .double(1.0)])
        XCTAssertEqual(view.runtime.value(of: "selectValue")?.text, "same-day")
        XCTAssertEqual(view.runtime.value(of: "selectOpen"), .bool(false))
        view.handle("deliveryType", [.string("p"), .double(2.0)])
        XCTAssertEqual(view.runtime.value(of: "selectValue")?.text, "same-day")
        XCTAssertTrue(view.automationTap(trigger))
        view.handle("menuKeyboardOpen", [.bool(false)])
        view.handle("deliveryType", [.string("s"), .double(3.0)])
        XCTAssertEqual(view.runtime.value(of: "selectIndex")?.asInt, 0)
        view.handle("deliveryType", [.string("a"), .double(3.1)])
        XCTAssertEqual(view.runtime.value(of: "selectIndex")?.asInt, 2)
        view.handle("deliveryType", [.string("e"), .double(4.0)])
        XCTAssertEqual(view.runtime.value(of: "selectIndex")?.asInt, 1)
        view.handle("key", [.string("return")])
        XCTAssertEqual(view.runtime.value(of: "selectValue")?.text, "express")
    }

    func testMenuReachOvershootsItsSpanAndViewChoicesStayOpen() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "menu", attachOffscreenWindow: true)
        let view = controller.view
        func tap(_ id: String) throws {
            XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: id))))
        }
        let center = view.rect(of: try XCTUnwrap(view.element(id: "menu-side-right"))).midY
        controller.scrollMain(toOffset: center - 460)
        for (side, dx, dy) in [("right", 120.0, 0.0), ("left", -120, 0), ("top", 0, -98), ("bottom", 0, 98)] {
            let id = "menu-side-" + side
            let anchor = view.rect(of: try XCTUnwrap(view.element(id: id)))
            try tap(id)
            controller.stepFrames(15)
            let shape = try XCTUnwrap(view.runtime.value(of: "menuShape")?.asList)
            XCTAssertGreaterThan(try XCTUnwrap(shape[0].asDouble), 1.1)
            XCTAssertLessThan(try XCTUnwrap(shape[1].asDouble), 1)
            let mask = try XCTUnwrap(view.runtime.value(of: "menuMask")?.asList)
            let progress = try XCTUnwrap(view.runtime.value(of: "menuProg")?.asDouble)
            XCTAssertLessThan(try XCTUnwrap(mask.last?.asDouble), progress)
            controller.stepFrames(65)
            XCTAssertEqual(view.runtime.value(of: "menuMask")?.asList?.count, 0)
            let middle = view.rect(of: try XCTUnwrap(view.element(id: "stage-menu-Duplicate")))
            XCTAssertEqual(middle.midX, anchor.midX + dx, accuracy: 1)
            XCTAssertEqual(middle.midY, anchor.midY + dy, accuracy: 1)
            try tap("stage-menu-Archive")
            controller.stepFrames(45)
            XCTAssertNil(view.element(id: "menu-dismiss"))
        }
        controller.scrollMain(toOffset: 0)
        let button = try XCTUnwrap(view.element(id: "menu-view-trigger"))
        controller.scrollMain(toOffset: view.rect(of: button).midY - 460)
        try tap("menu-view-trigger")
        controller.stepFrames(70)
        try tap("stage-menu-Preview")
        try tap("stage-menu-Size")
        XCTAssertEqual(view.runtime.value(of: "viewChecks")?.asList, [.bool(true), .bool(true)])
        XCTAssertEqual(view.runtime.value(of: "viewSort")?.asInt, 4)
        XCTAssertEqual(view.runtime.value(of: "menuOpen"), .bool(true))
        view.handle("key", [.string("refresh")])
        XCTAssertEqual(view.runtime.value(of: "menuLastItem"), .string("Refresh"))
        XCTAssertEqual(view.runtime.value(of: "menuProg")?.asDouble, 0)
        let window = try XCTUnwrap(view.window)
        view.focus(button)
        func press(_ code: UInt16) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
            window.sendEvent(event)
        }
        try press(126)
        XCTAssertEqual(view.runtime.value(of: "menuProg")?.asDouble, 1)
        XCTAssertEqual(view.runtime.value(of: "menuMask")?.asList?.count, 0)
        XCTAssertEqual(view.runtime.value(of: "menuIndex")?.asInt, 5)
        try press(53)
        XCTAssertEqual(view.runtime.value(of: "menuProg")?.asDouble, 0)
        XCTAssertEqual(view.runtime.value(of: "menuOpen"), .bool(false))
    }

    func testStretchSeparatorsOccupyARevealSlotAndRowsRiseFromTheirFinalList() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "dropdown-menu", attachOffscreenWindow: true)
        let view = app.view
        let trigger = try XCTUnwrap(view.element(id: "dd-stretch-trigger"))
        app.scrollMain(toOffset: view.rect(of: trigger).midY - 460)
        let y = view.rect(of: trigger).midY
        XCTAssertTrue(view.automationTap(trigger))
        var sawRuleBeforeDelete = false
        for _ in 0..<48 {
            app.stepFrames(1)
            let clock = try XCTUnwrap(view.runtime.value(of: "ddReveal")?.asDouble)
            if clock == 0 { continue }
            for (i, label) in ["Rename","Duplicate","Share","separator","Delete"].enumerated() {
                let row = try XCTUnwrap(view.element(id: "dd-row-" + label))
                let progress = min(1, max(0, (clock - Double(i)*0.06) / 0.22))
                XCTAssertEqual(row.style.opacity, progress, accuracy: 0.001, label)
                let center = [62.0,102,142,166.5,191][i] + y
                XCTAssertEqual(view.rect(of: row).midY, center + (1-progress)*6, accuracy: 1.01, label)
                if i == 3 && row.style.opacity > 0, let last = view.element(id: "dd-row-Delete"), last.style.opacity == 0 {
                    sawRuleBeforeDelete = true
                }
            }
        }
        XCTAssertTrue(sawRuleBeforeDelete)
    }

    func testDropdownReversesMidStretchAndToolbarUsesCenteredMenu() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "dropdown-menu", attachOffscreenWindow: true)
        let view = controller.view
        func open(_ id: String) throws -> CGRect {
            controller.scrollMain(toOffset: 0)
            let element = try XCTUnwrap(view.element(id: id))
            controller.scrollMain(toOffset: view.rect(of: element).midY - 460)
            let frame = view.rect(of: element)
            XCTAssertTrue(view.automationTap(element))
            return frame
        }
        _ = try open("dd-stretch-trigger")
        controller.stepFrames(12)
        let partial = try XCTUnwrap(view.runtime.value(of: "ddClock")?.asDouble)
        XCTAssertGreaterThan(partial, 0)
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "dd-dismiss"))))
        controller.stepFrames(2)
        XCTAssertLessThan(try XCTUnwrap(view.runtime.value(of: "ddClock")?.asDouble), partial)
        controller.stepFrames(30)
        XCTAssertNil(view.element(id: "dd-dismiss"))
        for id in ["dd-stretch-trigger", "dd-group-trigger", "stage-dd-trigger"] {
            let anchor = try open(id)
            controller.stepFrames(100)
            let row = view.rect(of: try XCTUnwrap(view.element(id: "dd-row-Delete")))
            XCTAssertEqual(row.midX, anchor.midX, accuracy: 1)
            XCTAssertEqual(row.maxY, anchor.midY + (id == "dd-stretch-trigger" ? 211 : 84.5), accuracy: 1)
            view.handle("key", [.string("end")])
            view.handle("key", [.string("return")])
            XCTAssertEqual(view.runtime.value(of: "ddLastItem"), .string("Delete"))
            XCTAssertEqual(view.runtime.value(of: "ddOpen"), .bool(false))
            controller.stepFrames(100)
        }
    }

    func testGrowingMenuListHasNoWholePointJumpAsItsMaskPassesThroughItsOwnSize() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "menu", attachOffscreenWindow: true)
        let view = app.view
        let button = try XCTUnwrap(view.element(id: "stage-menu-trigger"))
        app.scrollMain(toOffset: view.rect(of: button).midY - 460)
        let anchor = view.rect(of: button)
        XCTAssertTrue(view.automationTap(button))
        var count = 0, sawOverflow = false
        for _ in 0..<51 {
            app.stepFrames(1)
            guard let list = view.element(id: "glass-menu-list") else { continue }
            let bounds = view.rect(of: list)
            let clip = try XCTUnwrap(view.element(id: "glass-menu-clip"))
            sawOverflow = sawOverflow || clip.frame.height < list.frame.height - 1
            // Zoom about the edge of the inner list, 6 pt inside the 221 pt popup.
            XCTAssertEqual(bounds.midX, anchor.midX, accuracy: 0.05)
            XCTAssertEqual(bounds.midY, anchor.midY+32+110.5+(bounds.height/221-1)*104.5, accuracy: 0.06)
            count += 1
        }
        XCTAssertGreaterThan(count, 28)
        XCTAssertTrue(sawOverflow)
    }

    func testMenuFollowsTheRenderedTriggerAfterFractionalScrolling() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "menu", attachOffscreenWindow: true)
        let view = app.view
        let button = try XCTUnwrap(view.element(id: "stage-menu-trigger"))
        let initial = view.rect(of: button).midY
        let scale = try XCTUnwrap(view.window).backingScaleFactor
        for fraction in [0.25, 0.75] {
            app.scrollMain(toOffset: initial - 460 + fraction / scale)
            let trigger = try XCTUnwrap(view.element(id: "stage-menu-trigger"))
            let center = view.rect(of: trigger).midY
            XCTAssertTrue(view.automationTap(trigger))
            app.stepFrames(80)
            let list = try XCTUnwrap(view.element(id: "glass-menu-list"))
            XCTAssertEqual(view.rect(of: list).minY, center + 32, accuracy: 0.06)
            view.handle("key", [.string("escape")])
            app.stepFrames(80)
        }
    }

    func testMenuPoursAboveOrBelowItsTriggerAndKeepsItsRowsStill() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "menu", attachOffscreenWindow: true)
        let view = controller.view
        let trigger = try XCTUnwrap(view.element(id: "stage-menu-trigger"))
        let initialY = view.rect(of: trigger).midY
        for targetY in [720.0, 290.0] {
            controller.scrollMain(toOffset: max(0, initialY - targetY))
            let anchor = view.rect(of: trigger)
            XCTAssertTrue(view.automationTap(trigger))
            controller.stepFrames(100)
            let row = try XCTUnwrap(view.element(id: "stage-menu-sub"))
            let frame = view.rect(of: row)
            let top = anchor.midY > 670 ? anchor.minY - 8 - 221 : anchor.maxY + 8
            XCTAssertEqual(frame.midX, anchor.midX, accuracy: 1)
            XCTAssertEqual(frame.minY, top + 126, accuracy: 1)
            XCTAssertEqual(frame.height, 40, accuracy: 1)
            XCTAssertTrue(view.automationTap(row))
            controller.stepFrames(15)
            XCTAssertEqual(view.rect(of: row), frame)
            let sub = try XCTUnwrap(view.element(id: "menu-sub-Archive"))
            XCTAssertEqual(view.rect(of: sub).midX - frame.midX, 184, accuracy: 1)
            XCTAssertTrue(view.automationTap(sub))
            controller.stepFrames(110)
            XCTAssertEqual(view.runtime.value(of: "menuLastItem"), .string("Moved to Archive"))
            XCTAssertNil(view.element(id: "menu-dismiss"))
        }
    }

    func testSearchFieldCompletionSelectionAndEditorStayInSync() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "search", attachOffscreenWindow: true)
        let view = controller.view
        let window = try XCTUnwrap(view.window)
        XCTAssertTrue(view.focusField(id: "stage-search-input"))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        func key(_ code: UInt16, _ characters: String) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code))
            window.sendEvent(event)
        }
        editor.insertText("n", replacementRange: editor.selectedRange())
        XCTAssertEqual(view.runtime.value(of: "searchCompletion"), .string("Notes"))
        try key(48, "\t")
        XCTAssertEqual(editor.string, "Notes")
        try key(36, "\r")
        XCTAssertEqual(view.runtime.value(of: "searchOpened"), .string("Notes"))
        XCTAssertEqual(view.runtime.value(of: "searchQuery"), .string(""))
        XCTAssertEqual(editor.string, "")
        editor.insertText("n", replacementRange: editor.selectedRange())
        try key(125, "\u{f701}")
        XCTAssertEqual(view.runtime.value(of: "searchSelection")?.asDouble, 1)
        try key(36, "\r")
        XCTAssertEqual(view.runtime.value(of: "searchOpened"), .string("New note"))
        editor.insertText("n", replacementRange: editor.selectedRange())
        try key(124, "\u{f703}")
        XCTAssertEqual(editor.string, "Notes")
        try key(53, "\u{1b}")
        XCTAssertEqual(editor.string, "")
        XCTAssertEqual(view.runtime.value(of: "searchResTarget")?.asDouble, 0)
    }

    func testEmailValidationReplacesPillsWithoutCuttingOffDeparture() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "input", attachOffscreenWindow: true)
        let view = controller.view
        let submit = try XCTUnwrap(view.element(id: "stage-input-submit"))
        XCTAssertTrue(view.automationTap(submit))
        controller.stepFrames(5, dt: 0.016)
        let field = try XCTUnwrap(view.element(id: "stage-input-field"))
        XCTAssertTrue(view.automationType("hollis", into: field))
        XCTAssertEqual(view.runtime.value(of: "emailError"), .string("Enter a valid email address."))
        XCTAssertEqual(view.runtime.value(of: "emailDepartures")?.asList?.count, 1)
        controller.stepFrames(25, dt: 0.016)
        XCTAssertEqual(view.runtime.value(of: "emailDepartures")?.asList?.count, 0)
        XCTAssertEqual(view.runtime.value(of: "emailShake")?.asDouble, 0)
        controller.stepFrames(105, dt: 0.016)
        XCTAssertEqual(view.runtime.value(of: "emailError"), .string(""))
        XCTAssertEqual(view.runtime.value(of: "emailDepartures")?.asList?.count, 1)
        controller.stepFrames(25, dt: 0.016)
        XCTAssertEqual(view.runtime.value(of: "emailDepartures")?.asList?.count, 0)
    }

    func testGlassFieldEditorUsesFullHintWidth() throws {
        _ = NSApplication.shared
        for (slug, id, width, height) in [("search","stage-search-input",388.0,48.0),
                                          ("input","stage-input-field",255.75,46.0)] {
            let app = try LiquidGlassRuntimeController(initialSlug: slug, attachOffscreenWindow: true)
            let view = app.view
            let field = try XCTUnwrap(view.element(id: id))
            let box = view.rect(of: field)
            XCTAssertEqual(box.width, width, accuracy: 0.02, slug)
            XCTAssertEqual(box.height, height, accuracy: 0.5, slug)
            XCTAssertTrue(view.focusField(id: id))
            let editor = try XCTUnwrap(view.window?.firstResponder as? NSTextView)
            let native = try XCTUnwrap(editor.delegate as? NSTextField)
            XCTAssertEqual(native.frame.width, box.width + 4, accuracy: 0.5, slug)
            XCTAssertTrue(native.cell?.isScrollable == true)
        }
    }

    func testInputRespondsToItsContainerAndKeepsEditorAlignedAfterSubmit() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "input", attachOffscreenWindow: true)
        let view = app.view
        var field = try XCTUnwrap(view.element(id: "stage-input-field"))
        let before = view.rect(of: field)
        XCTAssertTrue(view.automationType("a@example.com", into: field))
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "stage-input-submit"))))
        app.stepFrames(33)
        field = try XCTUnwrap(view.element(id: "stage-input-field"))
        let after = view.rect(of: field)
        XCTAssertEqual(after.width,246.516,accuracy:0.02)
        XCTAssertEqual(after.minX,before.minX,accuracy:0.02)
        XCTAssertEqual(after.midY,before.midY,accuracy:0.02)

        // The gallery has narrow cards even on a wide screen.
        app.openSlug("introduction")
        let tile = try XCTUnwrap(view.element(id:"tile-card-input"))
        app.scrollMain(toOffset: view.rect(of:tile).midY - view.bounds.midY)
        app.stepFrames(4)
        let child = view.rect(of: try XCTUnwrap(view.element(id:"grid-input-field")))
        let button = view.rect(of: try XCTUnwrap(view.element(id:"grid-input-submit")))
        XCTAssertEqual(button.midY-child.midY,56,accuracy:0.5)
        XCTAssertEqual(child.width,view.rect(of:tile).width-48-64,accuracy:0.5)
        XCTAssertEqual(child.midX-button.midX,13,accuracy:0.5)
    }

    func testSearchHintMaskFadesOnlyFourteenPointsAtEitherEdge() throws {
        try LiquidGlassMetalShaders.registerIfNeeded()
        let size = CGSize(width: 170,height: 24)
        let context = try XCTUnwrap(CGContext(data: nil,width: 170,height: 24,bitsPerComponent: 8,bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: 1,alpha: 1)
        context.fill(CGRect(origin: .zero,size: size))
        let content = try XCTUnwrap(context.makeImage())
        let result = try XCTUnwrap(LoomShaders.renderImage("lg_field_fade",content: content,size: size,scale: 1,args: []))
        let bitmap = NSBitmapImageRep(cgImage: result)
        for x in [0,7,14,85,155,162,169] {
            let alpha = try XCTUnwrap(bitmap.colorAt(x: x,y: 12)).alphaComponent
            XCTAssertEqual(alpha, min(1,(CGFloat(min(x,169-x))+0.5)/14), accuracy: 0.045)
        }
    }

    func testSearchWaitsWhileItsTextFieldHasKeyboardFocus() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "search", attachOffscreenWindow: true)
        let view = controller.view
        let window = try XCTUnwrap(view.window)
        XCTAssertTrue(view.focusField(id: "stage-search-input"))
        XCTAssertEqual(view.runtime.value(of: "searchFocused"), .bool(true))
        XCTAssertTrue(window.makeFirstResponder(view))
        XCTAssertEqual(view.runtime.value(of: "searchFocused"), .bool(false))
        XCTAssertEqual(view.runtime.value(of: "searchBudTarget")?.asDouble, 0)
    }

    func testCounterStaggerCarryAndReducedMotion() throws {
        func roll(_ frame: Value, _ old: String, _ target: String, _ dt: Double, reduced: Bool = false) -> Value {
            GlassCounter.frame(previous: frame, old: old, text: target, dt: dt, follow: true,
                               em: 13, reduced: reduced)
        }
        func column(_ frame: Value, _ index: Int) throws -> [Value] {
            let columns = try XCTUnwrap(frame.asList?[1].asList)
            return try XCTUnwrap(columns[index].asList?[1].asList)
        }
        let early = roll(.list([]), "40", "78", 0.06)
        XCTAssertEqual(early.asList?.first, .bool(true))
        XCTAssertGreaterThan(try column(early, 0).count, 1)
        XCTAssertEqual(try column(early, 1).first?.asList?.first, .string("0"))
        let moving = roll(early, "78", "78", 0.15)
        let before = try XCTUnwrap(moving.asList?.last?.asList?.first?.asList?[2].asDouble)
        let reversed = roll(moving, "78", "32", 0.01)
        let after = try XCTUnwrap(reversed.asList?.last?.asList?.first?.asList?[2].asDouble)
        XCTAssertLessThan(after, before)
        XCTAssertEqual(before - after, 0.01 / 0.13, accuracy: 0.001)
        var settled = reversed
        for _ in 0..<140 { settled = roll(settled, "32", "32", 1.0 / 60) }
        XCTAssertEqual(settled.asList?.first, .bool(false))
        XCTAssertEqual(try column(settled, 0).first?.asList?.first, .string("3"))
        XCTAssertEqual(try column(settled, 1).first?.asList?.first, .string("2"))
        let instant = roll(moving, "78", "100", 0, reduced: true)
        XCTAssertEqual(instant.asList?.first, .bool(false))
        XCTAssertEqual(try column(instant, 0).first?.asList?.first, .string("1"))
        XCTAssertEqual(try column(instant, 2).first?.asList?.first, .string("0"))
    }

    func testTriggerRestorationPreservesScrollAndKeyboardNavigationStillReveals() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "dialog", attachOffscreenWindow: true)
        let view = app.view
        let trigger = try XCTUnwrap(view.element(id: "stage-dialog-trigger"))
        let scroll = try XCTUnwrap(view.element(id: "main-scroll"))
        app.scrollMain(toOffset: view.rect(of: trigger).midY - 460)
        XCTAssertTrue(view.automationTap(trigger))
        app.stepFrames(50)
        view.handle("key", [.string("escape")])
        XCTAssertEqual(view.runtime.value(of: "dialogOpen"), .bool(false))
        // Scroll before the deferred focus request runs on the main queue.
        app.scrollMain(toOffset: 1100)
        RunLoop.current.run(until: Date().addingTimeInterval(0.035))
        XCTAssertEqual(view.focused?.style.id, "stage-dialog-trigger")
        XCTAssertEqual(scroll.scrollOffset.y, 1100, accuracy: 0.01)
        XCTAssertLessThan(view.rect(of: trigger).maxY, view.rect(of: scroll).minY)
        view.focus(trigger)
        app.settle()
        XCTAssertGreaterThanOrEqual(view.rect(of: trigger).minY, view.rect(of: scroll).minY)
    }

    func testRenameRequestsFocusOnceAtVisibleOpacityAndDropsCancelledRequests() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "dialog", attachOffscreenWindow: true)
        let view = app.view
        let trigger = try XCTUnwrap(view.element(id: "stage-dialog-trigger"))
        app.scrollMain(toOffset: max(0, view.rect(of: trigger).midY - 460))
        let original = view.onEmit
        var requests = 0
        view.onEmit = { event, args in
            if event == "focusBoardName" { requests += 1 }
            original?(event, args)
        }
        func open() throws {
            XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "stage-dialog-trigger"))))
            view.updateNow()
        }
        try open()
        XCTAssertEqual(requests, 0)
        view.handle("key", [.string("escape")])
        app.stepFrames(12)
        XCTAssertEqual(requests, 0)
        try open()
        XCTAssertEqual(requests, 0)
        app.stepFrames(1, dt: 1.0 / 120.0)
        XCTAssertEqual(requests, 1)
        let input = try XCTUnwrap(view.textInputResponder(id: "stage-dialog-name") as? NSTextField)
        XCTAssertGreaterThan(input.alphaValue, 0.01)
        app.stepFrames(90, dt: 1.0 / 120.0)
        XCTAssertEqual(requests, 1)
    }

    func testRenameAutoselectsEntireNameAndReplacesItWithoutAnotherClick() throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            let app = try LiquidGlassRuntimeController(dark: dark, initialSlug: "dialog", attachOffscreenWindow: true)
            let view = app.view
            let trigger = try XCTUnwrap(view.element(id: "stage-dialog-trigger"))
            app.scrollMain(toOffset: max(0, view.rect(of: trigger).midY - 460))
            let replacement = "发布计划 🌊"
            for name in ["Spring launch", replacement] {
                XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "stage-dialog-trigger"))))
                app.stepFrames(40)
                // Let the posted focus request run. Calling focusField here
                // would mask an initial focus failure in a non-key window.
                RunLoop.current.run(until: Date().addingTimeInterval(0.04))
                let editor = try XCTUnwrap(view.window?.firstResponder as? NSTextView)
                XCTAssertEqual(view.focusedFieldId, "stage-dialog-name")
                XCTAssertEqual(editor.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]),
                               dark ? .darkAqua : .aqua)
                XCTAssertEqual(editor.string, name)
                XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: name.utf16.count))
                let save = name != replacement
                editor.insertText(save ? replacement : "Not saved", replacementRange: editor.selectedRange())
                let id = save ? "stage-dialog-save" : "stage-dialog-cancel"
                XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: id))))
                app.stepFrames(16)
                RunLoop.current.run(until: Date().addingTimeInterval(0.04))
                XCTAssertEqual(view.runtime.value(of: "dialogBoardName"), .string(replacement))
                XCTAssertNil(view.element(id: "stage-dialog-name"))
            }
        }
    }

    func testNativeSelectionFollowsThemeWhileTheEditorIsOpen() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "dialog", attachOffscreenWindow: true)
        let view = app.view
        let trigger = try XCTUnwrap(view.element(id: "stage-dialog-trigger"))
        app.scrollMain(toOffset: max(0, view.rect(of: trigger).midY - 460))
        XCTAssertTrue(view.automationTap(trigger))
        app.stepFrames(40)
        RunLoop.current.run(until: Date().addingTimeInterval(0.04))
        let editor = try XCTUnwrap(view.window?.firstResponder as? NSTextView)
        let selected = editor.selectedRange()
        XCTAssertGreaterThan(selected.length, 0)
        for dark in [true, false] {
            app.setDarkTheme(dark)
            XCTAssertTrue(view.window?.firstResponder === editor)
            XCTAssertEqual(editor.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]),
                           dark ? .darkAqua : .aqua)
            XCTAssertEqual(editor.selectedRange(), selected)
        }
    }

    func testRenameReturnAndEscapeReachTheCurrentEditorAndRestoreTheTrigger() throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            let app = try LiquidGlassRuntimeController(dark: dark, initialSlug: "dialog", attachOffscreenWindow: true)
            let view = app.view
            let window = try XCTUnwrap(view.window)
            let trigger = try XCTUnwrap(view.element(id: "stage-dialog-trigger"))
            app.scrollMain(toOffset: max(0, view.rect(of: trigger).midY - 460))
            func settle() {
                app.stepFrames(40)
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
            let saved = "Summer launch"
            for (name, text, code, key) in [("Spring launch", saved, 36, "\r"), (saved, "Draft", 53, "\u{1b}")] {
                XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "stage-dialog-trigger"))))
                settle()
                let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
                XCTAssertEqual(editor.string, name)
                XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: name.utf16.count))
                for letter in text {
                    editor.insertText(String(letter), replacementRange: editor.selectedRange())
                }
                XCTAssertEqual(editor.string, text)
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: key, charactersIgnoringModifiers: key,
                    isARepeat: false, keyCode: UInt16(code)))
                window.sendEvent(event)
                settle()
                XCTAssertEqual(view.runtime.value(of: "dialogOpen"), .bool(false))
                XCTAssertEqual(view.runtime.value(of: "dialogBoardName"), .string(saved))
                XCTAssertNil(view.element(id: "stage-dialog-name"))
                XCTAssertEqual(view.focused?.style.id, "stage-dialog-trigger")
            }
        }
    }

    func testRenameEditorFollowsPaneThroughEntranceAndExit() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "dialog", attachOffscreenWindow: true)
        let view = app.view
        let trigger = try XCTUnwrap(view.element(id: "stage-dialog-trigger"))
        app.scrollMain(toOffset: max(0, view.rect(of: trigger).midY - 460))
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "stage-dialog-trigger"))))
        view.updateNow()
        let field = try XCTUnwrap(view.textInputResponder(id: "stage-dialog-name") as? NSTextField)
        func checkPresentation() throws {
            let opacity = try XCTUnwrap(view.runtime.value(of: "dialogFade")?.asDouble)
            let scale = try XCTUnwrap(view.runtime.value(of: "dialogScaleValue")?.asDouble)
            XCTAssertEqual(field.alphaValue, opacity, accuracy: 0.001)
            let layer = try XCTUnwrap(field.layer)
            XCTAssertEqual(layer.transform.m11, scale, accuracy: 0.001)
            XCTAssertEqual(layer.transform.m22, scale, accuracy: 0.001)
        }
        XCTAssertEqual(field.alphaValue, 0, accuracy: 0.001)
        app.stepFrames(3)
        try checkPresentation()
        XCTAssertGreaterThan(field.alphaValue, 0)
        XCTAssertLessThan(field.alphaValue, 1)
        XCTAssertTrue(view.focusField(id: "stage-dialog-name"))
        XCTAssertEqual(field.stringValue, "Spring launch")
        app.stepFrames(40)
        try checkPresentation()
        XCTAssertEqual(field.alphaValue, 1)
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "stage-dialog-cancel"))))
        app.stepFrames(3)
        try checkPresentation()
        XCTAssertLessThan(field.alphaValue, 1)
        app.stepFrames(10)
        XCTAssertNil(view.element(id: "stage-dialog-name"))
    }

    func testDialogActionTransitionAndCancelledPress() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "dialog", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        for (trigger, action, cancel, paneHeight) in [
            ("stage-dialog-trigger", "stage-dialog-save", "stage-dialog-cancel", 225.0),
            ("draft-trigger", "draft-discard", "draft-cancel", 299.0),
            ("stage-alert-trigger", "stage-alert-confirm", "stage-alert-cancel", 277.0),
            ("album-trigger", "album-copy", "album-cancel", 181.0)
        ] {
            func rect(_ id: String) throws -> NSRect {
                view.rect(of: try XCTUnwrap(view.element(id: id)))
            }
            let offset = try XCTUnwrap(view.runtime.value(of: "mainScrollY")?.asDouble)
            let targetY = trigger == "album-trigger" ? 612.0 : 460.0
            // Move on immediately. A queued focus restoration from the previous
            // dialog must not scroll its trigger back into the viewport.
            app.scrollMain(toOffset: try offset + rect(trigger).midY - targetY)
            let target = try XCTUnwrap(view.element(id: trigger))
            XCTAssertEqual(view.rect(of: target).midY, targetY, accuracy: 1, trigger)
            XCTAssertTrue(view.automationTap(target), "\(trigger) \(view.automationTapProblem(target) ?? "")")
            app.stepFrames(50)
            let pane = try rect("dialog-pane")
            let rest = try rect(action)
            XCTAssertEqual(pane.height, paneHeight, accuracy: 0.01)
            XCTAssertEqual(pane.midY, 460, accuracy: 0.01)
            XCTAssertEqual(pane.maxY - (try rect(cancel)).maxY, 15, accuracy: 0.01)
            func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
                let p = NSPoint(x: rest.midX + 8, y: rest.midY - 2)
                return try XCTUnwrap(NSEvent.mouseEvent(with: type,location: view.convert(p,to:nil),modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,windowNumber: window.windowNumber,
                    context: nil,eventNumber: 1,clickCount: 1,pressure: 1))
            }
            view.mouseMoved(with: try mouse(.mouseMoved))
            view.mouseDown(with: try mouse(.leftMouseDown))
            app.stepFrames(3)
            let mid = try rect(action)
            XCTAssertGreaterThan(mid.width / rest.width, 0.97, action)
            XCTAssertLessThan(mid.width / rest.width, 1.0, action)
            app.stepFrames(15)
            let down = try rect(action)
            XCTAssertEqual(down.width / rest.width, 0.97, accuracy: 0.0001, action)
            XCTAssertEqual(down.height, 46.56, accuracy: 0.01, action)
            XCTAssertEqual(down.midX, rest.midX, accuracy: 0.01)
            XCTAssertEqual(down.midY, rest.midY, accuracy: 0.01)
            guard case let .record(light) = view.runtime.value(of: "dialogLight") else {
                return XCTFail("Expected a shared light on the dialog")
            }
            XCTAssertEqual(try XCTUnwrap(light["x"]?.asDouble), rest.midX+8-pane.midX, accuracy: 0.1)
            XCTAssertEqual(try XCTUnwrap(light["y"]?.asDouble), rest.midY-2-pane.midY, accuracy: 0.1)
            XCTAssertEqual(try XCTUnwrap(light["glow"]?.asDouble), 0.45, accuracy: 0.001)
            XCTAssertGreaterThan(try XCTUnwrap(light["shine"]?.asDouble), 0.98)
            window.resignKey()
            view.mouseUp(with: try mouse(.leftMouseUp))
            app.stepFrames(16)
            XCTAssertEqual(try rect(action), rest)
            XCTAssertEqual(view.runtime.value(of: "dialogOpen"), .bool(true))
            XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: cancel))))
            app.stepFrames(16)
            XCTAssertEqual(view.runtime.value(of: "dialogOpen"), .bool(false))
            XCTAssertEqual(view.runtime.value(of: "alertEmptied"), .bool(false))
            XCTAssertEqual(view.runtime.value(of: "draftOutcome")?.text, "")
            XCTAssertEqual(view.runtime.value(of: "albumLinkCopied"), .bool(false))
        }
    }

    func testDraftAnswersAndAlbumDialogScope() throws {
        _ = NSApplication.shared
        let controller = try LiquidGlassRuntimeController(initialSlug: "dialog", attachOffscreenWindow: true)
        let view = controller.view
        let window = try XCTUnwrap(view.window)
        func rect(_ id: String) throws -> CGRect {
            view.rect(of: try XCTUnwrap(view.element(id: id)))
        }
        func tap(_ id: String) throws {
            let button = try XCTUnwrap(view.element(id: id))
            XCTAssertTrue(view.automationTap(button), id)
            controller.stepFrames(42)
            RunLoop.current.run(until: Date().addingTimeInterval(0.035))
        }
        func tab(back: Bool = false) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: back ? .shift : [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48
            ))
            window.sendEvent(event)
        }
        controller.scrollMain(toOffset: max(0, try rect("draft-trigger").midY - 460))
        for (answer, outcome) in [("cancel", ""), ("discard", "Closed without saving"), ("save", "Saved and closed")] {
            try tap("draft-trigger")
            XCTAssertEqual(try rect("dialog-pane").size, CGSize(width: 320, height: 299))
            XCTAssertEqual(view.focused?.style.id, "draft-cancel")
            try tab()
            XCTAssertEqual(view.focused?.style.id, "draft-discard")
            try tab()
            XCTAssertEqual(view.focused?.style.id, "draft-save")
            try tab()
            XCTAssertEqual(view.focused?.style.id, "draft-cancel")
            try tap("draft-" + answer)
            XCTAssertEqual(view.runtime.value(of: "draftOutcome")?.text, outcome)
            XCTAssertEqual(view.focused?.style.id, "draft-trigger")
            if !outcome.isEmpty { try tap("draft-trigger") }
            XCTAssertEqual(view.runtime.value(of: "dialogOpen"), .bool(false))
        }
        controller.scrollMain(toOffset: 0)
        controller.scrollMain(toOffset: max(0, try rect("album-frame").midY - 460))
        try tap("album-trigger")
        let frame = try rect("album-frame")
        let pane = try rect("dialog-pane")
        XCTAssertTrue(frame.contains(pane))
        XCTAssertEqual(pane.size, CGSize(width: 448, height: 181))
        XCTAssertEqual(try rect("album-backdrop"), frame)
        XCTAssertNil(view.element(id: "dialog-backdrop"))
        XCTAssertEqual(view.focused?.style.id, "album-cancel")
        try tab(back: true)
        XCTAssertEqual(view.focused?.style.id, "album-copy")
        try tap("album-cancel")
        XCTAssertEqual(view.runtime.value(of: "albumLinkCopied"), .bool(false))
        try tap("album-trigger")
        try tap("album-copy")
        XCTAssertEqual(view.runtime.value(of: "albumLinkCopied"), .bool(true))
        XCTAssertEqual(view.focused?.style.id, "album-trigger")
    }

    func testToastRegionGesturesAndCornerControls() throws {
        _ = NSApplication.shared
        for (trigger, card, close, horizontal) in [
            ("stage-toast-notify", "stage-toast-pile-0", "toast-close-0", true),
            ("type-trigger-1", "type-card-0", "type-close-0", false),
            ("receive-message", "message-card-0", "message-close-0", false)
        ] {
            let app = try LiquidGlassRuntimeController(initialSlug: "toast", attachOffscreenWindow: true)
            let view = app.view
            let window = try XCTUnwrap(view.window)
            app.scrollMain(toOffset: max(0,view.rect(of: try XCTUnwrap(view.element(id: trigger))).midY-460))
            XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: trigger))))
            RunLoop.current.run(until: Date().addingTimeInterval(0.36))
            app.stepFrames(55)
            func rect() throws -> NSRect { view.rect(of: try XCTUnwrap(view.element(id: card),card)) }
            let r = try rect()
            func event(_ type: NSEvent.EventType, _ d: Double = 0, cross: Double = 0) throws -> NSEvent {
                let p = NSPoint(x: r.minX+10+(horizontal ? d : cross), y: r.midY+(horizontal ? cross : d))
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(p,to:nil),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            func check(_ d: Double) throws {
                let actual = try rect()
                XCTAssertEqual(actual.midX-r.midX, horizontal ? d : 0, accuracy: 0.4, card)
                XCTAssertEqual(actual.midY-r.midY, horizontal ? 0 : d, accuracy: 0.4, card)
            }
            view.mouseMoved(with: try event(.mouseMoved))
            app.stepFrames(2)
            XCTAssertNotNil(view.element(id: close),close)
            if trigger == "receive-message" {
                view.mouseDown(with: try event(.leftMouseDown))
                view.mouseDragged(with: try event(.leftMouseDragged, 2, cross: 24))
                view.mouseDragged(with: try event(.leftMouseDragged, 70, cross: 24))
                try check(0)
                view.mouseUp(with: try event(.leftMouseUp, 70, cross: 24))
                app.stepFrames(20)
                try check(0)
            }
            view.mouseDown(with: try event(.leftMouseDown))
            view.mouseDragged(with: try event(.leftMouseDragged, -6))
            try check(0)
            view.mouseDragged(with: try event(.leftMouseDragged, -64, cross: 4))
            try check(-4*log(17.0))
            XCTAssertEqual(view.runtime.value(of: "toastPressed"), .bool(true), card)
            view.mouseUp(with: try event(.leftMouseUp, -64, cross: 4))
            app.stepFrames(50)
            XCTAssertEqual(view.runtime.value(of: "toastPressed"), .bool(false), card)
            try check(0)
            view.mouseDown(with: try event(.leftMouseDown))
            view.mouseDragged(with: try event(.leftMouseDragged, 48))
            try check(48)
            window.resignKey()
            view.mouseUp(with: try event(.leftMouseUp, 48))
            app.stepFrames(50)
            try check(0)
            view.mouseDown(with: try event(.leftMouseDown))
            view.mouseDragged(with: try event(.leftMouseDragged, 48))
            view.mouseUp(with: try event(.leftMouseUp, 48))
            app.stepFrames(18)
            XCTAssertNil(view.element(id: card), card)
        }
    }

    func testToastStackReflowsBeforeArrivalAndDefersFadingTheOldCaption() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "toast", attachOffscreenWindow: true)
        let view = app.view
        func tap(_ id: String) throws {
            XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: id))), id)
        }
        func pose(_ row: Int, _ key: String) throws -> Double {
            let slots = try XCTUnwrap(view.runtime.value(of: "typeSeats")?.asList)
            guard slots.indices.contains(row), case .record(let seat) = slots[row] else {
                XCTFail("Missing toast \(row)")
                return -1
            }
            return try XCTUnwrap(seat[key]?.asDouble)
        }
        let control = try XCTUnwrap(view.element(id: "type-trigger-1"))
        app.scrollMain(toOffset: view.rect(of: control).midY - 460)
        try tap("type-trigger-1")
        app.stepFrames(54)
        XCTAssertEqual(try pose(0,"height"), 70.5)
        try tap("type-trigger-0")
        app.stepFrames(6)
        XCTAssertEqual(view.runtime.value(of: "typeKinds")?.asList, [.int(0), .int(1)])
        XCTAssertEqual(try pose(0,"height"), 49.25)
        XCTAssertEqual(try pose(0,"bottom"), 10)
        XCTAssertEqual(try pose(1,"ink"), 1)
        XCTAssertGreaterThan(try pose(1,"height"), 49.25)
        XCTAssertLessThan(try pose(1,"height"), 60)
        XCTAssertEqual(view.runtime.value(of: "typeFade")?.asDouble, 0)
        app.stepFrames(16)
        XCTAssertGreaterThan(try pose(1,"ink"), 0)
        XCTAssertLessThan(try pose(1,"ink"), 1)
        app.stepFrames(36)
        XCTAssertEqual(try pose(1,"ink"), 0)
        XCTAssertEqual(try pose(1,"zoom"), 0.95, accuracy: 0.001)
        XCTAssertEqual(try pose(1,"height"), 49.25)
        try tap("type-card-0")
        app.stepFrames(36)
        XCTAssertEqual(try pose(0,"bottom"), 80.5)
        XCTAssertEqual(try pose(1,"height"), 70.5)
        XCTAssertEqual(try pose(1,"ink"), 1)
    }

    func testPromiseRetryKeepsTheStackUntilFocusLeaves() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "toast", attachOffscreenWindow: true)
        let view = app.view
        let window = try XCTUnwrap(view.window)
        let action = try XCTUnwrap(view.element(id: "type-trigger-4"))
        app.scrollMain(toOffset: view.rect(of: action).midY - 460)
        func upload(_ id: String, expected: Int) throws {
            XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: id))), id)
            app.stepFrames(5)
            XCTAssertEqual(view.runtime.value(of: "typeKinds")?.asList?.first, .int(4))
            let limit = Date().addingTimeInterval(3.5)
            while view.runtime.value(of: "typeKinds")?.asList?.first != .int(expected), Date() < limit {
                RunLoop.current.run(until: Date().addingTimeInterval(0.025))
            }
            XCTAssertEqual(view.runtime.value(of: "typeKinds")?.asList?.first, .int(expected))
            app.stepFrames(34)
        }
        try upload("type-trigger-4", expected: 5)
        try upload("type-trigger-4", expected: 6)
        try upload("type-retry-0", expected: 5)
        XCTAssertEqual(view.runtime.value(of: "typeKinds")?.asList, [.int(5),.int(5)])
        XCTAssertEqual(view.runtime.value(of: "typeFocused"), .bool(true))
        XCTAssertNil(view.element(id: "type-retry-0"))
        let held = view.runtime.value(of: "typeLives")
        app.stepFrames(18)
        XCTAssertEqual(held, view.runtime.value(of: "typeLives"))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let click = try XCTUnwrap(NSEvent.mouseEvent(with: type,
                location: view.convert(NSPoint(x: 704, y: 282), to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            window.sendEvent(click)
        }
        app.stepFrames(6)
        XCTAssertEqual(view.runtime.value(of: "typeFocused"), .bool(false))
        XCTAssertNotEqual(held, view.runtime.value(of: "typeLives"))
    }

    func testToastDelayedArrivalIsScopedToTheCurrentPage() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "toast", attachOffscreenWindow: true)
        let view = app.view
        let trigger = try XCTUnwrap(view.element(id: "receive-message"))
        app.scrollMain(toOffset: max(0, view.rect(of: trigger).midY-460))
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "receive-message"))))
        app.openSlug("button")
        app.openSlug("toast")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        app.stepFrames(24)
        XCTAssertNil(view.element(id: "message-card-0"))
    }

    func testToastShadowLeavesDistantPagePixelsIntact() throws {
        _ = NSApplication.shared
        try LiquidGlassMetalShaders.registerIfNeeded()
        let background = try XCTUnwrap(CGContext(
            data: nil, width: 1440, height: 920, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let size = CGSize(width: 1440, height: 920)
        background.setFillColor(gray: 0.25, alpha: 1)
        background.fill(CGRect(origin: .zero, size: size))
        let page = try XCTUnwrap(background.makeImage())
        func render(count: Double, dy: Double = 0, power: Double = 0) throws -> NSBitmapImageRep {
            let uniforms: [[Double]] = [
                [1244, 869, 0, 0], [483, 45.64, count, 0], [1244, 869, 180, 35],
                [0, 10.25, 0, 0], [1, 1, 1, 1], [1, dy, 0, 0], [2, 70, 0, 0], [-130, 0, power, 0]
            ]
            let image = try XCTUnwrap(LoomShaders.renderImage(
                "lg_toast_gather", content: page, size: size, scale: 1,
                args: uniforms.map { .list($0.map(Value.double)) }
            ))
            return NSBitmapImageRep(cgImage: image)
        }
        let idle = try render(count: 0)
        let toast = try render(count: 1)
        for y in stride(from: 20, to: 920, by: 60) {
            let baseline = try XCTUnwrap(idle.colorAt(x: 140, y: y))
            let sidebar = try XCTUnwrap(toast.colorAt(x: 140, y: y))
            XCTAssertEqual(sidebar.redComponent, baseline.redComponent, accuracy: 0.01)
            XCTAssertEqual(sidebar.alphaComponent, 1, accuracy: 0.01)
        }
        let card = try XCTUnwrap(toast.colorAt(x: 1244, y: 869))
        let original = try XCTUnwrap(idle.colorAt(x: 1244, y: 869))
        XCTAssertGreaterThan(card.redComponent, original.redComponent + 0.1)
        let moved = try render(count: 1, dy: -100)
        let lit = try render(count: 1, dy: -100, power: 1)
        let vacated = try XCTUnwrap(moved.colorAt(x: 1244, y: 869))
        XCTAssertLessThan(vacated.redComponent, card.redComponent - 0.1)
        let near = try XCTUnwrap(moved.colorAt(x: 1114, y: 769))
        let bright = try XCTUnwrap(lit.colorAt(x: 1114, y: 769))
        XCTAssertGreaterThan(bright.redComponent, near.redComponent + 0.025)
        let far = try XCTUnwrap(moved.colorAt(x: 1374, y: 769))
        let unchanged = try XCTUnwrap(lit.colorAt(x: 1374, y: 769))
        XCTAssertEqual(far.redComponent, unchanged.redComponent, accuracy: 0.01)
    }

    func testMetalOpticalShadersProduceDistinctPixelsAcrossActiveStates() throws {
        _ = NSApplication.shared
        let ctrl = try LiquidGlassRuntimeController(
            frame: NSRect(x: 0, y: 0, width: 1440, height: 920),
            dark: false,
            attachOffscreenWindow: true
        )

        // 1. Select closed vs mid-stretch gooey liquid neck
        ctrl.openSlug("select")
        let selectClosed = try XCTUnwrap(ctrl.snapshotPNG(scale: 1.0))
        ctrl.setStageState("selectStretch", value: 0.42)
        let selectNeck = try XCTUnwrap(ctrl.snapshotPNG(scale: 1.0))
        XCTAssertNotEqual(selectClosed, selectNeck, "Gooey neck Metal shader must alter rendered stage pixels")

        // 2. Tabs at rest vs traveling magnifying clear lens
        ctrl.openSlug("tabs")
        let tabsRest = try XCTUnwrap(ctrl.snapshotPNG(scale: 1.0))
        ctrl.setStageState("tabsTravel", value: 1.5)
        let tabsTravel = try XCTUnwrap(ctrl.snapshotPNG(scale: 1.0))
        XCTAssertNotEqual(tabsRest, tabsTravel, "Traveling GlassLens shader must alter rendered stage pixels")

        // 3. Sweep idle vs mid-wave Oklab Distortion Wave
        ctrl.openSlug("sweep")
        let sweepIdle = try XCTUnwrap(ctrl.snapshotPNG(scale: 1.0))
        ctrl.setStageState("sweepFreeze", value: 0.46)
        let sweepCrest = try XCTUnwrap(ctrl.snapshotPNG(scale: 1.0))
        XCTAssertNotEqual(sweepIdle, sweepCrest, "Oklab Distortion Wave shader must alter rendered stage pixels")
    }

    func testSidebarHasExactlyOneLiveEntryForEachComponentMenuItem() throws {
        _ = NSApplication.shared
        let app = try LiquidGlassRuntimeController(initialSlug: "introduction", attachOffscreenWindow: true)
        let sidebar = try XCTUnwrap(app.view.element(id: "sidebar-scroll"))
        var labels = [String]()
        sidebar.forEachDescendant {
            if $0.kind == .text { labels.append($0.style.text) }
        }
        let components = LiquidGlassRuntimeController.allComponentSlugs
        XCTAssertEqual(Set(components.map(\.slug)).count, 22)
        for item in components {
            let link = try XCTUnwrap(app.view.element(id: "side-" + item.slug))
            XCTAssertNotNil(link.style.onTap, item.slug)
            XCTAssertEqual(labels.filter { $0 == item.title }.count, 1, item.slug)
        }
        XCTAssertFalse(labels.contains("Soon"))
    }

    func testAllComponentsRenderNonTrivialMetalSnapshotsInLightAndDark() throws {
        _ = NSApplication.shared
        let ctrl = try LiquidGlassRuntimeController(
            frame: NSRect(x: 0, y: 0, width: 1440, height: 920),
            dark: false,
            attachOffscreenWindow: true
        )
        XCTAssertEqual(LiquidGlassRuntimeController.allComponentSlugs.count, 22)

        let introLight = try XCTUnwrap(ctrl.snapshotPNG(scale: 1.0))
        XCTAssertGreaterThan(introLight.count, 15_000)

        for item in LiquidGlassRuntimeController.allComponentSlugs {
            ctrl.setDarkTheme(false)
            ctrl.openSlug(item.slug)
            let lightPNG = try XCTUnwrap(ctrl.snapshotPNG(scale: 1.0), "Light snapshot failed for \(item.slug)")
            XCTAssertGreaterThan(lightPNG.count, 12_000, "Unexpectedly empty light PNG for \(item.slug)")

            ctrl.setDarkTheme(true)
            ctrl.openSlug(item.slug)
            let darkPNG = try XCTUnwrap(ctrl.snapshotPNG(scale: 1.0), "Dark snapshot failed for \(item.slug)")
            XCTAssertGreaterThan(darkPNG.count, 12_000, "Unexpectedly empty dark PNG for \(item.slug)")
            XCTAssertNotEqual(lightPNG, darkPNG, "Light and Dark renders should differ for \(item.slug)")
        }
    }
}
