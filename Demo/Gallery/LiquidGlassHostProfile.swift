import LoomGlass
import AppKit
import CoreText
import Foundation
@_spi(LoomTools) import LoomCompiler
import LoomCore
import LoomTools
import LoomUI

public enum LiquidGlassHostProfile {
    private static let resourceBundleName = "LoomGlass_LoomGlassGallery.bundle"

    public static func resourceDirectory() -> URL {
        // A Finder launch must use the signed copy. A missing bundle used to
        // fall through to SwiftPM's build machine path, hiding packaging errors.
        if Bundle.main.bundleURL.pathExtension == "app", let root = Bundle.main.resourceURL {
            let bundle = root.appendingPathComponent(resourceBundleName, isDirectory: true)
            let resources = Bundle(url: bundle)?.resourceURL ?? bundle.appendingPathComponent("Contents/Resources")
            return resources.appendingPathComponent("Resources", isDirectory: true)
        }
        if let bundled = Bundle.module.resourceURL?.appendingPathComponent("Resources"),
           FileManager.default.fileExists(atPath: bundled.path) {
            return bundled
        }
        let sourceFile = URL(fileURLWithPath: #filePath)
        return sourceFile.deletingLastPathComponent().appendingPathComponent("Resources")
    }

    public static func preludeURL() -> URL {
        resourceDirectory().appendingPathComponent("Prelude/liquid-glass.prelude.loom")
    }

    public static func docsScreenURL() -> URL {
        resourceDirectory().appendingPathComponent("Screens/docs.loom")
    }

    public static func docsTestURL() -> URL {
        resourceDirectory().appendingPathComponent("Screens/docs.test.loom")
    }

    public static func loadPreludeSource() -> String? {
        guard let base = GlassLibrary.loadPreludeSource(),
              let chrome = try? String(contentsOf: preludeURL(), encoding: .utf8) else { return nil }
        return base + "\n" + chrome
    }

    public static let lightTheme = GlassLibrary.lightTheme
    public static let darkTheme = GlassLibrary.darkTheme
    public static var themeVocabulary: LoomThemeVocabulary { GlassLibrary.themeVocabulary }
    public static var clipboardEnabled = false

    public static func makeLibraries() -> LoomLibraries {
        let libraries = GlassLibrary.makeLibraries()
        libraries.declare(LoomLibrary(name: "gallery", summary: "Local documentation examples", functions: [
            LoomFunction("properties", ["name"], access: .app, summary: "Read the component's public parameters."),
            LoomFunction("example", ["slug"], access: .app, summary: "Read a bundled public component example."),
            LoomFunction("tileCaptionHeight", ["text", "width"], access: .public, summary: "Caption height based on wrapped text in a gallery tile."),
            LoomFunction(
                "copyText",
                ["text"],
                kind: .action,
                access: .public,
                summary: "Copies text to the macOS pasteboard when running interactively."
            ),
        ]))
        libraries.implement("gallery.properties") { args in
            GalleryExamples.properties[args[0].text] ?? .list([])
        }
        libraries.implement("gallery.example") { args in
            .string(GalleryExamples.sources[args[0].text] ?? "")
        }
        let tileFont: [NSAttributedString.Key: Any] = [.font: lightTheme.nativeFonts["popupCaption"] ?? NSFont.systemFont(ofSize: 14)]
        libraries.implement("gallery.tileCaptionHeight") { args in
            let width = max(1, min(371.28, (args[1].asDouble ?? 365) - 116))
            let text = args[0].text as NSString
            let bounds = text.boundingRect(with: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude),
                                           options: .usesLineFragmentOrigin, attributes: tileFont)
            let lineHeight = ("Ag" as NSString).size(withAttributes: tileFont).height
            return .double(67.75 + 19.25 * max(1, (bounds.height / lineHeight).rounded()))
        }
        libraries.implementAction("gallery.copyText") { args, _ in
            guard clipboardEnabled else { return }
            let text = args.first?.text ?? ""
            guard !text.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        return libraries
    }
    public static func makeContext(dark: Bool = false) -> LoomUIContext {
        var context = LoomUIContext(theme: dark ? darkTheme : lightTheme, localize: { $0 })
        context.libraries = makeLibraries()
        return context
    }

    public static let profile = LoomHostProfile(
        name: "LoomGlass",
        prelude: { loadPreludeSource() },
        preludeDocs: {
            "LoomGlass prelude for Telegram Loom with 22 glass components and documentation layouts."
        },
        libraries: { makeLibraries() },
        tooling: LoomHostTooling(
            sourceDirectories: ["Demo/Gallery/Resources/Screens"],
            assistantTooltip: "LoomGlass Inspector (⌘K)",
            themeDirectory: "Demo/Gallery/Resources/Themes",
            exampleScreenID: "docs"
        )
    )

    public static func themesDirectoryURL() -> URL {
        resourceDirectory().appendingPathComponent("Themes")
    }

    private static let exportThemes: Void = {
        if Bundle.main.bundleURL.pathExtension != "app" {
            LoomTheme.exportThemes(
                [("light", lightTheme), ("dark", darkTheme)],
                to: themesDirectoryURL(),
                imageNames: []
            )
        }
    }()

    public static func install() throws {
        try LiquidGlassMetalShaders.registerIfNeeded()
        _ = exportThemes
        LoomHostProfile.current = profile
        LoomCompilation.useInProcessCompiler()
    }

    private static let compilers: NSCache<NSData, LoomAppCompiler> = {
        let cache = NSCache<NSData, LoomAppCompiler>()
        cache.countLimit = 1
        return cache
    }()

    public static func compileDocsDocument(warnings: ((CompileError) -> Void)? = nil) throws -> Document {
        try install()
        guard let preludeText = loadPreludeSource() else { throw CocoaError(.fileReadNoSuchFile) }
        let key = Data(preludeText.utf8) as NSData
        let compiler: LoomAppCompiler
        if let existing = compilers.object(forKey: key) {
            compiler = existing
        } else {
            compiler = try LoomAppCompiler(prelude: preludeText, theme: themeVocabulary, capacity: 1) {
                LoomModules.fileResolver(root: $0)
            }
            compilers.setObject(compiler, forKey: key)
        }
        let screenURL = docsScreenURL()
        let source = try String(contentsOf: screenURL, encoding: .utf8)
        return try compiler.compile(source, directory: screenURL.deletingLastPathComponent(),
                                    libraries: makeLibraries(), warnings: warnings)
    }

    // Only the packaged demo carries bytecode. Source builds and the editor
    // always read the current .loom files, including imported modules.
    package static var bundledDocsURL: URL? {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return Bundle.main.resourceURL?.appendingPathComponent("LoomGlassGallery.loomb")
    }

    static func loadDocsDocument(warnings: @escaping (CompileError) -> Void) throws -> Document {
        if let url = bundledDocsURL, let data = try? Data(contentsOf: url),
           let document = try? Document(data: data, limits: .bundled) {
            try install()
            return document
        }
        return try compileDocsDocument(warnings: warnings)
    }
}
