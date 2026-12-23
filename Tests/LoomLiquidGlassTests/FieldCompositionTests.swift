import AppKit
import XCTest
import LoomCore
import LoomGlassGallery
@_spi(LoomTools) import LoomUI

extension LoomLiquidGlassTests {
    func testFieldCompositionHidesHintAndInlineCompletionUntilCancelledOrCommitted() throws {
        _ = NSApplication.shared
        for (slug, id, binding, hint) in [
            ("input", "stage-input-field", "emailText", "you@example.com"),
            ("search", "stage-search-input", "searchQuery", "Search"),
            ("introduction", "grid-input-field", "emailText", "you@example.com"),
            ("introduction", "grid-search-input", "searchQuery", "Search")
        ] {
            let grid = slug == "introduction"
            let app = try LiquidGlassRuntimeController(dark: grid, initialSlug: slug, attachOffscreenWindow: true)
            let view = app.view
            let field = try XCTUnwrap(view.element(id: id))
            if grid {
                app.scrollMain(toOffset: view.rect(of: field).midY - view.bounds.midY)
                app.stepFrames(3)
            }
            func shows(_ text: String) -> Bool {
                view.updateNow()
                var found = false
                field.parent?.forEachDescendant {
                    if $0.kind == .text, $0.style.text == text, view.automationVisible($0) { found = true }
                }
                return found
            }
            XCTAssertTrue(view.focusField(id: id))
            let editor = try XCTUnwrap(view.window?.firstResponder as? NSTextView)
            func mark(_ text: String) {
                editor.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0),
                                     replacementRange: editor.hasMarkedText() ? editor.markedRange() : editor.selectedRange())
            }
            XCTAssertTrue(shows(hint), id)
            mark("a")
            XCTAssertFalse(shows(hint), id)
            mark("asd")
            app.stepFrames(3)
            XCTAssertTrue(editor.hasMarkedText())
            XCTAssertEqual(editor.string, "asd")
            XCTAssertEqual(view.runtime.value(of: binding), .string(""))
            XCTAssertFalse(shows(hint), id)
            mark("")
            XCTAssertTrue(shows(hint), id)
            if slug == "search" {
                view.runtime.set("searchOpened", .string(String(repeating: "Long result ", count: 8)))
                view.runtime.set("reducedMotion", .bool(false))
                view.updateNow()
                app.stepFrames(3)
                XCTAssertGreaterThan(view.runtime.value(of: "searchFlowAge")?.asDouble ?? 0, 0)
                mark("ni")
                app.stepFrames(3)
                XCTAssertEqual(view.runtime.value(of: "searchFlowAge")?.asDouble, 0)
                mark("")
                app.stepFrames(3)
                XCTAssertGreaterThan(view.runtime.value(of: "searchFlowAge")?.asDouble ?? 0, 0)
                view.runtime.set("searchOpened", .string(""))
                editor.insertText("n", replacementRange: editor.selectedRange())
                XCTAssertTrue(shows("otes"))
                mark("i")
                XCTAssertFalse(shows("otes"))
                XCTAssertEqual(view.runtime.value(of: binding), .string("n"))
                mark("")
                XCTAssertTrue(shows("otes"))
                editor.selectAll(nil)
                editor.deleteBackward(nil)
            }
            mark("ni")
            editor.insertText("你", replacementRange: editor.markedRange())
            XCTAssertFalse(shows(hint), id)
            XCTAssertEqual(view.runtime.value(of: binding), .string("你"))
            editor.deleteBackward(nil)
            XCTAssertTrue(shows(hint), id)
        }
    }
}
