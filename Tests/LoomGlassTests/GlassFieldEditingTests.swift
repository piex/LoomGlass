import AppKit
import XCTest
import LoomCore
@_spi(LoomTools) import LoomUI
@testable import LoomGlass

@MainActor
extension GlassLibraryTests {
    func testGlassEditorCompositionIsLocalAndOnlyCommitsOnce() throws {
        let page = try mount("""
        import "glass:ui"
        state name = ""
        state query = ""
        state changes = 0
        VStack(spacing: 12) {
            GlassInput(id: "name",text: $name,placeholder: "Name",clearable: true)
                .onChange { changes += 1 }
            GlassSearch(id: "find",text: $query,placeholder: "Search for an order by name or reference",width: 160)
                .onChange { changes += 1 }
        }.fillWidth().fillHeight()
        """, width: 400, height: 220, reduced: false)
        let view = page.view
        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil }
        func showsHint(_ id: String) -> Bool {
            view.updateNow()
            var found = false
            view.element(id: id)?.forEachDescendant {
                if $0.kind == .text, view.automationVisible($0) { found = true }
            }
            return found
        }
        for (id, binding, other) in [("name", "name", "find"), ("find", "query", "name")] {
            let field = id + ".glassField"
            XCTAssertTrue(view.focusField(id: field))
            let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
            func mark(_ text: String) {
                editor.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0),
                                     replacementRange: editor.hasMarkedText() ? editor.markedRange() : editor.selectedRange())
            }
            let changes = try XCTUnwrap(page.value("changes")?.asInt)
            XCTAssertTrue(showsHint(id))
            mark("a")
            XCTAssertFalse(showsHint(id))
            mark("asd")
            XCTAssertTrue(showsHint(other))
            XCTAssertFalse(showsHint(id))
            XCTAssertEqual(editor.markedRange(), NSRange(location: 0, length: 3))
            if id == "find" {
                page.appearance = .dark
                page.reduceMotion = true
                // A suspended view can resume in the middle of a composition.
                view.setPlaybackActive(false)
                view.setPlaybackActive(true)
                XCTAssertFalse(showsHint(id))
                XCTAssertEqual(editor.string, "asd")
                XCTAssertTrue(editor.hasMarkedText())
            }
            XCTAssertEqual(page.value(binding), "")
            XCTAssertNil(view.element(id: id + ".clear"))
            mark("")
            XCTAssertTrue(showsHint(id))
            XCTAssertEqual(page.value("changes")?.asInt, changes)
            mark("ni")
            XCTAssertFalse(showsHint(id))
            editor.insertText("你", replacementRange: editor.markedRange())
            XCTAssertFalse(showsHint(id))
            XCTAssertEqual(page.value(binding), "你")
            XCTAssertEqual(page.value("changes")?.asInt, changes+1)
            XCTAssertNotNil(view.element(id: id + ".clear"))
            editor.deleteBackward(nil)
            XCTAssertTrue(showsHint(id))
            XCTAssertEqual(page.value(binding), "")
            XCTAssertEqual(page.value("changes")?.asInt, changes+2)
        }
        // AppKit reuses one field editor when focus moves between controls.
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.setMarkedText("x", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: editor.selectedRange())
        XCTAssertFalse(showsHint("find"))
        XCTAssertTrue(view.focusField(id: "name.glassField"))
        view.updateNow()
        XCTAssertTrue(showsHint("name"))
        XCTAssertEqual(view.runtime.value(of: "__glassComposing"), .string(""))
    }
}
