import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI

extension GlassControl {
    var tabTravel: Double { Physics.clamp(abs(position.x - target) * 1.6 + press.x) }

    func tabs(_ batch: inout LoomPresentation, dark: Bool) {
        guard count > 0 else { return }
        let w = width, item = (w - 8) / Double(count)
        let travel = tabTravel, frost = 1 - travel
        let x = 32 + item * (position.x + 0.5)
        let a = max(1, (item * 0.5 - 2) * (1 + 0.12 * travel))
        let b = 20 * (1 + 0.35 * travel)
        let light = glow.x
        let shadow = travel > 0 || light > 0.004 ? 0.12 * (0.55 + 0.45 * travel) : 0
        batch.uniforms(part("track")) { v in
            v.setVec4(0, x, 55, a, b)
            v.setVec4(1, 999, 16.8 + (27.9 - 16.8) * travel, (6 + 31 * travel) * 0.45 * (0.06 + 0.94 * travel), frost)
            v.setVec4(2, 1, 1, 0, 0.12 * travel)
            v.setVec4(3, dark ? 1 : 0, 0.55 * travel, shadow, 0.08 * travel)
            v.setVec4(4, touch.x + w / 2 + 28 - x, touch.y, light, light * (dark ? 0.16 : 0.3))
            v.setVec4(5, 0, -0.8, Physics.clamp(1.8 * max(a, b), 36, 180), 0)
            v.setVec4(6, 0.12 * travel, 1, 0, 0)
            v.setVec4(7, 1, 0, 48 * (1.6 + 1.2 * spread.x), 3.55 * light)
        }
        batch.uniforms(part("frost"), count: 7) { v in
            v.setVec4(0, x, 55, a, b)
            v.setVec4(1, 999, 0, 0, frost)
        }
    }

    func group(_ batch: inout LoomPresentation, dark: Bool) {
        guard count > 0 else { return }
        let pitch = (width + 8) / Double(count), w = pitch - 8
        let x = touch.x + width / 2 - Double(selection) * pitch - w / 2
        let pressClamped = Physics.clamp(press.x, -0.12, 1.15)
        let growth = min(0.08, 12 / w)
        for (index, strip) in all("pills").enumerated() {
            let length = min(4, count - 4 * index)
            guard length > 0 else { continue }
            let hot = selection - 4 * index
            batch.uniforms(strip) { v in
                for j in 0..<length {
                    let grow = j == hot ? 1 + growth * pressClamped : 1
                    let a = w / 2 * grow + (j == hot ? 3.2 * hx.x : 0)
                    let b = 20 * grow + (j == hot ? 3.2 * hy.x : 0)
                    v.setVec4(j, 32 + w / 2 + Double(j) * pitch, 52, a, b)
                }
                v.setVec4(5, (0..<length).contains(hot) ? Double(hot + 1) : 0, 3.55 * glow.x, x, touch.y)
                v.setVec4(6, dark ? 1 : 0, 40 * (1.65 + spread.x * 3), -40, shine.x)
            }
        }
    }

    func accordion(_ batch: inout LoomPresentation) {
        let h = contentHeight
        let p = max(0, position.x), content = h * p
        let total = 46 + content
        batch.pose(element, height: total)
        batch.pose(part("stack"), height: total)
        batch.pose(part("clip"), height: content)
        batch.pose(part("answer"), y: -6 * (1 - answer), alpha: answer)
        batch.pose(part("chevron"), angle: 180 * chevron)
        batch.pose(part("tiles"), height: total + 16)
        batch.uniforms(part("tiles")) { v in
            v.setScalarList(2, 0.45 * glow.x)
            v.setScalarList(3, (46 + h) * (1.6 + 1.2 * spread.x))
            v.setVec4(4, width + 16, total + 16, 0, 10.25)
            v.setScalarList(5, p)
            v.setScalarList(7, total)
        }
    }

    func slideToConfirm(_ batch: inout LoomPresentation, reduced: Bool, dark: Bool) {
        let p = data.number("preview", Physics.clamp(position.x)), clear = Physics.clamp(press.x)
        let thumb = 32 + (width - 64) * p, r = 26 + 8 * clear
        let check = presented ? (reduced ? 1 : Self.ease(elapsed / 0.24)) : 0
        batch.pose(part("fill"), width: thumb + 32, alpha: 0.14 + 0.86 * p)
        if let caption = part("caption") {
            let half = -(caption.style.width ?? 0) / 2
            batch.pose(caption, x: 22 + 12 * p + (half - floor(half)) + 0.5, alpha: 1 - p)
        }
        batch.uniforms(part("shimmer"), count: 7) { v in
            v.setFirstInList(0, elapsed.truncatingRemainder(dividingBy: 2) * 0.5)
        }
        batch.uniforms(part("rail")) { v in
            v.setVec4(0, thumb + 28, 60, r, r)
            v.setVec4(1, 999, 36.96 + 24.42 * clear, (5.94 + 30.69 * clear) * (0.06 + 0.94 * clear), 1 - clear)
            v.setVec4(2, dark ? 1 : 0, check, glow.x, 0.12 * clear)
            v.setVec4(3, dark ? 1 : 0, 0.55, 0.12 * (0.55 + 0.45 * clear), 0.08)
            v.setVec4(4, touch.x, touch.y, glow.x, 0.24 * glow.x)
            v.setVec4(6, 0.12 * clear, 0, 2, 0)
            v.setVec4(7, width / 2 + 28, 32, width / 2, clear * 4)
        }
        if let element {
            batch.update(element) { style in
                let percent = Value.string(String(Int((100 * p).rounded())))
                guard style.accessibilityValue != percent else { return [] }
                style.accessibilityValue = percent
                return .paint
            }
        }
    }
}

extension GlassControl {
    func reel(_ batch: inout LoomPresentation) {
        let n = count
        guard n > 0 else { return }
        let start = reelStart
        let at = position.x, base = Int(floor(at + 0.5))
        let loop = wraps
        let relabel = paintedReelBase != base
        paintedReelBase = base
        let rows = all("row")
        let selected = all("selected")
        // The three highlighted rows duplicate the middle of the eleven-row
        // wheel. Share their poses and only format numbers across row changes.
        for (offset, row) in rows.enumerated() {
            let i = base + offset - 5
            let delta = Double(i) - at
            var label: String?
            if relabel {
                let value = (loop ? (i % n + n) % n : i) + start
                label = !loop && !(0..<n).contains(i) ? "" : (loop && value < 10 ? "0" : "") + String(value)
            }
            let slot = Physics.drumSlotPose(deltaRows: delta, drumRadius: 120.96)
            batch.pose(row, y: slot.y, sx: slot.sx, sy: slot.sy, alpha: slot.opacity, text: label)
            let selectedIndex = offset - 4
            if selectedIndex >= 0 && selectedIndex < selected.count {
                batch.pose(selected[selectedIndex], y: slot.y, sx: slot.sx, sy: slot.sy, alpha: 1, text: label)
            }
        }
    }

    func slides(_ batch: inout LoomPresentation, reduced: Bool) {
        guard let carousel else { return }
        let page = reduced && !dragging ? target : carousel.position
        let vertical = self.vertical
        let pitch = self.pitch
        let padding = (length + 40 - (pitch - 16)) * 0.5
        let remainder = padding - floor(padding)
        for child in all("slide") {
            guard case let .record(tag) = child.style.hostData else { continue }
            let d = tag.number("index") - page
            let far = min(1, abs(d)), offset = d * pitch + remainder
            batch.pose(child, x: vertical ? 0 : offset, y: vertical ? offset : 0,
                       scale: 1 - 0.10 * far, alpha: 1 - 0.50 * far)
        }
        let bases = all("indicatorBase"), fills = all("indicatorFill")
        for (j, dot) in all("indicator").enumerated() {
            guard case let .record(tag) = dot.style.hostData, let i = tag["index"]?.asInt,
                  carousel.dots.indices.contains(i), bases.indices.contains(j), fills.indices.contains(j) else { continue }
            let t = reduced ? (carouselPage == i ? 1.0 : 0.0) : carousel.dots[i]
            let width = 7 + 12 * t, fill = width * t
            batch.pose(dot, width: 22 + 12 * t)
            batch.pose(bases[j], width: width)
            batch.pose(fills[j], width: fill, x: -floor((width - fill) * 0.5))
        }
    }
}
