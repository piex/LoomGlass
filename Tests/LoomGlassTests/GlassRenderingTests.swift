import AppKit
import XCTest
import LoomCore
@_spi(LoomTools) import LoomUI
@testable import LoomGlass

extension GlassLibraryTests {
    // The state can be right even when an oversized optical canvas has a
    // second centring offset. Check pixels of the *rendered* animation as well
    // as the label, hit box and the geometry supplied to the Metal transition.
    @MainActor
    func testLiveButtonPixelsStayWithLabelDuringSweep() throws {
        _ = NSApplication.shared
        try XCTSkipUnless(LoomShaders.isAvailable, "Requires Metal")
        let screen = try mount("""
        import "glass:ui"
        state phase = "pending"
        state trigger = 0
        state shift = 0
        GlassSweep(id: "turn",trigger: trigger,anchor: "deploy") {
            GlassActionButton(id: "deploy",label: "Deploy",phase: phase,
                pending: "Deploying update",success: "Deployed")
                .offset(x: 18,y: shift)
        }
        """,width: 448,height: 262,reduced: false)
        let view = screen.view
        let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        let plugin = try XCTUnwrap(view.plugin(GlassInteraction.self))
        let wave = try XCTUnwrap(plugin.controls["turn"])
        for _ in 0..<20 { plugin.advance(view, dt: 1/60) }
        try screen.set(["phase":"success","trigger":1])
        let origin = wave.source
        let action = try XCTUnwrap(plugin.controls["deploy"])
        // Inspect both sets of Metal uniforms, not a cached controller frame.
        // A one-frame lag can be almost invisible on a plain backdrop.
        func checkMask(_ i: Int) throws -> Bool {
            let canvas = try XCTUnwrap(action.part("droplet"))
            let overlay = try XCTUnwrap(wave.part("wave"))
            guard case let .record(pill) = canvas.style.shader,
                  case let .record(water) = overlay.style.shader,
                  let args = pill["args"]?.asList, let body = args[0].asList,
                  let tip = args[4].asList, let sweep = water["args"]?.asList,
                  let size = sweep[1].asList, let host = sweep[7].asList?[1].asList else {
                XCTFail("Missing lens or wave uniforms in frame \(i)")
                return false
            }
            let dx = view.rect(of: canvas).minX - view.rect(of: overlay).minX
            let dy = view.rect(of: canvas).minY - view.rect(of: overlay).minY
            let x = try XCTUnwrap(body[0].asDouble), y = try XCTUnwrap(body[1].asDouble)
            let rx = try XCTUnwrap(body[2].asDouble), ry = try XCTUnwrap(body[3].asDouble)
            let r = try XCTUnwrap(tip[2].asDouble)
            let right = r > 0 ? max(x + rx, try XCTUnwrap(tip[0].asDouble) + r) : x + rx
            let left = x - rx
            XCTAssertEqual(try XCTUnwrap(host[0].asDouble), dx + (left + right) / 2, accuracy: 0.0001, "frame \(i)")
            XCTAssertEqual(try XCTUnwrap(host[1].asDouble), dy + y, accuracy: 0.0001, "frame \(i)")
            XCTAssertEqual(try XCTUnwrap(size[1].asDouble), (right - left) / 2, accuracy: 0.0001, "frame \(i)")
            XCTAssertEqual(try XCTUnwrap(size[2].asDouble), ry, accuracy: 0.0001, "frame \(i)")
            return r > 0
        }
        var waveFrames = 0
        for i in 0..<(Int(ceil(wave.waveDuration * 60)) + 2) {
            if i == 13 || i == 39 {
                try screen.set("shift", i == 13 ? 36 : -16)
                // A business update can be committed between two display ticks.
                // It must not briefly leave the shadow at its previous position.
                _ = try checkMask(i)
            }
            plugin.advance(view, dt: 1/60)
            if wave.needsFrame {
                waveFrames += 1
                _ = try checkMask(i)
            }
            guard [1,5,9,13,14,17,20,25,31,38,39,40,46,57,72,88,114,160,210,251].contains(i) else { continue }
            view.updateNow()
            CATransaction.flush()
            let rect = view.rect(of: try XCTUnwrap(view.element(id: "deploy")))
            let label = view.rect(of: try XCTUnwrap(view.element(id: "glass-action-word-deploy")))
            XCTAssertEqual(label.midY, rect.midY, accuracy: 1.5, "label frame \(i)")
            if wave.needsFrame {
                XCTAssertEqual(wave.source, origin)
                XCTAssertEqual(wave.anchor[1].asDouble ?? 0, rect.midY, accuracy: 0.6, "host frame \(i)")
            }
            let data = try XCTUnwrap(view.snapshotPNG(scale: 2))
            if let dir = ProcessInfo.processInfo.environment["LOOMGLASS_ARTIFACTS"] {
                try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("deploy-\(i).png"))
            }
            let image = try XCTUnwrap(NSBitmapImageRep(data: data))
            // Sample every row, clear of the white word, mark and optical rim.
            // A displaced or torn pill contains grey background on these lines.
            for sign: CGFloat in [-1,1] {
                let x = Int((rect.midX + sign*(rect.width/2 - 17))*2)
                var badRows = 0
                for y in Int(2*rect.midY)-28...Int(2*rect.midY)+28 {
                    let color = try XCTUnwrap(image.colorAt(x: x,y: y)?.usingColorSpace(.sRGB))
                    if color.blueComponent - color.redComponent < 0.25 { badRows += 1 }
                }
                XCTAssertLessThanOrEqual(badRows, 2, "frame \(i), side \(sign)")
            }
        }
        XCTAssertEqual(waveFrames, Int(ceil(wave.waveDuration * 60)) - 1)
        XCTAssertFalse(wave.needsFrame)
        // Reverse the action while a new wave is running. The detached
        // circular end of the pill must be included in the protected area.
        try screen.set(["phase":"idle","trigger":2])
        var separate = 0
        for i in 0..<60 {
            plugin.advance(view, dt: 1/60)
            if try checkMask(i) { separate += 1 }
        }
        XCTAssertGreaterThan(separate, 15)
    }

    @MainActor
    func testRetirementAndReusedIDs() throws {
        let screen = try mount("""
        import "glass:ui"
        state visible = true
        state busy = "pending"
        state toast = true
        state name = "spinner"
        VStack {
            if visible {
                GlassActionButton(id: name,label: "Start",phase: busy)
                GlassToast(id: "temp",presented: $toast,message: "OK",duration: 0.05)
            }
            GlassButton(id: "save",label: "Save")
        }.fillWidth().fillHeight()
        """, reduced: false)
        let plugin = try XCTUnwrap(screen.view.plugin(GlassInteraction.self))
        XCTAssertTrue(try XCTUnwrap(plugin.controls["spinner"]).needsFrame)
        try screen.set("visible", false)
        XCTAssertEqual(Set(plugin.controls.keys), ["save"])
        RunLoop.current.run(until: Date().addingTimeInterval(0.08))
        XCTAssertEqual(screen.value("toast"), true)
        try screen.set(["visible":true,"busy":"idle"])
        XCTAssertFalse(try XCTUnwrap(plugin.controls["spinner"]).needsFrame)
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        XCTAssertEqual(screen.value("toast"), false)
        XCTAssertThrowsError(try screen.set("name","save"))
        try screen.set("name","another")
        XCTAssertEqual(Set(plugin.controls.keys), ["save","another","temp"])
        XCTAssertThrowsError(try screen.set("__glassFrames", .null))
    }
}

@MainActor
extension GlassLibraryTests {
    func testPopupReversesAtCurrentFrameAndTracksBounds() throws {
        let page = try mount("""
        import "glass:ui"
        state method = 0
        ZStack {
            GlassSelect(id: "delivery",items: ["Standard","Direct","Express"],selection: $method,
                width: 184).offset(x: 66,y: 114)
        }.fillWidth().fillHeight().background(.stage)
        """,width: 352,height: 360,reduced: false)
        let view = page.view
        let plugin = try XCTUnwrap(view.plugin(GlassInteraction.self))
        let c = try XCTUnwrap(plugin.controls["delivery"])
        try tap("delivery", on: page)
        XCTAssertTrue(c.placeAbove)
        for i in 0..<15 {
            plugin.advance(view, dt: 1/60)
            if [4,9,14].contains(i) { try snapshot(page, "stretch-\(i)") }
        }
        let before = c.popupTime
        XCTAssertEqual(before, 0.25, accuracy: 0.0001)
        XCTAssertEqual(c.position.x, LiquidGlassPhysics.popupSample(at: before)[0], accuracy: 0.0001)
        XCTAssertTrue(view.automationKey("escape"))
        XCTAssertFalse(c.open)
        XCTAssertEqual(c.popupTime, before)
        for _ in 0..<3 { plugin.advance(view, dt: 1/60) }
        let reversed = before - (3.0 / 60) * (26.0 / 11)
        XCTAssertEqual(c.popupTime, reversed, accuracy: 0.0001)
        XCTAssertEqual(c.position.x, LiquidGlassPhysics.popupSample(at: reversed)[0], accuracy: 0.0001)
        try tap("delivery", on: page)
        XCTAssertEqual(c.popupTime, reversed, accuracy: 0.0001)
        for _ in 0..<90 { plugin.advance(view, dt: 1/60) }
        let panel = view.rect(of: try XCTUnwrap(view.element(id: "delivery.panel")))
        let button = view.rect(of: try XCTUnwrap(view.element(id: "delivery")))
        XCTAssertEqual(panel.maxY, button.minY - 12, accuracy: 0.1)
        XCTAssertTrue(view.bounds.contains(panel))
        XCTAssertEqual(c.position.x, 1)
        try snapshot(page, "stretch-settled")
        page.reduceMotion = true
        try tap("delivery.item.2", on: page)
        XCTAssertEqual(page.value("method"), 2)
        XCTAssertNil(view.element(id: "delivery.panel"))
        XCTAssertEqual(c.popupTime, 0)
        XCTAssertFalse(c.needsFrame)
    }

    func testDisclosureSeparatesHeightChevronAndContent() throws {
        let page = try mount("""
        import "glass:ui"
        state open = false
        GlassAccordion(id: "faq",title: "Delivery",expanded: $open,width: 300,height: 82) {
            Text("Next business day").id("answer")
        }
        """,width: 400,height: 280,reduced: false)
        let plugin = try XCTUnwrap(page.view.plugin(GlassInteraction.self))
        let c = try XCTUnwrap(plugin.controls["faq"])
        try tap("faq.header", on: page)
        for _ in 0..<13 { plugin.advance(page.view, dt: 1/60) }
        guard case .record(let f) = c.frame(reduced: false) else { return XCTFail("Missing accordion state") }
        XCTAssertGreaterThan(f.number("position"), 1, "the spring height should overshoot")
        XCTAssertEqual(f.number("chevron"), 1)
        XCTAssertLessThan(f.number("answer"), 1, "the content fade takes longer than the chevron")
        let initial = c.position
        try tap("faq.header", on: page)
        XCTAssertEqual(c.position, initial)
        for _ in 0..<120 { plugin.advance(page.view, dt: 1/60) }
        XCTAssertNil(page.view.element(id: "answer"))
        XCTAssertFalse(c.needsFrame)
    }
}

@MainActor
extension GlassLibraryTests {
    func testMorphingMenusCoverUnderlyingActionsAndReverseInPlace() throws {
        let page = try mount("""
        import "glass:ui"
        state shown = false
        state chosen = -1
        state misses = 0
        ZStack {
            GlassButton(id: "behind",label: "Other action",width: 240)
                .offset(x: 64,y: 40).onTap { misses += 1 }
            GlassDropdownMenu(id: "edit",label: "Edit",items: ["Copy","Share","Archive"],
                width: 140,panelWidth: 240,destructive: 2).offset(x: 114)
                .onChange { chosen = newValue }
            GlassPopover(id: "info",label: "Info",width: 96,panelWidth: 226,panelHeight: 132,
                presented: $shown) {
                GlassButton(id: "dismiss",label: "Dismiss").onTap { shown = false }
            }.offset(x: -125)
        }.fillWidth().fillHeight().background(.stage)
        """, width: 400,height: 296,reduced: false)
        let view = page.view
        let plugin = try XCTUnwrap(view.plugin(GlassInteraction.self))
        func tick(_ frames: Int) {
            for _ in 0..<frames { plugin.advance(view, dt: 1/60) }
        }
        func hit(_ id: String) throws {
            let target = try XCTUnwrap(view.element(id: id))
            let rect = view.rect(of: target)
            XCTAssertTrue(view.bounds.contains(rect))
            XCTAssertTrue(view.interactiveElement(at: .init(x: rect.midX,y: rect.midY)) === target, id)
        }
        let c = try XCTUnwrap(plugin.controls["edit"])
        try tap("edit", on: page)
        tick(3)
        XCTAssertEqual(c.morph[0], 0)
        XCTAssertGreaterThan(c.morph[8], 0)
        tick(11)
        XCTAssertGreaterThan(c.morph[0], c.morph[4])
        try snapshot(page, "dropdown-morph")
        let shape = c.morph
        XCTAssertTrue(view.automationKey("escape"))
        XCTAssertEqual(shape, c.morph)
        tick(5)
        let closing = c.morph
        XCTAssertLessThan(closing[0], shape[0])
        XCTAssertGreaterThan(closing[0], 0)
        try tap("edit", on: page)
        XCTAssertEqual(closing, c.morph)
        tick(140)
        try snapshot(page, "dropdown-expanded")
        try hit("edit.item.2")
        let panel = view.rect(of: try XCTUnwrap(view.element(id: "edit.panel")))
        XCTAssertEqual(panel.maxX, view.bounds.maxX - 8, accuracy: 1)
        try tap("edit.item.2", on: page)
        XCTAssertEqual(page.value("chosen"), 2)
        XCTAssertEqual(page.value("misses"), 0)
        tick(90)
        XCTAssertFalse(c.needsFrame)
        XCTAssertNil(view.element(id: "edit.panel"))
        try page.set("shown", true)
        tick(140)
        try snapshot(page, "popover-expanded")
        try hit("dismiss")
        try tap("dismiss", on: page)
        tick(90)
        XCTAssertEqual(page.value("shown"), false)
        XCTAssertNil(view.element(id: "info.panel"))
    }
}

@MainActor
extension GlassLibraryTests {
    func testNativeInkFollowsOnlyItsOwnWaveAndPreservesEditing() throws {
        let page = try mount("""
        import "glass:ui"
        state name = "林夏"
        state address = "徐汇区"
        state outside = "上海"
        state turn = 0
        VStack {
            GlassSweep(id: "wave",trigger: turn) {
                VStack(spacing: 20) {
                    GlassInput(id: "name",text: $name)
                    GlassInput(id: "address",text: $address,disabled: true)
                }
            }.frame(width: 400,height: 260)
            GlassSearch(id: "city",text: $outside)
        }.fillWidth().fillHeight()
        """, width: 460,height: 400,reduced: false)
        let view = page.view
        let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil }
        let plugin = try XCTUnwrap(view.plugin(GlassInteraction.self))
        let field = try XCTUnwrap(view.textInputResponder(id: "name.glassField") as? NSTextField)
        func advance() {
            plugin.advance(view, dt: 1/60)
            view.updateNow()
        }
        XCTAssertNil(view.element(id: "name.glassInk"))
        try page.set("turn", 1)
        advance()
        XCTAssertNotNil(view.element(id: "name.glassInk"))
        XCTAssertNotNil(view.element(id: "address.glassInk"))
        XCTAssertNil(view.element(id: "city.glassInk"))
        XCTAssertEqual(field.textColor?.alphaComponent, 0)
        XCTAssertTrue(view.focusField(id: "name.glassField"))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.setSelectedRange(NSRange(location: 1, length: 1))
        advance()
        XCTAssertNil(view.element(id: "name.glassInk"))
        XCTAssertEqual(field.textColor?.alphaComponent, 1)
        XCTAssertTrue(field.currentEditor() === editor)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 1, length: 1))
        editor.insertText("晨", replacementRange: editor.selectedRange())
        advance()
        XCTAssertEqual(page.value("name"), "林晨")
        XCTAssertNotNil(view.element(id: "address.glassInk"))
        XCTAssertTrue(window.makeFirstResponder(view))
        advance()
        XCTAssertEqual(view.element(id: "name.glassInk")?.style.text, "林晨")
        page.reduceMotion = true
        XCTAssertNil(view.element(id: "name.glassInk"))
        XCTAssertNil(view.element(id: "address.glassInk"))
        XCTAssertEqual(field.textColor?.alphaComponent, 1)
    }
}
