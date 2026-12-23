import AppKit
import Metal
import QuartzCore
import LoomCore

/// Optional GPU inputs for a trusted layer effect. One instance belongs
/// to a single layer. Every draw uses the same command buffer as the fragment.
/// The current texture may be overwritten in place when the capture changes.
@_spi(LoomTools) public protocol LoomShaderInputFilter: AnyObject {
    func prepare(buffer: MTLCommandBuffer, current: MTLTexture, previous: MTLTexture,
                 capture: Int, uniforms: [Float]) -> [MTLTexture]
}

@_spi(LoomTools) public typealias LoomTransitionFilter = LoomShaderInputFilter

private struct LoomShaderInputs {
    var name = ""
    var filter: LoomShaderInputFilter?

    mutating func prepare(_ effect: String, buffer: MTLCommandBuffer, current: MTLTexture?,
                          previous: MTLTexture?, capture: Int, uniforms: [Float]) -> [MTLTexture] {
        if name != effect {
            filter = LoomShaders.inputFactories[effect]?()
            name = effect
        }
        guard let current else { return [] }
        let sameSize = previous?.width == current.width && previous?.height == current.height
        let prior = sameSize ? (previous ?? current) : current
        let extra = filter?.prepare(buffer: buffer, current: current, previous: prior,
                                    capture: capture, uniforms: uniforms) ?? []
        return LoomShaders.transitionEffects.contains(effect) ? [prior] + extra : extra
    }
}

public final class LoomShaders {
    static var live = 0
    private static var refreshScheduled = false
    public static var ignoresVisibility = false
    public static var allowsDocumentPrograms = true
    public internal(set) static var drawCount = 0
    private static var instance: LoomShaders?
    private static var pendingBundles: [Bundle] = []
    private static var pendingSources: [String] = []
    fileprivate static var transitionEffects = Set<String>()
    fileprivate static var startsOnPreviousPage = [String: ([Float]) -> Bool]()
    fileprivate static var inputFactories = [String: () -> LoomShaderInputFilter]()

    // Only trusted effects which read multiple levels need the extra storage.
    // Evaluate against packed arguments so a flat variant can skip the chain.
    fileprivate static var mipmappedInputs = [String: ([Float]) -> Bool]()

    fileprivate static var sRGBInputs = Set<String>()
    fileprivate static var liveInputs = Set<String>()
    fileprivate static var drawsOnMount = Set<String>()
    fileprivate static var trailingVectors = [String: Int]()

    private static func setTrailingVectors(_ count: Int, for name: String) throws {
        guard (0...32).contains(count) else {
            throw NSError(domain: "LoomShaders", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Expected 0...32 trailing vectors for \(name)"])
        }
        trailingVectors[name] = count
    }

    /// Inputs for an ordinary layer start at texture(1). Unlike a transition
    /// these effects never retain a previous page. Web colour effects can opt
    /// into sRGB for the entire pass, including capture, swatches and output.
    /// A trusted shader can append a fixed array of float4s to LoomUniforms.
    /// Pass the last argument as [args7, v0, v1, ...]. Missing vectors are
    /// zero, so the same effect still accepts the normal eight arguments.
    @_spi(LoomTools)
    public static func registerBackdrop(_ name: String, sRGB: Bool = false, liveInput: Bool = false,
        drawsOnMount: Bool = false, trailingVectors: Int = 0, mipmapped: @escaping ([Float]) -> Bool = { _ in true },
        filter: ((MTLLibrary) throws -> (() -> LoomShaderInputFilter))? = nil) throws {
        try setTrailingVectors(trailingVectors, for: name)
        if sRGB { sRGBInputs.insert(name) } else { sRGBInputs.remove(name) }
        if liveInput { liveInputs.insert(name) } else { liveInputs.remove(name) }
        if drawsOnMount { self.drawsOnMount.insert(name) } else { self.drawsOnMount.remove(name) }
        mipmappedInputs[name] = mipmapped
        guard shared.device != nil, let filter else { return }
        guard !transitionEffects.contains(name),
              let source = shared.libraries.first(where: { $0.makeFunction(name: name) != nil }) else {
            throw NSError(domain: "LoomShaders", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Unknown layer effect \(name)"])
        }
        inputFactories[name] = try filter(source)
    }

    fileprivate static func prepareMipmaps(_ texture: MTLTexture?, in buffer: MTLCommandBuffer) -> Bool {
        guard let texture, texture.mipmapLevelCount > 1 else { return true }
        guard let blit = buffer.makeBlitCommandEncoder() else { return false }
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        return true
    }

    /// Host-defined inputs at texture(2...) after the current and previous
    /// pages. A factory can compile its kernels once from the same library.
    /// Opt into a cover-only first frame when the effect is installed before
    /// the page change and its initial arguments leave that page unmodified.
    @_spi(LoomTools)
    public static func registerTransitionFilter(_ name: String, trailingVectors: Int = 0,
        startsOnPreviousPage: (([Float]) -> Bool)? = nil,
        make: (MTLLibrary) throws -> (() -> LoomTransitionFilter)) throws {
        try setTrailingVectors(trailingVectors, for: name)
        guard shared.device != nil else { return }
        guard transitionEffects.contains(name),
              let source = shared.libraries.first(where: { $0.makeFunction(name: name) != nil }) else {
            throw NSError(domain: "LoomShaders", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Unknown transition \(name)"])
        }
        inputFactories[name] = try make(source)
        Self.startsOnPreviousPage[name] = startsOnPreviousPage
    }

    static var shared: LoomShaders {
        if let s = instance { return s }
        let s = LoomShaders()
        instance = s
        return s
    }

    let device: MTLDevice?
    let queue: MTLCommandQueue?
    private var libraries: [MTLLibrary] = []
    private var loaded: Set<String> = []
    private var vertex: MTLFunction?
    private var pipelines: [String: MTLRenderPipelineState] = [:]
    private var missing: Set<String> = []
    private var documentLibraries: [Int: MTLLibrary] = [:] {
        didSet { if documentLibraries.count > LoomShaders.maxDocumentLibraries { evict() } }
    }
    private var libraryOrder: [Int] = []
    static let maxDocumentLibraries = 16
    private var compiling: [Int: [() -> Void]] = [:]
    private(set) var failures: [Int: String] = [:]
    var tripped: Set<String> = []
    private(set) lazy var placeholder: MTLTexture? = {
        guard let device = device else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        d.usage = .shaderRead
        return device.makeTexture(descriptor: d)
    }()
    let states = LoomShaderSet()

    private init() {
        device = MTLCreateSystemDefaultDevice()
        queue = device?.makeCommandQueue()
        if let bundle = LoomShaders.builtinBundle() { load(bundle) }
        if !libraries.contains(where: { $0.makeFunction(name: "loom_shader_vertex") != nil }) {
            loadBuiltinSource()
        }
        vertex = libraries.lazy.compactMap { $0.makeFunction(name: "loom_shader_vertex") }.first
        for b in LoomShaders.pendingBundles { load(b) }
        LoomShaders.pendingBundles = []
        for src in LoomShaders.pendingSources { _ = try? compileSource(src) }
        LoomShaders.pendingSources = []
    }

    public static var isAvailable: Bool { shared.device != nil && shared.vertex != nil }

    public static func register(bundle: Bundle) {
        if let s = instance { s.load(bundle) } else { pendingBundles.append(bundle) }
    }

    public static func register(source: String) throws {
        try register(source: source, transitionEffects: [])
    }

    /// A trusted transition fragment receives the layer before the change at
    /// texture(1) and its current contents at texture(0). Outside a transition
    /// both bindings use the same texture. Regular effects pay no copy cost.
    public static func register(source: String, transitionEffects: Set<String>) throws {
        if let s = instance {
            try s.compileSource(source)
        } else {
            pendingSources.append(source)
        }
        Self.transitionEffects.formUnion(transitionEffects)
    }

    @discardableResult
    private func compileSource(_ source: String) throws -> MTLLibrary? {
        guard let device = device else { return nil }
        let full = source.contains("LOOM_SHADER_HEADER") ? source : (LoomShaderCode.header + "\n" + source)
        let options = MTLCompileOptions()
        options.fastMathEnabled = true
        let library = try device.makeLibrary(source: full, options: options)
        libraries.insert(library, at: 0)
        missing.removeAll()
        if vertex == nil { vertex = library.makeFunction(name: "loom_shader_vertex") }
        return library
    }

    private func loadBuiltinSource() {
        _ = try? compileSource(LoomShaders.builtinFallbackSource)
    }

    private func load(_ bundle: Bundle) {
        guard let device = device, !loaded.contains(bundle.bundlePath) else { return }
        loaded.insert(bundle.bundlePath)
        if let library = try? device.makeDefaultLibrary(bundle: bundle) {
            libraries.insert(library, at: 0)
            missing.removeAll()
            return
        }
        let shaderURL = bundle.resourceURL?.appendingPathComponent("Shaders/LoomShaders.metal")
        if let url = shaderURL, let raw = try? String(contentsOf: url, encoding: .utf8) {
            let cleaned = raw.replacingOccurrences(of: "#include \"LoomShaderHeader.metal\"", with: "")
            _ = try? compileSource(cleaned)
        }
    }

    static func builtinBundle() -> Bundle? {
        let name = "Loom_LoomUI.bundle"
        var candidates: [URL] = []
        if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent(name)) }
        candidates.append(Bundle.main.bundleURL.appendingPathComponent(name))
        let own = Bundle(for: LoomShaders.self)
        if let r = own.resourceURL { candidates.append(r.appendingPathComponent(name)) }
        candidates.append(own.bundleURL.deletingLastPathComponent().appendingPathComponent(name))
        if let exe = Bundle.main.executableURL { candidates.append(exe.deletingLastPathComponent().appendingPathComponent(name)) }
        for url in candidates {
            if let b = Bundle(url: url) { return b }
        }
        return nil
    }

    static func library(for meta: LoomRecord, shaders: [LoomShaderInfo], ready: @escaping () -> Void) -> Int? {
        guard allowsDocumentPrograms else { return nil }
        let s = shared
        guard let device = s.device else { return nil }
        let program = LoomShaderCode.program(shaders)
        var h = Hasher()
        h.combine(program)
        let key = h.finalize()
        if s.documentLibraries[key] != nil {
            s.libraryOrder.removeAll { $0 == key }
            s.libraryOrder.append(key)
            return key
        }
        if s.failures[key] != nil { return key }
        s.libraryOrder.append(key)
        if s.compiling[key] != nil {
            s.compiling[key]?.append(ready)
            return key
        }
        if let encoded = meta["shaderLibrary"]?.text, let data = Data(base64Encoded: encoded) {
            let dispatch = data.withUnsafeBytes { DispatchData(bytes: $0) }
            if let library = try? device.makeLibrary(data: dispatch as __DispatchData) {
                s.documentLibraries[key] = library
                return key
            }
        }
        s.compiling[key] = [ready]
        let options = MTLCompileOptions()
        options.fastMathEnabled = true
        device.makeLibrary(source: program, options: options) { library, error in
            DispatchQueue.main.async {
                let s = LoomShaders.shared
                if let library { s.documentLibraries[key] = library } else { s.failures[key] = error?.localizedDescription ?? "compile failed" }
                let waiting = s.compiling.removeValue(forKey: key) ?? []
                if library != nil { waiting.forEach { $0() } }
            }
        }
        return key
    }

    private func evict() {
        while documentLibraries.count > LoomShaders.maxDocumentLibraries, let oldest = libraryOrder.first {
            libraryOrder.removeFirst()
            guard documentLibraries[oldest] != nil else { continue }
            documentLibraries[oldest] = nil
            let prefix = "\(oldest):"
            pipelines = pipelines.filter { !$0.key.hasPrefix(prefix) }
            missing = missing.filter { !$0.hasPrefix(prefix) }
        }
    }

    public static func compileError(_ document: Document, file: String = "screen.loom") -> (message: String, line: Int, column: Int)? {
        let shaders = LoomShaderCode.shaders(in: document.meta)
        guard allowsDocumentPrograms, !shaders.isEmpty, let device = MTLCreateSystemDefaultDevice() else { return nil }
        do {
            _ = try device.makeLibrary(source: LoomShaderCode.program(shaders, file: file), options: nil)
            return nil
        } catch {
            let log = "\(error)"
            if let e = LoomShaderCode.firstError(log, file: file) { return ("Metal: " + e.message, e.line, e.column) }
            return ("Metal: " + String(log.prefix(400)), shaders[0].line, 1)
        }
    }

    /// Build an expensive trusted effect off the rendering path, before a
    /// pointer event starts its clock. A cache miss can still render normally.
    public static func prewarm(_ names: [String]) {
        let s = shared
        guard let device = s.device, let vertex = s.vertex else { return }
        for name in names where s.pipelines[name] == nil {
            guard let fragment = s.libraries.lazy.compactMap({ $0.makeFunction(name: name) }).first else { continue }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            device.makeRenderPipelineState(descriptor: descriptor) { pipeline, _ in
                guard let pipeline else { return }
                DispatchQueue.main.async {
                    let shaders = LoomShaders.shared
                    if shaders.pipelines[name] == nil { shaders.pipelines[name] = pipeline }
                }
            }
        }
    }

    /// Prepare visible, still child effects while the triggering task is pending.
    /// Preparing one per frame avoids a group of synchronous GPU readbacks at
    /// the first transition frame. Any intervening draw invalidates its image.
    public static func prepareTransition(in view: NSView) {
        guard let root = view.layer, let window = view.window, window.isVisible else { return }
        var delay = 0.06
        for state in shared.states.all where state.window === window && !state.animated {
            guard let owner = state.owner, !owner.isHidden, owner.opacity > 0,
                  root.bounds.intersects(owner.convert(owner.bounds, to: root)) else { continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak state] in
                state?.warmCover()
            }
            delay += 1.0 / 60
        }
    }

    public static func hasPipeline(_ name: String) -> Bool {
        shared.pipeline(name) != nil
    }

    func pipeline(_ name: String, library key: Int? = nil) -> MTLRenderPipelineState? {
        let cacheKey = key.map { "\($0):\(name)" } ?? name
        if let p = pipelines[cacheKey] { return p }
        guard !missing.contains(cacheKey), let device = device, let vertex = vertex else { return nil }
        if key != nil, documentLibraries[key!] == nil { return nil }
        let own = key.flatMap { documentLibraries[$0]?.makeFunction(name: name) }
        if key != nil && own == nil { return pipeline(name, library: nil) }
        let fragment = own ?? libraries.lazy.compactMap { $0.makeFunction(name: name) ?? $0.makeFunction(name: "loom_" + name) }.first
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = vertex
        d.fragmentFunction = fragment
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard fragment != nil, let p = try? device.makeRenderPipelineState(descriptor: d) else {
            missing.insert(cacheKey)
            return nil
        }
        pipelines[cacheKey] = p
        return p
    }

    func makeTexture(width: Int, height: Int, renderTarget: Bool = false, mipmapped: Bool = false) -> MTLTexture? {
        guard let device = device else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: mipmapped)
        d.usage = renderTarget ? [.shaderRead, .renderTarget] : .shaderRead
        d.storageMode = device.loomUnifiedMemory ? .shared : .managed
        return device.makeTexture(descriptor: d)
    }

    static func readBack(_ texture: MTLTexture?, space: CGColorSpace = LoomRasterSpace.sRGB) -> CGImage? {
        guard let t = texture, let queue = shared.queue, let buffer = queue.makeCommandBuffer() else { return nil }
        if t.storageMode == .managed, let blit = buffer.makeBlitCommandEncoder() {
            blit.synchronize(resource: t)
            blit.endEncoding()
        }
        buffer.commit()
        buffer.waitUntilCompleted()
        guard let ctx = LoomRasterSpace.context(width: t.width, height: t.height, space: space), let data = ctx.data else { return nil }
        t.getBytes(data, bytesPerRow: ctx.bytesPerRow, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
        return ctx.makeImage()
    }

    static func refresh() {
        guard let s = instance else { return }
        autoreleasepool {
            for state in s.states.all { state.refresh() }
        }
    }

    private static var captureScheduled = false

    static func scheduleCaptures() {
        guard !captureScheduled else { return }
        captureScheduled = true
        DispatchQueue.main.async {
            captureScheduled = false
            guard let s = instance else { return }
            autoreleasepool {
                let states = s.states.all.sorted { $0.nestingDepth > $1.nestingDepth }
                for state in states { state.prepareCapture() }
                CATransaction.flush()
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                for state in states { state.captureIfNeeded() }
                CATransaction.commit()
            }
        }
    }

    static func contentsChanged() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async {
            refreshScheduled = false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            refresh()
            CATransaction.commit()
        }
    }

    public static func renderImage(_ name: String, content: CGImage?, size: CGSize, scale: CGFloat, args: [Value] = [], time: Double = 0, theme: LoomTheme = .light, library: Int? = nil) -> CGImage? {
        renderPacked(name, content: content, size: size, scale: scale, packedArgs: LoomShaderState.pack(args, theme: theme, effect: name), time: time, library: library)?()
    }

    static func renderPacked(_ name: String, content: CGImage?, size: CGSize, scale: CGFloat, packedArgs: [Float], time: Double = 0, library: Int? = nil, captured: MTLTexture? = nil, previous: MTLTexture? = nil, space: CGColorSpace = LoomRasterSpace.sRGB, layerInput: SIMD4<Float> = .zero) -> (() -> CGImage?)? {
        let s = shared
        guard let device = s.device, let queue = s.queue, let pipeline = s.pipeline(name, library: library) else { return nil }
        let pw = Int((size.width * scale).rounded(.up)), ph = Int((size.height * scale).rounded(.up))
        guard pw > 0, ph > 0 else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: pw, height: ph, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = device.loomUnifiedMemory ? .shared : .managed
        guard let target = device.makeTexture(descriptor: d) else { return nil }
        var input = captured
        if let content = content, let ctx = LoomRasterSpace.context(width: pw, height: ph, space: space) {
            ctx.draw(content, in: CGRect(x: 0, y: 0, width: pw, height: ph))
            input = s.makeTexture(width: pw, height: ph, mipmapped: mipmappedInputs[name]?(packedArgs) == true)
            if let data = ctx.data { input?.replace(region: MTLRegionMake2D(0, 0, pw, ph), mipmapLevel: 0, withBytes: data, bytesPerRow: ctx.bytesPerRow) }
        }
        var uniforms = LoomShaderState.uniforms(size: size, scale: scale, time: Float(time), args: packedArgs)
        guard let buffer = queue.makeCommandBuffer(), prepareMipmaps(input, in: buffer) else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        var shaderInputs = LoomShaderInputs()
        let inputs = Self.transitionEffects.contains(name) || Self.inputFactories[name] != nil
            ? shaderInputs.prepare(name, buffer: buffer, current: input ?? s.placeholder, previous: previous,
                                 capture: 0, uniforms: uniforms) : []
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: uniforms.count * MemoryLayout<Float>.size, index: 0)
        if LoomShaders.liveInputs.contains(name) {
            var localInput = layerInput
            encoder.setFragmentBytes(&localInput, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        }
        encoder.setFragmentTexture(input ?? s.placeholder, index: 0)
        for (i, texture) in inputs.enumerated() { encoder.setFragmentTexture(texture, index: i+1) }
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        if !device.loomUnifiedMemory, let blit = buffer.makeBlitCommandEncoder() {
            blit.synchronize(resource: target)
            blit.endEncoding()
        }
        buffer.commit()
        return {
            buffer.waitUntilCompleted()
            guard buffer.status == .completed, let ctx = LoomRasterSpace.context(width: pw, height: ph, space: space),
                  let data = ctx.data else { return nil }
            target.getBytes(data, bytesPerRow: ctx.bytesPerRow, from: MTLRegionMake2D(0, 0, pw, ph), mipmapLevel: 0)
            return ctx.makeImage()
        }
    }

    static func beginSnapshot(scale: CGFloat) -> () -> Void {
        guard let s = instance else { return {} }
        var overlays: [CALayer] = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let ordered = s.states.all.sorted { $0.nestingDepth > $1.nestingDepth }
        for state in ordered {
            if let overlay = state.prepareSnapshotOverlay(scale: scale)?() {
                overlays.append(overlay)
            }
        }
        CATransaction.commit()
        return {
            guard !overlays.isEmpty else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for overlay in overlays { overlay.removeFromSuperlayer() }
            CATransaction.commit()
        }
    }

    private static let builtinFallbackSource = """
    struct LoomVertexOut {
        float4 position [[position]];
    };
    vertex LoomVertexOut loom_shader_vertex(uint vid [[vertex_id]]) {
        float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
        LoomVertexOut out;
        out.position = float4(corners[vid], 0, 1);
        return out;
    }
    LOOM_COLOR_EFFECT(loom_identity) { return color; }
    LOOM_COLOR_EFFECT(loom_grayscale) {
        half amount = half(clamp(u.args[0].x, 0.0, 1.0));
        half g = dot(color.rgb, half3(0.2126h, 0.7152h, 0.0722h));
        return half4(mix(color.rgb, half3(g), amount), color.a);
    }
    LOOM_COLOR_EFFECT(loom_tint) {
        half4 tint = loom_color(u.args[0]);
        half amount = half(clamp(loom_arg(u, 1, 1.0), 0.0, 1.0));
        return half4(mix(color.rgb, tint.rgb * color.a, amount), color.a);
    }
    LOOM_COLOR_EFFECT(loom_shimmer) {
        float period = loom_arg(u, 2, 1.6);
        float width = loom_arg(u, 1, 0.35);
        half4 highlight = u.args[0].w > 0 ? loom_color(u.args[0]) : half4(1);
        float slant = 0.3;
        float x = (position.x + position.y * slant) / max(1.0, u.size.x + u.size.y * slant);
        float t = fract(u.time / period) * (1.0 + 2.0 * width) - width;
        float k = 1.0 - smoothstep(0.0, width, abs(x - t));
        half3 rgb = min(color.rgb + highlight.rgb * half(k * 0.6) * color.a, half3(color.a));
        return half4(rgb, color.a);
    }
    LOOM_DISTORTION_EFFECT(loom_wave) {
        float amplitude = loom_arg(u, 0, 4.0);
        float wavelength = loom_arg(u, 1, 40.0);
        float speed = loom_arg(u, 2, 2.0);
        return position + float2(0, sin(position.x / wavelength * 6.2831853 + u.time * speed) * amplitude);
    }
    LOOM_LAYER_EFFECT(loom_ripple) {
        float2 origin = u.args[0].z > 0 ? u.args[0].xy : u.size * 0.5;
        float amplitude = loom_arg(u, 1, 12.0);
        float frequency = loom_arg(u, 2, 15.0);
        float decay = loom_arg(u, 3, 8.0);
        float speed = loom_arg(u, 4, 1200.0);
        float period = loom_arg(u, 5, 1.2);
        float elapsed = fmod(u.time, period);
        float distance = length(position - origin);
        float delay = distance / speed;
        float t = max(0.0, elapsed - delay);
        float rippleAmount = amplitude * sin(frequency * t) * exp(-decay * t);
        float2 n = distance > 0 ? normalize(position - origin) : float2(0);
        float2 newPosition = position + rippleAmount * n;
        half4 color = layer.sample(newPosition);
        color.rgb += 0.3h * half(rippleAmount / amplitude) * color.a;
        return half4(clamp(color.rgb, half3(0), half3(color.a)), color.a);
    }
    LOOM_LAYER_EFFECT(loom_pixellate) {
        float cell = loom_arg(u, 0, 6.0);
        float2 p = (floor(position / cell) + 0.5) * cell;
        return layer.sample(p);
    }
    LOOM_FILL(loom_aurora) {
        float2 uv = position / max(u.size, float2(1));
        float t = u.time * loom_arg(u, 3, 0.4);
        half4 a = u.args[0].w > 0 ? loom_color(u.args[0]) : half4(0.36h, 0.32h, 0.96h, 1.0h);
        half4 b = u.args[1].w > 0 ? loom_color(u.args[1]) : half4(0.85h, 0.30h, 0.75h, 1.0h);
        half4 c = u.args[2].w > 0 ? loom_color(u.args[2]) : half4(0.20h, 0.70h, 0.95h, 1.0h);
        float w1 = 0.5 + 0.5 * sin(uv.x * 3.1 + t * 1.3 + sin(uv.y * 2.3 + t));
        float w2 = 0.5 + 0.5 * sin(uv.y * 3.7 - t * 0.9 + sin(uv.x * 1.9 - t * 1.1));
        half4 m = mix(a, b, half(w1));
        return mix(m, c, half(w2 * 0.6));
    }
    LOOM_LAYER_EFFECT(loom_glow) {
        half4 glow = u.args[0].w > 0 ? loom_color(u.args[0]) : half4(1);
        float radius = clamp(loom_arg(u, 1, 6.0), 1.0, 24.0);
        float strength = clamp(loom_arg(u, 2, 0.8), 0.0, 2.0);
        half4 color = layer.sample(position);
        float a = 0;
        float total = 0;
        for (int ring = 1; ring <= 3; ring++) {
            float r = radius * float(ring) / 3.0;
            float w = 1.0 - float(ring - 1) * 0.3;
            for (int i = 0; i < 12; i++) {
                float angle = (float(i) + float(ring) * 0.5) * 0.5235988;
                a += float(layer.sample(position + float2(cos(angle), sin(angle)) * r).a) * w;
                total += w;
            }
        }
        half halo = half(min(1.0, a / total * strength * 1.5));
        return color + glow * (halo * (1.0h - color.a));
    }
    LOOM_COLOR_EFFECT(loom_noise) {
        float amount = clamp(loom_arg(u, 0, 0.08), 0.0, 1.0);
        float2 cell = floor(position * u.scale);
        float n = fract(sin(dot(cell + floor(u.time * 24.0), float2(12.9898, 78.233))) * 43758.5453) - 0.5;
        half3 rgb = clamp(color.rgb + half(n * amount) * color.a, half3(0), half3(color.a));
        return half4(rgb, color.a);
    }
    LOOM_FILL(loom_gradient) {
        half4 a = u.args[0].w > 0 ? loom_color(u.args[0]) : half4(0.36h, 0.32h, 0.96h, 1.0h);
        half4 b = u.args[1].w > 0 ? loom_color(u.args[1]) : half4(0.85h, 0.30h, 0.75h, 1.0h);
        float angle = loom_arg(u, 2, 90.0) * 0.0174533;
        float2 uv = position / max(u.size, float2(1)) - 0.5;
        float k = clamp(dot(uv, float2(sin(angle), -cos(angle))) + 0.5, 0.0, 1.0);
        return mix(a, b, half(k));
    }
    """
}

final class LoomShaderSet {
    private struct Entry {
        weak var state: LoomShaderState?
    }
    private var entries: [ObjectIdentifier: Entry] = [:]

    func add(_ s: LoomShaderState) { entries[ObjectIdentifier(s)] = Entry(state: s) }

    func remove(_ s: LoomShaderState) { entries[ObjectIdentifier(s)] = nil }

    var all: [LoomShaderState] {
        let live = entries.values.compactMap { $0.state }
        if live.count != entries.count { entries = entries.filter { $0.value.state != nil } }
        return live
    }

    var isEmpty: Bool { !entries.values.contains { $0.state != nil } }
}

final class LoomShaderMetalLayer: CAMetalLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomShaderSource: CALayer {
    weak var owner: LoomLayer?
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomShaderState {
    let source = LoomShaderSource()
    private let canvas = LoomShaderSource()
    private var renderer: CARenderer?
    let metal = LoomShaderMetalLayer()
    weak var owner: LoomLayer?
    var name = ""
    var library: Int?
    var budget: Double = 0.008
    private var overBudget = 0
    var args: [Float] = Array(repeating: 0, count: 32)
    private var packScratch: [Float] = []
    var fill = false
    var animated = false
    var contents: Any?
    var background: CGColor?
    var borderWidth: CGFloat = 0
    private var texture: MTLTexture?
    private var useSRGB = false
    private var mipmapped = false
    private var mipmapCapture = -1
    private var signature: Int?
    private var drawnSize = CGSize.zero
    private var needsDraw = true
    private var dynamic = false
    private var needsCapture = false
    fileprivate var firstFrameCover: CALayer?
    private(set) var previousTexture: MTLTexture?
    private var shaderInputs = LoomShaderInputs()
    private var warmImage: CGImage?
    private var nestedOutput: CALayer?
    private var nestedTexture: MTLTexture?
    var holdsTexture: Bool { texture != nil }
    private let start = CACurrentMediaTime()
    private var pausedAt: Double?
    private var offset: Double = 0

    init(owner: LoomLayer) {
        self.owner = owner
        source.owner = owner
        source.anchorPoint = .zero
        canvas.anchorPoint = .zero
        canvas.isGeometryFlipped = false
        source.isGeometryFlipped = true
        metal.anchorPoint = .zero
        metal.pixelFormat = .bgra8Unorm
        metal.isOpaque = false
        metal.framebufferOnly = true
        metal.presentsWithTransaction = true
        if #available(macOS 10.13.2, *) { metal.maximumDrawableCount = 3 }
        metal.colorspace = LoomRasterSpace.sRGB
        metal.device = LoomShaders.shared.device
        metal.isHidden = true
        LoomShaders.live += 1
        LoomShaders.shared.states.add(self)
    }

    deinit {
        LoomShaders.live -= 1
        inputView?.inputShaders.remove(self)
        LoomShaders.shared.states.remove(self)
        LoomShaderTicker.shared.remove(self)
    }

    private static func packColor(_ v: Value, theme: LoomTheme, space: CGColorSpace) -> SIMD4<Float> {
        let ref = ColorRef(v)
        if space === LoomRasterSpace.sRGB, case let .rgba(rgba) = ref {
            return SIMD4(
                Float((rgba >> 24) & 0xff) / 255,
                Float((rgba >> 16) & 0xff) / 255,
                Float((rgba >> 8) & 0xff) / 255,
                Float(rgba & 0xff) / 255
            )
        }
        let c = theme.color(ref, default: "clear")
        let srgb = c.converted(to: space, intent: .defaultIntent, options: nil) ?? c
        let comps = srgb.components ?? []
        if comps.count >= 4 {
            return SIMD4(Float(comps[0]), Float(comps[1]), Float(comps[2]), Float(comps[3]))
        } else if comps.count == 2 {
            return SIMD4(Float(comps[0]), Float(comps[0]), Float(comps[0]), Float(comps[1]))
        }
        return .zero
    }

    static func pack(_ values: [Value], into out: inout [Float], theme: LoomTheme,
                     space: CGColorSpace = LoomRasterSpace.sRGB, effect: String = "") {
        let extra = LoomShaders.trailingVectors[effect] ?? 0
        let total = 32 + 4 * extra
        if out.count != total {
            out = [Float](repeating: 0, count: total)
        } else {
            out.withUnsafeMutableBufferPointer { buf in
                buf.update(repeating: 0)
            }
        }
        @inline(__always)
        func writeSlot(_ i: Int, _ v: Value) {
            let base = i * 4
            switch v {
            case .int, .double, .bool:
                out[base] = Float(v.asDouble ?? 0)
            case let .list(items):
                let n = min(items.count, 4)
                for j in 0..<n { out[base + j] = Float(items[j].asDouble ?? 0) }
            case .string:
                let rgba = packColor(v, theme: theme, space: space)
                out[base] = rgba.x
                out[base + 1] = rgba.y
                out[base + 2] = rgba.z
                out[base + 3] = rgba.w
            default:
                break
            }
        }
        if extra > 0, values.count == 8, let vectors = values[7].asList, vectors.first?.asList != nil {
            for i in 0..<7 { writeSlot(i, values[i]) }
            let tailCount = min(vectors.count, 1 + extra)
            for j in 0..<tailCount { writeSlot(7 + j, vectors[j]) }
        } else {
            let count = min(values.count, 8 + extra)
            for i in 0..<count { writeSlot(i, values[i]) }
        }
    }

    static func pack(_ values: [Value], theme: LoomTheme, space: CGColorSpace = LoomRasterSpace.sRGB,
                     effect: String = "") -> [Float] {
        var out: [Float] = []
        pack(values, into: &out, theme: theme, space: space, effect: effect)
        return out
    }

    static func uniforms(size: CGSize, scale: CGFloat, time: Float, args: [Float]) -> [Float] {
        [Float(size.width), Float(size.height), time, Float(scale)] + args
    }

    static func name(of v: Value) -> String {
        if case let .record(r) = v { return r["value"]?.text ?? "" }
        return v.text
    }

    func recordGPUTime(_ seconds: Double) {
        guard seconds > 0 else { return }
        if seconds > budget { overBudget += 1 } else { overBudget = 0 }
        guard overBudget >= 3, let owner else { return }
        LoomShaders.shared.tripped.insert(trippedKey)
        owner.endShading()
    }

    var trippedKey: String { "\(library ?? 0):\(name)" }

    func update(_ v: Value, theme: LoomTheme, bounded: Bool = false) {
        var name = ""
        var values: [Value] = []
        var animated = false
        var fill = false
        switch v {
        case let .string(s): name = s
        case let .record(r):
            name = r["value"]?.text ?? ""
            values = r["args"]?.asList ?? []
            animated = r["animated"]?.isTruthy ?? false
            fill = r["fill"]?.isTruthy ?? false
        default: break
        }
        let srgb = !bounded && LoomShaders.sRGBInputs.contains(name)
        LoomShaderState.pack(values, into: &packScratch, theme: theme,
                             space: fill || srgb ? LoomRasterSpace.sRGB : displaySpace, effect: name)
        if bounded {
            let m = LoomShaderCode.maxUntrustedArgument
            for i in packScratch.indices {
                let x = packScratch[i]
                packScratch[i] = x.isFinite ? max(-m, min(m, x)) : 0
            }
        }
        let wantsMipmaps = !bounded && !fill && LoomShaders.mipmappedInputs[name]?(packScratch) == true
        if mipmapped != wantsMipmaps || useSRGB != srgb {
            useSRGB = srgb
            mipmapped = wantsMipmaps
            texture = nil
            renderer = nil
            signature = nil
            needsDraw = true
        }
        if name != self.name || packScratch != args || fill != self.fill {
            if draws > 0 { dynamic = true }
            self.name = name
            swap(&self.args, &packScratch)
            if fill != self.fill { signature = nil }
            self.fill = fill
            needsDraw = true
        }
        if animated != self.animated {
            self.animated = animated
            if animated { LoomShaderTicker.shared.add(self) } else { LoomShaderTicker.shared.remove(self) }
        }
    }

    weak var inputView: LoomView? {
        didSet {
            guard oldValue !== inputView else { return }
            oldValue?.inputShaders.remove(self)
            inputView?.inputShaders.add(self)
        }
    }

    private func sampleInput() -> SIMD4<Float> {
        guard let input = inputView?.layerInput, let element = owner?.owner else { return .zero }
        return input(name, element)
    }

    private var layerInput = SIMD4<Float>.zero

    func refresh(inputOnly: Bool = false) {
        guard let owner = owner else { return }
        let next = sampleInput()
        if layerInput != next {
            layerInput = next
            needsDraw = true
        } else if inputOnly {
            return
        }
        mirror(owner)
        if fill {
            if owner.bounds.size != drawnSize { needsDraw = true }
            if needsDraw { draw() }
            return
        }
        // A transition can install itself before the change. Its cover was
        // already captured at display scale. Present that exact image once,
        // then give the live page a separate render target on the next change.
        if signature == nil, draws == 0, !mipmapped, let previousTexture, firstFrameCover != nil,
           LoomShaders.startsOnPreviousPage[name]?(args) == true,
           previousTexture.width == Int((owner.bounds.width * owner.contentsScale).rounded(.up)),
           previousTexture.height == Int((owner.bounds.height * owner.contentsScale).rounded(.up)) {
            metal.colorspace = displaySpace
            texture = previousTexture
            defer { texture = nil }
            signature = currentSignature()
            needsCapture = false
            draw()
            return
        }
        if signature == nil || (needsDraw && texture == nil) || currentSignature() != signature {
            needsCapture = true
            if draws == 0, firstFrameCover == nil, LoomShaders.drawsOnMount.contains(name),
               let window, window.isVisible, let root = window.contentView?.layer {
                installInitialCover(in: root)
            }
            LoomShaders.scheduleCaptures()
            return
        }
        if needsDraw { draw() }
    }

    // CARenderer needs a committed layer tree. A freshly mounted surface
    // would otherwise show its foreground alone during that first commit.
    // Use the same fragment and arguments as the live layer until it draws.
    func installInitialCover(in root: CALayer) {
        guard draws == 0, firstFrameCover == nil, let owner, !owner.isHidden, owner.opacity > 0,
              root.bounds.intersects(owner.convert(owner.bounds, to: root)) else { return }
        firstFrameCover = prepareSnapshotOverlay(scale: owner.contentsScale)?()
    }

    func captureIfNeeded() {
        guard needsCapture, let owner = owner else { return }
        if pending(source) || (contents == nil && (owner as? TextLayer).map { $0.box != nil && !$0.hasGlyphs } == true) { return }
        guard capture() else { return }
        needsCapture = false
        signature = currentSignature()
        draw()
    }

    private func currentSignature() -> Int {
        var h = Hasher()
        hashOwn(into: &h)
        LoomShaderState.hash(source, into: &h)
        return h.finalize()
    }

    private func mirror(_ owner: LoomLayer) {
        if source.frame != owner.bounds { source.frame = owner.bounds }
        source.backgroundColor = background
        source.borderWidth = borderWidth
        source.borderColor = owner.borderColor
        source.cornerRadius = owner.cornerRadius
        source.loomCopyCornerCurve(from: owner)
        source.masksToBounds = owner.masksToBounds
        source.contents = contents
        source.contentsGravity = owner.contentsGravity
        source.contentsScale = owner.contentsScale
        source.contentsRect = owner.contentsRect
        source.contentsCenter = owner.contentsCenter
        let radius = fill ? owner.cornerRadius : 0
        if metal.cornerRadius != radius {
            metal.cornerRadius = radius
            metal.loomCopyCornerCurve(from: owner)
            metal.masksToBounds = radius > 0
        }
    }

    private func hashOwn(into h: inout Hasher) {
        h.combine(contents.map { ObjectIdentifier($0 as AnyObject) })
        h.combine(background.map { $0.components ?? [] } ?? [])
        h.combine(borderWidth)
        if let owner = owner {
            h.combine(owner.bounds.width)
            h.combine(owner.bounds.height)
            h.combine(owner.cornerRadius)
            h.combine(owner.masksToBounds)
            h.combine(owner.contentsScale)
        }
    }

    private static func hash(_ l: CALayer, into h: inout Hasher) {
        guard let subs = l.sublayers else { h.combine(0); return }
        h.combine(subs.count)
        for s in subs {
            h.combine(ObjectIdentifier(s))
            h.combine(s.frame.origin.x); h.combine(s.frame.origin.y); h.combine(s.frame.width); h.combine(s.frame.height)
            h.combine(s.isHidden)
            h.combine(s.opacity)
            h.combine(s.cornerRadius)
            h.combine(s.borderWidth)
            h.combine(s.contents.map { ObjectIdentifier($0 as AnyObject) })
            h.combine(s.backgroundColor.map { $0.components ?? [] } ?? [])
            if !CATransform3DIsIdentity(s.transform) { h.combine(s.transform.m11); h.combine(s.transform.m12); h.combine(s.transform.m21); h.combine(s.transform.m22); h.combine(s.transform.m41); h.combine(s.transform.m42) }
            if let shape = s as? CAShapeLayer { h.combine(shape.path.map { ObjectIdentifier($0) }) }
            if let live = s as? LiveTextLayer { h.combine(live.version) }
            if let g = s as? CAGradientLayer { h.combine((g.colors ?? []).count) }
            hash(s, into: &h)
        }
    }

    private func pending(_ l: CALayer) -> Bool {
        for s in l.sublayers ?? [] {
            if let t = s as? TextLayer, t.box != nil, !t.hasGlyphs, t.bounds.width > 0 { return true }
            if pending(s) { return true }
        }
        return false
    }

    static var keepsCaptures = false
    private(set) var lastCapture: CGImage?
    private(set) var captures = 0
    private(set) var draws = 0

    func prepareCapture(forCover: Bool = false) {
        guard needsCapture || forCover, let owner = owner else { return }
        let scale = owner.contentsScale
        let pw = Int((owner.bounds.width * scale).rounded(.up)), ph = Int((owner.bounds.height * scale).rounded(.up))
        let shaders = LoomShaders.shared
        guard pw > 0, ph > 0, pw <= 8192, ph <= 8192, let queue = shaders.queue else {
            texture = nil
            renderer = nil
            return
        }
        if texture == nil || texture!.width != pw || texture!.height != ph {
            texture = shaders.makeTexture(width: pw, height: ph, renderTarget: true, mipmapped: mipmapped)
        }
        let space = displaySpace
        if metal.colorspace !== space { metal.colorspace = space }
        if renderer == nil || renderer!.bounds.width != CGFloat(pw) || renderer!.bounds.height != CGFloat(ph) || rendererSpace !== space {
            rendererSpace = space
            renderer = texture.map { target in
                if #available(macOS 10.14, *) { return CARenderer(mtlTexture: target, options: [kCARendererColorSpace: space, kCARendererMetalCommandQueue: queue]) }
                return CARenderer(mtlTexture: target, options: [kCARendererColorSpace: space])
            }
            renderer?.layer = canvas
            renderer?.bounds = CGRect(x: 0, y: 0, width: pw, height: ph)
        }
        let frame = CGRect(x: 0, y: 0, width: pw, height: ph)
        let transform = CATransform3DScale(CATransform3DMakeTranslation(0, CGFloat(ph), 0), scale, -scale, 1)
        if canvas.frame != frame { canvas.frame = frame }
        if !CATransform3DEqualToTransform(canvas.sublayerTransform, transform) { canvas.sublayerTransform = transform }
        if source.superlayer !== canvas { canvas.addSublayer(source) }
    }

    private func capture() -> Bool {
        guard let renderer, let texture, texture.width == Int(renderer.bounds.width),
              texture.height == Int(renderer.bounds.height) else { return false }
        // CARenderer blends over its destination. A second capture can reuse
        // the texture while a drawable is pending, or throughout a live
        // effect. Queue the clear before Core Animation on the same queue.
        guard let buffer = LoomShaders.shared.queue?.makeCommandBuffer() else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let clear = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        clear.endEncoding()
        buffer.commit()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        self.renderer = nil
        captures += 1
        if LoomShaderState.keepsCaptures { lastCapture = LoomShaders.readBack(texture, space: displaySpace) }
        return true
    }

    var time: Double {
        if let p = pausedAt { return p - offset }
        return CACurrentMediaTime() - start - offset
    }

    func pause() {
        if pausedAt == nil { pausedAt = CACurrentMediaTime() - start }
    }

    func resume() {
        if let p = pausedAt {
            offset += (CACurrentMediaTime() - start) - p
            pausedAt = nil
        }
    }

    // Presentation can hold the previous buffers past the next input event.
    // Acquire one drawable ahead on a worker. Only the main queue touches the
    // shader state and presents, keeping the lens and label in one transaction.
    private var waitingForDrawable = false
    private var availableDrawable: CAMetalDrawable?
    private var releaseScheduled = false

    private func releaseAfterIdle() {
        guard !releaseScheduled else { return }
        releaseScheduled = true
        let generation = draws
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            self.releaseScheduled = false
            guard self.availableDrawable != nil else { return }
            if self.draws == generation {
                self.availableDrawable = nil
            } else {
                self.releaseAfterIdle()
            }
        }
    }

    private func requestDrawable() {
        guard !waitingForDrawable, availableDrawable == nil else { return }
        waitingForDrawable = true
        DispatchQueue.global(qos: .userInteractive).async { [weak self, metal] in
            autoreleasepool {
                let drawable = metal.nextDrawable()
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.waitingForDrawable = false
                    guard self.owner?.shader === self else { return }
                    guard let drawable else {
                        // A timed-out request can be the last frame of a spring.
                        // Retry while visible, even if no new input arrives.
                        if self.needsDraw, self.window?.isVisible == true {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0/60) { [weak self] in
                                guard let self, self.needsDraw else { return }
                                self.requestDrawable()
                            }
                        }
                        return
                    }
                    self.availableDrawable = drawable
                    if self.needsDraw && !self.needsCapture {
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        self.draw()
                        CATransaction.commit()
                    } else {
                        // captureIfNeeded consumes this drawable after the
                        // backdrop update. Do not discard it between callbacks.
                        self.releaseAfterIdle()
                    }
                }
            }
        }
    }

    func draw() {
        guard let owner = owner else { return }
        let s = LoomShaders.shared
        guard let queue = s.queue, let pipeline = s.pipeline(name, library: library) else {
            owner.endShading()
            return
        }
        let scale = owner.contentsScale
        let size = owner.bounds.size
        let pw = Int((size.width * scale).rounded(.up)), ph = Int((size.height * scale).rounded(.up))
        guard pw > 0, ph > 0 else { return }
        if !fill && texture == nil {
            needsCapture = true
            LoomShaders.scheduleCaptures()
            return
        }
        if metal.frame != owner.bounds { metal.frame = owner.bounds }
        if metal.contentsScale != scale { metal.contentsScale = scale }
        let drawable = CGSize(width: pw, height: ph)
        if metal.drawableSize != drawable { metal.drawableSize = drawable }
        // An offscreen CARenderer does not recycle window drawables reliably.
        // Render nested controls into the parent effect's layer tree instead.
        var ancestor = owner.superlayer
        while let layer = ancestor, !(layer is LoomShaderSource) { ancestor = layer.superlayer }
        let next: CAMetalDrawable?
        let target: MTLTexture
        if ancestor != nil {
            if nestedTexture?.width != pw || nestedTexture?.height != ph {
                nestedTexture = s.makeTexture(width: pw, height: ph, renderTarget: true)
            }
            guard let nestedTexture else { return }
            target = nestedTexture
            next = nil
        } else {
            // A new layer has no drawable in flight. Paint its first
            // frame with the text, then consume prefetched buffers.
            let pending = availableDrawable
            availableDrawable = nil
            guard let drawable = pending ?? (draws == 0 ? metal.nextDrawable() : nil),
                  drawable.texture.width == pw, drawable.texture.height == ph else {
                needsDraw = true
                requestDrawable()
                return
            }
            target = drawable.texture
            next = drawable
        }
        guard let buffer = queue.makeCommandBuffer() else { return }
        // CARenderer reuses level zero. Motion of the lens alone does not
        // change the backdrop, so build its lower resolutions once per capture.
        if mipmapped && mipmapCapture != captures {
            guard LoomShaders.prepareMipmaps(texture, in: buffer) else { return }
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        var uniforms = LoomShaderState.uniforms(size: size, scale: scale, time: Float(time.truncatingRemainder(dividingBy: 3600)), args: args)
        var inputs: [MTLTexture] = []
        if LoomShaders.transitionEffects.contains(name) || LoomShaders.inputFactories[name] != nil {
            if previousTexture?.width != pw || previousTexture?.height != ph { previousTexture = nil }
            inputs = shaderInputs.prepare(name, buffer: buffer, current: texture ?? s.placeholder,
                                        previous: previousTexture, capture: captures, uniforms: uniforms)
        } else if shaderInputs.filter != nil {
            shaderInputs = LoomShaderInputs()
        }
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: uniforms.count * MemoryLayout<Float>.size, index: 0)
        if LoomShaders.liveInputs.contains(name) {
            var localInput = layerInput
            encoder.setFragmentBytes(&localInput, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        }
        encoder.setFragmentTexture(fill ? s.placeholder : (texture ?? s.placeholder), index: 0)
        for (i, input) in inputs.enumerated() { encoder.setFragmentTexture(input, index: i+1) }
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        if #available(macOS 10.15, *) {
            buffer.addCompletedHandler { [weak self] b in
                let t = b.gpuEndTime - b.gpuStartTime
                guard t > 0 else { return }
                DispatchQueue.main.async { self?.recordGPUTime(t) }
            }
        }
        buffer.commit()
        if mipmapped { mipmapCapture = captures }
        if let next {
            buffer.waitUntilScheduled()
            next.present()
            if dynamic || animated || LoomShaders.transitionEffects.contains(name) { requestDrawable() }
            removeNestedOutput()
            metal.isHidden = false
        } else {
            // A nested output must carry the same colour space as its inputs.
            guard let image = LoomShaders.readBack(target, space: fill ? LoomRasterSpace.sRGB : displaySpace) else { return }
            let output = nestedOutput ?? LoomShaderSource()
            output.frame = owner.bounds
            output.contentsScale = scale
            output.contents = image
            output.cornerRadius = metal.cornerRadius
            output.loomCopyCornerCurve(from: metal)
            output.masksToBounds = metal.masksToBounds
            if nestedOutput == nil { owner.addSublayer(output) }
            nestedOutput = output
            metal.isHidden = true
            LoomShaders.contentsChanged()
        }
        drawnSize = size
        needsDraw = false
        warmImage = nil
        draws += 1
        LoomShaders.drawCount += 1
        if !animated && !dynamic && !fill {
            texture = nil
            renderer = nil
        }
        removeFirstFrameCover()
    }

    func removeNestedOutput() {
        nestedOutput?.removeFromSuperlayer()
        nestedOutput = nil
        nestedTexture = nil
    }

    // Keep the visible page in the same transaction that moves its layers
    // offscreen. Otherwise a flush before the first drawable shows a blank frame.
    func preservePage(_ layer: LoomLayer, retainPrevious: Bool) {
        let scale = layer.contentsScale
        let width = Int((layer.bounds.width * scale).rounded(.up))
        let height = Int((layer.bounds.height * scale).rounded(.up))
        guard width > 0, height > 0, width <= 8192, height <= 8192,
              let context = LoomRasterSpace.context(width: width, height: height,
                  space: retainPrevious ? displaySpace : LoomRasterSpace.sRGB) else { return }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        // CALayer.render skips CAMetalLayer contents, including glass buttons.
        // Submit sibling filters together before waiting on any readback.
        // Each capture still resolves its own descendants from the inside out.
        var pending: [() -> CALayer?] = []
        func includeEffects(_ root: CALayer, visible: CGRect) {
            for child in root.sublayers ?? [] where !child.isHidden && child.opacity > 0 {
                let area = child.convert(visible, from: root)
                if let state = (child as? LoomLayer)?.shader {
                    guard area.intersects(child.bounds), state.nestedOutput == nil else { continue }
                    if let overlay = state.prepareSnapshotOverlay(scale: scale, forCover: true) { pending.append(overlay) }
                } else {
                    includeEffects(child, visible: area)
                }
            }
        }
        includeEffects(layer, visible: layer.bounds)
        let overlays = pending.compactMap { $0() }
        layer.render(in: context)
        for overlay in overlays { overlay.removeFromSuperlayer() }
        // Reuse the cover's bitmap, before the new children are reconciled.
        // The shader state (and its old page) is released by endShading.
        if retainPrevious, let bytes = context.data {
            previousTexture = LoomShaders.shared.makeTexture(width: width, height: height)
            previousTexture?.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                                     withBytes: bytes, bytesPerRow: context.bytesPerRow)
        }
        let cover = LoomShaderSource()
        cover.frame = layer.bounds
        cover.contents = context.makeImage()
        cover.contentsScale = scale
        firstFrameCover = cover
    }

    func removeFirstFrameCover() {
        firstFrameCover?.removeFromSuperlayer()
        firstFrameCover = nil
    }

    func tick() {
        needsDraw = true
        draw()
    }

    func warmCover() {
        guard let owner, warmImage == nil, !needsDraw, !needsCapture, nestedOutput == nil,
              let image = prepareImage(scale: owner.contentsScale, forCover: true) else { return }
        let generation = draws
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { [weak self] in
            guard let self, self.draws == generation, let bitmap = image() else { return }
            self.warmImage = bitmap
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                if self?.draws == generation { self?.warmImage = nil }
            }
        }
    }

    private func prepareImage(scale: CGFloat, forCover: Bool) -> (() -> CGImage?)? {
        guard let owner = owner, owner.superlayer != nil else { return nil }
        let size = owner.bounds.size
        let pw = Int((size.width * scale).rounded(.up)), ph = Int((size.height * scale).rounded(.up))
        guard pw > 0, ph > 0, pw <= 8192, ph <= 8192 else { return nil }
        if forCover, !needsDraw, !needsCapture,
           let warmImage, warmImage.width == pw, warmImage.height == ph {
            self.warmImage = nil
            return { warmImage }
        }
        mirror(owner)
        let space = fill ? LoomRasterSpace.sRGB : displaySpace
        var contentImage: CGImage? = nil
        var captured: MTLTexture?
        if !fill && forCover {
            // Reuse the captured background. Rasterizing all the translucent
            // sublayers again in Core Graphics stalls the first interaction.
            let temporary = texture == nil
            if temporary {
                prepareCapture(forCover: true)
                guard capture() else { texture = nil; return nil }
            }
            captured = texture
            if temporary { texture = nil }
        } else if !fill {
            guard let ctx = LoomRasterSpace.context(width: pw, height: ph, space: space) else { return nil }
            ctx.translateBy(x: 0, y: CGFloat(ph))
            ctx.scaleBy(x: scale, y: -scale)
            let reordered = LoomView.orderSublayersByZPosition(source)
            source.render(in: ctx)
            for (layer, sublayers) in reordered { layer.sublayers = sublayers }
            contentImage = ctx.makeImage()
        }
        return LoomShaders.renderPacked(name, content: contentImage, size: size, scale: scale, packedArgs: args,
                                        time: time.truncatingRemainder(dividingBy: 3600), library: library,
                                        captured: captured, previous: previousTexture, space: space, layerInput: sampleInput())
    }

    func prepareSnapshotOverlay(scale: CGFloat, forCover: Bool = false) -> (() -> CALayer?)? {
        guard let owner, let image = prepareImage(scale: scale, forCover: forCover) else { return nil }
        return { [self] in
            guard let rendered = image() else { return nil }
            let overlay = LoomShaderSource()
            overlay.frame = owner.bounds
            overlay.contents = rendered
            overlay.contentsScale = scale
            overlay.cornerRadius = metal.cornerRadius
            overlay.loomCopyCornerCurve(from: metal)
            overlay.masksToBounds = metal.masksToBounds
            owner.addSublayer(overlay)
            return overlay
        }
    }

    private var rendererSpace: CGColorSpace?

    var displaySpace: CGColorSpace {
        if useSRGB { return LoomRasterSpace.sRGB }
        let w = window
        return w?.colorSpace?.cgColorSpace ?? (w?.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace ?? LoomRasterSpace.sRGB
    }

    var nestingDepth: Int {
        var depth = 0
        var l: CALayer? = owner
        while let current = l {
            depth += 1
            if let src = current as? LoomShaderSource, let srcOwner = src.owner {
                l = srcOwner
            } else {
                l = current.superlayer
            }
        }
        return depth
    }

    var window: NSWindow? {
        var l: CALayer? = owner
        while let x = l {
            if let v = x.delegate as? NSView { return v.window }
            l = x.superlayer
        }
        return nil
    }
}

enum LoomLayerRedirects {
    private static var subclasses: [ObjectIdentifier: AnyClass] = [:]
    private static var bases: [ObjectIdentifier: AnyClass] = [:]

    @inline(__always)
    static func isClass(_ l: CALayer, _ cls: AnyClass) -> Bool {
        let t = ObjectIdentifier(type(of: l))
        return t == ObjectIdentifier(cls) || (shadedAny && baseIs(t, cls))
    }

    private(set) static var shadedAny = false

    private static func baseIs(_ t: ObjectIdentifier, _ cls: AnyClass) -> Bool {
        guard let base = bases[t] else { return false }
        return ObjectIdentifier(base) == ObjectIdentifier(cls)
    }

    static func shade(_ layer: LoomLayer) {
        guard let cls = object_getClass(layer), bases[ObjectIdentifier(cls)] == nil, let sub = subclass(of: cls) else { return }
        object_setClass(layer, sub)
    }

    static func unshade(_ layer: LoomLayer) {
        guard let isa = object_getClass(layer), let base = bases[ObjectIdentifier(isa)] else { return }
        object_setClass(layer, base)
    }

    private static func subclass(of cls: AnyClass) -> AnyClass? {
        if let sub = subclasses[ObjectIdentifier(cls)] { return sub }
        typealias SetObject = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        typealias SetColor = @convention(c) (AnyObject, Selector, CGColor?) -> Void
        typealias SetFloat = @convention(c) (AnyObject, Selector, CGFloat) -> Void
        let contents = #selector(setter: CALayer.contents)
        let background = #selector(setter: CALayer.backgroundColor)
        let border = #selector(setter: CALayer.borderWidth)
        let classSelector = NSSelectorFromString("class")
        guard let c = class_getMethodImplementation(cls, contents), let b = class_getMethodImplementation(cls, background), let w = class_getMethodImplementation(cls, border),
              let sub = objc_allocateClassPair(cls, "LoomShaded_\(NSStringFromClass(cls))", 0) else { return nil }
        let setContents = unsafeBitCast(c, to: SetObject.self)
        let setBackground = unsafeBitCast(b, to: SetColor.self)
        let setBorder = unsafeBitCast(w, to: SetFloat.self)
        let contentsBlock: @convention(block) (AnyObject, AnyObject?) -> Void = { object, value in
            guard let s = unsafeDowncast(object, to: LoomLayer.self).shader else {
                setContents(object, contents, value)
                return
            }
            s.contents = value
            LoomShaders.contentsChanged()
        }
        let backgroundBlock: @convention(block) (AnyObject, CGColor?) -> Void = { object, value in
            guard let s = unsafeDowncast(object, to: LoomLayer.self).shader else {
                setBackground(object, background, value)
                return
            }
            s.background = value
        }
        let borderBlock: @convention(block) (AnyObject, CGFloat) -> Void = { object, value in
            guard let s = unsafeDowncast(object, to: LoomLayer.self).shader else {
                setBorder(object, border, value)
                return
            }
            s.borderWidth = value
        }
        let classBlock: @convention(block) (AnyObject) -> AnyClass = { _ in cls }
        for (selector, block) in [(contents, contentsBlock as Any), (background, backgroundBlock as Any), (border, borderBlock as Any), (classSelector, classBlock as Any)] {
            guard let method = class_getInstanceMethod(cls, selector) else { continue }
            class_addMethod(sub, selector, imp_implementationWithBlock(block), method_getTypeEncoding(method))
        }
        objc_registerClassPair(sub)
        subclasses[ObjectIdentifier(cls)] = sub
        bases[ObjectIdentifier(sub)] = cls
        shadedAny = true
        return sub
    }
}

extension LoomLayer {
    var paintHost: CALayer { shader?.source ?? self }

    var paintedContents: Any? { shader.map { $0.contents } ?? super.contents }

    func beginShading(preservePage: Bool, retainPrevious: Bool) -> LoomShaderState {
        if let s = shader { return s }
        let s = LoomShaderState(owner: self)
        if preservePage && sublayers?.isEmpty == false { s.preservePage(self, retainPrevious: retainPrevious) }
        s.contents = super.contents
        s.background = super.backgroundColor
        s.borderWidth = super.borderWidth
        for sub in sublayers ?? [] { s.source.addSublayer(sub) }
        s.source.frame = bounds
        s.metal.frame = bounds
        if let cover = s.firstFrameCover { addSublayer(cover) }
        addSublayer(s.metal)
        shader = s
        super.contents = nil
        super.backgroundColor = nil
        super.borderWidth = 0
        LoomLayerRedirects.shade(self)
        return s
    }

    func endShading() {
        guard let s = shader else { return }
        shader = nil
        LoomLayerRedirects.unshade(self)
        s.removeFirstFrameCover()
        s.removeNestedOutput()
        s.metal.removeFromSuperlayer()
        for sub in s.source.sublayers ?? [] { addSublayer(sub) }
        super.contents = s.contents
        super.backgroundColor = s.background
        super.borderWidth = s.borderWidth
        LoomShaderTicker.shared.remove(s)
    }
}

extension Renderer {
    func shadedFrameInRoot(_ l: CALayer, frame: CGRect) -> CGRect? {
        var x: CALayer? = l
        while let c = x, !(c is LoomShaderSource) { x = c.superlayer }
        guard let source = x as? LoomShaderSource, let owner = source.owner, owner.superlayer != nil else { return nil }
        let r = source === l ? frame : l.convert(frame, to: source)
        return (shadedFrameInRoot(owner, frame: owner.bounds).map { CGRect(origin: CGPoint(x: $0.minX + r.minX, y: $0.minY + r.minY), size: r.size) }) ?? owner.convert(r, to: root)
    }

    func applyShader(_ l: LoomLayer, _ e: Element, _ style: ElementStyle) {
        let v = style.shader
        guard v != .null else {
            if l.shader != nil { l.endShading() }
            return
        }
        let name = LoomShaderState.name(of: v)
        let trusted = trust == .app
        let library = trusted ? shaderLibrary : nil
        guard v != .null, !(l is ScrollLayer), !nativeKinds.contains(e.kind), LoomShaders.isAvailable,
              trusted || LoomShaderCode.curated.contains(name),
              !LoomShaders.shared.tripped.contains("\(library ?? 0):\(name)"),
              LoomShaders.shared.pipeline(name, library: library) != nil else {
            if l.shader != nil { l.endShading() }
            return
        }
        // A framed stage can also be a live backdrop. Preserve its child
        // effects when the parent starts shading, just as for the full page.
        let retainPrevious = trusted && LoomShaders.transitionEffects.contains(name)
        let preserve = trusted && l.shader == nil && (retainPrevious || l.bounds.size == root.bounds.size ||
            l.sublayers?.contains(where: { ($0 as? LoomLayer)?.shader != nil }) == true)
        let s = l.beginShading(preservePage: preserve, retainPrevious: retainPrevious)
        s.library = library
        s.inputView = trusted && LoomShaders.liveInputs.contains(name) ? hostView as? LoomView : nil
        s.budget = trusted ? 0.008 : 0.002
        s.update(v, theme: theme, bounded: !trusted)
    }
}

final class LoomShaderTicker: NSObject {
    static let shared = LoomShaderTicker()
    private let states = LoomShaderSet()
    private var timer: Timer?
    private var link: AnyObject?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    func add(_ s: LoomShaderState) {
        states.add(s)
        observe()
        wake()
    }

    func remove(_ s: LoomShaderState) {
        states.remove(s)
        if states.isEmpty {
            stop()
            unobserve()
        }
    }

    var isRunning: Bool { timer != nil || link != nil }

    private var systemPaused: Bool {
        ProcessInfo.processInfo.loomLowPowerMode || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func eligible(_ s: LoomShaderState) -> Bool {
        guard s.owner != nil, !systemPaused else { return false }
        if LoomShaders.ignoresVisibility { return true }
        guard let w = s.window, w.isVisible, w.occlusionState.contains(.visible) else { return false }
        return true
    }

    func wake() {
        guard !isRunning, states.all.contains(where: eligible) else { return }
        if #available(macOS 14.0, *), let screen = NSScreen.main {
            let l = screen.displayLink(target: self, selector: #selector(step))
            l.add(to: .main, forMode: .common)
            link = l
        } else {
            let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.step() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        if #available(macOS 14.0, *), let l = link as? CADisplayLink { l.invalidate() }
        link = nil
    }

    @objc private func step() {
        var any = false
        autoreleasepool {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for s in states.all {
                if eligible(s) {
                    s.resume()
                    s.tick()
                    any = true
                } else {
                    s.pause()
                }
            }
            CATransaction.commit()
        }
        if !any { stop() }
    }

    private func observe() {
        guard observers.isEmpty else { return }
        let wakeUp: (Notification) -> Void = { [weak self] _ in self?.wake() }
        let center = NotificationCenter.default
        observers.append((center, center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main, using: wakeUp)))
        if #available(macOS 12.0, *) {
            observers.append((center, center.addObserver(forName: NSNotification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main, using: wakeUp)))
        }
        let ws = NSWorkspace.shared.notificationCenter
        observers.append((ws, ws.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main, using: wakeUp)))
    }

    private func unobserve() {
        for (center, o) in observers { center.removeObserver(o) }
        observers.removeAll()
    }
}
