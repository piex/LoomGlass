import AppKit
import XCTest
import LoomCore
@_spi(LoomTools) import LoomUI
@testable import LoomGlass

extension GlassModuleTests {
    // Extracted from the published 1.1.0 archive. This fixture must not be
    // regenerated from the version under test.
    func testPublicComponentDefaultsAndArgumentOrderAreStable() throws {
        let source = try String(contentsOf: GlassLibrary.resourceDirectory().appendingPathComponent("Modules/glass_ui.loom"),
                                encoding: .utf8)
        let pattern = try NSRegularExpression(pattern: #"(?ms)^component (Glass\w+\(.*?\))\s*\{"#)
        let current = try pattern.matches(in: source, range: NSRange(source.startIndex..., in: source)).map { result in
            let range = try XCTUnwrap(Range(result.range(at: 1), in: source))
            return source[range].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let published = ##"""
        GlassButton(id,label,size = "lg",color = "",ink = "",symbol = "",iconPosition = "end", width = 0,disabled = false)
        GlassActionButton(id,label,phase,pending = "Working",success = "Done",color = "#0a6cff", ink = "#ffffff",symbol = "arrow.right",disabled = false)
        GlassSwitch(id,isOn,label = "",description = "",color = "#3291ff",disabled = false)
        GlassCheckbox(id,checked,label = "",circle = false,color = "#3291ff",disabled = false)
        GlassSlider(id,value,label = "",width = 260,minimum = 0,maximum = 100,step = 1, color = "#3291ff",disabled = false)
        GlassCard(id,width,height,radius = 24,color = "",tint = 0.2,interactive = false)
        GlassBadge(id,label,color = "#0a6cff",ink = "#ffffff",width = 0,tint = 0.85, moving = false,background = "")
        GlassTabs(id,items,selection,width = 320,disabled = false,symbols = [])
        GlassButtonGroup(id,items,selection = -1,width = 256,disabled = false,symbols = [])
        GlassSearch(id,text,placeholder = "Search",width = 320,disabled = false,clearable = true)
        GlassInput(id,text,placeholder = "",width = 280,symbol = "",disabled = false,clearable = false)
        GlassSlideToConfirm(id,confirmed,label = "Slide to confirm",success = "Confirmed", width = 320,color = "#0a6cff",disabled = false)
        GlassAccordion(id,title,expanded,width = 340,height = 96,disabled = false)
        GlassSelect(id,items,selection,width = 220,placeholder = "Choose",disabled = false, symbols = [],placement = "auto")
        GlassMenu(id,items,label = "",symbol = "ellipsis",width = 48,panelWidth = 204, symbols = [],destructive = -1,disabled = false,placement = "auto")
        GlassDropdownMenu(id,label,items,width = 156,panelWidth = 216,symbol = "",symbols = [], destructive = -1,disabled = false,placement = "auto")
        GlassPopover(id,label,width = 136,panelWidth = 264,panelHeight = 152, symbol = "",disabled = false,placement = "auto",presented = nil)
        GlassDialog(id,presented,title,message = "",confirm = "OK",cancel = "Cancel", destructive = false,width = 340,messageLines = 2,dismissOnBackdrop = true)
        GlassToast(id,presented,message,duration = 3,width = 304,symbol = "",action = "")
        GlassSweep(id,trigger,anchor = "",direction = "center", colors = ["#0b3fb8","#0a6cff","#5aa9ff","#d6e9ff"])
        GlassDateReel(id,date,width = 282,minYear = 1900,maxYear = 2100,showsTime = false,disabled = false)
        GlassCarousel(id,items,selection,width = 380,height = 220,vertical = false,disabled = false)
        """##.components(separatedBy: .newlines)
        XCTAssertEqual(current.sorted(), published.sorted())
    }
}

@MainActor
extension GlassLibraryTests {
    func testBusyGridUsesOneRetainedLayerWithoutLoomEvaluations() throws {
        let page = try mount("""
        import "glass:ui"
        state busy = 17
        state title = "Submit"
        VStack(spacing: 12) {
            for r in range(9) key r {
                HStack(spacing: 12) {
                    for j in range(4) key j {
                        let k = r*4+j
                        GlassActionButton(id: "b"+str(k),label: title,phase: busy == k ? "pending" : "idle")
                    }
                }
            }
        }.fillWidth().fillHeight().background(.stage)
        """,width: 880,height: 640,reduced: false)
        let view = page.view
        let w = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView = view
        defer { w.contentView = nil }
        let plugin = try XCTUnwrap(view.plugin(GlassInteraction.self))
        for _ in 0..<5 { plugin.advance(view, dt: 1 / 120) }
        let busy = try XCTUnwrap(plugin.controls["b17"])
        let spinner = try XCTUnwrap(busy.part("spinner"))
        let layer = try XCTUnwrap(spinner.renderObject as? CALayer)
        let transform = layer.transform
        let idle = try XCTUnwrap(plugin.controls["b16"])
        let elapsed = idle.elapsed
        let stats = view.runtime.stats
        let mounts = view.runtime.value(of: "__glassMounts")
        for _ in 0..<120 { plugin.advance(view, dt: 1 / 120) }
        XCTAssertTrue(spinner.renderObject === layer)
        XCTAssertFalse(CATransform3DEqualToTransform(transform, layer.transform))
        XCTAssertEqual(spinner.style.rotation, busy.elapsed * 450, accuracy: 0.001)
        XCTAssertEqual(view.runtime.stats.evaluations, stats.evaluations)
        XCTAssertEqual(view.runtime.stats.flushes, stats.flushes)
        XCTAssertEqual(mounts, view.runtime.value(of: "__glassMounts"))
        XCTAssertEqual(idle.elapsed, elapsed)
        XCTAssertEqual(plugin.controls.values.filter(\.needsFrame).count, 1)
        try page.set(["busy": 7, "title": "Send order"])
        for _ in 0..<200 { plugin.advance(view, dt: 1 / 60) }
        XCTAssertNil(busy.part("spinner"))
        XCTAssertEqual(busy.element?.style.accessibilityLabel, "Send order")
        XCTAssertNotNil(plugin.controls["b7"]?.part("spinner"))
        page.reduceMotion = true
        XCTAssertFalse(plugin.controls.values.contains(where: \.needsFrame))
        XCTAssertEqual(plugin.controls["b7"]?.part("spinner")?.style.rotation, 0)
        page.reduceMotion = false
        plugin.advance(view, dt: 1 / 60)
        XCTAssertTrue(try XCTUnwrap(plugin.controls["b7"]).needsFrame)
    }

    func testContinuousDragStaysNativeAndCommitsOnceWithOrWithoutMotion() throws {
        for reduced in [false, true] {
            let page = try mount("""
            import g from "glass:ui"
            state done = false
            state calls = 0
            ZStack {
                g.GlassSlideToConfirm(id: "go",confirmed: $done,width: 320)
                    .onChange { if done && newValue { calls += 1 } }
            }.fillWidth().fillHeight().background(.stage)
            """,width: 440,height: 240,reduced: reduced)
            let view = page.view
            let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            defer { window.contentView = nil }
            view.updateNow()
            let plugin = try XCTUnwrap(view.plugin(GlassInteraction.self))
            let c = try XCTUnwrap(plugin.controls["go"])
            let rect = view.rect(of: try XCTUnwrap(c.element))
            func sample(_ type: NSEvent.EventType, _ dx: Double) throws -> NSEvent {
                let p = NSPoint(x: rect.minX + 32 + dx, y: rect.midY)
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            }
            view.mouseDown(with: try sample(.leftMouseDown, 0))
            let stats = view.runtime.stats
            let mounts = view.runtime.value(of: "__glassMounts")
            let rail = try XCTUnwrap(c.part("rail"))
            let before = rail.style.shader
            for i in 1...90 {
                view.mouseDragged(with: try sample(.leftMouseDragged, Double(i) * 2.8))
                if !reduced { plugin.advance(view, dt: 1 / 120) }
            }
            XCTAssertNotEqual(rail.style.shader, before)
            XCTAssertGreaterThan(c.position.x, 0.8)
            XCTAssertTrue(c.dragging)
            XCTAssertFalse(c.needsFrame && reduced)
            XCTAssertEqual(view.runtime.stats.evaluations, stats.evaluations)
            XCTAssertEqual(mounts, view.runtime.value(of: "__glassMounts"))
            XCTAssertEqual(page.value("done"), false)
            XCTAssertEqual(page.value("calls"), 0)
            XCTAssertGreaterThan(plugin.nativeSamples, 85)
            view.mouseUp(with: try sample(.leftMouseUp, 252))
            view.updateNow()
            for _ in 0..<160 { plugin.advance(view, dt: 1 / 60) }
            XCTAssertEqual(page.value("done"), true)
            XCTAssertEqual(page.value("calls"), 1)
            XCTAssertFalse(c.held || c.dragging || c.needsFrame)
            XCTAssertEqual(c.element?.style.accessibilityValue, "100")
        }
    }

    func testApplicationGestureOverridesAndNestedSlotHavePriority() throws {
        let page = try mount("""
        import "glass:ui"
        state began = 0
        state endedCount = 0
        state dxValue = 0
        GlassCard(id: "container",width: 330,height: 180) {
            GlassButton(id: "client",label: "Hold",width: 148)
                .onPress { if pressed { began += 1 } }
                .onDrag { dxValue = dx; if ended { endedCount += 1 } }
        }
        """, reduced: false)
        let plugin = try XCTUnwrap(page.view.plugin(GlassInteraction.self))
        try drag("client", on: page, from: CGPoint(x: 30, y: 24), by: CGPoint(x: 68, y: 0))
        XCTAssertEqual(page.value("began"), 1)
        XCTAssertEqual(page.value("endedCount"), 1)
        XCTAssertEqual(page.value("dxValue")?.asDouble, 68)
        XCTAssertFalse(plugin.controls.values.contains { $0.held || $0.dragging })
        XCTAssertTrue(plugin.controls["container"]?.all("face").isEmpty == true)
        XCTAssertEqual(plugin.controls["client"]?.all("face").count, 1)
    }
}

@MainActor
extension GlassLibraryTests {
    func testWheelRoutingPreservesFractionalScrollAndNestedBindings() throws {
        let page = try mount("""
        import "glass:ui"
        state day = [2024,2,29]
        state index = 0
        state changes = 0
        VStack(spacing: 12) {
            GlassDateReel(id: "calendar",date: $day).onChange { changes += 1 }
            GlassCarousel(id: "photos",items: ["One","Two","Three","Four"],
                          selection: $index,width: 300,height: 144).onChange { changes += 1 }
        }.fillWidth().fillHeight().background(.stage)
        """,width: 400,height: 540,reduced: false)
        let view = page.view
        let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        view.updateNow()
        let plugin = try XCTUnwrap(view.plugin(GlassInteraction.self))
        func scroll(_ id: String, _ dx: Int32, _ dy: Int32, units: CGScrollEventUnit = .pixel) throws {
            let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 2,
                                          wheel1: dy, wheel2: dx, wheel3: 0))
            let event = try XCTUnwrap(NSEvent(cgEvent: cg))
            let r = view.rect(of: try XCTUnwrap(view.element(id: id)))
            view.scrollWheel(with: event, at: NSPoint(x: r.midX, y: r.midY))
            view.updateNow()
        }
        try scroll("calendar.month", 0, -18)
        XCTAssertEqual(page.value("changes"), 0)
        try scroll("calendar.month", 0, -18)
        XCTAssertEqual(page.value("day"), [2024,3,29])
        XCTAssertEqual(page.value("changes"), 1)
        try scroll("calendar.month", 0, 1, units: .line)
        XCTAssertEqual(page.value("day"), [2024,2,29])
        try scroll("calendar.year", 0, -1, units: .line)
        XCTAssertEqual(page.value("day"), [2025,2,28])
        try scroll("photos.track", -135, -5)
        XCTAssertEqual(page.value("index"), 1)
        XCTAssertEqual(page.value("changes"), 4)
        XCTAssertGreaterThanOrEqual(plugin.nativeSamples, 5)
        for _ in 0..<160 { plugin.advance(view, dt: 1 / 60) }
        XCTAssertEqual(plugin.controls["photos"]?.carousel?.position, 1)
        XCTAssertEqual(page.value("changes"), 4)
        XCTAssertFalse(plugin.controls.values.contains(where: \.needsFrame))
    }

    func testMenuHoverRepaintsOnlyTheTwoRowsAndEnterUsesThatSelection() throws {
        let page = try mount("""
        import "glass:ui"
        state pick = -1
        ZStack {
            GlassMenu(id: "actions",items: ["Copy","Export","Delete"],destructive: 2)
                .onChange { pick = newValue }
        }.fillWidth().fillHeight().background(.stage)
        """,width: 460,height: 480,reduced: false)
        let view = page.view
        let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        try tap("actions", on: page)
        let plugin = try XCTUnwrap(view.plugin(GlassInteraction.self))
        let c = try XCTUnwrap(plugin.controls["actions"])
        for _ in 0..<140 { plugin.advance(view, dt: 1 / 60) }
        let items = try (0..<3).map { try XCTUnwrap(view.element(id: "actions.item.\($0)")) }
        let colors = items.map { $0.style.background }
        let before = view.runtime.stats.evaluations
        let mounts = view.runtime.value(of: "__glassMounts")
        for i in [1, 0, 1, 2] {
            let box = view.rect(of: items[i])
            let p = view.convert(NSPoint(x: box.midX, y: box.midY), to: nil)
            let mouse = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 0, pressure: 0))
            view.mouseMoved(with: mouse)
            plugin.advance(view, dt: 1 / 60)
            XCTAssertEqual(c.selection, i)
            XCTAssertTrue(view.element(id: "actions.item.\(i)") === items[i])
        }
        XCTAssertEqual(view.runtime.stats.evaluations, before)
        XCTAssertEqual(view.runtime.value(of: "__glassMounts"), mounts)
        XCTAssertNotEqual(items[0].style.background, colors[0])
        XCTAssertEqual(items[1].style.background, colors[1])
        XCTAssertNotEqual(items[2].style.background, colors[2])
        XCTAssertEqual(page.value("pick"), -1)
        XCTAssertTrue(view.automationKey("return"))
        XCTAssertEqual(page.value("pick"), 2)
        XCTAssertFalse(c.open)
    }
}

@MainActor
extension GlassLibraryTests {
    func testRebuiltBranchRestoresLivePoseWithoutReplayingIt() throws {
        let page = try mount("""
        import "glass:ui"
        state alternate = false
        state onValue = false
        state amount = 10
        state phase = "idle"
        ZStack {
            if alternate {
                HStack {
                    GlassSwitch(id:"flag",isOn:$onValue,label:"New")
                    GlassSlider(id:"amount",value:$amount)
                    GlassActionButton(id:"send",label:"Send",phase:phase,success:"Sent")
                }
            } else {
                VStack {
                    GlassSwitch(id:"flag",isOn:$onValue,label:"Old")
                    GlassSlider(id:"amount",value:$amount)
                    GlassActionButton(id:"send",label:"Send",phase:phase,success:"Sent")
                }
            }
        }.fillWidth().fillHeight()
        """, reduced: false)
        let driver = try XCTUnwrap(page.view.plugin(GlassInteraction.self))
        try page.set(["onValue": true, "amount": 82, "phase": "success"])
        for _ in 0..<180 { driver.advance(page.view, dt: 1/60) }
        let flag = try XCTUnwrap(driver.controls["flag"])
        let slider = try XCTUnwrap(driver.controls["amount"])
        let send = try XCTUnwrap(driver.controls["send"])
        let knob = try XCTUnwrap(flag.part("lens"))
        let shader = knob.style.shader
        let fill = try XCTUnwrap(slider.part("trackFill")?.style.width)
        let w = try XCTUnwrap(send.element?.style.width)
        let mark = try XCTUnwrap(send.part("markB")?.style.width)
        XCTAssertEqual(fill, 0.82 * 260, accuracy: 0.001)
        XCTAssertEqual(mark, 13.97, accuracy: 0.001)
        try page.set("alternate", true)
        XCTAssertFalse(flag.part("lens") === knob)
        XCTAssertEqual(flag.part("lens")?.style.shader, shader)
        XCTAssertEqual(try XCTUnwrap(slider.part("trackFill")?.style.width), fill, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(send.element?.style.width), w, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(send.part("markB")?.style.width), mark, accuracy: 0.001)
        XCTAssertFalse(driver.controls.values.contains(where: \.needsFrame))
    }
}
