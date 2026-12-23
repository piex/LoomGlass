import AppKit
import XCTest
import LoomCore
@_spi(LoomTools) @testable import LoomUI
@testable import LoomGlass

@MainActor
extension GlassLibraryTests {
    func testDisablingDuringDragCancelsTheGestureUntilANewPress() throws {
        for trust in GlassTrust.allCases {
            for reduced in [false, true] {
                let page = try mount("""
                import "glass:ui"
                state done = false
                state changes = 0
                state locked = false
                VStack(spacing: 32) {
                    GlassSlideToConfirm(id: "confirm",confirmed: $done,width: 320,disabled: locked)
                        .onChange { changes += 1 }
                    GlassSwitch(id: "toggle",isOn: $done,disabled: locked)
                        .onChange { changes += 1 }
                }.fillWidth().fillHeight()
                """, reduced: reduced, trust: trust)
                let view = page.view
                for (id, x, dx) in [("confirm", 32.0, 250.0), ("toggle", 12.0, 29.0)] {
                    let start = CGPoint(x: x, y: x)
                    let delta = CGPoint(x: dx, y: 0)
                    let context = "\(trust.name) \(id) reduced=\(reduced)"
                    for reenable in [false, true] {
                        try drag(id, on: page, from: start, by: delta) {
                            try page.set("locked", true)
                            XCTAssertFalse(view.pointerGestureActive, context)
                            XCTAssertEqual(view.runtime.value(of: "__glassSlide"), .null, context)
                            if reenable { try page.set("locked", false) }
                        }
                        XCTAssertEqual(page.value("done"), false, context)
                        XCTAssertEqual(page.value("changes"), 0, context)
                        try page.set("locked", false)
                        if reenable {
                            try drag(id, on: page, from: start, by: delta)
                        } else {
                            view.focus(try XCTUnwrap(view.element(id: id)))
                            XCTAssertTrue(view.automationKey("space"))
                            view.updateNow()
                        }
                        XCTAssertEqual(page.value("done"), true, context)
                        XCTAssertEqual(page.value("changes"), 1, context)
                        try page.set("done", false)
                        try page.set("changes", 0)
                    }
                }
            }
        }
    }

    func testSliderSnapsAtDecimalPrecisionForKeysAndPointer() throws {
        for trust in GlassTrust.allCases {
            for (low, step, expected) in [(0.0, 0.1, 0.3), (-0.2, 0.1, 0.1), (0.05, 0.1, 0.35),
                                          (-1.0, 0.25, -0.25), (0.001, 0.0015, 0.0055)] {
                let page = try mount("""
                import "glass:ui"
                state n = \(low)
                ZStack {
                    GlassSlider(id: "level",value: $n,label: "Level",width: 300,
                        minimum: \(low),maximum: \(low + step * 10),step: \(step))
                }.fillWidth().fillHeight()
                """, trust: trust)
                let view = page.view
                let root = try XCTUnwrap(view.element(id: "level"))
                let track = view.element(id: "level.track") ?? root
                func check(_ value: Double, line: UInt = #line) {
                    let context = "\(trust.name) min=\(low) step=\(step)"
                    XCTAssertEqual(page.value("n"), .double(value), context, line: line)
                    let label = root.children.first?.children.last?.style.text
                    XCTAssertEqual(label, Value.double(value).text, context, line: line)
                    XCTAssertEqual(track.style.accessibilityValue.text, label, context, line: line)
                }
                view.focus(track)
                for _ in 0..<3 { _ = view.automationKey("right") }
                view.updateNow()
                check(expected)
                for _ in 0..<3 { _ = view.automationKey("left") }
                view.updateNow()
                check(low)
                let start = CGPoint(x: 1, y: track.frame.height - 16)
                try drag(track.style.id, on: page, from: start, by: CGPoint(x: 89, y: 0))
                check(expected)
                if low == 0 && step == 0.1 {
                    // Clicking exactly halfway between 0.1 and 0.2 rounds up.
                    try drag(track.style.id, on: page, from: CGPoint(x: 45, y: start.y), by: .zero)
                    check(0.2)
                }
            }
        }
    }

    func testPopoverTabVisitsContentAndEscapeRestoresTrigger() throws {
        for trust in GlassTrust.allCases {
            let page = try mount("""
            import "glass:ui"
            state open = false
            state edits = 0
            VStack(spacing: 14) {
                GlassButton(id: "before",label: "Previous")
                GlassPopover(id: "details",label: "More",panelHeight: 220,presented: $open) {
                    VStack {
                        GlassButton(id: "edit",label: "Edit").onTap { edits += 1 }
                        GlassButton(id: "blocked",label: "Unavailable",disabled: true)
                        GlassButton(id: "save",label: "Save")
                    }
                }
                GlassButton(id: "after",label: "Next")
            }.fillWidth().fillHeight()
            """, trust: trust)
            let view = page.view
            view.focus(try XCTUnwrap(view.element(id: "details")))
            func key(_ name: String, _ focused: String, open: Bool = true, line: UInt = #line) {
                XCTAssertTrue(view.automationKey(name))
                view.updateNow()
                XCTAssertEqual(page.value("open"), .bool(open), trust.name, line: line)
                XCTAssertEqual(view.focused?.style.id, focused, trust.name, line: line)
                XCTAssertFalse(view.focusRing.isHidden, trust.name, line: line)
            }
            key("space", "details")
            key("tab", "edit")
            key("space", "edit")
            XCTAssertEqual(page.value("edits"), 1)
            key("tab", "save")
            key("shift+tab", "edit")
            key("escape", "details", open: false)
            key("space", "details")
            key("shift+tab", "save")
            key("tab", "after", open: false)
            key("shift+tab", "details", open: false)
            key("space", "details")
            key("tab", "edit")
            key("shift+tab", "before", open: false)
        }
    }

    func testPopoverNavigationThroughTheAppKitFieldEditor() throws {
        for trust in GlassTrust.allCases {
            let page = try mount("""
            import "glass:ui"
            state shown = false
            state name = ""
            VStack {
                GlassButton(id: "previous",label: "Previous")
                GlassPopover(id: "edit",label: "Edit",panelWidth: 290,panelHeight: 192,presented: $shown) {
                    VStack {
                        GlassInput(id: "name",text: $name,placeholder: "Name",width: 220)
                        GlassButton(id: "save",label: "Save").onTap { shown = false }
                    }
                }
                GlassButton(id: "next",label: "Next")
            }.fillWidth().fillHeight()
            """, trust: trust)
            let view = page.view
            let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            defer { window.contentView = nil }
            view.updateNow()
            view.focus(try XCTUnwrap(view.element(id: "edit")))
            func send(_ code: UInt16, _ text: String, flags: NSEvent.ModifierFlags = []) throws {
                window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                    modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)))
                view.updateNow()
            }
            try send(49, " ")
            try send(48, "\t")
            XCTAssertEqual(view.focusedFieldId, "name.glassField")
            let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
            let field = try XCTUnwrap(view.textInputResponder(id: "name.glassField") as? NSControl)
            editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                                 replacementRange: editor.selectedRange())
            XCTAssertFalse(view.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertTab(_:))))
            XCTAssertFalse(view.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
            XCTAssertTrue(editor.hasMarkedText())
            XCTAssertEqual(page.value("shown"), true)
            editor.insertText("你", replacementRange: editor.markedRange())
            view.updateNow()
            XCTAssertEqual(page.value("name"), "你")
            try send(48, "\t")
            XCTAssertEqual(view.focused?.style.id, "save", trust.name)
            try send(48, "\u{19}", flags: .shift)
            XCTAssertEqual(view.focusedFieldId, "name.glassField")
            try send(53, "\u{1b}")
            XCTAssertEqual(page.value("shown"), false)
            XCTAssertEqual(view.focused?.style.id, "edit")
            try page.set("shown", true)
            view.focus(try XCTUnwrap(view.element(id: "save")))
            try send(49, " ")
            XCTAssertEqual(page.value("shown"), false)
            XCTAssertEqual(view.focused?.style.id, "edit")
            try send(48, "\t")
            XCTAssertEqual(view.focused?.style.id, "next")
        }
    }

    func testSlideAccessibilityAdjustsWithoutConfirmingUntilExplicitActivation() throws {
        for trust in GlassTrust.allCases {
            for reduced in [false, true] {
                let page = try mount("""
                import "glass:ui"
                state done = false
                state locked = false
                state changes = 0
                ZStack {
                    GlassSlideToConfirm(id: "send",confirmed: $done,label: "Send",disabled: locked)
                        .onChange { changes += 1 }
                }.fillWidth().fillHeight()
                """, reduced: reduced, trust: trust)
                let view = page.view
                let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = view
                defer { window.contentView = nil }
                view.updateNow()
                let control = try XCTUnwrap(view.element(id: "send"))
                view.focus(control)
                let item = try XCTUnwrap(view.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }
                    .first { $0.accessibilityLabel() == "Send" })
                XCTAssertEqual(item.accessibilityRole(), .slider)
                XCTAssertEqual(item.accessibilityCustomActions()?.map(\.name), ["Send"])
                func check(_ progress: Int, line: UInt = #line) {
                    view.updateNow()
                    let context = "\(trust.name) reduced=\(reduced)"
                    XCTAssertEqual(item.accessibilityValue() as? String, String(progress), context, line: line)
                    XCTAssertEqual(page.value("done"), false, context, line: line)
                    XCTAssertEqual(page.value("changes"), 0, context, line: line)
                }
                XCTAssertTrue(item.isAccessibilitySelectorAllowed(#selector(NSAccessibilityProtocol.accessibilityPerformIncrement)))
                XCTAssertTrue(item.accessibilityPerformIncrement())
                check(10)
                XCTAssertTrue(item.accessibilityPerformDecrement())
                check(0)
                _ = view.automationKey("right")
                check(10)
                _ = view.automationKey("pageup")
                check(35)
                _ = view.automationKey("end")
                check(100)
                if let plugin = view.plugin(GlassInteraction.self) {
                    for _ in 0..<10 { plugin.advance(view, dt: 1/60) }
                    check(100)
                    let fill = try XCTUnwrap(plugin.controls["send"]?.part("fill"))
                    XCTAssertEqual(fill.frame.width, 320, accuracy: 0.5)
                }
                _ = view.automationKey("home")
                check(0)
                for _ in 0..<11 { XCTAssertTrue(item.accessibilityPerformIncrement()) }
                check(100)
                try page.set("locked", true)
                XCTAssertFalse(item.accessibilityPerformDecrement())
                check(0)
                try page.set("locked", false)
                view.focus(control)
                _ = view.automationKey("space")
                view.updateNow()
                XCTAssertEqual(page.value("done"), true)
                XCTAssertFalse(item.accessibilityPerformIncrement())
                _ = view.automationKey("return")
                view.updateNow()
                XCTAssertEqual(page.value("changes"), 1)
                try page.set("done", false)
                XCTAssertTrue(item.accessibilityCustomActions()?.first?.handler?() == true)
                view.updateNow()
                XCTAssertEqual(page.value("done"), true)
                XCTAssertEqual(page.value("changes"), 2)
            }
        }
    }

    func testAccessibilityStepsUseTheSliderGridAndClampLeapDay() throws {
        for trust in GlassTrust.allCases {
            let page = try mount("""
            import "glass:ui"
            state level = 0.2
            state day = [2024,2,29]
            state changes = 0
            VStack(spacing: 20) {
                GlassSlider(id: "range",value: $level,label: "Level",minimum: 0,maximum: 1,step: 0.1)
                    .onChange { changes += 1 }
                GlassDateReel(id: "date",date: $day).onChange { changes += 1 }
            }.fillWidth().fillHeight()
            """, trust: trust)
            let view = page.view
            let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            defer { window.contentView = nil }
            view.updateNow()
            let sliders = view.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }
                .filter { $0.accessibilityRole() == .slider } ?? []
            func find(_ label: String) throws -> NSAccessibilityElement {
                try XCTUnwrap(sliders.first { $0.accessibilityLabel() == label }, "\(trust.name) \(label)")
            }
            let range = try find("Level")
            XCTAssertTrue(range.accessibilityPerformIncrement())
            view.updateNow()
            XCTAssertEqual(page.value("level"), .double(0.3))
            XCTAssertEqual(range.accessibilityValue() as? String, "0.3")
            XCTAssertTrue(range.accessibilityPerformDecrement())
            view.updateNow()
            XCTAssertEqual(page.value("level"), .double(0.2))
            XCTAssertTrue(try find("Year").accessibilityPerformIncrement())
            view.updateNow()
            XCTAssertEqual(page.value("day"), [2025,2,28])
            XCTAssertEqual(page.value("changes"), 3)
        }
    }
}
