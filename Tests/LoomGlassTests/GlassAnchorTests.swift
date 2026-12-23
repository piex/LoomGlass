import AppKit
import XCTest
import LoomCore
@_spi(LoomTools) @testable import LoomUI
@testable import LoomGlass

@MainActor
extension GlassLibraryTests {
    func testPopupLensesAndKeyboardFocusMatchScaledTriggers() throws {
        for trust in GlassTrust.allCases {
            let page = try mount("""
            import "glass:ui"
            state scaleFactor = 0.92
            state index = 0
            state done = false
            ZStack {
                VStack(spacing: 12) {
                    GlassButton(id: "save",label: "Save")
                    GlassActionButton(id: "pay",label: "Pay",phase: "idle")
                    GlassSlideToConfirm(id: "send",confirmed: $done)
                    GlassSelect(id: "pick",items: ["A","B"],selection: $index,width: 180)
                    GlassDropdownMenu(id: "edit",label: "Edit",items: ["A","B"],width: 144)
                    GlassPopover(id: "info",label: "Info",width: 120) { Text("Details") }
                    GlassMenu(id: "more",items: ["A","B"])
                }.scale(scaleFactor)
            }.fillWidth().fillHeight()
            """, reduced: false, trust: trust)
            let view = page.view
            for factor in [0.92, 1.0] {
                try page.set("scaleFactor", .double(factor))
                let plugin = view.plugin(GlassInteraction.self)
                let parts = ["pick": "select", "edit": "panelLens", "info": "panelLens", "more": "surface"]
                for id in ["save", "pay", "send", "pick", "edit", "info", "more"] {
                    XCTAssertTrue(view.automationKey("tab"))
                    view.updateNow()
                    CATransaction.flush()
                    let context = "\(trust.name) \(id) \(factor)"
                    XCTAssertEqual(view.focused?.style.id, id, context)
                    let trigger = view.rect(of: try XCTUnwrap(view.element(id: id)))
                    let ring = view.focusRing
                    XCTAssertFalse(ring.isHidden, context)
                    XCTAssertEqual(ring.borderWidth, 2)
                    XCTAssertEqual(ring.frame.midX, trigger.midX, accuracy: 0.01, context)
                    XCTAssertEqual(ring.frame.midY, trigger.midY, accuracy: 0.01, context)
                    XCTAssertEqual(ring.frame.width, trigger.width + 8, accuracy: 0.01, context)
                    XCTAssertEqual(ring.frame.height, trigger.height + 8, accuracy: 0.01, context)
                    guard let plugin, let part = parts[id] else { continue }
                    let lens = try XCTUnwrap(plugin.controls[id]?.part(part))
                    guard case let .record(effect) = lens.style.shader else { return XCTFail(context) }
                    let box = try XCTUnwrap(effect["args"]?.asList?.first?.asList?.compactMap(\.asDouble))
                    guard box.count == 4 else { return XCTFail(context) }
                    let canvas = view.rect(of: lens)
                    let size = try XCTUnwrap(lens.renderObject as? CALayer).bounds.size
                    let sx = canvas.width / size.width, sy = canvas.height / size.height
                    XCTAssertEqual(canvas.minX + box[0] * sx, trigger.midX, accuracy: 0.01, context)
                    XCTAssertEqual(canvas.minY + box[1] * sy, trigger.midY, accuracy: 0.01, context)
                    XCTAssertEqual(2 * box[2] * sx, trigger.width, accuracy: 0.01, context)
                    XCTAssertEqual(2 * box[3] * sy, trigger.height, accuracy: 0.01, context)
                }
            }
        }
    }

    func testLongSelectCapsRevealDelayAndScrollsToTheLastChoice() throws {
        let page = try mount("""
        import "glass:ui"
        state picked = 0
        ZStack {
            GlassSelect(id: "list",items: map(range(100), i => "Item "+str(i)),selection: $picked)
                .offset(y: -154)
        }.fillWidth().fillHeight()
        """, reduced: false)
        let view = page.view
        let driver = try XCTUnwrap(view.plugin(GlassInteraction.self))
        try tap("list", on: page)
        let sixth = try XCTUnwrap(view.element(id: "list.item.5"))
        let last = try XCTUnwrap(view.element(id: "list.item.99"))
        for _ in 0..<60 {
            driver.advance(view, dt: 1/60)
            XCTAssertEqual(sixth.style.opacity, last.style.opacity, accuracy: 0.0001)
        }
        XCTAssertEqual(last.style.opacity, 1, accuracy: 0.0001)
        let panel = view.rect(of: try XCTUnwrap(view.element(id: "list.panel")))
        XCTAssertFalse(panel.intersects(view.rect(of: last)))
        XCTAssertTrue(view.automationKey("up"))
        XCTAssertTrue(panel.intersects(view.rect(of: last)))
        XCTAssertTrue(view.automationKey("return"))
        XCTAssertEqual(page.value("picked"), 99)
    }
}
