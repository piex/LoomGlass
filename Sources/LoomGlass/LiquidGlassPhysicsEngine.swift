import AppKit
import CoreText
import Foundation
import LoomCore
@_spi(LoomTools) import LoomUI

public struct LiquidGlassSpringSpec: Equatable {
    public let omega: Double
    public let zeta: Double

    public init(omega: Double, zeta: Double) {
        self.omega = omega
        self.zeta = zeta
    }

    public static let press = LiquidGlassSpringSpec(omega: 16, zeta: 0.6)
    public static let hoverX = LiquidGlassSpringSpec(omega: 17, zeta: 0.42)
    public static let hoverY = LiquidGlassSpringSpec(omega: 12, zeta: 0.34)
    public static let dropletOut = LiquidGlassSpringSpec(omega: 5, zeta: 0.72)
    public static let dropletIn = LiquidGlassSpringSpec(omega: 13, zeta: 0.7)
    public static let budBody = LiquidGlassSpringSpec(omega: 9, zeta: 0.6)
    public static let budOut = LiquidGlassSpringSpec(omega: 10.8, zeta: 0.75)
    public static let budIn = LiquidGlassSpringSpec(omega: 31.46, zeta: 1.0)
    public static let slide = LiquidGlassSpringSpec(omega: 14, zeta: 0.75)
    public static let drag = LiquidGlassSpringSpec(omega: 40, zeta: 0.999)
}

public struct LiquidGlassSpringState: Equatable {
    public var x: Double
    public var v: Double

    public init(x: Double = 0, v: Double = 0) {
        self.x = x
        self.v = v
    }

    @discardableResult
    public mutating func step(to target: Double, spec: LiquidGlassSpringSpec, dt: Double) -> Bool {
        guard dt > 0 else { return abs(x - target) > 1e-5 }
        let d = x - target
        if spec.zeta > 0.9995 {
            let b = v + spec.omega * d
            let e = exp(-spec.omega * dt)
            x = target + (d + b * dt) * e
            v = (v - spec.omega * b * dt) * e
        } else {
            let zetaOmega = spec.zeta * spec.omega
            let wd = spec.omega * sqrt(max(1e-9, 1 - spec.zeta * spec.zeta))
            let b = (v + zetaOmega * d) / wd
            let e = exp(-zetaOmega * dt)
            var s = 0.0, c = 0.0
            __sincos(wd * dt, &s, &c)
            let nextD = (d * c + b * s) * e
            x = target + nextD
            v = e * wd * (b * c - d * s) - zetaOmega * nextD
        }
        let scale = max(1.0, abs(target))
        let settled = abs(x - target) < 5e-4 * scale && abs(v) < 0.005 * scale
        if settled {
            x = target
            v = 0
        }
        return !settled
    }
}

public struct ControlLensMetrics: Equatable {
    public let hx: Double
    public let hy: Double
    public let radius: Double
    public let bevel: Double
    public let refract: Double
    public let disp: Double
    public let frost: Double
    public let rim: Double
    public let caustic: Double
    public let shadowOpacity: Double
}

public enum LiquidGlassPhysics {
    public static func clamp(_ v: Double, _ lo: Double = 0, _ hi: Double = 1) -> Double {
        min(hi, max(lo, v))
    }

    public static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }

    public static func smoothstep(_ a: Double, _ b: Double, _ v: Double) -> Double {
        guard abs(b - a) > 1e-9 else { return v >= b ? 1 : 0 }
        let t = clamp((v - a) / (b - a), 0, 1)
        return t * t * (3 - 2 * t)
    }

    public static func rubberBand(offset: Double, limit: Double, resistance: Double = 0.55) -> Double {
        guard limit > 0 else { return 0 }
        let sign: Double = offset < 0 ? -1 : (offset > 0 ? 1 : 0)
        return sign * limit * (1.0 - 1.0 / ((abs(offset) * resistance) / limit + 1.0))
    }

    public static func pullTransform(dx: Double, dy: Double, width: Double, height: Double) -> (tx: Double, ty: Double, sx: Double, sy: Double) {
        let longer = max(width, height)
        let small = longer <= 72.0
        let limit = small ? (4.0 + 0.15 * longer) : min(10.0, 3.0 + 0.04 * longer)
        let tx = rubberBand(offset: dx, limit: limit, resistance: 0.55)
        let ty = rubberBand(offset: dy, limit: limit, resistance: 0.55)
        let maxStretch = small ? 0.20 : 0.12
        let rawSx = clamp(0.5 * abs(tx) / max(width, 16.0), 0, maxStretch)
        let rawSy = clamp(0.5 * abs(ty) / max(height, 16.0), 0, maxStretch)
        let sx = (1.0 + rawSx) / sqrt(1.0 + rawSy)
        let sy = (1.0 + rawSy) / sqrt(1.0 + rawSx)
        return (tx, ty, sx, sy)
    }

    public static func cohesionSoftness(height: Double, gap: Double) -> Double {
        let reach = min(max(1.2 * height, 2.0), 6.0)
        return reach * (1.0 - smoothstep(0.5, 1.0, gap / reach))
    }

    public static func pressedLens(
        press: Double,
        restW: Double,
        restH: Double,
        lensW: Double,
        lensH: Double,
        frostAtRest: Double
    ) -> ControlLensMetrics {
        let p = clamp(press, -0.12, 1.15)
        let pc = clamp(press, 0, 1)
        let hx = lerp(restW * 0.5, lensW * 0.5, p)
        let hy = lerp(restH * 0.5, lensH * 0.5, p)
        let frost = clamp(frostAtRest * (1.0 - pc), 0, 1)
        let clear = 1.0 - frost
        let unitScale = max(lensH / 52.0, 0.45)
        let radius = min(lerp(restH * 0.5, 28.0 * unitScale, pc), max(1.0, min(hx, hy) - 0.5))
        let bevel = max(lerp(restH * 0.42, 16.0 * unitScale, pc), 2.0)
        let refract = lerp(2.2 * unitScale, 11.5 * unitScale, pc) * lerp(0.08, 1.0, clear)
        let disp = 0.12 * clear
        let rim = 0.55 * lerp(0.06, 1.0, clear)
        let caustic = 0.08 * clear
        let shadowOpacity = 0.13 * lerp(0.55, 1.0, pc) * max(clear, 0.28)
        return ControlLensMetrics(
            hx: hx,
            hy: hy,
            radius: radius,
            bevel: bevel,
            refract: refract,
            disp: disp,
            frost: frost,
            rim: rim,
            caustic: caustic,
            shadowOpacity: shadowOpacity
        )
    }

    public static func gridFade(col: Int, row: Int, cols: Int, rows: Int) -> Double {
        guard cols > 1, rows > 1 else { return 1 }
        let nx = (Double(col) - Double(cols - 1) * 0.5) / (Double(cols) * 0.5)
        let ny = (Double(row) - Double(rows - 1) * 0.5) / (Double(rows) * 0.5)
        let dist = hypot(nx, ny)
        return clamp((1.0 - dist) / 0.45, 0, 1)
    }

    public static func drumSlot(deltaRows: Double, drumRadius: Double = 94.0) -> (y: Double, scale: Double, opacity: Double, visible: Bool) {
        let degPerRow = 20.0
        let angleDeg = deltaRows * degPerRow
        if abs(angleDeg) >= 90.0 - 0.001 * 180.0 / .pi {
            return (0, 0.5, 0, false)
        }
        let rad = angleDeg * .pi / 180.0
        var s = 0.0, c = 0.0
        __sincos(rad, &s, &c)
        let y = s * drumRadius
        let cosA = max(0, c)
        let scale = 4.0 / (5.0 - cosA)
        let opacity = cosA * sqrt(cosA)
        return (y, scale, opacity, true)
    }

    @inline(__always)
    static func drumSlotPose(deltaRows: Double, drumRadius: Double) -> (y: Double, sx: Double, sy: Double, opacity: Double) {
        let angleDeg = deltaRows * 20.0
        if abs(angleDeg) >= 90.0 - 0.001 * 180.0 / .pi {
            return (0, 0.5, 0.5 * max(0, cos(deltaRows * 0.3490658504)), 0)
        }
        let rad = angleDeg * .pi / 180.0
        var s = 0.0, c = 0.0
        __sincos(rad, &s, &c)
        let cosA = max(0, c)
        let scale = 4.0 / (5.0 - cosA)
        return (s * drumRadius, scale, scale * cosA, cosA * sqrt(cosA))
    }

    // glass-popup.tsx records the opening and plays those frames backwards on close.
    // Fixed-rate samples keep the same bridge and recoil when the display rate changes.
    private struct PopupFrame {
        var open = 0.0
        var bridge = 0.0
        var recoil = 0.0
        var reveal = 0.0
    }
    private static let popupFrames: [PopupFrame] = {
        let dt = 1.0 / 120
        var open = LiquidGlassSpringState(), bridge = LiquidGlassSpringState(), recoil = LiquidGlassSpringState()
        var frames = [PopupFrame()]
        var wasJoined = false, pushed = false, snapped = false
        var reveal = 0.0
        for _ in 0..<240 {
            open.step(to: 1, spec: .init(omega: 11, zeta: 1), dt: dt)
            let attached = open.x < 0.1
            bridge.step(to: attached ? 1 : 0, spec: .init(omega: attached ? 28 : (snapped ? 16 : 5.6), zeta: 1), dt: dt)
            let near = lerp(-6, 12 - 11 * bridge.x, smoothstep(0, 0.3, open.x))
            let far = lerp(-1, 184, open.x)
            let hold = bridge.x * smoothstep(0, 0.6, open.x)
            let joined = 50 * bridge.x * smoothstep(0, 90, far) > 2 * max(near - 7 * hold, 0)
            if !pushed && open.x > 0.02 { pushed = true; recoil.v += 0.5 }
            if wasJoined && !joined && !snapped { snapped = true; recoil.v += 1 }
            wasJoined = joined
            recoil.step(to: 0, spec: .init(omega: 4 / sqrt(6), zeta: 0.999), dt: dt)
            if open.x > 0.85 { reveal = min(0.46, reveal + dt) }
            frames.append(.init(open: open.x, bridge: bridge.x, recoil: recoil.x, reveal: reveal))
            if open.x >= 0.995 && bridge.x <= 0.02 && reveal >= 0.46 { break }
        }
        return frames
    }()

    struct PopupSample {
        let open, bridge, recoil, reveal, duration: Double
    }

    static var popupDuration: Double { Double(popupFrames.count - 1) / 120 }

    @inline(__always)
    static func popupSampleValues(at seconds: Double) -> PopupSample {
        let last = popupFrames.count - 1
        let sample = clamp(seconds * 120, 0, Double(last))
        let lower = Int(sample)
        let a = popupFrames[lower], b = popupFrames[min(lower + 1, last)]
        let fraction = sample - Double(lower)
        return PopupSample(
            open: lerp(a.open, b.open, fraction),
            bridge: lerp(a.bridge, b.bridge, fraction),
            recoil: lerp(a.recoil, b.recoil, fraction),
            reveal: lerp(a.reveal, b.reveal, fraction),
            duration: popupDuration
        )
    }

    static func popupSample(at seconds: Double) -> [Double] {
        let s = popupSampleValues(at: seconds)
        return [s.open, s.bridge, s.recoil, s.reveal, s.duration]
    }

    // GlassPopup's "morph" opening. Keep each spring's velocity so an interrupted close
    // can open from its current shape without replaying the initial throw.
    static func stepMorphInPlace(_ state: inout [Double], open: Bool, dt: Double, reduced: Bool) {
        if state.count != 13 { state = Array(repeating: 0, count: 13) }
        let target = open ? 1.0 : 0.0
        if open && state[11] == 0 {
            state[10] = state[0] > 0.02 ? 0.2 : 0
            if state[10] == 0 { state[9] += 1 }
        }
        state[11] = target
        let elapsed = state[10]
        state[10] = open ? min(1, elapsed + dt) : 0
        var moving = open && elapsed < 0.2
        func advance(_ index: Int, to goal: Double, omega: Double, zeta: Double) {
            var spring = LiquidGlassSpringState(x: state[index], v: state[index + 1])
            if reduced { spring = .init(x: goal) }
            else if spring.step(to: goal, spec: .init(omega: omega, zeta: zeta), dt: dt) { moving = true }
            state[index] = spring.x
            state[index + 1] = spring.v
        }
        if reduced || !open || elapsed >= 0.1 {
            advance(0, to: target, omega: open ? 30 : 14, zeta: 1)
            advance(2, to: target, omega: open ? 16 : 14, zeta: open ? 0.58 : 1)
            advance(4, to: target, omega: open ? 12 : 14, zeta: 1)
        }
        if reduced || !open || state[10] >= 0.2 { advance(6, to: target, omega: open ? 9 : 14, zeta: 1) }
        advance(8, to: 0, omega: open ? 17.5 / sqrt(8) : 14, zeta: open ? 0.6 : 1)
        if abs(state[8]) < 0.006 && abs(state[9]) < 0.02 {
            state[8] = 0
            state[9] = 0
        }
        if !open && max(state[0], state[2], state[4]) < 0.004 {
            for i in 0..<8 { state[i] = 0 }
            moving = state[8] != 0 || state[9] != 0
        }
        state[12] = moving && !reduced ? 1 : 0
    }

    static func stepMorph(_ initial: [Double], open: Bool, dt: Double, reduced: Bool) -> [Double] {
        var state = initial
        stepMorphInPlace(&state, open: open, dt: dt, reduced: reduced)
        return state
    }

    // glass-popup.tsx fitIn. Constrain the list's corners to the current rounded
    // surface, keeping the text close to its original aspect ratio as it opens.
    static func popupZoom(hx: Double, hy: Double, radius: Double, width: Double,
                          height: Double, padding: Double) -> (Double, Double) {
        guard width > 0, height > 0, hx > 0, hy > 0 else { return (0, 0) }
        let fx = 2 * hx / width, fy = 2 * hy / height
        let even = sqrt(fx * fy)
        let sx = clamp(even * clamp(fx / even, 1 / 1.06, 1.06), 0.1, 1.5)
        let sy = clamp(even * clamp(fy / even, 1 / 1.06, 1.06), 0.1, 1.5)
        let r = min(hx, hy, radius)
        func fits(_ k: Double) -> Bool {
            let dx = (width * 0.5 - padding) * sx * k
            let dy = (height * 0.5 - padding) * sy * k
            guard dx <= hx + 0.5, dy <= hy + 0.5 else { return false }
            let x = max(0, dx - hx + r), y = max(0, dy - hy + r)
            return x*x + y*y <= (r + 0.5) * (r + 0.5)
        }
        if fits(1) { return (sx, sy) }
        var lo = 0.2, hi = 1.0
        for _ in 0..<12 {
            let mid = (lo + hi) * 0.5
            if fits(mid) { lo = mid } else { hi = mid }
        }
        return (sx * lo, sy * lo)
    }

    static func bezierEase(_ progress: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, steps: Int = 16) -> Double {
        let x = clamp(progress)
        guard x > 0 && x < 1 else { return x }
        let cx = 3 * x1
        let bx = 3 * (x2 - x1) - cx
        let ax = 1 - cx - bx
        var lo = 0.0, hi = 1.0
        for _ in 0..<steps {
            let t = (lo + hi) * 0.5
            if ((ax * t + bx) * t + cx) * t < x { lo = t } else { hi = t }
        }
        let t = (lo + hi) * 0.5
        let cy = 3 * y1
        let by = 3 * (y2 - y1) - cy
        let ay = 1 - cy - by
        return ((ay * t + by) * t + cy) * t
    }

    public static let libraryDeclaration = LoomLibrary(
        name: "lg",
        summary: "Liquid Glass spring physics, optical lens metrics, drum projection and docs helpers.",
        functions: [
            LoomFunction("carouselState", ["count","page","interval"], access: .public,
                         summary: "New independent carousel, with a zero-based page and an interval in seconds."),
            LoomFunction("carousel", ["state","event","value","pitch","dimension","now","reduced","displayPeriod"], access: .public,
                         summary: "Apply an input or display tick on the carousel's main axis."),
            LoomFunction("counterFrame", ["prior","old","text","dt","follow","em","reduced"], access: .public,
                         summary: "Roll digits from the current drum positions, preserving interrupted motion."),
            LoomFunction("morphFrame", ["state", "open", "dt", "reduced"], access: .public,
                         summary: "Advance both sides, the corners, drop and throw of a morphing surface."),
            LoomFunction("popupZoom", ["hx", "hy", "radius", "width", "height", "padding"], access: .public,
                         summary: "Fit the popup content inside the moving rounded glass."),
            LoomFunction("popupFrame", ["seconds"], access: .public,
                         summary: "Sample the stretching select's recorded opening or reverse playback."),
            LoomFunction("badgePitch", ["label"], access: .public, summary: "Width of one badge label and its separator."),
            LoomFunction("emailValid", ["address"], access: .public, summary: "Check a single HTML email input value."),
            LoomFunction("prepareWave", [], kind: .action, access: .public, summary: "Prepare visible child effects while a turn is pending."),
            LoomFunction("waveDuration", ["direction"], access: .public, summary: "Full Sweep runtime in seconds, including anticipation and the light left on the rim."),
            LoomFunction("waveFrame", ["direction","progress","width","height","x","y","sourceRadius","dark"], access: .public,
                         summary: "Shared wave front, lens strength, rim clearing and particles for Action Button and Sweep."),
            LoomFunction("waveRimEase", ["progress"], access: .public, summary: "Sweep edge-light clearing curve."),
            LoomFunction("fieldTextWidth", ["text"], access: .public, summary: "Core Text advance of a regular 16 pt glass field placeholder."),
            LoomFunction("standardEase", ["progress"], access: .public, summary: "CSS transition timing curve cubic-bezier(0.4,0,0.2,1)."),
            LoomFunction("toastLabelEase", ["progress"], access: .public, summary: "Fade curve for text behind the front notification."),
            LoomFunction("toastDrawEase", ["progress"], access: .public, summary: "Draw the success mark on an arriving notification."),
            LoomFunction("toastSwipeEase", ["progress", "dismiss"], access: .public, summary: "Translation after a notification swipe ends."),
            LoomFunction("announceToast", ["message","urgent"], kind: .action, access: .public, summary: "Announce a notification to VoiceOver."),
            LoomFunction("toastResist", ["distance"], access: .public, summary: "Rubber-band a swipe away from the notification edge."),
            LoomFunction("waveTravelEase", ["progress"], access: .public, summary: "Spatial travel of the expanding sweep ring."),
            LoomFunction("sendFillPath", ["tail", "head", "lift"], access: .public, summary: "Outline of the XL confirmation fill joining its trailing cap to the thumb."),
            LoomFunction("accordionLines", ["title", "body", "width"], access: .public, summary: "Lines of an accordion card, with room for a medium-weight title."),
            LoomFunction("accordionEase", ["progress"], access: .public, summary: "Size transition of an accordion pill."),
            LoomFunction("emailShakeEase", ["progress"], access: .public, summary: "Ease-in segment of the email field shake."),
            LoomFunction("groupRevealEase", ["progress"], access: .public, summary: "Button group label and padding transition."),
            LoomFunction("quickEase", ["progress"], access: .public,
                         summary: "Quick glass tempo, cubic-bezier(.23,1,.32,1)."),
            LoomFunction("controlLabelWidth", ["label", "description"], access: .public,
                         summary: "Intrinsic width of the switch or checkbox text column."),
            LoomFunction("actionCaptionWidth", ["label"], access: .public,
                         summary: "Shaped width of a regular 14 pt action caption and its decoration."),
            LoomFunction("buttonTextWidth", ["label", "height"], access: .public,
                         summary: "Intrinsic Geist text advance for a glass button size."),
            LoomFunction("swapTextWidth", ["label"], access: .public,
                         summary: "GlassSwap letter spans measured on the browser's 1/64 pt layout grid."),
            LoomFunction("buttonPassiveWidth", ["label"], access: .public,
                         summary: "Intrinsic Geist medium advance for a passive toolbar label."),
            LoomFunction("mixGlassColor", ["from", "to", "progress"], access: .public,
                         summary: "Interpolate two opaque sRGB colours as in GlassLayer.mixRgb."),
            LoomFunction("swapInk", ["ink", "amount"], access: .public,
                         summary: "CSS brightness for the neutral GlassSwap label inks."),
            LoomFunction("confirmationInk", ["amount"], access: .public,
                         summary: "Neutral-900 to white in the thumb's 150 ms color transition."),
            LoomFunction("confirmationTextWidth", ["label", "semibold"], access: .public,
                         summary: "Shaped Geist advance for the confirmation label or alarm action."),
            LoomFunction("trackedLabel", ["label", "token", "spacing"], access: .public,
                         summary: "Tracked advance and glyph positions in an even-width, centred text run."),
            LoomFunction("buttonLetterCenters", ["label"], access: .public,
                         summary: "Glyph centers relative to the middle of the full button label."),
            LoomFunction("dialogLabelWidth", ["label"], access: .public, summary: "Intrinsic width of the dialog trigger label."),
            LoomFunction("dialogFadeIn", ["progress"], access: .public, summary: "CSS ease-out for the dialog pane opacity."),
            LoomFunction("dialogExitEase", ["progress"], access: .public,
                         summary: "Dialog exit transition, cubic-bezier(.23,1,.32,1)."),
            LoomFunction("actionWidthEase", ["progress"], access: .public,
                         summary: "Width transition of the action button, cubic-bezier(.2,.8,.2,1)."),
            LoomFunction("weekdayName", ["timestamp"], access: .public, summary: "Localized weekday for a calendar card."),
            LoomFunction("reelReveal", ["progress"], access: .public, summary: "Date column fade on entry."),
            LoomFunction("datePreset", ["kind", "timestamp"], access: .public,
                         summary: "Calendar fields for the hourly, tomorrow and next-Monday presets."),
            LoomFunction("reelSummary", ["year", "month", "day", "hour", "minute"], access: .public, summary: "Readable selected date and time."),
            LoomFunction("daysInMonth", ["year", "month"], access: .public, summary: "Gregorian month length, including leap years."),
            LoomFunction("pointerTime", [], access: .public, summary: "Event sample time in seconds, before rendering and dispatch latency."),
            LoomFunction("monotonicTime", [], access: .public, summary: "Monotonic pointer sample time, in seconds."),
            LoomFunction("screenDensity", [], kind: .source, access: .public,
                         summary: "Backing pixels per point for the current window."),
            LoomFunction("composingField", [], kind: .source, access: .app,
                         summary: "ID of the field displaying uncommitted IME text, or an empty string."),
            LoomFunction("animationFrame", ["running"], kind: .source, access: .public,
                         summary: "Active animation time in ms, display deadline in seconds and native frame interval in seconds."),
            LoomFunction("spring", ["position", "velocity", "target", "omega", "zeta", "dt"],
                         access: .public, summary: "Advance a damped spring and return its position and velocity."),
            LoomFunction(
                "gridFade",
                ["col", "row", "cols", "rows"],
                access: .public,
                summary: "Radial hairline grid cell opacity matching liquidglass.onemorethink.dev."
            ),
            LoomFunction(
                "rubberBand",
                ["offset", "limit", "resistance"],
                optional: 1,
                access: .public,
                summary: "Rubber-band drag resistance matching PULL in engine.ts."
            ),
            LoomFunction(
                "pullOffset",
                ["dx", "dy", "width", "height"],
                access: .public,
                summary: "Computes [tx, ty, sx, sy] gel pull translation and volume-preserving stretch."
            ),
            LoomFunction(
                "cohesion",
                ["height", "gap"],
                access: .public,
                summary: "Smooth-union bridge softness k between two glass bodies gap pt apart."
            ),
            LoomFunction(
                "controlLens",
                ["press", "restW", "restH", "lensW", "lensH", "frostAtRest"],
                access: .public,
                summary: "Returns [hx, hy, radius, bevel, refract, disp, frost, rim, caustic, shadow] for lg_control_lens."
            ),
            LoomFunction(
                "gooeyNeck",
                ["progress", "small"],
                optional: 1,
                access: .public,
                summary: "Computes gooey neck bridge softness k as a popup stretches and snaps."
            ),
            LoomFunction(
                "menuPour",
                ["progress", "triggerCenter", "triggerHalf", "menuCenter", "menuHalf"],
                access: .public,
                summary: "Computes [center, half] of a directional pouring GlassMenu along one axis."
            ),
            LoomFunction("drumRowsAt", ["offset", "radius"], access: .public, summary: "Entry offset at a tapped height on the cylindrical reel."),
            LoomFunction(
                "drumY",
                ["deltaRows", "radius"],
                optional: 1,
                access: .public,
                summary: "Vertical cylindrical projection offset for a GlassDateReel wheel entry."
            ),
            LoomFunction(
                "drumOpacity",
                ["deltaRows"],
                access: .public,
                summary: "Cylindrical falloff opacity for a GlassDateReel wheel entry."
            ),
            LoomFunction(
                "drumScale",
                ["deltaRows"],
                access: .public,
                summary: "Cylindrical perspective scale for a GlassDateReel wheel entry."
            ),
        ]
    )

    private static func hashUTF8(_ s: String, into hasher: inout Hasher) {
        hasher.combine(s.utf8.count)
        let hashed: Void? = s.utf8.withContiguousStorageIfAvailable { buf in
            hasher.combine(bytes: UnsafeRawBufferPointer(buf))
        }
        if hashed == nil {
            for byte in s.utf8 { hasher.combine(byte) }
        }
    }

    private final class AccordionCacheKey: NSObject {
        let width: Double
        let title: String
        let body: String
        private let cachedHash: Int

        init(width: Double, title: String, body: String) {
            self.width = width
            self.title = title
            self.body = body
            var hasher = Hasher()
            hasher.combine(width.bitPattern)
            LiquidGlassPhysics.hashUTF8(title, into: &hasher)
            LiquidGlassPhysics.hashUTF8(body, into: &hasher)
            self.cachedHash = hasher.finalize()
        }

        override var hash: Int { cachedHash }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? AccordionCacheKey else { return false }
            return width.bitPattern == other.width.bitPattern
                && title.utf8.elementsEqual(other.title.utf8)
                && body.utf8.elementsEqual(other.body.utf8)
        }
    }

    private final class TextAdvanceCacheKey: NSObject {
        let kind: UInt8
        let token: String
        let label: String
        private let cachedHash: Int

        init(kind: UInt8, token: String, label: String) {
            self.kind = kind
            self.token = token
            self.label = label
            var hasher = Hasher()
            hasher.combine(kind)
            LiquidGlassPhysics.hashUTF8(token, into: &hasher)
            LiquidGlassPhysics.hashUTF8(label, into: &hasher)
            self.cachedHash = hasher.finalize()
        }

        override var hash: Int { cachedHash }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? TextAdvanceCacheKey else { return false }
            return kind == other.kind
                && token.utf8.elementsEqual(other.token.utf8)
                && label.utf8.elementsEqual(other.label.utf8)
        }
    }

    private final class LetterLayoutCacheKey: NSObject {
        let token: String
        let trackingBits: UInt64?
        let text: String
        private let cachedHash: Int

        init(token: String, tracking: Double?, text: String) {
            self.token = token
            self.trackingBits = tracking?.bitPattern
            self.text = text
            var hasher = Hasher()
            hasher.combine(trackingBits)
            LiquidGlassPhysics.hashUTF8(token, into: &hasher)
            LiquidGlassPhysics.hashUTF8(text, into: &hasher)
            self.cachedHash = hasher.finalize()
        }

        override var hash: Int { cachedHash }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? LetterLayoutCacheKey else { return false }
            return trackingBits == other.trackingBits
                && token.utf8.elementsEqual(other.token.utf8)
                && text.utf8.elementsEqual(other.text.utf8)
        }
    }

    private static let grays = (0...255).map { String(format: "#%02x%02x%02x", $0, $0, $0) }
    private static let emailRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$"#
    )
    private static let calendarLock = NSLock()
    private static var cachedTimeZone = NSTimeZone.default
    private static var gregorianCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = cachedTimeZone
        return cal
    }()
    private static let reelFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "EEEE, MMMM d 'at' h:mm a"
        formatter.timeZone = cachedTimeZone
        return formatter
    }()

    private static func withGregorianCalendar<T>(_ body: (Calendar, DateFormatter) -> T) -> T {
        let current = NSTimeZone.default
        calendarLock.lock()
        defer { calendarLock.unlock() }
        if cachedTimeZone != current {
            cachedTimeZone = current
            gregorianCalendar.timeZone = current
            reelFormatter.timeZone = current
        }
        return body(gregorianCalendar, reelFormatter)
    }

    private static let accordionPanelsCache: NSCache<AccordionCacheKey, NSArray> = {
        let cache = NSCache<AccordionCacheKey, NSArray>()
        cache.countLimit = 64
        return cache
    }()
    private static let textAdvancesCache: NSCache<TextAdvanceCacheKey, NSNumber> = {
        let cache = NSCache<TextAdvanceCacheKey, NSNumber>()
        cache.countLimit = 512
        return cache
    }()
    private static let letterLabelsCache: NSCache<LetterLayoutCacheKey, NSArray> = {
        let cache = NSCache<LetterLayoutCacheKey, NSArray>()
        cache.countLimit = 128
        return cache
    }()

    private static func textAdvance(_ label: String, token: String) -> Double {
        let key = TextAdvanceCacheKey(kind: 0, token: token, label: label)
        if let cached = textAdvancesCache.object(forKey: key) { return cached.doubleValue }
        let font = GlassLibrary.lightTheme.nativeFonts[token] ?? GlassLibrary.dialogButtonFont
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: label, attributes: [.font: font]))
        let advance = CTLineGetTypographicBounds(line, nil, nil, nil)
        textAdvancesCache.setObject(NSNumber(value: advance), forKey: key)
        return advance
    }

    public static func registerImplementations(in libraries: LoomLibraries) {
        if libraries.libraries["lg"] == nil {
            libraries.declare(libraryDeclaration)
        }

        libraries.implement("lg.carouselState") { args in
            GlassCarousel(count: args[0].asInt ?? 1, page: args[1].asInt ?? 0, interval: args[2].asFiniteDouble ?? 3).value
        }
        libraries.implement("lg.carousel") { args in
            var state = GlassCarousel(args[0])
            state.handle(args[1].text, args[2].asFiniteDouble ?? 0, pitch: args[3].asFiniteDouble ?? 1,
                         dimension: args[4].asFiniteDouble ?? 1, now: args[5].asFiniteDouble ?? 0, reduced: args[6].isTruthy,
                         displayPeriod: args[7].asFiniteDouble ?? 0)
            return state.value
        }
        libraries.implement("lg.counterFrame") { args in
            GlassCounter.frame(previous: args[0], old: args[1].text, text: args[2].text,
                               dt: args[3].asDouble ?? 0, follow: args[4].isTruthy,
                               em: args[5].asDouble ?? 13, reduced: args[6].isTruthy)
        }
        libraries.implement("lg.morphFrame") { args in
            let initial = args[0].asList?.map { $0.asFiniteDouble ?? 0 } ?? []
            return .list(stepMorph(initial, open: args[1].isTruthy, dt: args[2].asFiniteDouble ?? 0,
                                   reduced: args[3].isTruthy).map(Value.double))
        }
        libraries.implement("lg.popupZoom") { args in
            let a = args.map { $0.asDouble ?? 0 }
            let (x, y) = popupZoom(hx: a[0], hy: a[1], radius: a[2], width: a[3], height: a[4], padding: a[5])
            return .list([.double(x), .double(y)])
        }
        libraries.implement("lg.popupFrame") { args in
            .list(popupSample(at: args[0].asFiniteDouble ?? 0).map(Value.double))
        }
        libraries.implement("lg.pointerTime") { _ in
            if Thread.isMainThread, let event = NSApp?.currentEvent,
               [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type) {
                return .double(event.timestamp)
            }
            return .double(ProcessInfo.processInfo.systemUptime)
        }
        libraries.implement("lg.monotonicTime") { _ in .double(CACurrentMediaTime()) }
        libraries.implement("lg.badgePitch") { args in
            let text = args[0].asString ?? ""
            let key = TextAdvanceCacheKey(kind: 1, token: "", label: text)
            if let cached = textAdvancesCache.object(forKey: key) { return .double(cached.doubleValue) }
            let pitch = Double((text as NSString).size(withAttributes: [.font: GlassLibrary.badgeFont]).width) + 12
            textAdvancesCache.setObject(NSNumber(value: pitch), forKey: key)
            return .double(pitch)
        }
        libraries.implement("lg.emailValid") { args in
            let address = args[0].text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let regex = emailRegex else { return .bool(false) }
            let range = NSRange(address.startIndex..., in: address)
            return .bool(regex.firstMatch(in: address, range: range) != nil)
        }
        libraries.implementAction("lg.prepareWave") { _, call in
            if let view = call.origin as? NSView { LoomShaders.prepareTransition(in: view) }
        }
        libraries.implement("lg.waveDuration") { args in
            .double((args[0].asInt ?? 0) == 0 ? GlassWave.Profile.ring.duration : GlassWave.Profile.side.duration)
        }
        libraries.implement("lg.waveFrame") { args in
            let from = GlassWave.Direction(rawValue: args[0].asInt ?? 0) ?? .center
            return GlassWave(direction: from, progress: args[1].asFiniteDouble ?? 0,
                             width: args[2].asFiniteDouble ?? 0, height: args[3].asFiniteDouble ?? 0,
                             x: args[4].asFiniteDouble ?? 0, y: args[5].asFiniteDouble ?? 0,
                             sourceRadius: args[6].asFiniteDouble ?? 24, dark: args[7].isTruthy).value
        }
        libraries.implement("lg.waveRimEase") { args in
            .double(bezierEase(args[0].asDouble ?? 0, 0.42, 0, 0.58, 1))
        }
        libraries.implementAction("lg.announceToast") { args, call in
            if let window = (call.origin as? NSView)?.window, case let .string(message) = args[0] {
                let priority: NSAccessibilityPriorityLevel = args[1].isTruthy ? .high : .medium
                NSAccessibility.post(element: window, notification: .announcementRequested,
                                     userInfo: [.announcement: message, .priority: priority.rawValue])
            }
        }
        libraries.implement("lg.toastResist") { args in
            let distance = args[0].asDouble ?? 0
            return .double(copysign(4 * log1p(abs(distance) / 4), distance))
        }
        for name in ["lg.standardEase", "lg.toastLabelEase"] {
            libraries.implement(name) { args in
                .double(bezierEase(args[0].asDouble ?? 0, 0.4, 0, 0.2, 1))
            }
        }
        libraries.implement("lg.toastDrawEase") { args in
            .double(bezierEase(args[0].asDouble ?? 0, 0.65, 0, 0.35, 1))
        }
        libraries.implement("lg.toastSwipeEase") { args in
            let progress = args[0].asDouble ?? 0
            return .double(args[1] == .bool(true) ? bezierEase(progress, 0.32, 0.72, 0, 1) : bezierEase(progress, 0.22, 1, 0.36, 1))
        }
        libraries.implement("lg.waveTravelEase") { args in
            .double(bezierEase(args[0].asDouble ?? 0, 0.22, 1, 0.36, 1))
        }
        // Layout at the final width, then clip during the transition. The first
        // line starts after the title. Keep a single word off the last line.
        libraries.implement("lg.accordionLines") { args in
            let title = args[0].text + "."
            let body = args[1].text
            let width = max(1, (args[2].asDouble ?? 400) - 56)
            let key = AccordionCacheKey(width: width, title: title, body: body)
            if let cached = accordionPanelsCache.object(forKey: key) as? [String] {
                return .list(cached.map(Value.string))
            }
            let regular: [NSAttributedString.Key: Any] = [.font: GlassLibrary.accordionFont]
            let titleWidth = (title as NSString).size(withAttributes: [.font: GlassLibrary.accordionTitleFont]).width
            func fits(_ line: String, _ index: Int) -> Bool {
                (line as NSString).size(withAttributes: regular).width + (index == 0 ? titleWidth + 4 : 0) <= width
            }
            var lines = [""]
            for part in body.split(separator: " ") {
                let i = lines.count - 1
                let next = (lines[i].isEmpty ? "" : lines[i] + " ") + String(part)
                if fits(next, i) || (i > 0 && lines[i].isEmpty) { lines[i] = next }
                else { lines.append(String(part)) }
            }
            if lines.count > 1, !lines.last!.contains(" ") {
                for index in (1..<lines.count).reversed() {
                    let prev = lines[index-1]
                    guard let split = prev.lastIndex(of: " ") else { break }
                    let candidate = String(prev[prev.index(after: split)...]) + " " + lines[index]
                    if !fits(candidate,index) { break }
                    lines[index-1] = String(prev[..<split])
                    lines[index] = candidate
                }
            }
            accordionPanelsCache.setObject(lines as NSArray, forKey: key)
            return .list(lines.map(Value.string))
        }
        libraries.implement("lg.accordionEase") { args in
            .double(bezierEase(args[0].asDouble ?? 0, 0.645, 0.045, 0.355, 1))
        }
        libraries.implement("lg.emailShakeEase") { args in
            .double(bezierEase(args[0].asDouble ?? 0, 0.42, 0, 1, 1))
        }
        libraries.implement("lg.groupRevealEase") { args in
            .double(bezierEase(args[0].asDouble ?? 0, 0.4, 0, 0.6, 1))
        }
        // Measure a shaped line before placement. Rounding each character or
        // the assembled view independently causes drift across a button row.
        libraries.implement("lg.fieldTextWidth") { args in
            .double(textAdvance(args[0].text, token: "tileFAQ"))
        }
        libraries.implement("lg.controlLabelWidth") { args in
            .double(max(textAdvance(args[0].text, token: "controlLabel"), textAdvance(args[1].text, token: "toolHint")))
        }
        libraries.implement("lg.actionCaptionWidth") { args in
            .double(textAdvance(args[0].text, token: "toastText"))
        }
        libraries.implement("lg.buttonTextWidth") { args in
            let height = args[1].asInt ?? 48
            let token = [32: "toastAction", 40: "tabLabel", 64: "buttonXL"][height] ?? "dialogButton"
            return .double(textAdvance(args[0].text, token: token))
        }
        libraries.implement("lg.swapTextWidth") { args in
            let label = args[0].text
            let key = TextAdvanceCacheKey(kind: 2, token: "", label: label)
            if let cached = textAdvancesCache.object(forKey: key) { return .double(cached.doubleValue) }
            // GlassSwap keeps its inline spans after the first swap. Shape once
            // for kerning, then accumulate each span's fractional layout width.
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: label, attributes: [.font: GlassLibrary.dialogButtonFont]))
            var width = 0.0
            var last: CGFloat = 0
            for index in label.indices {
                let end = label.index(after: index).utf16Offset(in: label)
                let next = CTLineGetOffsetForStringIndex(line, end, nil)
                width += ceil(abs(next - last) * 64) / 64
                last = next
            }
            textAdvancesCache.setObject(NSNumber(value: width), forKey: key)
            return .double(width)
        }
        libraries.implement("lg.buttonPassiveWidth") { args in
            .double(textAdvance(args[0].text, token: "popupItem"))
        }
        libraries.implement("lg.mixGlassColor") { args in
            let amount = min(1, max(0, args[2].asFiniteDouble ?? 0))
            if amount <= 0 { return args[0] }
            if amount >= 1 { return args[1] }
            func rgb(_ value: Value) -> UInt32? {
                let text = value.text
                guard text.count == 7, text.first == "#" else { return nil }
                return UInt32(text.dropFirst(), radix: 16)
            }
            guard let a = rgb(args[0]), let b = rgb(args[1]) else { return args[1] }
            var result: UInt32 = 0
            for shift in [16, 8, 0] {
                let x = Double((a >> shift) & 255), y = Double((b >> shift) & 255)
                result |= UInt32((x + (y - x) * amount).rounded()) << shift
            }
            return .string(String(format: "#%06x", result))
        }
        libraries.implement("lg.swapInk") { args in
            let amount = min(1, max(0, args[1].asDouble ?? 1))
            let white: Double
            switch args[0].text {
            case "#ffffff": white = 255
            case "#171717": white = 23
            case "#0a0a0a": white = 10
            default: return args[0]
            }
            return .string(grays[Int((white * amount).rounded())])
        }
        libraries.implement("lg.confirmationInk") { args in
            let value = min(1, max(0, args[0].asDouble ?? 0))
            return .string(grays[23 + Int((value * 232).rounded())])
        }
        libraries.implement("lg.confirmationTextWidth") { args in
            .double(textAdvance(args[0].text, token: args[1].isTruthy ? "snoozeLabel" : "confirmLabel"))
        }
        // Shape the entire line before splitting it into spans. The animated
        // label uses layout centres. A tracked line needs the ink origins and
        // a correction for the snapped left edge of each Loom text box.
        func letterLayout(_ text: String, token: String, tracking: Double? = nil) -> Value {
            let key = LetterLayoutCacheKey(token: token, tracking: tracking, text: text)
            if let cached = letterLabelsCache.object(forKey: key) as? [Double] {
                return .list(cached.map(Value.double))
            }
            let font = GlassLibrary.lightTheme.nativeFonts[token] ?? GlassLibrary.dialogButtonFont
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
            let width = CTLineGetTypographicBounds(line,nil,nil,nil) + (tracking ?? 0) * Double(text.count)
            var positions = tracking == nil ? [] : [width]
            for (j,index) in text.indices.enumerated() {
                let x0 = Double(CTLineGetOffsetForStringIndex(line,index.utf16Offset(in: text),nil))
                if let tracking {
                    let advance = textAdvance(String(text[index]),token:token)
                    positions.append(x0 + Double(j)*tracking - width*0.5 + ceil(advance*0.5))
                } else {
                    let end = text.index(after:index).utf16Offset(in:text)
                    let x1 = Double(CTLineGetOffsetForStringIndex(line,end,nil))
                    positions.append((x0+x1-width)*0.5)
                }
            }
            letterLabelsCache.setObject(positions as NSArray,forKey:key)
            return .list(positions.map(Value.double))
        }
        libraries.implement("lg.buttonLetterCenters") { args in
            letterLayout(args[0].text,token:"dialogButton")
        }
        libraries.implement("lg.trackedLabel") { args in
            letterLayout(args[0].text,token:args[1].text,tracking:args[2].asDouble ?? 0)
        }
        libraries.implement("lg.dialogLabelWidth") { args in
            let text = args[0].text
            let key = TextAdvanceCacheKey(kind: 3, token: "", label: text)
            if let cached = textAdvancesCache.object(forKey: key) { return .double(cached.doubleValue) }
            let width = Double((text as NSString).size(withAttributes: [.font: GlassLibrary.dialogButtonFont]).width)
            textAdvancesCache.setObject(NSNumber(value: width), forKey: key)
            return .double(width)
        }
        libraries.implement("lg.dialogFadeIn") { args in
            .double(bezierEase(args[0].asDouble ?? 0, 0, 0, 0.58, 1))
        }
        for name in ["lg.quickEase", "lg.dialogExitEase"] {
            libraries.implement(name) { args in
                .double(bezierEase(args[0].asDouble ?? 0, 0.23, 1, 0.32, 1))
            }
        }
        libraries.implement("lg.actionWidthEase") { args in
            .double(bezierEase(args[0].asDouble ?? 0, 0.2, 0.8, 0.2, 1))
        }
        libraries.implement("lg.weekdayName") { args in
            let date = Date(timeIntervalSince1970: args[0].asDouble ?? 0)
            return .string(date.formatted(.dateTime.weekday(.wide)))
        }
        libraries.implement("lg.reelReveal") { args in
            .double(bezierEase(args[0].asDouble ?? 0, 0.22, 1, 0.36, 1))
        }
        libraries.implement("lg.datePreset") { args in
            let date = Date(timeIntervalSince1970: args[1].asDouble ?? 0)
            let kind = args[0].text
            return withGregorianCalendar { calendar, _ in
                let year = calendar.component(.year, from: date)
                let weekday = calendar.component(.weekday, from: date)
                let untilMonday = (9 - weekday) % 7
                let days = kind == "monday" ? (untilMonday == 0 ? 7 : untilMonday) : (kind == "hour" ? 0 : 1)
                let selected = calendar.date(byAdding: .day, value: days, to: date) ?? date
                let fields = calendar.dateComponents([.year, .month, .day, .hour], from: selected)
                let hour = kind == "hour" ? min(23, (fields.hour ?? 0) + 1) : 9
                let firstYear = year - 100
                let indices = [(fields.month ?? 1) - 1, (fields.day ?? 1) - 1, (fields.year ?? year) - firstYear,
                               (hour + 11) % 12, 0, hour / 12, firstYear]
                return .list(indices.map { .int($0) })
            }
        }
        libraries.implement("lg.reelSummary") { args in
            let fields = args.map { Int($0.asDouble ?? 0) }
            return withGregorianCalendar { calendar, formatter in
                guard let date = calendar.date(from: DateComponents(
                    year: fields[0], month: fields[1], day: fields[2], hour: fields[3], minute: fields[4])) else {
                    return .string("")
                }
                return .string(formatter.string(from: date))
            }
        }
        libraries.implement("lg.daysInMonth") { args in
            let year = Int(args[0].asDouble ?? 2000)
            switch Int(args[1].asDouble ?? 1) {
            case 2: return .int(year.isMultiple(of: 400) || (year.isMultiple(of: 4) && !year.isMultiple(of: 100)) ? 29 : 28)
            case 4, 6, 9, 11: return .int(30)
            default: return .int(31)
            }
        }

        libraries.implementSource("lg.composingField") { _, call, emit in
            guard let view = call.origin as? LoomView else { return {} }
            let editing = GlassFieldEditing(in: view, emit: emit)
            return { editing.cancel() }
        }

        libraries.implementSource("lg.screenDensity") { _, call, emit in
            guard let view = call.origin as? NSView else { return {} }
            let center = NotificationCenter.default
            let refresh = { [weak view] in
                guard let view else { return }
                emit(.double(Double(view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)))
            }
            let observers = [NSWindow.didChangeBackingPropertiesNotification, NSWindow.didChangeScreenNotification]
                .map { name in center.addObserver(forName: name, object: nil, queue: .main) { [weak view] event in
                    if let window = event.object as? NSWindow, window === view?.window { refresh() }
                } }
            refresh()
            return { observers.forEach { center.removeObserver($0) } }
        }

        libraries.implementSource("lg.animationFrame") { args, call, emit in
            guard args.first?.isTruthy == true, let view = call.origin as? NSView,
                  let driver = view as? LoomFrameDriver else { return {} }
            var elapsed = call.current.asList?.first?.asDouble ?? 0
            var last: CFTimeInterval? = CACurrentMediaTime()
            let refreshRate = max(60, view.window?.screen?.maximumFramesPerSecond ?? 60)
            let tick = { [weak view] in
                let now = CACurrentMediaTime()
                elapsed += (last.map { min(now - $0, 1.0 / 30.0) } ?? (1.0 / 60.0)) * 1000
                last = now
                let target = (view as? LoomView)?.framePresentationTime ?? now
                let hz = view?.window?.screen?.maximumFramesPerSecond ?? refreshRate
                emit(.list([.double(elapsed), .double(target), .double(1 / Double(max(1, hz)))]))
                // A normal source coalesces updates on the next main-queue
                // turn. Here we're already inside the display callback.
                // Submit this layout with the spring pose that produced it.
                (view as? LoomView)?.updateNow()
            }
            // Some virtual displays do not deliver CADisplayLink callbacks. Hand the
            // clock back to the display as soon as its first callback arrives.
            let fallback = Timer(timeInterval: 1 / Double(refreshRate), repeats: true) { [weak view] _ in
                guard view?.window?.isVisible == true, view?.window?.isMiniaturized == false else {
                    last = nil
                    return
                }
                tick()
            }
            // A short click can be nearly over by the time a display link
            // starts. Run the first fallback tick after one display interval.
            fallback.fireDate = Date(timeIntervalSinceNow: 1 / Double(refreshRate))
            RunLoop.main.add(fallback, forMode: .common)
            let stopDisplay = driver.loomFrames(maxFps: 0) { _ in
                fallback.invalidate()
                tick()
            }
            return { fallback.invalidate(); stopDisplay() }
        }

        libraries.implement("lg.spring") { args in
            var spring = LiquidGlassSpringState(x: args[0].asDouble ?? 0, v: args[1].asDouble ?? 0)
            spring.step(to: args[2].asDouble ?? 0,
                        spec: .init(omega: args[3].asDouble ?? 16, zeta: args[4].asDouble ?? 0.6),
                        dt: args[5].asDouble ?? 0)
            return .list([.double(spring.x), .double(spring.v)])
        }

        libraries.implement("lg.gridFade") { args in
            let col = Int(args[0].asDouble ?? 0)
            let row = Int(args[1].asDouble ?? 0)
            let cols = max(2, Int(args[2].asDouble ?? 13))
            let rows = max(2, Int(args[3].asDouble ?? 7))
            return .double(gridFade(col: col, row: row, cols: cols, rows: rows))
        }

        libraries.implement("lg.rubberBand") { args in
            let offset = args[0].asDouble ?? 0
            let limit = args[1].asDouble ?? 10
            let res = args.count > 2 ? (args[2].asDouble ?? 0.55) : 0.55
            return .double(rubberBand(offset: offset, limit: limit, resistance: res))
        }

        libraries.implement("lg.pullOffset") { args in
            let dx = args[0].asDouble ?? 0
            let dy = args[1].asDouble ?? 0
            let w = args[2].asDouble ?? 120
            let h = args[3].asDouble ?? 48
            let r = pullTransform(dx: dx, dy: dy, width: w, height: h)
            return .list([.double(r.tx), .double(r.ty), .double(r.sx), .double(r.sy)])
        }

        libraries.implement("lg.cohesion") { args in
            let h = args[0].asDouble ?? 44
            let gap = args[1].asDouble ?? 10
            return .double(cohesionSoftness(height: h, gap: gap))
        }

        libraries.implement("lg.sendFillPath") { args in
            let tail = max(0, args[0].asDouble ?? 0)
            let head = max(tail, args[1].asDouble ?? 0)
            let lift = max(0, args[2].asDouble ?? 0)
            let radius = 44.0
            let reach = 1.35 * radius
            let rear = radius + tail
            let front = radius + head
            let middle = (rear + front) / 2
            let waist = min(0.2 * (head - tail), 0.74 * radius)
            func rise(_ x: Double) -> Double { lift * exp(-pow((x - front) / reach, 2)) }
            let steps = max(1, Int((tail / 6).rounded()))
            let edge = (0...steps).map { radius + tail * Double($0) / Double(steps) }
            let top = edge.map { "L\($0) \(-radius - rise($0))" }.joined()
            let bottom = edge.reversed().map { "L\($0) \(radius + rise($0))" }.joined()
            let leftY = radius + rise(radius)
            let rightY = radius + rise(front)
            let k = 0.5522847498
            let cap = radius * k
            return .string("M\(radius) \(-leftY)\(top)"
                + "C\(middle) \(-radius + waist) \(middle) \(-radius + waist) \(front) \(-rightY)"
                + "C\(front + cap) \(-rightY) \(front + radius) \(-rightY * k) \(front + radius) 0"
                + "C\(front + radius) \(rightY * k) \(front + cap) \(rightY) \(front) \(rightY)"
                + "C\(middle) \(radius - waist) \(middle) \(radius - waist) \(rear) \(radius + rise(rear))\(bottom)"
                + "C\(radius - cap) \(leftY) 0 \(leftY * k) 0 0C0 \(-leftY * k) \(radius - cap) \(-leftY) \(radius) \(-leftY)Z")
        }

        libraries.implement("lg.controlLens") { args in
            let press = args[0].asDouble ?? 0
            let restW = args[1].asDouble ?? 28
            let restH = args[2].asDouble ?? 20
            let lensW = args[3].asDouble ?? 46
            let lensH = args[4].asDouble ?? 30
            let frostAtRest = args[5].asDouble ?? 1
            let m = pressedLens(press: press, restW: restW, restH: restH, lensW: lensW, lensH: lensH, frostAtRest: frostAtRest)
            return .list([
                .double(m.hx),
                .double(m.hy),
                .double(m.radius),
                .double(m.bevel),
                .double(m.refract),
                .double(m.disp),
                .double(m.frost),
                .double(m.rim),
                .double(m.caustic),
                .double(m.shadowOpacity),
            ])
        }

        libraries.implement("lg.gooeyNeck") { args in
            let p = clamp(args[0].asDouble ?? 0, 0, 1)
            let small = args.count > 1 && args[1].isTruthy
            let maxSoft = small ? 42.0 : 72.0
            if p <= 0.001 { return .double(0) }
            if p < 0.14 {
                return .double(maxSoft * (p / 0.14))
            }
            // Neck stretches from detachAt=0.14, forms hourglass waist around p=0.35..0.50, and snaps cleanly by p=0.78
            let snap = clamp(1.0 - (p - 0.14) / 0.64, 0, 1)
            return .double(maxSoft * pow(snap, 1.15))
        }

        libraries.implement("lg.menuPour") { args in
            let p = clamp(args[0].asDouble ?? 0, 0, 1.12)
            let tc = args[1].asDouble ?? 0
            let th = args[2].asDouble ?? 20
            let mc = args[3].asDouble ?? 0
            let mh = args[4].asDouble ?? 80
            let tMin = tc - th, tMax = tc + th
            let mMin = mc - mh, mMax = mc + mh
            let pc = clamp(p, 0, 1)
            let leadT = 1.0 - pow(1.0 - pc, 1.6)
            let followT = pow(pc, 1.4)
            let poursPositive = mc >= tc
            let curMin = poursPositive ? lerp(tMin, mMin, followT) : lerp(tMin, mMin, leadT)
            let curMax = poursPositive ? lerp(tMax, mMax, leadT) : lerp(tMax, mMax, followT)
            return .list([.double((curMin + curMax) * 0.5), .double(max(4.0, (curMax - curMin) * 0.5))])
        }

        libraries.implement("lg.drumRowsAt") { args in
            let ratio = (args[0].asDouble ?? 0) / max(1, args[1].asDouble ?? 1)
            return .double(asin(min(1, max(-1, ratio))) / (.pi / 9))
        }
        libraries.implement("lg.drumY") { args in
            let delta = args[0].asDouble ?? 0
            let rad = args.count > 1 ? (args[1].asDouble ?? 86.0) : 86.0
            return .double(drumSlot(deltaRows: delta, drumRadius: rad).y)
        }

        libraries.implement("lg.drumOpacity") { args in
            let delta = args[0].asDouble ?? 0
            return .double(drumSlot(deltaRows: delta).opacity)
        }

        libraries.implement("lg.drumScale") { args in
            let delta = args[0].asDouble ?? 0
            return .double(drumSlot(deltaRows: delta).scale)
        }
    }
}
