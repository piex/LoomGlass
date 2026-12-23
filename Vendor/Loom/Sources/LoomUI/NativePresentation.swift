import AppKit
@_spi(LoomTools) import LoomCore

/// Samples have already passed normal Loom hit testing, clipping, drag
/// threshold, scrolling and cancellation. Keep one pointer owner per view.
@_spi(LoomTools)
public enum LoomNativeGesture {
    case press(Bool, CGPoint)
    case drag(origin: CGPoint, delta: CGPoint, ended: Bool)
    case hover(Bool)
    case scroll(delta: CGPoint, precise: Bool)
}

/// Short lived, scoped to one display tick and one trusted view. Keep the
/// element model in sync with the layers for the next hit test, layout,
/// accessibility query, native editor placement and offscreen capture.
@_spi(LoomTools)
public struct LoomPresentation {
    private enum Edit { case motion, uniforms, fill }
    private let view: LoomView
    private var work: [(Element, Dirty, Edit)] = []
    private var needsRenderer = false

    public init(_ view: LoomView) { self.view = view }

    public mutating func reserveCapacity(_ n: Int) {
        work.reserveCapacity(work.count + n)
    }

    public mutating func update(_ element: Element, uniformsOnly: Bool = false,
                                _ edit: (inout Style) -> Dirty) {
        let flags = view.runtime.editPresentation(element, edit)
        if flags.isEmpty { return }
        if !uniformsOnly && !flags.isSubset(of: .motion) { needsRenderer = true }
        work.append((element, flags, uniformsOnly ? .uniforms : .motion))
    }

    /// Animate a plain rectangular progress fill inside a fixed, leading
    /// ZStack. Other layouts and mixed batches use the normal layout pass.
    public mutating func resizeLeadingFill(_ element: Element, width: CGFloat) {
        guard element.style.width != width else { return }
        if !needsRenderer, !view.hasPendingUpdate, element.rendered, element.dirty.isEmpty,
           !view.renderer.fractionalLayerFrameIDs.contains(element.style.id),
           view.runtime.resizeLeadingFill(element, width: width) {
            work.append((element, [.layout, .paint], .fill))
        } else {
            update(element) { $0.width = width; return [.layout, .paint] }
        }
    }

    /// Use one atomic pass. If even one node changes layout, keep all its
    /// peers in the same render pass, including masks and backdrop effects.
    public func commit() {
        guard !work.isEmpty else { return }
        let renderer = view.renderer
        if needsRenderer || view.hasPendingUpdate || !work.allSatisfy({ e, _, edit in
            guard e.rendered, e.dirty.isEmpty, let l = e.renderObject as? LoomLayer, l.owner === e,
                  l.superlayer != nil, !(l is FlatLayer), !(l is ScrollLayer), l.surface == nil,
                  !l.animating, l.keyframes == nil else { return false }
            if edit == .uniforms { return l.shader != nil && LoomShaderState.name(of: e.style.shader) == l.shader?.name }
            if edit == .fill {
                return l.shader == nil && l.hosted == nil && l.superlayer === e.parent?.renderObject &&
                    e.style.animation == 0 && e.style.anchor == .null && e.hitFlags & LoomView.hitPosed == 0
            }
            return true
        }) {
            for (e, d, _) in work { view.runtime.invalidatePresentation(e, d) }
            // A plugin can realign an existing effect in didRender. If a
            // second layout is required, let the outer update finish first.
            if !view.isUpdating { view.updateNow() }
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var shaders: [LoomShaderState] = []
        var lastParent: Element?
        var movedContainer = false
        for (e, flags, edit) in work {
            guard let layer = e.renderObject as? LoomLayer else { continue }
            switch edit {
            case .uniforms:
                layer.shader?.update(e.style.shader, theme: renderer.theme)
            case .fill:
                let box = renderer.snap(e.frame)
                if layer.bounds.size != box.size {
                    layer.bounds = CGRect(origin: .zero, size: box.size)
                    layer.position = CGPoint(x: box.midX, y: box.midY)
                    layer.cornerRadius = min(e.style.cornerRadius, min(box.width, box.height) / 2)
                    LoomLayer.geometryGeneration &+= 1
                }
            case .motion:
                if flags.contains(.opacity) { layer.opacity = Float(e.style.opacity) }
                if flags.contains(.transform) { renderer.applyTransform(e, layer, e.style) }
                if !e.children.isEmpty { movedContainer = true }
            }
            // Refresh the sampler and any effect that captures it. A spinning
            // icon beside a backdrop never invalidates unrelated glass.
            // Siblings (e.g. particles and reel rows) share the whole
            // capture chain. Transparent binding nodes own no layers.
            guard LoomShaders.live > 0 else { continue }
            var node = edit == .uniforms ? e : e.layoutParent
            if node === lastParent { continue }
            lastParent = node
            while let item = node {
                if let state = (item.renderObject as? LoomLayer)?.shader {
                    if shaders.contains(where: { $0 === state }) { break }
                    shaders.append(state)
                }
                node = item.layoutParent
            }
        }
        if movedContainer { view.syncNativesAfterPluginMove() }
        for shader in shaders { shader.refresh() }
        CATransaction.commit()
    }
}
