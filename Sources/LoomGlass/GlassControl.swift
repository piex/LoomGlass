import Foundation
import LoomCore

extension LoomRecord {
    @inline(__always) func number(_ key: String, _ fallback: Double = 0) -> Double { self[key]?.asFiniteDouble ?? fallback }
    @inline(__always) func flag(_ key: String) -> Bool { self[key]?.isTruthy == true }
    @inline(__always) func string(_ key: String) -> String { self[key]?.asString ?? "" }
}

struct WaveAnchor: Equatable {
    var x: Double = 0
    var y: Double = 0
    var halfW: Double = 0
    var halfH: Double = 0
    var press: Double = 0
    var width: Double = 0
    var height: Double = 0

    var values: [Value] {
        [.double(x), .double(y), .double(halfW), .double(halfH),
         .double(press), .double(width), .double(height)]
    }

    subscript(_ index: Int) -> Value {
        switch index {
        case 0: return .double(x)
        case 1: return .double(y)
        case 2: return .double(halfW)
        case 3: return .double(halfH)
        case 4: return .double(press)
        case 5: return .double(width)
        case 6: return .double(height)
        default: return .null
        }
    }
}

/// The view tree owns the value. Only presentation, gesture history and
/// transient popup state live here, indexed by the caller's stable id.
final class GlassControl {
    enum Kind: String {
        case button, action, tabs, badge, slide, card, slider, toggle, checkbox
        case select, group, dropdown, popover, menu, search, input, dialog
        case accordion, toast, reel, carousel, sweep
        var isPopup: Bool {
            switch self {
            case .select, .dropdown, .menu, .popover: return true
            default: return false
            }
        }
        var morphs: Bool { self == .popover || self == .dropdown }
    }

    private static let glowOnSpec = LiquidGlassSpringSpec(omega: 26.18, zeta: 0.8)
    private static let glowOffSpec = LiquidGlassSpringSpec(omega: 14.96, zeta: 1)
    private static let spreadSpec = LiquidGlassSpringSpec(omega: 5, zeta: 1)
    private static let defaultSpec = LiquidGlassSpringSpec(omega: 18, zeta: 0.85)
    private static let accordionSpec = LiquidGlassSpringSpec(omega: sqrt(300), zeta: 10 / sqrt(300))
    private static let toggleSpec = LiquidGlassSpringSpec(omega: 15, zeta: 0.7)
    private static let checkboxSpec = LiquidGlassSpringSpec(omega: 18, zeta: 1)
    private static let sliderSpec = LiquidGlassSpringSpec(omega: 30, zeta: 1)
    private static let tabsSpec = LiquidGlassSpringSpec(omega: 16.5, zeta: 0.77)
    private static let reelSpec = LiquidGlassSpringSpec(omega: 22, zeta: 1.04)
    private static let toastSpec = LiquidGlassSpringSpec(omega: 19, zeta: 0.85)
    private static let menuOpenSpec = LiquidGlassSpringSpec(omega: 16, zeta: 0.78)
    private static let menuCloseSpec = LiquidGlassSpringSpec(omega: 20, zeta: 0.96)

    private static let sweepFrameShape = LoomShape.builder(["host", "progress", "source"])
    private static let badgeFrameShape = LoomShape.builder(["phase"])
    private static let baseFrameShape = LoomShape.builder([
        "age", "dragging", "dx", "dy", "glow", "held", "hover", "hx", "hy",
        "position", "press", "shine", "spread", "stretch", "x", "y"
    ])
    private static let actionFrameShape = LoomShape.builder([
        "age", "dragging", "dx", "dy", "glow", "held", "hover", "hx", "hy",
        "merge", "position", "press", "shine", "slot", "spread", "stretch", "word", "x", "y"
    ])
    private static let accordionFrameShape = LoomShape.builder([
        "age", "answer", "chevron", "dragging", "dx", "dy", "glow", "held", "hover", "hx", "hy",
        "position", "press", "shine", "spread", "stretch", "x", "y"
    ])
    private static let editorFrameShape = LoomShape.builder([
        "age", "dragging", "dx", "dy", "glow", "held", "hover", "hx", "hy",
        "position", "press", "refractText", "shine", "spread", "stretch", "x", "y"
    ])
    private static let groupFrameShape = LoomShape.builder([
        "age", "dragging", "dx", "dy", "glow", "held", "hover", "hx", "hy",
        "position", "press", "selected", "shine", "spread", "stretch", "x", "y"
    ])
    private static let menuFrameShape = LoomShape.builder([
        "age", "dragging", "dx", "dy", "glow", "held", "hover", "hx", "hy",
        "open", "position", "press", "selected", "shift", "shine", "spread", "stretch", "up", "x", "y"
    ])
    private static let selectFrameShape = LoomShape.builder([
        "age", "clock", "dragging", "dx", "dy", "glow", "held", "hover", "hx", "hy",
        "open", "position", "press", "selected", "shift", "shine", "spread", "stretch", "up", "x", "y"
    ])
    private static let morphFrameShape = LoomShape.builder([
        "age", "alpha", "dragging", "dx", "dy", "glow", "held", "hover", "hx", "hy",
        "morph", "open", "position", "press", "selected", "shift", "shiftY", "shine", "spread", "stretch", "up", "x", "y"
    ])
    private static let carouselFrameShape = LoomShape.builder([
        "age", "dots", "dragging", "dx", "dy", "glow", "held", "hover", "hx", "hy",
        "page", "position", "press", "shine", "spread", "stretch", "x", "y"
    ])

    weak var element: Element?
    // These references are rebuilt on a structural render and discarded on
    // removal. A display tick never searches the tree or resolves an id.
    var parts: [String: [Element]] = [:]
    var mounted: Mount?
    @inline(__always) func part(_ key: String) -> Element? { parts[key]?.first }
    @inline(__always) func all(_ key: String) -> [Element] { parts[key] ?? [] }
    let id: String
    let fieldID: String
    let kind: Kind
    var data: LoomRecord

    // Cached hostData properties updated whenever data changes.
    private(set) var cachedDataDisabled = false
    private(set) var target = 0.0
    private(set) var targetInt = 0
    private(set) var count = 0
    private(set) var cachedWidth: Double?
    private(set) var cachedHeight: Double?
    private(set) var moving = false
    private(set) var cachedWrap = false
    private(set) var vertical = false
    private(set) var pitch = 0.0
    private(set) var pitchOrOne = 1.0
    private(set) var contentHeight = 0.0
    private(set) var panelWidth = 0.0
    private(set) var panelHeight = 0.0
    private(set) var placement = ""
    private(set) var waveMode = 0
    private(set) var cachedHasPresented = false
    private(set) var cachedPresentedFlag = false
    private(set) var circle = false
    private(set) var wordWidth = 0.0
    private(set) var measuredWidth = 0.0
    private(set) var reelStart = 0
    private(set) var sliderMin = 0.0
    private(set) var sliderMax = 100.0
    private(set) var sliderStep = 0.0
    private(set) var sliderValue = 0.0
    private(set) var period = 0.0
    private(set) var duration = 0.0
    private(set) var anchorID = ""
    private(set) var textCount = 0
    private(set) var inkWhite: Double?

    @inline(__always) var enabled: Bool { !cachedDataDisabled && element?.style.disabled == false }
    @inline(__always) var width: Double { max(1, cachedWidth ?? Double(element?.frame.width ?? 1)) }
    @inline(__always) var height: Double { max(1, cachedHeight ?? Double(element?.frame.height ?? 1)) }
    @inline(__always) var presented: Bool { kind.isPopup ? open : target != 0 }
    var held = false, hovered = false, dragging = false, open = false
    var inWave = false
    var editorMoving = false
    var selection = -1
    var paintedSelection: Int?
    var paintedReelBase: Int?
    var placeAbove = false, shift = 0.0, shiftY = 0.0
    private(set) var popupTime = 0.0
    private(set) var morph: [Double] = []
    private(set) var panelAlpha = 0.0
    @inline(__always) var tracksVisibility: Bool { kind == .popover && cachedHasPresented }
    var touch = CGPoint.zero, start = 0.0, drag = CGPoint.zero
    var trail: [(time: Double, position: Double)] = []
    var wheelRemainder = 0.0, lastScroll = 0.0
    @inline(__always) var wraps: Bool { kind == .reel && cachedWrap && count > 1 }

    @inline(__always)
    func bounded(_ step: Int) -> Int {
        guard wraps else { return max(0, min(count - 1, step)) }
        return (step % count + count) % count
    }
    var press = LiquidGlassSpringState(), hx = LiquidGlassSpringState(), hy = LiquidGlassSpringState()
    var glow = LiquidGlassSpringState(), shine = LiquidGlassSpringState(), spread = LiquidGlassSpringState()
    var pullX = LiquidGlassSpringState(), pullY = LiquidGlassSpringState()
    var position = LiquidGlassSpringState(), merge = LiquidGlassSpringState()
    var elapsed = 10.0, hold = 0.0, stretch = 0.0, displayWidth = 0.0, fromWidth = 0.0
    var slot = 0.0, fromSlot = 0.0, slotAge = 1.0
    private(set) var chevron = 0.0, fromChevron = 0.0, answer = 0.0, fromAnswer = 0.0
    var anchor = WaveAnchor(), source = WaveAnchor()
    var hasAnchor = false, hasSource = false
    var needsFrame = false
    var carousel: GlassCarousel?
    @inline(__always) var carouselPage: Int { min(max(0, count - 1), max(0, targetInt)) }
    @inline(__always) var length: Double { vertical ? height : width }
    @inline(__always) var waveDuration: Double { waveMode == 0 ? GlassWave.Profile.ring.duration : GlassWave.Profile.side.duration }

    init(id: String, kind: Kind, data: LoomRecord, element: Element) {
        self.id = id
        self.fieldID = id + ".glassField"
        self.kind = kind
        self.data = data
        self.element = element
        cacheData()
        position.x = kind.isPopup ? 0 : target
        if tracksVisibility && cachedPresentedFlag && enabled {
            setOpen(true)
        } else if kind == .action {
            merge.x = target == 0 ? 0 : 1
            slot = merge.x
            displayWidth = wordWidth
            fromWidth = displayWidth
            fromSlot = slot
            needsFrame = target == 1
        } else if kind == .accordion {
            chevron = target
            answer = target
        } else if moving || (kind == .slide && !presented && enabled) {
            elapsed = 0
            needsFrame = true
        } else if kind == .carousel {
            resetCarousel()
        } else if (kind == .toast || kind == .dialog) && presented {
            position.x = 0
            elapsed = 0
            needsFrame = true
        }
    }

    private func cacheData() {
        cachedDataDisabled = data.flag("disabled")
        target = data.number("target")
        targetInt = data["target"]?.asInt ?? 0
        count = min(kind == .reel ? 9999 : 100, max(0, data["count"]?.asInt ?? 0))
        cachedWidth = data["width"]?.asFiniteDouble
        cachedHeight = data["height"]?.asFiniteDouble
        moving = data.flag("moving")
        switch kind {
        case .action:
            wordWidth = data.number("word")
            measuredWidth = data.number("measured")
            textCount = data.string("text").count
            switch data.string("ink") {
            case "#ffffff": inkWhite = 255
            case "#171717": inkWhite = 23
            case "#0a0a0a": inkWhite = 10
            default: inkWhite = nil
            }
        case .slider:
            sliderMin = data.number("min")
            sliderMax = max(sliderMin, data.number("max", 100))
            sliderStep = data.number("step")
            sliderValue = data.number("value")
        case .checkbox:
            circle = data.flag("circle")
        case .badge:
            pitch = data.number("pitch")
        case .input, .search:
            period = data.number("period")
        case .accordion:
            contentHeight = data.number("contentHeight")
        case .select, .dropdown, .popover, .menu:
            panelWidth = data.number("panelWidth")
            panelHeight = data.number("panelHeight")
            placement = data.string("placement")
            if let pres = data["presented"] {
                cachedHasPresented = !pres.isNull
                cachedPresentedFlag = pres.isTruthy
            } else {
                cachedHasPresented = false
                cachedPresentedFlag = false
            }
        case .toast:
            duration = data.number("duration")
        case .reel:
            cachedWrap = data.flag("wrap")
            reelStart = data["start"]?.asInt ?? 0
        case .carousel:
            vertical = data.flag("vertical")
            pitch = data.number("pitch")
            pitchOrOne = data.number("pitch", 1)
        case .sweep:
            waveMode = data["mode"]?.asInt ?? 0
            anchorID = data.string("anchor")
        default: break
        }
    }

    private func resetCarousel() {
        carousel = GlassCarousel(count: count, page: carouselPage, interval: 3)
        carousel?.arrived = true
        carousel?.rise = .init()
    }

    func slide(_ command: String, _ value: Double, reduced: Bool) {
        carousel?.handle(command, value, pitch: pitchOrOne, dimension: length,
                         now: ProcessInfo.processInfo.systemUptime, reduced: reduced)
        needsFrame = true
    }

    func update(_ next: LoomRecord, reduced: Bool) {
        let previous = data
        data = next
        cacheData()
        if !enabled { release(); hovered = false; open = false }
        if tracksVisibility && enabled && previous["presented"] != data["presented"] {
            setOpen(cachedPresentedFlag)
        }
        if kind.isPopup { selection = min(max(0, selection), count - 1) }
        guard previous != next else { return }
        let changed = previous["target"] != next["target"]
        if kind == .accordion && changed {
            fromChevron = chevron
            fromAnswer = answer
        }
        if kind == .carousel {
            if previous["count"] != next["count"] { resetCarousel() }
            else if carousel?.page != carouselPage { slide("page", Double(carouselPage), reduced: reduced) }
        }
        if kind == .sweep, previous["trigger"] != next["trigger"] {
            elapsed = reduced ? waveDuration : 0
            hasSource = false
        } else if kind == .action, changed || previous["word"] != next["word"] || previous["text"] != next["text"] {
            elapsed = 0
            fromWidth = displayWidth
            if (previous.number("target") == 0) != (target == 0) {
                fromSlot = slot
                slotAge = 0
            }
            if target == 2 { hold = 0.2; touch = .zero }
        } else if (changed || previous["moving"] != next["moving"]) && kind != .sweep {
            elapsed = 0
        }
        needsFrame = true
    }

    /// Pointer, keyboard and accessibility input share the same grid in both
    /// renderers. The last tick may be shorter than the configured step.
    static func sliderResult(_ raw: Double, minimum: Double, maximum: Double, step: Double) -> Double {
        guard raw > minimum else { return minimum }
        guard raw < maximum else { return maximum }
        guard step > 0 else { return raw }
        // Compute both the tick and its value in decimal. Binary division
        // can put a midpoint such as 0.15 / 0.1 just below the half tick.
        if (step.rounded() != step || minimum.rounded() != minimum),
           let start = Decimal(string: String(minimum)), let stride = Decimal(string: String(step)), stride > 0,
           let value = Decimal(string: String(raw)) {
            var offset = (value - start) / stride
            var ticks = Decimal()
            NSDecimalRound(&ticks, &offset, 0, .plain)
            if let snapped = Double((start + ticks * stride).description), snapped.isFinite {
                return min(maximum, max(minimum, snapped))
            }
        }
        let ticks = ((raw - minimum) / step).rounded()
        return min(maximum, max(minimum, minimum + ticks * step))
    }

    func release() {
        held = false
        dragging = false
        drag = .zero
        trail.removeAll(keepingCapacity: true)
    }

    func setOpen(_ value: Bool) {
        guard open != value else { return }
        open = value
        elapsed = 0
        if value { selection = kind == .select ? min(count - 1, max(0, targetInt)) : 0 }
        needsFrame = true
    }

    @inline(__always)
    private func animate(_ value: inout LiquidGlassSpringState, _ target: Double,
                         _ spec: LiquidGlassSpringSpec, _ dt: Double, _ reduced: Bool) {
        if reduced { value = .init(x: target); return }
        if value.x == target && value.v == 0 { return }
        if value.step(to: target, spec: spec, dt: dt) { needsFrame = true }
    }

    func tick(_ dt: Double, reduced: Bool) {
        needsFrame = false
        if kind == .badge {
            needsFrame = moving && !reduced
            elapsed = needsFrame ? (elapsed + dt).truncatingRemainder(dividingBy: 4) : 0
            return
        }
        if kind == .sweep {
            elapsed = reduced ? waveDuration : min(waveDuration, elapsed + dt)
            needsFrame = elapsed < waveDuration
            return
        }
        // The rest of a settled pending action is static. A new phase, press,
        // drag or spring still in motion must go through the full integrator.
        if kind == .action && !reduced && !held && !dragging && hold == 0 && spinnerOnly &&
            slotAge == 1 && merge.v == 0 && press.v == 0 && glow.v == 0 && shine.v == 0 &&
            hx.v == 0 && hy.v == 0 && pullX.v == 0 && pullY.v == 0 && spread == .init() {
            elapsed += dt
            needsFrame = true
            return
        }
        let target = self.target
        elapsed += dt
        if !reduced && enabled && (moving || (kind == .slide && (!presented || elapsed < 0.25))) {
            needsFrame = true
        }
        hold = reduced ? 0 : max(0, hold - dt)
        let isAction = kind == .action
        let pulse = isAction && target == 2 && elapsed < 1.14
        let swell = !reduced && (pulse || (hovered && !(isAction && target != 0)))
        let crossing = kind == .toggle && !dragging && abs(position.x - target) > 0.08
        let down = !reduced && (held || pulse || crossing)
        let lit = !reduced && (held || hold > 0)
        animate(&press, down ? 1 : 0, .press, dt, reduced)
        animate(&hx, swell ? 1 : 0, .hoverX, dt, reduced)
        animate(&hy, swell ? 1 : 0, .hoverY, dt, reduced)
        animate(&glow, lit ? 1 : 0, lit ? Self.glowOnSpec : Self.glowOffSpec, dt, reduced)
        animate(&shine, down ? 1 : 0, down ? Self.glowOnSpec : Self.glowOffSpec, dt, reduced)
        animate(&spread, lit || glow.x > 0.004 ? 1 : 0, Self.spreadSpec, dt, reduced)
        if hold > 0 { needsFrame = true }
        if kind == .button || isAction || kind == .card || kind == .toast {
            var dx = 0.0, dy = 0.0
            if dragging && kind == .toast {
                dx = drag.x
                dy = drag.y
            } else if dragging {
                let w = width, h = height, small = max(w, h) <= 72
                let x = small ? drag.x : touch.x + drag.x - min(w / 2, max(-w / 2, touch.x + drag.x))
                let y = small ? drag.y : touch.y + drag.y - min(h / 2, max(-h / 2, touch.y + drag.y))
                let pull = LiquidGlassPhysics.pullTransform(dx: x, dy: y, width: w, height: h)
                dx = pull.tx
                dy = pull.ty
            }
            let spec: LiquidGlassSpringSpec = dragging ? .drag : .press
            animate(&pullX, dx, spec, dt, reduced)
            animate(&pullY, dy, spec, dt, reduced)
        }
        if isAction {
            // Do not replay the entrance when motion is restored after a
            // completed state change, including changes in a covered window.
            if reduced { elapsed = 10 }
            let closed = target != 0 || held
            animate(&merge, closed ? 1 : 0, closed ? .dropletIn : .dropletOut, dt, reduced)
            slotAge = reduced ? 1 : min(1, slotAge + dt)
            let ease = LiquidGlassPhysics.bezierEase(min(1, slotAge / 0.3), 0.2, 0.8, 0.2, 1)
            slot = LiquidGlassPhysics.lerp(fromSlot, target == 0 ? 0 : 1, ease)
            let t = reduced ? 1 : LiquidGlassPhysics.bezierEase(min(1, elapsed / 0.3), 0.2, 0.8, 0.2, 1)
            displayWidth = LiquidGlassPhysics.lerp(fromWidth, wordWidth, t)
            if !reduced && (target == 1 || elapsed < 1.2 || slotAge < 0.3) { needsFrame = true }
            return
        }
        if kind == .carousel {
            carousel?.handle("tick", dt, pitch: pitchOrOne, dimension: length,
                             now: ProcessInfo.processInfo.systemUptime, reduced: reduced, displayPeriod: dt)
            if carousel?.moving == true { needsFrame = true }
            return
        }
        var aim = kind.isPopup ? (open ? 1.0 : 0.0) : target
        var spec = Self.defaultSpec
        switch kind {
        case .accordion:
            // The FAQ chevron and the content have independent CSS transitions.
            // Scale each duration by the remaining distance after a reversal.
            spec = Self.accordionSpec
            func progress(_ from: Double, _ duration: Double) -> Double {
                if reduced || from == target { return 1 }
                let p = min(1, elapsed / (duration * abs(target - from)))
                if p < 1 { needsFrame = true }
                return p
            }
            chevron = LiquidGlassPhysics.lerp(fromChevron, target,
                LiquidGlassPhysics.bezierEase(progress(fromChevron, 0.2), 0.4, 0, 0.2, 1))
            answer = LiquidGlassPhysics.lerp(fromAnswer, target,
                LiquidGlassPhysics.bezierEase(progress(fromAnswer, 0.3), 0.22, 1, 0.36, 1))
        case .toggle:
            if dragging { aim = drag.x }
            spec = dragging ? .drag : Self.toggleSpec
        case .checkbox: spec = Self.checkboxSpec
        case .slider: spec = Self.sliderSpec
        case .slide:
            if dragging { aim = drag.x }
            spec = dragging ? .drag : .slide
        case .tabs, .group:
            if dragging { aim = drag.x }
            spec = dragging ? .drag : Self.tabsSpec
        case .reel:
            if dragging { aim = drag.x }
            else if wraps {
                position.x -= ((position.x - aim) / Double(count)).rounded() * Double(count)
            }
            spec = dragging ? .drag : Self.reelSpec
        case .toast, .dialog:
            spec = Self.toastSpec
        case .select:
            // Play the same sampled bridge backwards on dismissal, including
            // a dismissal that interrupts the opening before it detaches.
            let end = LiquidGlassPhysics.popupDuration
            popupTime = reduced ? (open ? end : 0)
                : min(end, max(0, popupTime + dt * (open ? 1 : -26.0 / 11)))
            position = .init(x: popupTime == end ? 1 : LiquidGlassPhysics.popupSampleValues(at: popupTime).open)
            if popupTime != (open ? end : 0) { needsFrame = true }
            return
        case .dropdown, .popover:
            LiquidGlassPhysics.stepMorphInPlace(&morph, open: open, dt: dt, reduced: reduced)
            position = .init(x: morph[0], v: morph[1])
            let reveal = LiquidGlassPhysics.clamp(morph[4] / 0.75)
            let opacity = reveal * reveal * (3 - 2 * reveal)
            panelAlpha = open ? opacity : min(opacity, max(0, panelAlpha - dt / 0.12))
            if morph[12] > 0 { needsFrame = true }
            return
        case .menu:
            spec = open ? Self.menuOpenSpec : Self.menuCloseSpec
            if open && !reduced && elapsed < min(1.2, 0.22 + 0.06 * Double(count)) { needsFrame = true }
        default: break
        }
        animate(&position, aim, spec, dt, reduced)
        if kind == .slider {
            let speed = LiquidGlassPhysics.clamp(position.v * width / 0.375 * 0.00009, -0.04, 0.04)
            stretch = reduced ? 0 : LiquidGlassPhysics.lerp(stretch, speed, min(1, dt * 18))
            if abs(stretch) > 0.0001 { needsFrame = true } else { stretch = 0 }
        }
    }

    func frame(reduced: Bool) -> Value {
        if kind == .sweep {
            return Self.sweepFrameShape.make([
                .list(hasAnchor ? anchor.values : []),
                .double(min(1, elapsed / waveDuration)),
                .list(hasSource ? source.values : [])
            ])
        }
        if kind == .badge {
            return Self.badgeFrameShape.make([.double(elapsed / 4)])
        }
        let vAge = Value.double(reduced ? 10 : elapsed)
        let vDragging = Value.bool(dragging)
        let vDx = Value.double(pullX.x)
        let vDy = Value.double(pullY.x)
        let vGlow = Value.double(glow.x)
        let vHeld = Value.bool(held)
        let vHover = Value.bool(hovered)
        let vHx = Value.double(hx.x)
        let vHy = Value.double(hy.x)
        let vPos = Value.double(position.x)
        let vPress = Value.double(press.x)
        let vShine = Value.double(shine.x)
        let vSpread = Value.double(spread.x)
        let vStretch = Value.double(stretch)
        let vX = Value.double(touch.x)
        let vY = Value.double(touch.y)
        switch kind {
        case .action:
            return Self.actionFrameShape.make([
                vAge, vDragging, vDx, vDy, vGlow, vHeld, vHover, vHx, vHy,
                .double(merge.x), vPos, vPress, vShine, .double(slot), vSpread, vStretch, .double(displayWidth), vX, vY
            ])
        case .accordion:
            return Self.accordionFrameShape.make([
                vAge, .double(answer), .double(chevron), vDragging, vDx, vDy, vGlow, vHeld, vHover, vHx, vHy,
                vPos, vPress, vShine, vSpread, vStretch, vX, vY
            ])
        case .input, .search:
            return Self.editorFrameShape.make([
                vAge, vDragging, vDx, vDy, vGlow, vHeld, vHover, vHx, vHy,
                vPos, vPress, .bool(inWave && !hovered), vShine, vSpread, vStretch, vX, vY
            ])
        case .group:
            return Self.groupFrameShape.make([
                vAge, vDragging, vDx, vDy, vGlow, vHeld, vHover, vHx, vHy,
                vPos, vPress, .int(selection), vShine, vSpread, vStretch, vX, vY
            ])
        case .menu:
            return Self.menuFrameShape.make([
                vAge, vDragging, vDx, vDy, vGlow, vHeld, vHover, vHx, vHy,
                .bool(open), vPos, vPress, .int(selection), .double(shift), vShine, vSpread, vStretch, .bool(placeAbove), vX, vY
            ])
        case .select:
            return Self.selectFrameShape.make([
                vAge, .double(popupTime), vDragging, vDx, vDy, vGlow, vHeld, vHover, vHx, vHy,
                .bool(open), vPos, vPress, .int(selection), .double(shift), vShine, vSpread, vStretch, .bool(placeAbove), vX, vY
            ])
        case .dropdown, .popover:
            return Self.morphFrameShape.make([
                vAge, .double(panelAlpha), vDragging, vDx, vDy, vGlow, vHeld, vHover, vHx, vHy,
                .list(morph.map(Value.double)), .bool(open), vPos, vPress, .int(selection), .double(shift),
                .double(shiftY), vShine, vSpread, vStretch, .bool(placeAbove), vX, vY
            ])
        case .carousel:
            if let carousel {
                return Self.carouselFrameShape.make([
                    vAge, .list(carousel.dots.map(Value.double)), vDragging, vDx, vDy, vGlow, vHeld, vHover, vHx, vHy,
                    .double(carousel.position), vPos, vPress, vShine, vSpread, vStretch, vX, vY
                ])
            }
            return Self.baseFrameShape.make([
                vAge, vDragging, vDx, vDy, vGlow, vHeld, vHover, vHx, vHy,
                vPos, vPress, vShine, vSpread, vStretch, vX, vY
            ])
        default:
            return Self.baseFrameShape.make([
                vAge, vDragging, vDx, vDy, vGlow, vHeld, vHover, vHx, vHy,
                vPos, vPress, vShine, vSpread, vStretch, vX, vY
            ])
        }
    }
}
