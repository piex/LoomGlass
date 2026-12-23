import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI

extension GlassControl {
    /// Geometry in the coordinates of the untransformed backing canvas.
    /// Keep fractional widths through composition, including during a reversal.
    struct Pose {
        let x, y, grow, pullX, pullY, halfW, halfH, scaleX, scaleY, radius: Double

        init(_ c: GlassControl, _ w: Double, _ h: Double) {
            x = c.pullX.x
            y = c.pullY.x
            let limit = max(w, h) <= 72 ? 0.2 : 0.12
            let sx = 1 + min(limit, abs(x) / max(w * 2, 32))
            let sy = 1 + min(limit, abs(y) / max(h * 2, 32))
            pullX = sx / sqrt(sy)
            pullY = sy / sqrt(sx)
            let growth = min(0.08, 12 / w)
            grow = 1 + growth * Physics.clamp(c.press.x, -0.12, 1.15)
            halfW = (w * 0.5 * grow + h * 0.08 * c.hx.x) * pullX
            halfH = (h * 0.5 * grow + h * 0.08 * c.hy.x) * pullY
            let scale = 1 + max(c.press.x * growth, min(12 / w, 0.04 * c.hx.x))
            scaleX = scale * pullX
            scaleY = scale * pullY
            let small = 1 - GlassControl.ease((w / h - 2) / 0.4)
            radius = h * (1.65 - 0.95 * small + c.spread.x * (3 - 2.3 * small))
        }
    }

    func surface(_ batch: inout LoomPresentation, w: Double, h: Double, padding: Double,
                 role: String = "surface") {
        let pose = Pose(self, w, h)
        batch.uniforms(part(role)) { v in
            v.setVec4(0, w / 2 + padding + pose.x, h / 2 + padding + pose.y, pose.halfW, pose.halfH)
            v.setVec4(4, h, press.x, -1, shine.x)
            v.setVec4(6, touch.x, touch.y, pose.radius, glow.x > 0.004 ? 3.55 * glow.x : 0)
            let clear = v.isClearMaterial(1)
            v.setVec4(7, hovered ? 0.35 : 0.6, hovered ? -0.9 : -0.7, 1, clear ? 1 : 0)
        }
        if kind == .button || kind == .card {
            batch.pose(part(kind == .card ? "card" : "face"), x: pose.x, y: pose.y, sx: pose.scaleX, sy: pose.scaleY)
        }
    }

    func action(_ batch: inout LoomPresentation, reduced: Bool) {
        if target == 1 {
            batch.pose(part("spinner"), angle: reduced ? 0 : elapsed * 450)
            if spinnerOnly { return }
        }
        let trailing = 78 - 36 * slot
        let w = 24 + trailing + displayWidth
        let room = max(1, displayWidth)
        let p = Pose(self, w, 48)
        // The host, the source, both lobes and the glyph mask share one
        // width. Never put a separate clip on the overscan or the checkmark.
        batch.pose(element, width: w)
        batch.pose(part("source"), width: w + 72)
        let canvas = part("droplet")
        batch.pose(canvas, width: w + 72)
        batch.pose(part("face"), width: w, x: p.x, y: p.y, sx: p.scaleX, sy: p.scaleY)
        let cx = w * 0.5 + 36 + p.x, cy = 60 + p.y
        let apart = Physics.clamp(1 - merge.x, 0, 1.06)
        let dx = 30 * apart * p.grow * p.pullX
        let ease = Self.ease(apart / 0.15)
        let tip = hx.x - hy.x + (hy.x - hx.x * 0.5) * ease
        let dropX = cx + ((w * 0.5 - 24) * p.grow + 3.84 * tip) * p.pullX
        let bridge = 16.32 * p.pullY * ease * (1 - Self.ease((apart - 0.8) / 0.2))
        let k = target != 0 || held ? min(bridge, 4 * (hypot(p.halfH, dx) - p.halfH)) : bridge
        batch.uniforms(canvas) { v in
            v.setVec4(0, cx - dx, cy, p.halfW - dx, p.halfH)
            v.setVec4(4, dropX, cy, apart <= 0.001 ? 0 : p.halfH, k)
            v.setVec4(5, 0, 0.04, 0, shine.x)
            v.setVec4(6, dx + touch.x * p.pullX, touch.y * p.pullY, p.radius, 3.55 * glow.x)
            v.setVec4(7, 0.6, -0.7, 1, press.x)
        }
        let bx = target == 2 ? 1 + 0.04 * hx.x * 48 / w : 1
        let by = target == 2 ? 1 + 0.04 * hy.x : 1
        batch.pose(part("word"), x: (measuredWidth - room) / 2)
        batch.pose(part("mask"), width: room + 32)
        // .mask creates a transform host around the sizing box. Translating
        // both would double the inset and push the word under the left rim.
        batch.pose(part("maskHost"), x: (24 - trailing) / 2, sx: bx, sy: by)
        if let mask = part("fade") {
            let end = 8 / (room + 32)
            batch.update(mask) { style in
                let stops = Value.vector(0, end, 1 - end, 1)
                guard case var .record(g) = style.gradient, g["stops"] != stops else { return [] }
                g["stops"] = stops
                style.gradient = .record(g)
                return .paint
            }
        }
        let appear = reduced ? 1 : Physics.bezierEase(elapsed / 0.25, 0.23, 1, 0.32, 1)
        batch.pose(part("icon"), x: w / 2 - 24 - 3 * slot, y: 4 * (1 - appear),
                   sx: bx, sy: by, alpha: appear, blur: 3 * (1 - appear))
        if target == 2 {
            let progress = reduced ? 1 : Physics.bezierEase((elapsed - 0.12) / 0.42, 0.65, 0, 0.35, 1)
            let a = min(1, progress * 2.9), b = Physics.clamp((progress - 0.345) / 0.655)
            batch.pose(part("markA"), width: 6.36 * a + 1.8, x: -5.625 + 2.25 * a,
                       y: 0.5625 + 2.25 * a, alpha: min(1, progress * 20))
            batch.pose(part("markB"), width: 12.17 * b + 1.8, x: -1.125 + 3.375 * b,
                       y: 5.0625 - 5.0625 * b, alpha: b > 0 ? 1 : 0)
        }
        let fade = reduced || textCount > 64
        if fade { batch.pose(part("label"), alpha: Physics.bezierEase(elapsed / 0.15, 0, 0, 0.58, 1)) }
        let white = inkWhite
        for glyph in all("glyph") {
            guard case let .record(tag) = glyph.style.hostData else { continue }
            let t = (elapsed - tag.number("index") * 0.01) / 0.25
            let a = Physics.bezierEase(t, 0.23, 1, 0.32, 1)
            batch.pose(glyph, alpha: a, blur: (1 - a) * 10)
            if let white {
                let color = ColorRef.rgba(UInt32((white * a).rounded()) * 0x01010100 | 0xff)
                batch.update(glyph) { s in
                    guard color != s.foreground else { return [] }
                    s.foreground = color
                    return .paint
                }
            }
        }
    }

    var spinnerOnly: Bool {
        target == 1 && elapsed > 1.2 && slotAge >= 0.3 && merge.x == 1 &&
        press.x == 0 && glow.x == 0 && shine.x == 0 && hx.x == 0 && hy.x == 0 &&
        pullX.x == 0 && pullY.x == 0
    }
}

extension GlassControl {
    /// Read the *submitted* shape instead of inferring it from a snapped hit
    /// target. A partially separated action also protects its second lobe.
    /// rect(of:) handles shader capture planes, scrolling and raised surfaces.
    func opticalBounds(in view: LoomView) -> CGRect? {
        guard let element else { return nil }
        let fallback = view.rect(of: element)
        guard kind == .action || kind == .button || kind == .card,
              let lens = part(kind == .action ? "droplet" : "surface"),
              case let .record(effect) = lens.style.shader,
              let args = effect["args"]?.asList, args.count >= 5,
              let body = args[0].asList, body.count == 4 else { return fallback }
        let canvas = view.rect(of: lens)
        let size = (lens.renderObject as? CALayer)?.bounds.size ?? lens.frame.size
        guard size.width > 0, size.height > 0 else { return fallback }
        let x = body[0].asDouble ?? 0, y = body[1].asDouble ?? 0
        let a = body[2].asDouble ?? 0, b = body[3].asDouble ?? 0
        var glass = CGRect(x: x - a, y: y - b, width: 2 * a, height: 2 * b)
        if kind == .action, let tip = args[4].asList, tip.count == 4,
           let r = tip[2].asDouble, r > 0, let tx = tip[0].asDouble, let ty = tip[1].asDouble {
            glass = glass.union(CGRect(x: tx - r, y: ty - r, width: r * 2, height: r * 2))
        }
        let sx = canvas.width / size.width, sy = canvas.height / size.height
        return CGRect(x: canvas.minX + glass.minX * sx, y: canvas.minY + glass.minY * sy,
                      width: glass.width * sx, height: glass.height * sy)
    }

    // Keep the seed and direction stable. Only the exclusion zone follows the
    // newly laid out lens. Retain particle layers throughout the flight so the
    // view tree has no per-spark conditionals to evaluate on a display tick.
    func sweep(_ batch: inout LoomPresentation, dark: Bool) {
        guard hasAnchor, hasSource, elapsed < waveDuration else { return }
        let mode = waveMode
        let direction = GlassWave.Direction(rawValue: mode) ?? .center
        let w = anchor.width, h = anchor.height
        guard w > 0, h > 0 else { return }
        let x = direction == .left ? 0 : direction == .right ? w : direction == .center ? source.x : w / 2
        let y = direction == .top ? 0 : direction == .bottom ? h : direction == .center ? source.y : h / 2
        let cx = anchor.x, cy = anchor.y
        let a = anchor.halfW, b = anchor.halfH
        let wave = GlassWave(direction: direction, progress: elapsed / waveDuration, width: w, height: h,
                             x: x, y: y, sourceRadius: source.halfH, dark: dark)
        batch.uniforms(part("wave")) { v in
            v.setVec4(0, x, y, wave.radius, Double(mode))
            v.setVec4(1, wave.energy, a, b, wave.hairClearRadius)
            v.setVec4(6, wave.gravity, wave.glow, wave.rim, dark ? 1 : 0)
            v.setPairVec4(7, 1, wave.time, wave.moved, wave.clearRadius, cx, cy, anchor.press, 2)
        }
        let particles = all("particle")
        guard !particles.isEmpty else { return }
        batch.reserveCapacity(particles.count + 1)
        // The particle canvas is centered in the clipped sweep. Leave a
        // margin for layer snapping and use the larger extent under scale.
        let clip = element?.style.clip == true
        let halfW = max(w, Double(element?.frame.width ?? 0)) / 2 + 2
        let halfH = max(h, Double(element?.frame.height ?? 0)) / 2 + 2
        let originX = x - w / 2, originY = y - h / 2
        let checkCenter = direction == .center && a > 0
        var index = 0
        let limit = particles.count
        wave.forEachDot(skipInvisible: true) { dotX, dotY, dotSize, dotOpacity in
            guard index < limit else { return }
            let element = particles[index]
            index &+= 1
            if dotOpacity <= 0.002 {
                if element.style.opacity != 0 { batch.pose(element, alpha: 0) }
                return
            }
            let offsetX = originX + dotX, offsetY = originY + dotY
            var alpha = dotOpacity
            if clip && (abs(offsetX) > halfW + dotSize || abs(offsetY) > halfH + dotSize) {
                alpha = 0
            } else if checkCenter {
                let dx = max(0, abs(x + dotX - cx) - a + b)
                let distance = hypot(dx, y + dotY - cy) - b
                alpha *= Physics.clamp(0.5 + distance / max(0.01, dotSize))
            }
            // Hide once. Re-entry (including after a resize) writes the
            // complete pose sampled from the original launch clock.
            if alpha > 0.002 {
                batch.pose(element, width: dotSize, height: dotSize, x: offsetX, y: offsetY, alpha: alpha)
            } else if element.style.opacity != 0 {
                batch.pose(element, alpha: 0)
            }
        }
    }
}
