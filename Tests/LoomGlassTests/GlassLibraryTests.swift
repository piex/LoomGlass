import AppKit
import XCTest
import LoomCore
@_spi(LoomTools) import LoomUI
@testable import LoomGlass

final class GlassLibraryTests: XCTestCase {
    func testStandaloneLibrary() throws {
        let doc = try GlassDocument(source: """
        import "glass:layer"
        state rows = 3
        Text(str(glassLayoutCenter(42,4)))
        """)
        XCTAssertEqual(doc.warnings.count, 0)
        XCTAssertNil(doc.document.slot(named: "activeSlug"))
        XCTAssertFalse(GlassLibrary.makeLibraries().modules.keys.contains("glass:preview"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: GlassLibrary.resourceDirectory()
            .appendingPathComponent("Screens/docs.loom").path))
    }
}

extension GlassLibraryTests {
    private static let form = """
    import "glass:ui"
    state sync = false
    state alerts = true
    state notify = false
    state level = 44
    state phase = "idle"
    state saves = 0
    state changes = 0
    VStack(spacing: 18) {
        GlassSwitch(id: "sync",isOn: $sync,label: "Sync")
            .onChange { changes += 1; emit("updated",newValue) }
        GlassSwitch(id: "alerts",isOn: $alerts,label: "Alerts")
        GlassCheckbox(id: "notify",checked: $notify,label: "Send a copy")
        GlassSlider(id: "level",value: $level,label: "Limit",width: 256)
        GlassButton(id: "save",label: "Save",color: "#0a6cff").onTap { saves += 1 }
        GlassActionButton(id: "submit",label: "Submit",phase: phase).onTap { phase = "pending" }
    }.fillWidth().fillHeight().background(.stage)
    """

    @MainActor
    func testIndependentControlsAndWindows() throws {
        _ = NSApplication.shared
        let doc = try GlassDocument(source: Self.form)
        XCTAssertEqual(doc.warnings.map(\.message), [])
        var events = [String]()
        let first = try GlassScreen(document: doc, appearance: .light, reduceMotion: false,
                                    onEvent: { name, args in events.append(name + ":" + args.last!.text) })
        let other = try GlassScreen(document: doc, appearance: .dark, reduceMotion: true)
        XCTAssertEqual(first.view.plugin(GlassInteraction.self)?.controls.count, 6)
        func tap(_ id: String) throws {
            XCTAssertTrue(first.view.automationTap(try XCTUnwrap(first.view.element(id: id))), id)
            first.view.updateNow()
        }
        try tap("sync")
        XCTAssertEqual(first.value("sync"), true)
        XCTAssertEqual(first.value("changes"), 1)
        XCTAssertEqual(events, ["updated:true"])
        XCTAssertEqual(other.value("sync"), false)
        XCTAssertEqual(first.value("alerts"), true)
        try tap("notify")
        XCTAssertEqual(first.value("notify"), true)
        XCTAssertEqual(other.value("notify"), false)
        try tap("save")
        XCTAssertEqual(first.value("saves"), 1)
        try tap("submit")
        XCTAssertEqual(first.value("phase"), "pending")
        try first.set("phase", "success")
        let plugin = try XCTUnwrap(first.view.plugin(GlassInteraction.self))
        for _ in 0..<180 { plugin.advance(first.view, dt: 1 / 60) }
        XCTAssertEqual(plugin.controls["sync"]?.position.x, 1)
        XCTAssertEqual(plugin.controls["submit"]?.merge.x, 1)
        XCTAssertFalse(plugin.controls.values.contains(where: \.needsFrame))
        XCTAssertEqual(other.value("phase"), "idle")
        XCTAssertThrowsError(try first.set(["missing": false, "saves": 4]))
        XCTAssertEqual(first.value("saves"), 1)
    }
}

@MainActor
extension GlassLibraryTests {
    func mount(_ source: String, width: Int = 780, height: Int = 640,
               reduced: Bool = true, trust: GlassTrust = .app) throws -> GlassScreen {
        _ = NSApplication.shared
        let doc = try GlassDocument(source: source, trust: trust)
        XCTAssertEqual(doc.warnings.map(\.message), [])
        return try GlassScreen(document: doc, frame: NSRect(x: 0, y: 0, width: width, height: height),
                               appearance: .light, reduceMotion: reduced)
    }

    func tap(_ id: String, on page: GlassScreen, file: StaticString = #filePath, line: UInt = #line) throws {
        let e = try XCTUnwrap(page.view.element(id: id), id, file: file, line: line)
        XCTAssertTrue(page.view.automationTap(e), id, file: file, line: line)
        page.view.updateNow()
    }

    func drag(_ id: String, on page: GlassScreen, from: CGPoint, by delta: CGPoint,
              beforeRelease: (() throws -> Void)? = nil) throws {
        let e = try XCTUnwrap(page.view.element(id: id), id)
        let view = page.view
        let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        view.updateNow()
        let start = view.rect(of: e).origin
        func event(_ type: NSEvent.EventType, _ fraction: CGFloat) throws -> NSEvent {
            let point = CGPoint(x: start.x + from.x + fraction * delta.x, y: start.y + from.y + fraction * delta.y)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        }
        view.mouseDown(with: try event(.leftMouseDown, 0))
        view.mouseDragged(with: try event(.leftMouseDragged, 1))
        try beforeRelease?()
        view.mouseUp(with: try event(.leftMouseUp, 1))
        view.updateNow()
    }

    func snapshot(_ page: GlassScreen, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["LOOMGLASS_ARTIFACTS"] else { return }
        let window = NSWindow(contentRect: page.view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = page.view
        page.view.updateNow()
        CATransaction.flush()
        let png = try XCTUnwrap(page.view.snapshotPNG(scale: 1, drawsNativeControls: true))
        let prefix = page.trust == .app ? "" : page.trust.name + "-"
        try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(prefix + name + ".png"))
        window.contentView = nil
    }

    func testEditorsTabsAndCustomContent() throws {
        try GlassTrust.allCases.forEach(checkEditorsTabsAndCustomContent)
    }

    private func checkEditorsTabsAndCustomContent(_ trust: GlassTrust) throws {
        let page = try mount("""
        import "glass:ui"
        state name = ""
        state q = ""
        state index = 0
        state group = 1
        state sent = false
        state open = false
        state change = ""
        VStack(spacing: 16) {
            GlassInput(id: "name",text: $name,placeholder: "Name",symbol: "person")
                .onChange { change = newValue }
            GlassSearch(id: "find",text: $q,placeholder: "Search")
            GlassTabs(id: "tabs",items: ["All","Queued","Sent"],selection: $index)
            GlassButtonGroup(id: "format",items: ["One","Two"],selection: $group)
            GlassSlideToConfirm(id: "slide",confirmed: $sent)
            GlassCard(id: "ticket",width: 288,height: 68) {
                HStack(spacing: 16) {
                    Text("Order").id("custom")
                    GlassBadge(id: "order",label: "Paid")
                }
            }
            GlassAccordion(id: "more",title: "Details",expanded: $open) {
                Text("Order details").id("details")
            }
        }.fillWidth().fillHeight().background(.stage)
        """, width: 428, trust: trust)
        XCTAssertNotNil(page.view.element(id: "custom"))
        XCTAssertNil(page.view.element(id: "details"))
        try snapshot(page, "components")
        for (id, value) in [("find","Ada"),("name","李雷")] {
            let field = try XCTUnwrap(page.view.element(id: id + ".glassField"))
            XCTAssertTrue(page.view.automationType(value, into: field))
            page.view.updateNow()
        }
        XCTAssertEqual(page.value("q"), "Ada")
        XCTAssertEqual(page.value("name"), "李雷")
        XCTAssertEqual(page.value("change"), "李雷")
        try tap("find.clear", on: page)
        XCTAssertEqual(page.value("q"), "")
        try tap("tabs.item.2", on: page)
        XCTAssertEqual(page.value("index"), 2)
        try tap("format.item.0", on: page)
        XCTAssertEqual(page.value("group"), 0)
        try tap("more.header", on: page)
        XCTAssertEqual(page.value("open"), true)
        XCTAssertNotNil(page.view.element(id: "details"))
        try tap("slide", on: page)
        XCTAssertEqual(page.value("sent"), false)
        try drag("slide", on: page, from: CGPoint(x: 32,y: 32), by: CGPoint(x: 100, y: 0))
        XCTAssertEqual(page.value("sent"), false)
        try drag("slide", on: page, from: CGPoint(x: 32,y: 32), by: CGPoint(x: 252, y: 0))
        XCTAssertEqual(page.value("sent"), true)
        try snapshot(page, "components-on")
    }
}

@MainActor
extension GlassLibraryTests {
    func testAnchoredPopups() throws {
        try GlassTrust.allCases.forEach(checkAnchoredPopups)
    }

    private func checkAnchoredPopups(_ trust: GlassTrust) throws {
        let page = try mount("""
        import "glass:ui"
        state service = 1
        state chosen = -1
        state info = false
        state names = ["Standard","Direct","Express"]
        HStack(spacing: 20) {
            GlassSelect(id: "method",items: names,selection: $service)
            GlassDropdownMenu(id: "edit",label: "Edit",items: ["Copy","Paste"])
                .onChange { chosen = newValue }
            GlassMenu(id: "more",items: ["Details","Remove"],destructive: 1)
                .onChange { chosen = newValue+10 }
            GlassPopover(id: "help",label: "Help",presented: $info) {
                GlassButton(id: "close",label: "Close").onTap { info = false }
            }
        }.fillWidth().fillHeight().background(.stage)
        """, width: 700, height: 420, trust: trust)
        let view = page.view
        try tap("method", on: page)
        try snapshot(page, "popup")
        let choice = try XCTUnwrap(view.element(id: "method.item.2"))
        let box = view.rect(of: choice)
        XCTAssertEqual(view.interactiveElement(at: CGPoint(x: box.midX, y: box.midY))?.style.id, "method.item.2")
        try tap("method.item.2", on: page)
        XCTAssertEqual(page.value("service"), 2)
        XCTAssertNil(view.element(id: "method.panel"))
        try tap("edit", on: page)
        try tap("edit.item.1", on: page)
        XCTAssertEqual(page.value("chosen"), 1)
        try tap("more", on: page)
        XCTAssertTrue(view.automationKey("down"))
        XCTAssertTrue(view.automationKey("return"))
        XCTAssertEqual(page.value("chosen"), 11)
        try tap("help", on: page)
        XCTAssertEqual(page.value("info"), true)
        try tap("close", on: page)
        XCTAssertEqual(page.value("info"), false)
        view.updateNow()
        XCTAssertNil(view.element(id: "help.panel"))
        try page.set("info", true)
        XCTAssertNotNil(view.element(id: "help.panel"))
        try tap("method", on: page)
        XCTAssertEqual(page.value("info"), false)
        XCTAssertTrue(view.automationKey("escape"))
        view.updateNow()
        XCTAssertNil(view.element(id: "method.panel"))
    }

    func testCardDispatchAndNestedInput() throws {
        try GlassTrust.allCases.forEach(checkCardDispatchAndNestedInput)
    }

    private func checkCardDispatchAndNestedInput(_ trust: GlassTrust) throws {
        let page = try mount("""
        import "glass:ui"
        state taps = 0
        state accepted = false
        VStack(spacing: 12) {
            GlassCard(id: "pass",width: 300,height: 80,interactive: true) {
                Text("Ticket")
            }.onTap { taps += 1 }
            GlassCard(id: "default",width: 300,height: 80,interactive: true) { Text("Default") }
            GlassCard(id: "form",width: 300,height: 80) {
                GlassCheckbox(id: "agreement",checked: $accepted,label: "Continue")
            }
        }.fillWidth().fillHeight()
        """, trust: trust)
        var events: [String] = []
        page.onEvent = { events.append($0 + ":" + ($1.first?.text ?? "")) }
        try tap("pass.face", on: page)
        XCTAssertEqual(page.value("taps"), 1)
        XCTAssertEqual(events, [])
        try drag("pass.face", on: page, from: .init(x: 80, y: 40), by: .init(x: 40, y: 0))
        XCTAssertEqual(page.value("taps"), 2)
        try drag("pass.face", on: page, from: .init(x: 80, y: 40), by: .init(x: 260, y: 0))
        XCTAssertEqual(page.value("taps"), 2)
        try tap("default.face", on: page)
        XCTAssertEqual(events, ["glassPressed:default"])
        let check = try XCTUnwrap(page.view.element(id: "agreement"))
        let rect = page.view.rect(of: check)
        XCTAssertTrue(page.view.interactiveElement(at: .init(x: rect.midX, y: rect.midY)) === check)
        try tap("agreement", on: page)
        XCTAssertEqual(page.value("accepted"), true)
        XCTAssertEqual(events.last, "glassChanged:agreement")
    }

    func testControlledRowsWithoutWritableSlots() throws {
        try GlassTrust.allCases.forEach(checkControlledRowsWithoutWritableSlots)
    }

    private func checkControlledRowsWithoutWritableSlots(_ trust: GlassTrust) throws {
        let page = try mount("""
        import g from "glass:ui"
        state rows = [false,true,false]
        state counts = [0,0,0]
        state query = ["",""]
        VStack(spacing: 12) {
            for item,i in slice(rows,0,3) key i {
                g.GlassSwitch(id: "t"+str(i),isOn: item,label: str(i))
                    .onChange { rows[i] = newValue; counts[i] += 1 }
            }
            for name,i in slice(query,0,2) key i {
                g.GlassInput(id: "q"+str(i),text: name).onChange { query[i] = newValue }
            }
        }.fillWidth().fillHeight()
        """, trust: trust)
        try tap("t2", on: page)
        try tap("t0", on: page)
        try tap("t2", on: page)
        XCTAssertEqual(page.value("rows"), [true,true,false])
        XCTAssertEqual(page.value("counts"), [1,0,2])
        let field = try XCTUnwrap(page.view.element(id: "q1.glassField"))
        XCTAssertTrue(page.view.automationType("Second", into: field))
        page.view.updateNow()
        XCTAssertEqual(page.value("query"), ["","Second"])
    }
}

@MainActor
extension GlassLibraryTests {
    func testModalToastAndSweep() throws {
        try GlassTrust.allCases.forEach(checkModalToastAndSweep)
    }

    private func checkModalToastAndSweep(_ trust: GlassTrust) throws {
        let page = try mount("""
        import "glass:ui"
        state prompt = false
        state notice = false
        state submitted = 0
        state aborted = 0
        state phase = "idle"
        state undo = 0
        on glassConfirmed(id) { submitted += 1; notice = true; phase = "success" }
        on glassCancelled(id) { aborted += 1 }
        on glassToastAction(id) { undo += 1 }
        ZStack {
            GlassSweep(id: "wave",trigger: submitted,anchor: "send") {
                GlassActionButton(id: "send",label: "Deploy",phase: phase,success: "Deployed")
                    .onTap { prompt = true }
            }
            GlassToast(id: "done",presented: $notice,message: "Order sent",symbol: "checkmark",
                duration: 0,action: "Undo").offset(y: 138)
            GlassDialog(id: "confirm",presented: $prompt,title: "Deploy update?",
                message: "The application will be restarted.",confirm: "Deploy")
        }.fillWidth().fillHeight().background(.stage)
        """,width: 480,height: 420, trust: trust)
        let view = page.view
        try tap("send", on: page)
        try snapshot(page, "dialog")
        XCTAssertEqual(page.value("prompt"), true)
        XCTAssertTrue(view.automationKey("escape"))
        XCTAssertEqual(page.value("aborted"), 1)
        XCTAssertEqual(page.value("prompt"), false)
        try tap("send", on: page)
        try tap("confirm.confirm", on: page)
        XCTAssertEqual(page.value("submitted"), 1)
        XCTAssertEqual(page.value("prompt"), false)
        XCTAssertEqual(page.value("notice"), true)
        try snapshot(page, "toast")
        try tap("done.action", on: page)
        XCTAssertEqual(page.value("undo"), 1)
        XCTAssertEqual(page.value("notice"), false)
        try page.set("notice", true)
        try drag("done", on: page, from: CGPoint(x: 42,y: 22),by: CGPoint(x: 120,y: 1))
        XCTAssertEqual(page.value("notice"), false)
        page.reduceMotion = false
        try page.set("submitted", 2)
        if trust < .app {
            XCTAssertNotNil(view.element(id: "send"))
            XCTAssertNil(view.plugin(GlassInteraction.self))
            return
        }
        let plugin = try XCTUnwrap(view.plugin(GlassInteraction.self))
        let wave = try XCTUnwrap(plugin.controls["wave"])
        let start = wave.source
        XCTAssertTrue(wave.needsFrame)
        for _ in 0..<8 { plugin.advance(view, dt: 1 / 60) }
        try snapshot(page, "wave")
        view.setFrameSize(NSSize(width: 548, height: 488))
        view.updateNow()
        plugin.advance(view, dt: 1 / 60)
        XCTAssertEqual(start, wave.source)
        let box = view.rect(of: try XCTUnwrap(view.element(id: "send")))
        XCTAssertEqual(wave.anchor[0].asDouble ?? 0, box.midX, accuracy: 1)
        XCTAssertEqual(wave.anchor[1].asDouble ?? 0, box.midY, accuracy: 1)
        XCTAssertNotEqual(start[1], wave.anchor[1])
        page.reduceMotion = true
        XCTAssertFalse(wave.needsFrame)
        try page.set("submitted", 3)
        XCTAssertFalse(wave.needsFrame)
    }
}

@MainActor
extension GlassLibraryTests {
    func testCalendarAndCarousel() throws {
        try GlassTrust.allCases.forEach(checkCalendarAndCarousel)
    }

    private func checkCalendarAndCarousel(_ trust: GlassTrust) throws {
        let page = try mount("""
        import "glass:ui"
        state date = [2024,1,31,23,59]
        state page = 0
        state other = 0
        state photos = ["A","B","C","D"]
        state changes = 0
        VStack(spacing: 10) {
            GlassDateReel(id: "when",date: $date,width: 328,showsTime: true)
            HStack(spacing: 16) {
                GlassCarousel(id: "basket",items: photos,selection: $page,width: 290,height: 220) {
                    slot slide(item,i) {
                        ZStack {
                            Rect().fill(i == 0 ? "#4467d2" : "#258267").fillWidth().fillHeight()
                            Text(item).font(.tileTitle).color("#ffffff").id("page-"+str(i))
                        }.fillWidth().fillHeight()
                    }
                }.onChange { changes += 1 }
                GlassCarousel(id: "vertical",items: photos,selection: $other,width: 200,height: 220,vertical: true)
            }
        }.fillWidth().fillHeight().background(.stage)
        """, width: 560, height: 610, trust: trust)
        let view = page.view
        try snapshot(page,"reel")
        func key(_ id: String,_ name: String) throws {
            view.focus(try XCTUnwrap(view.element(id: id)),showingRing: true)
            XCTAssertTrue(view.automationKey(name))
            view.updateNow()
        }
        try key("when.month","down")
        XCTAssertEqual(page.value("date"), [2024,2,29,23,59])
        try key("when.year","down")
        XCTAssertEqual(page.value("date"), [2025,2,28,23,59])
        try key("when.hour","down")
        try key("when.minute","down")
        XCTAssertEqual(page.value("date"), [2025,2,28,0,0])
        try drag("when.day",on: page,from: .init(x: 16,y: 121),by: .init(x: 0,y: -42))
        XCTAssertEqual(page.value("date"), [2025,2,1,0,0])
        XCTAssertNotNil(view.element(id: "page-0"))
        try tap("basket.dot.2",on: page)
        XCTAssertEqual(page.value("page"), 2)
        XCTAssertEqual(page.value("other"), 0)
        XCTAssertNotNil(view.element(id: "page-2"))
        try key("basket.track","left")
        XCTAssertEqual(page.value("page"), 1)
        try drag("vertical.track",on: page,from: .init(x: 80,y: 200),by: .init(x: 0,y: -155))
        XCTAssertGreaterThan(page.value("other")?.asInt ?? 0, 0)
        XCTAssertEqual(page.value("changes"), 2)
        try page.set(["page":0,"other":0,"photos":[]])
        XCTAssertNil(view.element(id: "basket.dot.0"))
        XCTAssertNil(view.element(id: "vertical.slide.0"))
    }
}

@MainActor
extension GlassLibraryTests {
    private func ordersExample(reduced: Bool, trust: GlassTrust = .app) throws -> GlassScreen {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/Orders/Sources/Orders/Orders.loom")
        return try mount(String(contentsOf: file, encoding: .utf8), width: 968, height: 688, reduced: reduced, trust: trust)
    }

    func testUndoDuringSweepAndWhilePlaybackIsSuspended() throws {
        let page = try ordersExample(reduced: false)
        let view = page.view
        let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil }
        let plugin = try XCTUnwrap(view.plugin(GlassInteraction.self))
        let button = try XCTUnwrap(plugin.controls["ship"])
        let toast = try XCTUnwrap(plugin.controls["sent"])
        let wave = try XCTUnwrap(plugin.controls["pulse"])
        func advance(_ frames: Int) {
            for _ in 0..<frames { plugin.advance(view, dt: 1 / 60) }
        }
        func action(_ label: String) -> NSAccessibilityElement? {
            (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
                .first { $0.accessibilityLabel() == label }
        }
        try tap("row1", on: page)
        try tap("check", on: page)
        for attempt in 1...2 {
            try tap("ship", on: page)
            advance(24)
            XCTAssertTrue(page.send("complete", ["LG-1047",.int(attempt),true]))
            advance(66)
            XCTAssertTrue(wave.needsFrame)
            XCTAssertTrue(toast.presented)
            let paused = attempt == 2
            if paused { view.setPlaybackActive(false) }
            let undo = try XCTUnwrap(action("撤销"))
            XCTAssertTrue(undo.accessibilityPerformPress())
            view.updateNow()
            if view.hasPendingUpdate { view.updateNow() }
            XCTAssertEqual(page.value("shipped"), [false,false,true,false])
            XCTAssertEqual(page.value("notice"), false)
            XCTAssertNotNil(action("确认发货"))
            XCTAssertNil(action("撤销"), "Dismissed actions must leave the accessibility tree immediately")
            if !paused {
                XCTAssertGreaterThan(toast.position.x, 0.5)
                let body = try XCTUnwrap(view.element(id: "sent.body"))
                var lines: [String] = []
                body.forEachDescendant { if $0.kind == .text { lines.append($0.style.text) } }
                XCTAssertTrue(lines.contains("LG-1047 已模拟发货"), "The receipt changed during dismissal: \(lines)")
                advance(60)
            }
            XCTAssertEqual(toast.position.x, 0, accuracy: 0.001)
            XCTAssertNil(view.element(id: "sent.action"))
            XCTAssertEqual(button.slot, 0, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(button.elapsed, 0.25, "The new label must be visible even without a display tick")
            if paused { view.setPlaybackActive(true) }
            advance(260)
            XCTAssertFalse(wave.needsFrame)
            XCTAssertFalse(button.needsFrame)
        }
    }

    func testIndependentOrdersExample() throws {
        try GlassTrust.allCases.forEach(checkIndependentOrdersExample)
    }

    private func checkIndependentOrdersExample(_ trust: GlassTrust) throws {
        let page = try ordersExample(reduced: true, trust: trust)
        var requests: [[Value]] = []
        page.onEvent = { if $0 == "dispatch" { requests.append($1) } }
        let view = page.view
        try snapshot(page, "orders-light")
        page.appearance = .dark
        try snapshot(page, "orders-dark")
        page.appearance = .light
        try tap("row1", on: page)
        XCTAssertEqual(page.value("selected"), 1)
        try tap("delivery", on: page)
        try snapshot(page, "orders-list")
        try tap("delivery.item.2", on: page)
        try tap("notify", on: page)
        try tap("check", on: page)
        try tap("simulate", on: page)
        try tap("ship", on: page)
        XCTAssertEqual(page.value("pending"), true)
        let ship = try XCTUnwrap(view.element(id: "ship"))
        _ = view.automationTap(ship)
        view.updateNow()
        try tap("row3", on: page)
        XCTAssertEqual(page.value("selected"), 1)
        XCTAssertEqual(requests, [["LG-1047", "陈安", "同城配送", true, true, 1]])
        XCTAssertTrue(page.send("complete", ["LG-1048",1,true]))
        XCTAssertEqual(page.value("pending"), true)
        XCTAssertTrue(page.send("complete", ["LG-1047",1,false]))
        XCTAssertEqual(page.value("failed"), true)
        try snapshot(page, "orders-retry")
        try tap("ship", on: page)
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.last, ["LG-1047", "陈安", "同城配送", true, false, 2])
        XCTAssertTrue(page.send("complete", ["LG-1047",1,true]))
        XCTAssertEqual(page.value("pending"), true)
        XCTAssertEqual(page.value("shipped"), [false,false,true,false])
        XCTAssertTrue(page.send("complete", ["LG-1047",2,true]))
        XCTAssertEqual(page.value("shipped"), [false,true,true,false])
        XCTAssertEqual(page.value("notice"), true)
        try snapshot(page, "orders-done")
        try tap("sent.action", on: page)
        XCTAssertEqual(page.value("shipped"), [false,false,true,false])
        try tap("status.item.2", on: page)
        XCTAssertEqual(page.value("selected"), 2)
        try tap("status.item.1", on: page)
        XCTAssertEqual(page.value("selected"), 0)
        let search = try XCTUnwrap(view.element(id: "search.glassField"))
        XCTAssertTrue(view.automationType("Missing", into: search))
        view.updateNow()
        XCTAssertEqual(page.value("selected"), -1)
        try snapshot(page, "orders-empty")
        try tap("clear", on: page)
        XCTAssertEqual(page.value("selected"), 0)
        try page.set("query", "林夏")
        XCTAssertTrue(page.send("refreshQueue"))
        // Use the AppKit field editor. Merely invoking an onChange action
        // would bypass the delegate path for a value supplied by a row.
        let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil }
        XCTAssertTrue(view.focusField(id: "name.glassField"))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.insertText("许晨", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        view.updateNow()
        XCTAssertEqual(page.value("names")?.asList?.first, "许晨")
        _ = window.makeFirstResponder(view)
        XCTAssertNotNil(view.element(id: "row0"))
        XCTAssertEqual(page.value("editedRow"), 0)
        try page.set("query", "许晨")
        XCTAssertTrue(page.send("refreshQueue"))
        XCTAssertEqual(page.value("editedRow"), -1)
        XCTAssertEqual(page.value("selected"), 0)
        try tap("restore", on: page)
        try tap("reset.confirm", on: page)
        XCTAssertEqual(page.value("delivery"), [0,1,0,0])
        XCTAssertEqual(page.value("checked"), [false,false,true,false])
    }
}

@MainActor
extension GlassLibraryTests {
    func testFormGesturesKeyboardAndDisabledControls() throws {
        try GlassTrust.allCases.forEach(checkFormGesturesKeyboardAndDisabledControls)
    }

    func testSliderSupportsContinuousValuesAndUnevenSteps() throws {
        for trust in GlassTrust.allCases {
            let page = try mount("""
            import "glass:ui"
            state value = 3
            state step = 0
            GlassSlider(id: "range",value: $value,width: 200,minimum: 2,maximum: 12,step: step)
            """, trust: trust)
            try drag("range", on: page, from: .init(x: 20, y: 16), by: .init(x: 65, y: 0))
            XCTAssertEqual(page.value("value"), .double(6.25), trust.name)
            try page.set("step", 3)
            try drag("range", on: page, from: .init(x: 85, y: 16), by: .init(x: 29, y: 0))
            XCTAssertEqual(page.value("value"), .double(8), trust.name)
            try drag("range", on: page, from: .init(x: 114, y: 16), by: .init(x: 100, y: 0))
            XCTAssertEqual(page.value("value"), .double(12), trust.name)
        }
    }

    private func checkFormGesturesKeyboardAndDisabledControls(_ trust: GlassTrust) throws {
        let page = try mount("""
        import "glass:ui"
        state amount = 20
        state notify = false
        state tab = 0
        state group = 0
        state locked = false
        state mask = 0
        VStack(spacing: 20) {
            GlassSlider(id: "amount",value: $amount,minimum: 10,maximum: 60,step: 5,
                width: 250,disabled: locked)
            GlassSwitch(id: "flag",isOn: $notify,label: "通知",disabled: locked)
                .onChange { mask += 1 }
            GlassTabs(id: "tab",items: ["Day","Week","Year"],width: 308,selection: $tab,disabled: locked)
            GlassButtonGroup(id: "style",items: ["A","B","C","D","E"],width: 300,
                selection: $group,disabled: locked)
        }.fillWidth().fillHeight().background(.stage)
        """,width: 400,height: 420, trust: trust)
        let view = page.view
        let plugin = view.plugin(GlassInteraction.self)
        XCTAssertEqual(plugin != nil, trust == .app)
        func key(_ id: String, _ name: String) throws {
            view.focus(try XCTUnwrap(view.element(id: id)), showingRing: true)
            XCTAssertTrue(view.automationKey(name), id)
        }
        // End between two steps (37 before snapping), with a nonzero minimum.
        try drag("amount", on: page, from: .init(x: 50, y: 16), by: .init(x: 85, y: 0))
        XCTAssertEqual(page.value("amount"), .double(35), trust.name)
        if let plugin { XCTAssertGreaterThanOrEqual(plugin.nativeSamples, 4) }
        try key("amount", "right")
        XCTAssertEqual(page.value("amount"), .double(40))
        try drag("flag", on: page, from: .init(x: 12, y: 14), by: .init(x: 28, y: 0))
        XCTAssertEqual(page.value("notify"), true)
        XCTAssertEqual(page.value("mask"), 1)
        try drag("tab.item.0", on: page, from: .init(x: 50, y: 20), by: .init(x: 200, y: 0))
        XCTAssertEqual(page.value("tab"), 2)
        try key("tab.item.2", "left")
        XCTAssertEqual(page.value("tab"), 1)
        try drag("style.item.0", on: page, from: .init(x: 24, y: 20), by: .init(x: 245, y: 0))
        XCTAssertEqual(page.value("group"), 4)
        try key("style.item.4", "left")
        XCTAssertEqual(page.value("group"), 3)
        try page.set("locked", true)
        try drag("amount", on: page, from: .init(x: 150, y: 16), by: .init(x: -150, y: 0))
        try drag("flag", on: page, from: .init(x: 45, y: 14), by: .init(x: -34, y: 0))
        for id in ["tab.item.0", "style.item.1"] {
            _ = view.automationTap(try XCTUnwrap(view.element(id: id)))
        }
        view.updateNow()
        XCTAssertEqual(page.value("amount"), .double(40))
        XCTAssertEqual(page.value("mask"), 1)
        XCTAssertEqual(page.value("tab"), 1)
        XCTAssertEqual(page.value("group"), 3)
        if let plugin { XCTAssertTrue(plugin.controls.values.allSatisfy { !$0.held && !$0.dragging && !$0.enabled }) }
    }
}

@MainActor
extension GlassLibraryTests {
    func testAssistiveLabelsHaveOneSemanticLayer() throws {
        try GlassTrust.allCases.forEach(checkAssistiveLabelsHaveOneSemanticLayer)
    }

    private func checkAssistiveLabelsHaveOneSemanticLayer(_ trust: GlassTrust) throws {
        let page = try mount("""
        import "glass:ui"
        state active = false
        state receipt = false
        state tab = 0
        VStack(spacing: 18) {
            GlassSwitch(id: "flag",isOn: $active,label: "通知")
            GlassTabs(id: "views",items: ["待处理","已处理"],selection: $tab)
            GlassCard(id: "settings",width: 300,height: 80) {
                GlassCheckbox(id: "receipt",checked: $receipt,label: "收据")
            }
        }.fillWidth().fillHeight()
        """, trust: trust)
        let window = NSWindow(contentRect: page.view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = page.view
        defer { window.contentView = nil }
        page.view.updateNow()
        func labels() -> [NSAccessibilityElement] {
            page.view.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement } ?? []
        }
        for name in ["通知", "待处理", "已处理", "收据"] {
            XCTAssertEqual(labels().filter { $0.accessibilityLabel() == name }.count, 1, name)
        }
        let toggle = try XCTUnwrap(labels().first { $0.accessibilityLabel() == "通知" })
        XCTAssertEqual((toggle.accessibilityValue() as? NSNumber)?.boolValue, false)
        XCTAssertTrue(toggle.accessibilityPerformPress())
        page.view.updateNow()
        XCTAssertEqual(page.value("active"), true)
        let updated = try XCTUnwrap(labels().first { $0.accessibilityLabel() == "通知" })
        XCTAssertEqual((updated.accessibilityValue() as? NSNumber)?.boolValue, true)
        let checkbox = try XCTUnwrap(labels().first { $0.accessibilityLabel() == "收据" })
        XCTAssertEqual(checkbox.accessibilityRole(), .checkBox, trust.name)
        XCTAssertTrue(checkbox.accessibilityPerformPress())
        page.view.updateNow()
        XCTAssertEqual(page.value("receipt"), true, trust.name)
    }
}
