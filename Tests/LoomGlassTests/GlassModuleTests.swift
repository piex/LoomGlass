import AppKit
import XCTest
import LoomCore
import LoomCompiler
import LoomUI
@testable import LoomGlass

final class GlassModuleTests: XCTestCase {
    func testCompletionForAllPublicControlsAndAliases() throws {
        let api = GlassLibrary.completionData()
        let expected: Set<String> = [
            "GlassButton", "GlassActionButton", "GlassTabs", "GlassBadge", "GlassSlideToConfirm",
            "GlassCard", "GlassSlider", "GlassSwitch", "GlassCheckbox", "GlassSelect", "GlassButtonGroup",
            "GlassDropdownMenu", "GlassPopover", "GlassMenu", "GlassSearch", "GlassInput", "GlassDialog",
            "GlassAccordion", "GlassToast", "GlassDateReel", "GlassCarousel", "GlassSweep"
        ]
        for screen in ["import \"glass:ui\"\nGlass", "import g from \"glass:ui\"\ng.Glass"] {
            let result = LoomCompletion.complete(screen, cursor: screen.utf16.count, data: api)
            let names = Set(result.items.map(\.label))
            XCTAssertEqual(expected.subtracting(names), [])
            XCTAssertFalse(names.contains("GlassWheel"))
            XCTAssertFalse(names.contains("GlassPlate"))
        }
        let entries = LoomCompletion.browserSections(source: "import \"glass:ui\"\nText(\"OK\")", data: api)
            .flatMap(\.items).filter { $0.category == "Module · glass:ui" }
        XCTAssertEqual(Set(entries.map(\.name)), expected)
        XCTAssertTrue(entries.allSatisfy { $0.parameters.first?.name == "id" })
        XCTAssertFalse(api.hostModules.keys.contains("glass:preview"))
        XCTAssertNil(LoomLibraries.standard.modules["glass:ui"])
    }

    @MainActor
    func testRelativeImportsAndHostExtensionsAreIsolated() throws {
        _ = NSApplication.shared
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let components = base.appendingPathComponent("Components", isDirectory: true)
        try FileManager.default.createDirectory(at: components, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appendingPathComponent("Home.loom")
        try """
        import "glass:ui"
        import "./Components/Row.loom"
        import "app:domain"
        state done = false
        component GlassPlate() { Text("Business symbol") }
        VStack {
            Row(label: caption,done: $done)
            GlassPlate()
        }
        """.write(to: root,atomically: true,encoding: .utf8)
        try """
        import g from "glass:ui"
        component Row(label,done) {
            g.GlassCheckbox(id: "approval",checked: done,label: label)
        }
        """.write(to: components.appendingPathComponent("Row.loom"),atomically: true,encoding: .utf8)
        let extra = LoomLibraries()
        extra.modules["app:domain"] = "let caption = \"Ready\""
        let doc = try GlassDocument(contentsOf: root, libraries: extra)
        XCTAssertEqual(doc.warnings.map(\.message), [])
        let page = try GlassScreen(document: doc, initialState: ["done":true])
        XCTAssertEqual(page.value("done"), true)
        XCTAssertNotNil(page.view.element(id: "approval"))
        XCTAssertThrowsError(try GlassDocument(contentsOf: root))
        XCTAssertThrowsError(try GlassDocument(source: "import \"glass:missing\"\nText(\"Hi\")"))
        XCTAssertThrowsError(try GlassDocument(source: "import \"../Home.loom\"\nText(\"Hi\")", directory: components))
        XCTAssertThrowsError(try GlassDocument(source: "state __glassDark = true\nText(\"Hi\")"))
        XCTAssertThrowsError(try GlassDocument(source: "import \"glass:ui\"\nGlassWheel()"))
    }

    @MainActor
    func testBadIDsAndDeallocation() throws {
        _ = NSApplication.shared
        XCTAssertThrowsError(try GlassScreen(source: """
        import "glass:ui"
        VStack {
            GlassButton(id: "save",label: "Save")
            GlassActionButton(id: "save",label: "Save",phase: "idle")
        }
        """))
        XCTAssertThrowsError(try GlassScreen(source: """
        import "glass:ui"
        GlassButton(id: "",label: "Save")
        """))
        weak var screen: GlassScreen?
        weak var view: NSView?
        try autoreleasepool {
            let window = try GlassScreen(source: """
            import "glass:ui"
            GlassActionButton(id: "spinner",label: "Run",phase: "pending")
            """)
            view = window.view
            screen = window
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.04))
        XCTAssertNil(screen)
        XCTAssertNil(view)
    }
}
