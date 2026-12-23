import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI

extension GlassControl {
    func popup(_ batch: inout LoomPresentation, reduced: Bool, dark: Bool) {
        let pw = panelWidth, ph = panelHeight
        let p = position.x, direction = placeAbove ? -1.0 : 1.0
        // Hover and keyboard focus change the row paint. Keep the scroll
        // position and the client's slotted content mounted when moving.
        if paintedSelection != selection {
            for row in all("option") {
                guard case let .record(tag) = row.style.hostData,
                      let index = tag["index"]?.asInt,
                      paintedSelection == nil || index == paintedSelection || index == selection else { continue }
                let color = ColorRef(index == selection ? (tag["highlight"] ?? .null) : "#00000000")
                batch.update(row) { s in
                    guard s.background != color else { return [] }
                    s.background = color
                    return .paint
                }
            }
            paintedSelection = selection
        }
        if kind.morphs {
            morphPanel(&batch, pw: pw, ph: ph, dark: dark)
            return
        }
        let reveal: Double
        if kind == .select {
            let sample = Physics.popupSampleValues(at: popupTime)
            let settled = popupTime == sample.duration
            stretchPanel(&batch, pw: pw, ph: ph, direction: direction, dark: dark,
                         bridge: settled ? 0 : sample.bridge, recoil: settled ? 0 : sample.recoil)
            let fade = open ? 1 : max(0, 1 - elapsed / 0.07)
            batch.pose(part("panel"), x: shift, y: placeAbove ? -ph - 12 : 60, alpha: fade)
            reveal = settled ? 1 : sample.reveal
        } else {
            surface(&batch, w: width, h: 48, padding: 24)
            let y = (placeAbove ? -ph - 8 : 56) - direction * (1 - p) * (ph * 0.08 + 12)
            batch.pose(part("panel"), x: shift, y: y, scale: 0.92 + 0.08 * p, alpha: Physics.clamp(p))
            reveal = elapsed
        }
        for row in all("option") {
            guard case let .record(tag) = row.style.hostData else { continue }
            let wait = 0.06 * min(tag.number("index"), 5)
            let amount = reduced || (!open && kind != .select) ? 1 : Physics.clamp((reveal - wait) / 0.22)
            batch.pose(row, y: 6 * (1 - amount), alpha: amount)
        }
    }

    @inline(__always)
    private func flash(_ a: Double, _ b: Double, body: Double, panel: Double = 0) -> (Double, Double, Double, Double) {
        let wide = Self.ease(position.x)
        let small = 1 - Self.ease((width / 48 - 2) / 0.4)
        let reach = 48 * (1.65 - 0.95 * small + Physics.clamp(spread.x) * (3 - 2.3 * small))
        let r = reach + wide * max(0, 1.8 * sqrt(a * a + b * b) - reach)
        return (touch.x * (1 - wide), (touch.y - body) * (1 - wide) + wide * panel,
                -r, glow.x > 0.004 ? 3.55 * glow.x : 0)
    }

    /// The near edge remains attached until the bridge releases. A reversal
    /// samples the same geometry backwards, including the recoil and glow.
    private func stretchPanel(_ batch: inout LoomPresentation, pw: Double, ph: Double,
                              direction: Double, dark: Bool, bridge: Double, recoil: Double) {
        let p = position.x
        let hold = bridge * Self.ease(p / 0.6)
        let near = -6 + (18 - 11 * bridge) * Self.ease(p / 0.3)
        let far = -1 + (ph + 13) * p
        let b = max(0.5, abs(far - near) * 0.5)
        let a = pw * 0.5 * (0.6 + 0.4 * p) * (1 - 0.012 * recoil)
        let frost = Self.ease(far / 48)
        let active = popupTime > 0
        let span = active ? ph + 12 : 0
        let rim = active ? 104.0 : 36
        let left = rim + max(0, -shift), top = rim + (placeAbove ? span : 0)
        let cx = left + width / 2, cy = top + 24
        let lift = direction * 6 * hold
        let panelY = cy + direction * (24 + (near + far) * 0.5)
        let pose = Pose(self, width, 48)
        let light = flash(a, b, body: lift, panel: panelY - (cy + lift))
        let lens = part("select")
        batch.pose(part("trigger"), y: lift)
        batch.pose(lens, width: left + max(width, pw + shift) + rim, height: 48 + rim * 2 + span, x: -left, y: -top)
        batch.uniforms(lens) { v in
            v.setVec4(0, cx, cy + lift, pose.halfW - 1.5 * hold + 3.2 * recoil, pose.halfH + hold - 2 * recoil)
            v.setVec4(1, 24, active ? 6 : 8, 1, 0.6)
            v.setVec4(3, dark ? 1 : 0, 0, 0.12, active ? (dark ? 0.79 : 0.08) : 0.10)
            if active {
                v.setVec4(4, left + shift + pw / 2, panelY, a, b)
                v.setVec4(5, min(b, 24 * (1 + 0.8 * bridge)), max(0.05, 50 * bridge * Self.ease(far / 90)),
                          pw * (0.2 + 0.4 * bridge), frost)
            } else {
                v.setVec4(4, 0, 0, 0, 0)
                v.setVec4(5, 0, 0.03, 0, 0)
            }
            v.setVec4(6, light.0, light.1, light.2, light.3)
            v.setVec4(7, touch.x, touch.y - lift, shine.x, frost)
        }
    }

    /// One measured plane for the backdrop, clip, and slotted content. The
    /// original trigger stays in the tree for focus and placement.
    private func morphPanel(_ batch: inout LoomPresentation, pw: Double, ph: Double, dark: Bool) {
        guard morph.count == 13 else { return }
        let p = morph[0], calm = morph[4]
        let active = open || p > 0 || morph[12] > 0
        let custom = kind == .popover
        let pose = Pose(self, width, 48)
        let a = pose.halfW + (pw / 2 - pose.halfW) * morph[2]
        let b = pose.halfH + (ph / 2 - pose.halfH) * p
        let cap = min(a, b)
        let radius = min(cap, cap + ((custom ? 26 : 24) - cap) * Self.ease((calm - 0.3) / 0.7))
        let settled = abs(p - 1) < 0.001 && abs(morph[2] - 1) < 0.001 && calm > 0.999 && morph[6] > 0.9995
        let fit = (!active || settled) ? (1.0, 1.0)
            : Physics.popupZoom(hx: a, hy: b, radius: radius, width: pw, height: ph, padding: custom ? 12 : 6)
        let dx = p * (shift + (pw - width) / 2)
        let offset = (custom ? -1.0 : 1) * (80 * morph[8] * (1 - p) - 60 * max(0, p - morph[6]))
        let dy = p * (shiftY + (ph - 48) / 2) + offset
        let frost = Self.ease(calm / 0.05)
        let rim = active ? 104.0 : 36
        let lens = part("panelLens")
        let light = flash(a, b, body: dy)
        let spill = Self.ease(max(2 * a - width, 2 * b - 48) / 48)
        batch.pose(part("morph"), width: 2 * a, height: 2 * b, x: width / 2 + dx - a, y: 24 + dy - b)
        batch.pose(lens, width: 2 * (a + rim), height: 2 * (b + rim))
        batch.uniforms(lens) { v in
            v.setVec4(0, a + rim, b + rim, a, b)
            v.setVec4(1, radius, 8, 1, 0.6)
            v.setVec4(3, dark ? 1 : 0, 10.25 * frost, 0.12, dark ? 0.79 : 0.08)
            v.setVec4(5, 0, 0.03, 0, frost)
            v.setVec4(6, light.0, light.1, light.2, light.3)
            v.setVec4(7, touch.x, touch.y - dy, shine.x, spill)
        }
        batch.pose(part("fit"), sx: fit.0, sy: fit.1)
        batch.pose(part("panel"), width: 2 * a, height: 2 * b, alpha: panelAlpha, blur: 5.5 * (1 - Self.ease(calm)), radius: radius)
        batch.pose(part("arrow"), angle: 180 * Physics.clamp(p))
    }
}
