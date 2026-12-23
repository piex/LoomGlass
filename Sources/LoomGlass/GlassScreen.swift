import AppKit
@_spi(LoomTools) import LoomCompiler
import LoomCore
@_spi(LoomTools) import LoomUI

/// The same value type used by Loom states, handlers and emitted events.
public typealias GlassValue = LoomCore.Value

/// Compile once and mount as many independent views as needed. Relative imports
/// are confined to the screen's directory even when a host module is imported.
public struct GlassDocument {
    public let document: Document
    public let warnings: [CompileError]
    /// Chosen by the host before compilation and reused for every mount.
    public let trust: GlassTrust
    let libraries: LoomLibraries

    public init(contentsOf url: URL, trust: GlassTrust = .app, libraries: LoomLibraries? = nil) throws {
        let directory = url.deletingLastPathComponent()
        let source: String
        if trust < .app, url.isFileURL {
            // Apply Loom's regular-file, size and directory checks to the
            // entry point as well as to its relative imports.
            source = try LoomModules.fileResolver(root: directory)(url.lastPathComponent, nil).text
        } else {
            source = try String(contentsOf: url, encoding: .utf8)
        }
        try self.init(source: source, trust: trust, directory: url.isFileURL ? directory : nil, libraries: libraries)
    }

    /// The default preserves existing bundled screens. Choose .user or
    /// .untrusted explicitly for dynamic source, including its imports.
    public init(source: String, trust: GlassTrust = .app, directory: URL? = nil,
                libraries extra: LoomLibraries? = nil) throws {
        self.trust = trust
        let base = GlassLibrary.makeLibraries(trust: trust)
        libraries = extra.map { base.merged(with: $0) } ?? base
        var diagnostics: [CompileError] = []
        // Appending the reserved slots preserves the caller's source locations.
        if trust == .app {
            document = try Self.appCompiler.get().compile(
                source + "\n" + Self.appEnvironment, directory: directory, libraries: libraries,
                reusable: extra == nil, warnings: { diagnostics.append($0) })
        } else {
            // Only the host prelude is shared. A restricted document never
            // enters the app compiler or its compiled-document cache.
            document = try LoomCompiler.compile(
                source + "\n" + Self.restrictedEnvironment, prelude: Self.restrictedPrelude.get(),
                libraries: libraries, trust: trust, modules: directory.map { LoomModules.fileResolver(root: $0) },
                theme: GlassLibrary.themeVocabulary, warnings: { diagnostics.append($0) })
        }
        warnings = diagnostics
    }

    private static let appEnvironment = """

    import lg
    state __glassMounts = nil
    state __glassSlide = nil
    state __glassDark = false
    state __glassReduced = false
    state __glassComposing = "" from lg.composingField()
    """

    private static let restrictedEnvironment = """
    import glassBinding
    state __glassDark = false
    state __glassReduced = false
    state __glassPopup = nil
    state __glassSlide = nil
    state __glassTimer = nil
    on __glassDismiss(id,duration,previous) {
        previous.cancel()
        __glassTimer = nil
        if duration > 0 {
            __glassTimer = after(duration) { glassBinding.change(id,false) }
        }
    }
    """

    private static let restrictedPrelude = Result {
        try LoomCompiler.PreparedPrelude(String(contentsOf: GlassLibrary.restrictedPreludeURL, encoding: .utf8))
    }

    private static let appCompiler = Result {
        let prelude = try String(contentsOf: GlassLibrary.preludeURL(), encoding: .utf8)
        return try LoomAppCompiler(prelude: prelude, theme: GlassLibrary.themeVocabulary) {
            LoomModules.fileResolver(root: $0)
        }
    }
}

public enum GlassAppearance {
    case system, light, dark

    @MainActor fileprivate var dark: Bool {
        switch self {
        case .light: return false
        case .dark: return true
        case .system: return NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
    }
}

public enum GlassScreenError: LocalizedError {
    case unknownState(String)
    case invalidID(String)
    public var errorDescription: String? {
        switch self {
        case .unknownState(let name): return "Unknown or reserved Loom state '\(name)'"
        case .invalidID(let id): return "Glass controls need a unique, nonempty id. Found '\(id)'"
        }
    }
}

/// Keeps the native Loom view, event sink, and appearance observers together.
/// Retain the screen alongside its window or view controller.
@MainActor
public final class GlassScreen {
    public typealias EventHandler = (String, [GlassValue]) -> Void
    public let view: LoomView
    public let document: GlassDocument
    public var trust: GlassTrust { document.trust }
    public var onEvent: EventHandler?
    public var appearance: GlassAppearance { didSet { updateAppearance() } }
    /// nil tracks the user's Reduce Motion setting.
    public var reduceMotion: Bool? { didSet { updateAppearance() } }
    private var appearanceObservation: NSKeyValueObservation?
    private var motionObserver: NSObjectProtocol?

    private static let register: Void = {
        LoomPlugins.register { view, document in
            if view.trust == .app {
                return document.slot(named: "__glassMounts") == nil ? nil : GlassInteraction()
            }
            guard document.slot(named: "__glassPopup") != nil,
                  view.runtime.libraries?.libraries[GlassBindings.library.name] == GlassBindings.library else { return nil }
            return GlassBindings()
        }
    }()

    public convenience init(
        source: String, trust: GlassTrust = .app, frame: NSRect = NSRect(x: 0, y: 0, width: 800, height: 600),
        initialState: [String: GlassValue] = [:], appearance: GlassAppearance = .system,
        reduceMotion: Bool? = nil, onEvent: EventHandler? = nil
    ) throws {
        try self.init(document: GlassDocument(source: source, trust: trust), frame: frame, initialState: initialState,
                      appearance: appearance, reduceMotion: reduceMotion, onEvent: onEvent)
    }

    public convenience init(
        contentsOf url: URL, trust: GlassTrust = .app, frame: NSRect = NSRect(x: 0, y: 0, width: 800, height: 600),
        initialState: [String: GlassValue] = [:], appearance: GlassAppearance = .system,
        reduceMotion: Bool? = nil, onEvent: EventHandler? = nil
    ) throws {
        try self.init(document: GlassDocument(contentsOf: url, trust: trust), frame: frame, initialState: initialState,
                      appearance: appearance, reduceMotion: reduceMotion, onEvent: onEvent)
    }

    public init(
        document: GlassDocument, frame: NSRect = NSRect(x: 0, y: 0, width: 800, height: 600),
        initialState: [String: GlassValue] = [:], appearance: GlassAppearance = .system,
        reduceMotion: Bool? = nil, onEvent: EventHandler? = nil
    ) throws {
        try Self.validate(initialState, in: document.document)
        if document.trust == .app { try LiquidGlassMetalShaders.registerIfNeeded() }
        _ = Self.register
        self.document = document
        self.appearance = appearance
        self.reduceMotion = reduceMotion
        self.onEvent = onEvent
        let dark = appearance.dark
        var state = initialState
        state["__glassDark"] = .bool(dark)
        state["__glassReduced"] = .bool(reduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        var context = LoomUIContext(theme: dark ? GlassLibrary.darkTheme : GlassLibrary.lightTheme, localize: { $0 })
        context.libraries = document.libraries
        view = LoomView(document: document.document, context: context, initialState: state,
                        frame: frame, trust: document.trust)
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.routesKeys = true
        view.preservesTextSelectionOnThemeChange = true
        view.nativesFollowAncestorScale = true
        view.focusRingAppearance = (color: LoomTheme.rgb(0x3291ff), gap: 2)
        view.singleLineFieldInset = { $0.hasSuffix(".glassField") ? -2 : 8 }
        if document.trust == .app {
            view.refreshesChangedShadersOnly = true
            view.layerInput = { [weak view] _, element in
                guard let view else { return .zero }
                return view.plugin(GlassInteraction.self)?.layerInput(view, element) ?? .zero
            }
            view.nativeGesture = { [weak view] element, action, sample in
                guard let view, let driver = view.plugin(GlassInteraction.self) else { return false }
                return driver.gesture(sample, on: element, action: action, in: view)
            }
        }
        view.onEmit = { [weak self] event, values in self?.onEvent?(event, values) }
        render()
        try validateIDs()
        appearanceObservation = NSApp?.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in self?.updateAppearance() }
        }
        motionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.updateAppearance() }
            }
    }

    deinit {
        if let motionObserver { NSWorkspace.shared.notificationCenter.removeObserver(motionObserver) }
    }

    private func updateAppearance() {
        let dark = appearance.dark
        let reduce = reduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let darkChanged = view.runtime.value(of: "__glassDark")?.isTruthy != dark
        let reduceChanged = view.runtime.value(of: "__glassReduced")?.isTruthy != reduce
        guard darkChanged || reduceChanged else { return }
        view.performPresentationUpdate {
            if darkChanged {
                view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                view.runtime.set("__glassDark", .bool(dark))
                view.replaceTheme(dark ? GlassLibrary.darkTheme : GlassLibrary.lightTheme)
            }
            if reduceChanged {
                view.runtime.set("__glassReduced", .bool(reduce))
            }
            view.updateNow()
        }
        if view.hasPendingUpdate { view.updateNow() }
    }

    // didRender may have measured an anchor or created a control. Consume its
    // presentation data before a synchronous caller inspects the view tree.
    private func render() {
        view.updateNow()
        if view.hasPendingUpdate { view.updateNow() }
    }

    private static func validate(_ name: String, in document: Document) throws {
        guard !name.hasPrefix("__glass"), document.slot(named: name) != nil else {
            throw GlassScreenError.unknownState(name)
        }
    }

    private static func validate(_ values: [String: GlassValue], in document: Document) throws {
        for name in values.keys { try validate(name, in: document) }
    }

    /// Checks dynamic controls too, such as rows added after the first render.
    public func validateIDs() throws {
        let invalid = view.trust == .app
            ? view.plugin(GlassInteraction.self)?.invalidID
            : view.plugin(GlassBindings.self)?.invalidID
        if let id = invalid {
            throw GlassScreenError.invalidID(id)
        }
    }

    public func value(_ name: String) -> GlassValue? {
        guard !name.hasPrefix("__glass") else { return nil }
        return view.runtime.value(of: name)
    }

    /// Validate all names before applying any writes. Submit a single view update.
    public func set(_ values: [String: GlassValue]) throws {
        try Self.validate(values, in: document.document)
        for (name, value) in values { view.runtime.set(name, value) }
        if view.hasPendingUpdate { render() }
        try validateIDs()
    }

    public func set(_ name: String, _ value: GlassValue) throws {
        try Self.validate(name, in: document.document)
        view.runtime.set(name, value)
        if view.hasPendingUpdate { render() }
        try validateIDs()
    }

    /// Invoke an 'on name(...)' handler declared by the screen.
    @discardableResult
    public func send(_ name: String, _ arguments: [GlassValue] = []) -> Bool {
        let handled = view.handle(name, arguments)
        if handled && view.hasPendingUpdate { view.updateNow() }
        return handled
    }
}
