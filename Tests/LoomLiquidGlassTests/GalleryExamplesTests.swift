import AppKit
import XCTest
import LoomCore
import LoomGlass
@testable import LoomGlassGallery
@_spi(LoomTools) import LoomUI

final class GalleryExamplesTests: XCTestCase {
    @MainActor
    private func checkControls(_ page: GlassScreen, slug: String) throws {
        let context = "\(page.trust.name) / \(slug)"
        var count = 0
        func check(_ e: Element) {
            if page.trust < .app { XCTAssertTrue(e.style.shader.isNull, context) }
            if case let .record(fields) = e.style.hostData, fields["glass"] != nil {
                count += 1
                XCTAssertFalse(e.style.id.isEmpty, context)
            }
        }
        check(page.view.runtime.root)
        page.view.runtime.root.forEachDescendant(check)
        XCTAssertGreaterThan(count, 0, context)
        try page.validateIDs()
        page.appearance = .dark
        page.reduceMotion = true
        try page.validateIDs()
        XCTAssertNil(page.view.runtime.exceeded, context)
        if let path = ProcessInfo.processInfo.environment["LOOMGLASS_ARTIFACTS"] {
            page.appearance = .light
            let window = NSWindow(contentRect: page.view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = page.view
            defer { window.contentView = nil }
            page.view.updateNow()
            CATransaction.flush()
            let data = try XCTUnwrap(page.view.snapshotPNG(scale: 1, drawsNativeControls: true), context)
            let prefix = page.trust == .app ? "" : page.trust.name + "-"
            try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("\(prefix)demo-\(slug).png"))
        }
    }

    @MainActor
    func testRestrictedScreensUseUnmodifiedPublicExamples() throws {
        _ = NSApplication.shared
        XCTAssertEqual(GalleryExamples.sources.count, 22)
        for trust in [GlassTrust.user, .untrusted] {
            for slug in GalleryExamples.sources.keys.sorted() {
                let context = "\(trust) / \(slug)"
                do {
                    try autoreleasepool {
                        let source = try XCTUnwrap(GalleryExamples.sources[slug])
                        let page = try GlassScreen(source: source, trust: trust,
                                                   frame: NSRect(x: 0, y: 0, width: 560, height: 520),
                                                   appearance: .light)
                        XCTAssertEqual(page.document.warnings.map(\.message), [], context)
                        XCTAssertEqual(page.view.runtime.trust, trust, context)
                        XCTAssertTrue(page.document.document.sources.isEmpty, context)
                        XCTAssertFalse(page.document.document.functions.contains {
                            $0.hasPrefix("lg.") || $0.hasPrefix("glassUI.")
                        }, context)
                        try checkControls(page, slug: slug)
                    }
                } catch {
                    XCTFail("\(context) failed with \(error)")
                }
            }
        }
    }

    @MainActor
    func testCopyableCodeAndLiveExamplesUsePublicModuleOnly() throws {
        _ = NSApplication.shared
        let components = LiquidGlassRuntimeController.allComponentSlugs
        XCTAssertEqual(Set(components.map(\.slug)), Set(GalleryExamples.sources.keys))
        XCTAssertEqual(GalleryExamples.properties.count, 22)
        let button = try XCTUnwrap(GalleryExamples.properties["GlassButton"]?.asList)
        let size = try XCTUnwrap(button.first { value in
            if case .record(let r) = value { return r["name"] == "size" }
            return false
        })
        if case .record(let row) = size { XCTAssertEqual(row["def"], "\"lg\"") }
        for (slug, _) in components {
            try autoreleasepool {
                let src = try XCTUnwrap(GalleryExamples.sources[slug])
                XCTAssertTrue(src.hasPrefix("import \"glass:ui\""), slug)
                XCTAssertFalse(src.contains("import gallery"), slug)
                let doc = try GalleryExamples.document(slug)
                XCTAssertTrue(doc.warnings.isEmpty, slug)
                XCTAssertNil(doc.document.slot(named: "activeSlug"), slug)
                let page = try GlassScreen(document: doc,frame: NSRect(x: 0,y: 0,width: 560,height: 520),
                                           appearance: .light,reduceMotion: true)
                try checkControls(page, slug: slug)
            }
        }
    }
}
