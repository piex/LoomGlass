import AppKit
import CoreText
import Foundation
import LoomCompiler
import LoomCore
import LoomUI

/// Hosts can select Loom's trust level without importing LoomCore separately.
public typealias GlassTrust = LoomCore.LoomTrust

public enum GlassLibrary {
    private static let resourceBundleName = "LoomGlass_LoomGlass.bundle"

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

    static let restrictedPreludeURL = resourceDirectory().appendingPathComponent("Prelude/restricted.prelude.loom")

    public static func preludeURL(trust: GlassTrust = .app) -> URL {
        guard trust == .app else { return restrictedPreludeURL }
        return resourceDirectory().appendingPathComponent("Prelude/liquid-glass.prelude.loom")
    }

    private static let appPreludeSource = try? String(contentsOf: preludeURL(trust: .app), encoding: .utf8)
    private static let restrictedPreludeSource = try? String(contentsOf: restrictedPreludeURL, encoding: .utf8)

    public static func loadPreludeSource(trust: GlassTrust = .app) -> String? {
        trust == .app ? appPreludeSource : restrictedPreludeSource
    }

    private static let appBaseLibraries: LoomLibraries = {
        let base = LoomLibraries.standard.merged(with: LoomLibraries())
        LiquidGlassPhysics.registerImplementations(in: base)
        GlassInteraction.install(in: base)
        base.modules = modules
        return base
    }()

    private static let restrictedBaseLibraries: LoomLibraries = {
        let base = LoomLibraries.standard.merged(with: LoomLibraries())
        GlassBindings.install(in: base)
        base.modules = restrictedModules
        // Match LoomScreenResolver's policy for dynamically supplied screens,
        // including sensitive APIs in libraries merged by the host later.
        return base.refusingSensitive()
    }()

    public static func makeLibraries(trust: GlassTrust = .app) -> LoomLibraries {
        (trust == .app ? appBaseLibraries : restrictedBaseLibraries).merged(with: LoomLibraries())
    }

    // The host resolves these names without changing the business screen's own
    // module root. Never read a path supplied by the document from this bundle.
    private static let modules = loadModules(in: "Modules")
    private static let restrictedModules = loadModules(in: "Restricted")

    private static func loadModules(in directory: String) -> [String: String] {
        let folder = resourceDirectory().appendingPathComponent(directory)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var result: [String: String] = [:]
        for file in files where file.pathExtension == "loom" && file.lastPathComponent.hasPrefix("glass_") {
            let key = "glass:" + file.deletingPathExtension().lastPathComponent.dropFirst(6)
            result[key] = try? String(contentsOf: file, encoding: .utf8)
        }
        return result
    }

    static let dialogButtonFont = geist(size: 15, weight: 600)
    static let badgeFont = geist(size: 12, weight: 600)
    static let accordionTitleFont = geist(size: 16, weight: 500)
    static let accordionFont = geist(size: 16, weight: 400)
    static let captionFont = geist(size: 14, weight: 400)

    private static func descriptor(_ name: String) -> CTFontDescriptor? {
        let url = resourceDirectory().appendingPathComponent("Fonts/\(name).ttf")
        return (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first
    }

    private static let geistDescriptor = descriptor("Geist")
    private static let monoDescriptor = descriptor("GeistMono")
    private static let displayDescriptor = descriptor("CalSans")

    private static func display(size: CGFloat) -> NSFont {
        guard let displayDescriptor else { return geist(size: size, weight: 600) }
        return CTFontCreateWithFontDescriptor(displayDescriptor, size, nil) as NSFont
    }

    private static func mono(size: CGFloat) -> NSFont {
        guard let monoDescriptor else { return .monospacedSystemFont(ofSize: size, weight: .regular) }
        return CTFontCreateWithFontDescriptor(monoDescriptor, size, nil) as NSFont
    }

    private static func geist(size: CGFloat, weight: Int) -> NSFont {
        guard let descriptor = geistDescriptor else {
            return .systemFont(ofSize: size, weight: weight >= 600 ? .semibold : .regular)
        }
        let attributes = [kCTFontVariationAttribute: [0x77676874: weight]]
        let regular = CTFontDescriptorCreateCopyWithAttributes(descriptor, attributes as CFDictionary)
        return CTFontCreateWithFontDescriptor(regular, size, nil) as NSFont
    }

    public static let lightTheme: LoomTheme = {
        var colors = LoomTheme.light.colors
        // Exact site tokens from liquidglass.onemorethink.dev/src/styles.css (:root)
        colors["background"] = LoomTheme.rgb(0xfbfbfc)
        colors["groupedBackground"] = LoomTheme.rgb(0xfbfbfc)
        colors["text"] = LoomTheme.rgb(0x0b0b0c)
        colors["surfaceInk"] = LoomTheme.rgb(0x171717)
        colors["surfaceNote"] = LoomTheme.rgb(0x525252)
        colors["muted"] = LoomTheme.rgb(0x66666e)
        colors["secondary"] = LoomTheme.rgb(0x6e6e75)
        colors["surface"] = LoomTheme.rgb(0xf3f3f5)
        colors["card"] = LoomTheme.rgb(0xffffff)
        colors["stage"] = LoomTheme.rgb(0xececee)
        colors["code"] = LoomTheme.rgb(0xf6f6f7)
        colors["separator"] = LoomTheme.rgb(0x000000, 0.08)
        colors["borderStrong"] = LoomTheme.rgb(0x000000, 0.14)
        colors["rail"] = LoomTheme.rgb(0x0a1428, 0.075)
        colors["rivet"] = LoomTheme.rgb(0x0a1428, 0.20)
        colors["accent"] = LoomTheme.rgb(0x3291ff)
        colors["brand"] = LoomTheme.rgb(0x3291ff)
        colors["track"] = LoomTheme.rgb(0xc6c5c9)
        colors["overlay"] = LoomTheme.rgb(0x000000, 0.42)
        colors["kindNew"] = LoomTheme.rgb(0x007044)
        colors["kindNewBg"] = LoomTheme.rgb(0x007044, 0.13)
        colors["kindImproved"] = LoomTheme.rgb(0x1b5bcc)
        colors["kindImprovedBg"] = LoomTheme.rgb(0x1b5bcc, 0.13)
        colors["kindFixed"] = LoomTheme.rgb(0x954f00)
        colors["kindFixedBg"] = LoomTheme.rgb(0x954f00, 0.13)

        var fonts = LoomTheme.light.fontSizes
        fonts["displayHero"] = (40, "regular")
        fonts["display"] = (40, "regular")
        fonts["alarmDisplay"] = (18, "regular")
        fonts["sectionTitle"] = (22, "semibold")
        fonts["tileTitle"] = (19, "semibold")
        fonts["lead"] = (17, "regular")
        fonts["docBody"] = (15, "regular")
        fonts["bodySm"] = (14, "regular")
        fonts["ui"] = (13, "regular")
        fonts["uiMedium"] = (13, "medium")
        fonts["captionMedium"] = (12, "medium")
        fonts["micro"] = (11, "medium")

        fonts["waveTab"] = (12,"semibold")
        fonts["wavePreset"] = (12,"medium")
        fonts["waveCode"] = (12,"regular")
        fonts["orderPrice"] = (36, "semibold")
        fonts["fieldText"] = (16, "medium")
        fonts["fieldLabel"] = (14, "medium")
        fonts["buttonXL"] = (18, "semibold")
        fonts["dialogBody"] = (15, "regular")
        fonts["dialogButton"] = (15, "semibold")
        fonts["alarmTime"] = (72,"semibold")
        fonts["alarmPrompt"] = (18,"light")
        fonts["confirmLabel"] = (20,"medium")
        fonts["snoozeLabel"] = (20,"semibold")
        fonts["tabFigure"] = (60, "semibold")
        fonts["sliderFigure"] = (13, "medium")
        fonts["badgeMonth"] = (24, "regular")
        fonts["surfaceTitle"] = (24, "semibold")
        fonts["surfacePrice"] = (20, "semibold")
        fonts["surfaceAmount"] = (15, "regular")
        fonts["surfaceAmountStrong"] = (15, "semibold")
        fonts["cardBattery"] = (12, "semibold")
        fonts["scrimCaption"] = (12, "semibold")
        fonts["scrimTitle"] = (36, "semibold")
        fonts["surfaceLabel"] = (17, "semibold")
        fonts["surfaceSmall"] = (11, "medium")
        fonts["surfaceCaps"] = (11, "semibold")
        fonts["cardTemperature"] = (44, "light")
        fonts["cardDate"] = (34, "semibold")
        fonts["cardActivity"] = (26, "semibold")
        fonts["badgeText"] = (12, "semibold")
        fonts["tileCaption"] = (14, "regular")
        fonts["reelRow"] = (18, "regular")
        fonts["reelCaption"] = (14, "regular")
        fonts["tileFAQ"] = (16, "regular")
        fonts["toastText"] = (14, "regular")
        fonts["toastAction"] = (13, "semibold")
        fonts["tabUnit"] = (24, "medium")
        fonts["tabLabel"] = (14, "semibold")
        fonts["toolHint"] = (12, "regular")
        fonts["controlLabel"] = (13, "medium")
        fonts["popupTitle"] = (16, "semibold")
        fonts["popupItem"] = (15, "medium")
        fonts["popupCaption"] = (14, "regular")
        var theme = LoomTheme(colors: colors, fontSizes: fonts, isDark: false)
        theme.nativeFonts["waveTab"] = geist(size: 12, weight: 600)
        theme.nativeFonts["wavePreset"] = geist(size: 12, weight: 500)
        // The docs use Cal Sans for display text, Geist Mono for values and
        // snippets, and Geist for body text and control labels.
        theme.nativeFonts["displayHero"] = display(size: 40)
        theme.nativeFonts["display"] = theme.nativeFonts["displayHero"]
        theme.nativeFonts["alarmDisplay"] = display(size: 18)
        theme.nativeFonts["waveCode"] = mono(size: 12)
        theme.nativeFonts["sectionTitle"] = geist(size: 22, weight: 600)
        theme.nativeFonts["tileTitle"] = geist(size: 19, weight: 600)
        theme.nativeFonts["lead"] = geist(size: 17, weight: 400)
        theme.nativeFonts["docBody"] = geist(size: 15, weight: 400)
        theme.nativeFonts["bodySm"] = geist(size: 14, weight: 400)
        theme.nativeFonts["ui"] = geist(size: 13, weight: 400)
        theme.nativeFonts["uiMedium"] = geist(size: 13, weight: 500)
        theme.nativeFonts["captionMedium"] = geist(size: 12, weight: 500)
        theme.nativeFonts["micro"] = geist(size: 11, weight: 500)
        theme.nativeFonts["fieldText"] = accordionTitleFont
        theme.nativeFonts["fieldLabel"] = geist(size: 14, weight: 500)
        theme.nativeFonts["buttonXL"] = geist(size: 18, weight: 600)
        theme.nativeFonts["dialogBody"] = geist(size: 15, weight: 400)
        theme.nativeFonts["dialogButton"] = dialogButtonFont
        theme.nativeFonts["badgeMonth"] = display(size: 24)
        theme.nativeFonts["surfaceTitle"] = geist(size: 24, weight: 600)
        theme.nativeFonts["scrimCaption"] = geist(size: 12, weight: 600)
        theme.nativeFonts["scrimTitle"] = geist(size: 36, weight: 600)
        theme.nativeFonts["surfaceLabel"] = geist(size: 17, weight: 600)
        theme.nativeFonts["surfaceCaps"] = geist(size: 11, weight: 600)
        theme.nativeFonts["cardTemperature"] = geist(size: 44, weight: 300)
        theme.nativeFonts["badgeText"] = badgeFont
        theme.nativeFonts["tileCaption"] = captionFont
        for (name, size, weight) in [("cardDate", 34.0, 600), ("cardActivity", 26.0, 600),
                                     ("surfacePrice", 20.0, 600), ("surfaceAmount", 15.0, 400), ("surfaceAmountStrong", 15.0, 600),
                                     ("surfaceSmall", 11.0, 500), ("cardBattery", 12.0, 600),
                                     ("reelRow", 18.0, 400), ("reelRow.medium", 18.0, 500), ("reelCaption", 14.0, 400),
                                     ("orderPrice", 36.0, 600), ("alarmTime", 72.0, 600), ("tabFigure", 60.0, 600), ("sliderFigure", 13.0, 500)] {
            let font = geist(size: size, weight: weight)
            let descriptor = CTFontDescriptorCreateCopyWithFeature(CTFontCopyFontDescriptor(font), kNumberSpacingType as CFNumber, kMonospacedNumbersSelector as CFNumber)
            theme.nativeFonts[name] = CTFontCreateWithFontDescriptor(descriptor, size, nil) as NSFont
        }
        theme.nativeFonts["alarmPrompt"] = geist(size: 18, weight: 300)
        theme.nativeFonts["confirmLabel"] = geist(size: 20, weight: 500)
        theme.nativeFonts["snoozeLabel"] = geist(size: 20, weight: 600)
        theme.nativeFonts["tabUnit"] = geist(size: 24, weight: 500)
        theme.nativeFonts["tabLabel"] = geist(size: 14, weight: 600)
        theme.nativeFonts["tileFAQ"] = accordionFont
        theme.nativeFonts["tileFAQ.semibold"] = geist(size: 16, weight: 600)
        theme.nativeFonts["toastText"] = captionFont
        theme.nativeFonts["toastText.semibold"] = theme.nativeFonts["tabLabel"]
        theme.nativeFonts["toastAction"] = geist(size: 13, weight: 600)
        theme.nativeFonts["toolHint"] = geist(size: 12, weight: 400)
        theme.nativeFonts["controlLabel"] = geist(size: 13, weight: 500)
        theme.nativeFonts["popupTitle"] = theme.nativeFonts["tileFAQ.semibold"]
        theme.nativeFonts["popupItem"] = geist(size: 15, weight: 500)
        theme.nativeFonts["popupItem.medium"] = theme.nativeFonts["popupItem"]
        theme.nativeFonts["popupItem.semibold"] = dialogButtonFont
        theme.nativeFonts["popupCaption"] = captionFont
        theme.nativeFonts["popupCaption.medium"] = geist(size: 14, weight: 500)
        theme.nativeFonts["popupCaption.semibold"] = theme.nativeFonts["tabLabel"]
        return theme
    }()

    public static let darkTheme: LoomTheme = {
        var colors = LoomTheme.dark.colors
        // Exact site tokens from liquidglass.onemorethink.dev/src/styles.css ([data-theme='dark'])
        colors["background"] = LoomTheme.rgb(0x08090a)
        colors["groupedBackground"] = LoomTheme.rgb(0x08090a)
        colors["text"] = LoomTheme.rgb(0xf4f4f5)
        colors["surfaceInk"] = LoomTheme.rgb(0xffffff)
        colors["surfaceNote"] = LoomTheme.rgb(0xa1a1a1)
        colors["muted"] = LoomTheme.rgb(0x8e8f98)
        colors["secondary"] = LoomTheme.rgb(0x7c7d85)
        colors["surface"] = LoomTheme.rgb(0x131416)
        colors["card"] = LoomTheme.rgb(0x0d0e10)
        colors["stage"] = LoomTheme.rgb(0x121315)
        colors["code"] = LoomTheme.rgb(0x0d0e10)
        colors["separator"] = LoomTheme.rgb(0xffffff, 0.075)
        colors["borderStrong"] = LoomTheme.rgb(0xffffff, 0.14)
        colors["rail"] = LoomTheme.rgb(0xdce6ff, 0.08)
        colors["rivet"] = LoomTheme.rgb(0xdce6ff, 0.24)
        colors["accent"] = LoomTheme.rgb(0x3291ff)
        colors["brand"] = LoomTheme.rgb(0x3291ff)
        colors["track"] = LoomTheme.rgb(0x34353b)
        colors["overlay"] = LoomTheme.rgb(0x000000, 0.62)
        colors["kindNew"] = LoomTheme.rgb(0x4fd6a0)
        colors["kindNewBg"] = LoomTheme.rgb(0x4fd6a0, 0.14)
        colors["kindImproved"] = LoomTheme.rgb(0x7cb0ff)
        colors["kindImprovedBg"] = LoomTheme.rgb(0x7cb0ff, 0.14)
        colors["kindFixed"] = LoomTheme.rgb(0xf2c27b)
        colors["kindFixedBg"] = LoomTheme.rgb(0xf2c27b, 0.14)

        var theme = LoomTheme(colors: colors, fontSizes: lightTheme.fontSizes, isDark: true)
        theme.nativeFonts = lightTheme.nativeFonts
        return theme
    }()

    private static let sortedColorTokens: [String] = Set(lightTheme.colors.keys).union(darkTheme.colors.keys).sorted()
    private static let sortedFontStyles: [String] = Set(lightTheme.fontSizes.keys).union(darkTheme.fontSizes.keys).sorted()
    private static let vocabulary = LoomThemeVocabulary(colors: sortedColorTokens, fonts: sortedFontStyles)

    public static var themeVocabulary: LoomThemeVocabulary { vocabulary }

    /// Build completion candidates for a Loom editor without installing a
    /// process-wide host profile. Relative imports retain their own resolver.
    public static func completionData(directory: URL? = nil, trust: GlassTrust = .app) -> LoomCompletionData {
        let libs = makeLibraries(trust: trust)
        var data = LoomCompletionData(prelude: loadPreludeSource(trust: trust), colorTokens: sortedColorTokens,
                                      fontStyles: sortedFontStyles,
                                      libraries: libs.libraries.values.sorted { $0.name < $1.name }, trust: trust)
        data.hostModules = libs.modules
        data.moduleResolver = directory.map { LoomModules.fileResolver(root: $0) }
        return data
    }

    public static func makeContext(dark: Bool = false, trust: GlassTrust = .app) -> LoomUIContext {
        var ctx = LoomUIContext(
            theme: dark ? darkTheme : lightTheme,
            localize: { $0 }
        )
        ctx.libraries = makeLibraries(trust: trust)
        return ctx
    }

}
