import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI

struct UniformArgs {
    var args: [Value]
    var changed = false

    @inline(__always)
    mutating func setVec4(_ index: Int, _ x: Double, _ y: Double, _ z: Double, _ w: Double) {
        if case var .list(vec) = args[index], vec.count == 4 {
            if case let .double(a) = vec[0], a == x,
               case let .double(b) = vec[1], b == y,
               case let .double(c) = vec[2], c == z,
               case let .double(d) = vec[3], d == w {
                return
            }
            args[index] = .null
            vec[0] = .double(x)
            vec[1] = .double(y)
            vec[2] = .double(z)
            vec[3] = .double(w)
            args[index] = .list(vec)
            changed = true
            return
        }
        let next: Value = [.double(x), .double(y), .double(z), .double(w)]
        if args[index] != next {
            args[index] = next
            changed = true
        }
    }

    @inline(__always)
    mutating func setScalarList(_ index: Int, _ x: Double) {
        if case var .list(vec) = args[index], vec.count == 1 {
            if case let .double(a) = vec[0], a == x { return }
            args[index] = .null
            vec[0] = .double(x)
            args[index] = .list(vec)
            changed = true
            return
        }
        let next: Value = [.double(x)]
        if args[index] != next {
            args[index] = next
            changed = true
        }
    }

    @inline(__always)
    mutating func setFirstInList(_ index: Int, _ x: Double) {
        guard case var .list(vec) = args[index], !vec.isEmpty else { return }
        if case let .double(a) = vec[0], a == x { return }
        args[index] = .null
        vec[0] = .double(x)
        args[index] = .list(vec)
        changed = true
    }

    @inline(__always)
    mutating func setPairVec4(_ index: Int,
                              _ ax: Double, _ ay: Double, _ az: Double, _ aw: Double,
                              _ bx: Double, _ by: Double, _ bz: Double, _ bw: Double) {
        if case let .list(pair) = args[index], pair.count == 2 {
            args[index] = .null
            var inner = UniformArgs(args: pair, changed: changed)
            inner.setVec4(0, ax, ay, az, aw)
            inner.setVec4(1, bx, by, bz, bw)
            args[index] = .list(inner.args)
            changed = inner.changed
            return
        }
        args[index] = [
            [.double(ax), .double(ay), .double(az), .double(aw)],
            [.double(bx), .double(by), .double(bz), .double(bw)]
        ]
        changed = true
    }

    @inline(__always)
    func isClearMaterial(_ index: Int) -> Bool {
        guard case let .list(vec) = args[index], vec.count >= 2 else { return false }
        return vec[1].asDouble == 0
    }
}

// One display transaction per screen. Loom still owns layout, hit testing,
// text shaping, clipping, accessibility, material capture and user content.
// Only properties that belong to the control are edited here.
extension LoomPresentation {
    mutating func pose(_ element: Element?, width: Double? = nil, height: Double? = nil,
                       x: Double? = nil, y: Double? = nil, scale: Double? = nil,
                       sx: Double? = nil, sy: Double? = nil, angle: Double? = nil,
                       alpha: Double? = nil, blur: Double? = nil, radius: Double? = nil,
                       text: String? = nil, cursor: String? = nil) {
        guard let element else { return }
        update(element) { s in
            var d: Dirty = []
            if let x, s.offsetX != x { s.offsetX = x; d.insert(.transform) }
            if let y, s.offsetY != y { s.offsetY = y; d.insert(.transform) }
            if let scale, s.scale != scale { s.scale = scale; d.insert(.transform) }
            if let sx, s.scaleX != sx { s.scaleX = sx; d.insert(.transform) }
            if let sy, s.scaleY != sy { s.scaleY = sy; d.insert(.transform) }
            if let angle, s.rotation != angle { s.rotation = angle; d.insert(.transform) }
            if let alpha {
                let a = LiquidGlassPhysics.clamp(alpha)
                if s.opacity != a { s.opacity = a; d.insert(.opacity) }
            }
            if let blur, s.blur != blur { s.blur = blur; d.insert(.paint) }
            if let radius, s.cornerRadius != radius { s.cornerRadius = radius; d.insert(.paint) }
            if let cursor, s.cursor != cursor { s.cursor = cursor; d.insert(.paint) }
            if let width, s.width != width { s.width = width; d.formUnion([.layout, .paint]) }
            if let height, s.height != height { s.height = height; d.formUnion([.layout, .paint]) }
            if let text, s.text != text { s.text = text; d.formUnion([.layout, .paint]) }
            return d
        }
    }

    /// Preserve the compiled effect name, flags and caller-supplied colours.
    /// The existing shader packer handles wide gamut, sRGB and nested vectors.
    mutating func uniforms(_ element: Element?, count: Int = 8, _ edit: (inout UniformArgs) -> Void) {
        guard let element else { return }
        update(element, uniformsOnly: true) { s in
            guard case var .record(effect) = s.shader, case let .list(args) = effect["args"],
                  args.count >= count else { return [] }
            s.shader = .null
            effect["args"] = Value.null
            var editor = UniformArgs(args: args)
            edit(&editor)
            effect["args"] = .list(editor.args)
            s.shader = .record(effect)
            return editor.changed ? .paint : []
        }
    }
}

extension Value {
    static func vector(_ x: Double, _ y: Double, _ z: Double, _ w: Double) -> Value {
        [.double(x), .double(y), .double(z), .double(w)]
    }
}

extension GlassControl {
    typealias Physics = LiquidGlassPhysics

    @inline(__always)
    static func ease(_ x: Double) -> Double {
        let t = Physics.clamp(x)
        return t * t * (3 - 2 * t)
    }

    // A change in this key is a change in the set of Loom children, content
    // semantics or focus, never just an interpolation step.
    enum Mount: Equatable {
        case fixed
        case wave(active: Bool, particles: Bool)
        case popup(open: Bool, visible: Bool)
        case slides(first: Int, last: Int)
        case disclosure(content: Bool, hover: Bool)
        case editor(focus: Bool, ink: Bool)
        case visible(Bool)
    }

    var mount: Mount {
        switch kind {
        case .sweep:
            let active = elapsed < waveDuration
            let particles = waveMode != 0 || elapsed > GlassWave.Profile.ring.anticipation
            return .wave(active: active, particles: active && particles)
        case .select, .dropdown, .popover, .menu:
            let moving = kind.morphs && morph.count > 12 && morph[12] > 0
            return .popup(open: open, visible: open || position.x > 0.005 || moving)
        case .carousel:
            let pitch = max(1, self.pitch)
            let range = ((length + pitch - 16) * 0.5 + 24) / pitch
            let page = carousel?.position ?? target
            return .slides(first: max(0, Int(floor(page - range)) + 1), last: min(count - 1, Int(ceil(page + range)) - 1))
        case .accordion: return .disclosure(content: position.x > 0.001, hover: hovered)
        case .tabs: return .visible(1 - tabTravel > 0.001)
        case .action:
            if elapsed >= 0.25 + 63 * 0.01 { return .visible(true) }
            let n = textCount
            return .visible(n > 64 || elapsed >= 0.25 + Double(max(0, n - 1)) * 0.01)
        case .dialog, .toast: return .visible(presented || position.x > 0.005)
        case .input, .search: return .editor(focus: hovered, ink: inWave && !hovered)
        default: return .fixed
        }
    }

    func present(_ batch: inout LoomPresentation, reduced: Bool, dark: Bool) {
        let p = position.x
        let t = Physics.clamp(p)
        switch kind {
        case .menu, .dropdown, .popover, .select: popup(&batch, reduced: reduced, dark: dark)
        case .reel: reel(&batch)
        case .carousel: slides(&batch, reduced: reduced)
        case .tabs: tabs(&batch, dark: dark)
        case .group: group(&batch, dark: dark)
        case .accordion: accordion(&batch)
        case .slide: slideToConfirm(&batch, reduced: reduced, dark: dark)
        case .button, .card: surface(&batch, w: width, h: height, padding: 36)
        case .action: action(&batch, reduced: reduced)
        case .badge:
            let pitch = self.pitch
            let first = -(1 + elapsed / 4) * pitch - width * 0.5
            for (i, dot) in all("dot").enumerated() { batch.pose(dot, x: first + Double(i) * pitch) }
            for (i, copy) in all("copy").enumerated() { batch.pose(copy, x: first + (Double(i) + 0.5) * pitch) }
        case .search, .input:
            let moving = hovered || press.x != 0 || glow.x != 0 || hx.x != 0 || hy.x != 0
            if moving || editorMoving { surface(&batch, w: width, h: 48, padding: 24) }
            editorMoving = moving
            if period > 0 {
                let duration = (period.rounded() * 100 / 44).rounded() / 100
                batch.pose(part("hint"), x: -period * (elapsed / duration).truncatingRemainder(dividingBy: 1))
            }
        case .toast:
            let fade = Physics.clamp(max(abs(pullX.x) / width, abs(pullY.x) / 96))
            batch.pose(part("body"), x: pullX.x, y: pullY.x + 24 * (1 - t), scale: 0.93 + 0.07 * p, alpha: t * (1 - fade))
        case .dialog:
            batch.pose(part("shade"), alpha: 0.24 * t)
            batch.pose(part("body"), y: 16 * (1 - t), scale: 0.9 + 0.1 * p, alpha: t)
        case .slider, .toggle, .checkbox:
            lens(&batch, dark: dark)
        case .sweep: sweep(&batch, dark: dark)
        }
    }

    // Each lens uses the same lg_control_lens encoder, including the moving
    // highlight. The track and the thumb are submitted in the same batch.
    private func lens(_ batch: inout LoomPresentation, dark: Bool) {
        let t = Physics.clamp(position.x), clear = Physics.clamp(press.x)
        let morph = Physics.clamp(press.x, -0.12, 1.15)
        let intensity = Physics.clamp(glow.x) * (dark ? 0.16 : 0.30)
        if kind == .slider {
            if let fill = part("trackFill") { batch.resizeLeadingFill(fill, width: t > 0 ? max(12, width * t) : 0) }
            batch.pose(element, cursor: held ? "closedHand" : "openHand")
        }
        batch.uniforms(part("lens")) { v in
            if kind == .checkbox {
                let cap = 13.2 * (1 + 0.18 * morph)
                let r = circle ? 11.0 : 6.6
                v.setVec4(0, 19.8, 19.8, cap, cap)
                v.setVec4(1, r * cap / 11, 11.088 + clear * 5.0072, 5.2826 + clear * 4.3226, 0)
                v.setVec4(3, dark ? 1 : 0, 0.55, 0.12 * (0.55 + 0.45 * clear), 0.08)
                v.setVec4(4, 1, 0, 0, intensity)
                v.setVec4(5, touch.x, touch.y, 36, 0)
                v.setVec4(7, 0.22, 5.7112 * (0.5 + 0.5 * clear), 8.8264 * (0.6 + 0.4 * clear), t)
                return
            }
            let halfW: Double
            let aim: Double
            if kind == .toggle {
                let unit = 28.0 / 60, scale = 51.0 * 1.55 / 120, size = 1 + 0.55 * morph
                let x = 60 + (position.x - 0.5) * (47 * unit)
                halfW = 40.5 * unit * size
                let halfH = 25.5 * unit * size
                let bevel = (51 * 0.42 * (1 - clear) + 62 * scale * clear) * unit
                let refract = (6 * scale * (1 - clear) + 26 * clear) * (0.06 + 0.94 * clear) * unit
                v.setVec4(0, x, 80 * unit, halfW, halfH)
                v.setVec4(1, halfH - unit, bevel, refract, 1 - clear)
                v.setVec4(7, unit, 22 * scale * unit * (0.5 + 0.5 * clear), 34 * scale * unit * (0.6 + 0.4 * clear), t)
                aim = touch.x - (x - 60)
            } else {
                halfW = 24.75 + 21.1875 * morph
                let halfH = 12.75 + 9.75 * morph
                let inset = halfW * (1 - 0.44 * clear)
                let x = 38 + Physics.clamp(t * width - 8.25 * clear, inset, width - inset)
                v.setVec4(0, x, 30, halfW, halfH)
                v.setVec4(1, min(halfH - 0.375, 12.75 + 34.5 * clear), 10.71 + 12.54 * clear,
                          (2.25 + 11.625 * clear) * (0.06 + 0.94 * clear), 1 - clear)
                v.setVec4(7, 0.375, 8.25 * (0.5 + 0.5 * clear), 12.75 * (0.6 + 0.4 * clear), 0)
                aim = touch.x
            }
            v.setVec4(2, 1 + abs(stretch), 1 - abs(stretch) * 0.45, -22.5 * stretch, 0.12 * clear)
            v.setVec4(3, dark ? 1 : 0, 0.55 * (0.04 + 0.96 * clear), 0.12 * (0.55 + 0.45 * clear) * clear, 0.08 * clear)
            v.setVec4(4, aim, touch.y, glow.x, intensity)
            v.setVec4(5, touch.x, touch.y, Physics.clamp(1.8 * halfW, 36, 180), 0)
        }
    }
}
