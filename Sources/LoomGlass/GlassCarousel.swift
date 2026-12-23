import Foundation
import LoomCore

/// Axis-independent controller. Each Loom instance owns its gesture history and clock.
/// Pages are zero based. Adapted from glass-carousel.tsx (MIT, see Liquid-Glass-UI-LICENSE.txt).
package struct GlassCarousel {
    enum Mode: String { case rest, held, dragging, scrolling, glide, snap, fling }
    struct Sample { var time, position: Double }

    package let count: Int
    let interval: Double
    package var page: Int
    var mode = Mode.rest
    package var position: Double, speed = 0.0
    var anchor = 0.0, slop = 0.0, scrollDelay = 0.0
    var trail: [Sample] = []
    var dots: [Double]
    var from: [Double]
    var morph = 1.0
    var primeGlide = false
    var glideTimestamp = 0.0
    var playing = false, hovered = false
    var elapsed = 0.0, swapAge = 1.0
    var age = 0.0, separation = 0.0, quiet = 0.0
    var rise = LiquidGlassSpringState(x: 1)
    var body = LiquidGlassSpringState()
    var bud = LiquidGlassSpringState()
    var arrived = false
    var moving: Bool {
        !arrived || swapAge < 0.38 || morph < 1 || (playing && !hovered) ||
        mode == .glide || mode == .fling || mode == .snap || mode == .scrolling
    }

    package init(count: Int, page: Int, interval: Double) {
        let n = min(100, max(1, count))
        let index = min(n - 1, max(0, page))
        self.count = n
        self.page = index
        self.interval = max(0.1, interval)
        position = Double(index)
        dots = (0..<n).map { $0 == index ? 1.0 : 0.0 }
        from = dots
    }

    package init(_ previous: Value) {
        let r: LoomRecord
        if case .record(let fields) = previous { r = fields } else { r = LoomRecord() }
        func read(_ key: String, _ fallback: Double = 0) -> Double { r[key]?.asFiniteDouble ?? fallback }
        func spring(_ key: String, _ initial: Double = 0) -> LiquidGlassSpringState {
            .init(x: read(key, initial), v: read(key + "Speed"))
        }
        self.init(count: r["count"]?.asInt ?? 1, page: r["page"]?.asInt ?? 0, interval: read("interval", 3))
        mode = Mode(rawValue: r["mode"]?.text ?? "") ?? .rest
        position = read("x", position)
        speed = read("v")
        anchor = read("anchor")
        slop = read("slop")
        scrollDelay = read("scrollDelay")
        for pair in (r["trail"]?.asList ?? []).suffix(20) {
            if let xy = pair.asList, xy.count == 2, let t = xy[0].asFiniteDouble, let x = xy[1].asFiniteDouble {
                trail.append(.init(time: t, position: x))
            }
        }
        if let values = r["dots"]?.asList?.compactMap({ $0.asFiniteDouble }), values.count == count { dots = values }
        if let values = r["from"]?.asList?.compactMap({ $0.asFiniteDouble }), values.count == count { from = values }
        morph = read("morph", 1)
        primeGlide = r["primeGlide"]?.isTruthy == true
        glideTimestamp = r["glideTimestamp"]?.asFiniteDouble ?? 0
        playing = r["playing"]?.isTruthy == true
        hovered = r["hovered"]?.isTruthy == true
        elapsed = read("elapsed")
        swapAge = read("swapAge", 1)
        age = read("age")
        separation = read("separation")
        quiet = read("quiet")
        rise = spring("rise", 1)
        body = spring("body")
        bud = spring("bud")
        arrived = r["arrived"]?.isTruthy == true
    }

    var value: Value {
        .record([
            "count": .int(count), "interval": .double(interval), "page": .int(page),
            "mode": .string(mode.rawValue), "x": .double(position), "v": .double(speed),
            "anchor": .double(anchor), "slop": .double(slop), "scrollDelay": .double(scrollDelay),
            "trail": .list(trail.map { .list([.double($0.time), .double($0.position)]) }),
            "dots": .list(dots.map(Value.double)), "from": .list(from.map(Value.double)),
            "glideTimestamp": .double(glideTimestamp),
            "morph": .double(morph), "primeGlide": .bool(primeGlide), "playing": .bool(playing), "hovered": .bool(hovered),
            "elapsed": .double(elapsed), "swapAge": .double(swapAge), "progress": .double(playing ? elapsed / interval : 1),
            "age": .double(age), "separation": .double(separation), "quiet": .double(quiet),
            "rise": .double(rise.x), "riseSpeed": .double(rise.v),
            "body": .double(body.x), "bodySpeed": .double(body.v),
            "bud": .double(bud.x), "budSpeed": .double(bud.v),
            "arrived": .bool(arrived), "moving": .bool(moving)
        ])
    }

    // Fit position against time at the newest sample in points/ms. A quadratic
    // fit captures acceleration in a flick. Short trails use a straight line.
    func fingerSpeed(at now: Double) -> Double {
        guard let last = trail.last, now - last.time <= 0.040 else { return 0 }
        let window = trail.filter { last.time - $0.time <= 0.070 }
        guard window.count >= 2 else { return 0 }
        var t1 = 0.0, t2 = 0.0, t3 = 0.0, t4 = 0.0, y = 0.0, yt = 0.0, yt2 = 0.0
        for p in window {
            let t = (p.time - last.time) * 1000
            let sq = t * t
            let d = p.position - last.position
            t1 += t
            t2 += sq
            t3 += sq * t
            t4 += sq * sq
            y += d
            yt += d * t
            yt2 += d * sq
        }
        let n = Double(window.count)
        let a = t2 - t1*t1/n, b = t3 - t1*t2/n, c = t4 - t2*t2/n
        let d = yt - t1*y/n, e = yt2 - t2*y/n
        guard a > 0 else { return 0 }
        let det = a*c - b*b
        let speed = n >= 4 && det > 1e-9 ? (c*d - b*e) / det : d / a
        return max(-8, min(8, speed))
    }

    private func bounded(_ p: Double) -> Double { min(Double(count - 1), max(0, p)) }
    private func nearest(_ p: Double) -> Int { Int(ceil(bounded(p) - 0.5)) }

    // Retarget from the visible widths so the indicator pill keeps its length.
    private mutating func select(_ target: Int, motion: Mode, reduced: Bool) {
        guard (0..<count).contains(target) else { return }
        if page != target {
            from = dots
            morph = reduced ? 1 : 0
            page = target
            elapsed = 0
            if reduced { dots = (0..<count).map { $0 == target ? 1 : 0 } }
        }
        primeGlide = false
        mode = motion
        if reduced || (abs(position - Double(page)) < 1e-6 && abs(speed) < 1e-6) {
            position = Double(page)
            speed = 0
            mode = .rest
        }
    }

    private mutating func finishDrag(now: Double, pitch: Double, dimension: Double, cancelled: Bool, reduced: Bool) {
        let overshoot = abs(position - bounded(position)) * pitch
        let gradient = overshoot > 0 ? 0.55 * pow(max(0, 1 - overshoot / dimension), 2) : 1
        let velocity = cancelled ? 0 : -fingerSpeed(at: now) * gradient
        let fling = abs(velocity) >= 0.5
        var landing = nearest(position)
        // The demos disallow skipping snap points, even if the projected stop is further away.
        if fling {
            let p = position + (velocity > 0 ? 0.5 : -0.5) / pitch
            landing = nearest(velocity > 0 ? floor(p) + 1 : ceil(p) - 1)
        }
        speed = velocity * 1000 / pitch
        if landing != page { playing = false }
        select(landing, motion: fling ? .fling : .snap, reduced: reduced)
        trail = []
    }

    private mutating func enter(dt: Double, reduced: Bool) {
        guard !arrived else { return }
        age += dt
        if reduced {
            rise = .init()
            body = .init(x: 1)
            bud = .init(x: 1)
            arrived = age >= 0.30
            return
        }
        // The glass rises as one piece, retracts, then sheds the small control.
        // Substeps keep both thresholds stable on 60 and 120 Hz displays.
        var left = dt
        while left > 0 {
            let delta = min(left, 1.0/120)
            rise.step(to: 0, spec: .init(omega: 10, zeta: 0.8), dt: delta)
            if separation > 0 || abs(rise.x) < 0.15 {
                separation += delta
                body.step(to: 1, spec: .budBody, dt: delta)
                if separation >= 0.117 { bud.step(to: 1, spec: .budOut, dt: delta) }
            }
            left -= delta
        }
        func still(_ s: LiquidGlassSpringState, _ at: Double) -> Bool {
            abs(s.x - at) < 0.002 && abs(s.v) < 0.02
        }
        quiet = still(rise, 0) && still(body, 1) && still(bud, 1) ? quiet + dt : 0
        if quiet >= 0.1 {
            arrived = true
            rise = .init()
            body = .init(x: 1)
            bud = .init(x: 1)
        }
    }

    private mutating func tick(_ dt: Double, pitch: Double, reduced: Bool, displayPeriod: Double, now: Double) {
        enter(dt: dt, reduced: reduced)
        if swapAge < 0.38 {
            swapAge = reduced && swapAge + dt >= 0.15 ? 0.38 : min(0.38, swapAge + dt)
        }
        // GlassCarouselSlides stops its glide clock when the last shift
        // reaches zero. The first measurement after that establishes the
        // gap with dt=0. CSS indicator widths have their own clock.
        // If a callback spans several refreshes, only the first of them
        // establishes that gap. The spring consumes the excess time.
        let openingFrame = primeGlide
        primeGlide = false
        // A large page jump can require several new textures on a single
        // frame. Integrate to the presentation deadline instead of losing
        // the portion of that frame past the general UI tick's 33 ms cap.
        let presented = mode == .glide && now > 0 && glideTimestamp > 0 && displayPeriod > 0
        var travel = presented ? min(0.1, max(0, now - glideTimestamp)) : dt
        defer { glideTimestamp = mode == .glide && now > 0 ? now : 0 }
        if playing && !hovered {
            elapsed += dt
            if elapsed >= interval {
                let remainder = elapsed - interval
                let atRest = mode == .rest
                select((page + 1) % count, motion: .glide, reduced: reduced)
                elapsed = remainder
                // A timer changes the selected dot first. The new layout is
                // observed by the slide surface on the next display callback.
                primeGlide = atRest && mode == .glide
                travel = 0
            }
        }
        if mode == .scrolling {
            scrollDelay -= dt
            if scrollDelay <= 0 {
                travel = -scrollDelay
                select(nearest(position), motion: .snap, reduced: reduced)
            }
        }
        if mode == .glide || mode == .snap || mode == .fling {
            let spec = LiquidGlassSpringSpec(omega: mode == .glide ? 5 : 2 * .pi / 0.34,
                                             zeta: mode == .fling ? 0.88 : 1)
            var gap = LiquidGlassSpringState(x: (position - Double(page)) * pitch, v: speed * pitch)
            let initial = displayPeriod.isFinite && displayPeriod > 0 ? displayPeriod : travel
            gap.step(to: 0, spec: spec, dt: openingFrame ? max(0, travel - initial) : travel)
            if reduced || (abs(gap.x) < 0.05 && abs(gap.v) < 1) {
                position = Double(page)
                speed = 0
                mode = .rest
            } else {
                position = Double(page) + gap.x / pitch
                speed = gap.v / pitch
            }
        }
        if morph < 1 {
            morph = reduced ? 1 : min(1, morph + travel / 0.4)
            let u = LiquidGlassPhysics.bezierEase(morph, 0.645, 0.045, 0.355, 1)
            for i in dots.indices { dots[i] = from[i] * (1 - u) + (i == page ? u : 0) }
        }
    }

    mutating func handle(_ event: String, _ input: Double, pitch: Double, dimension: Double,
                         now: Double, reduced: Bool, displayPeriod: Double = 0) {
        let length = max(pitch, 1)
        let viewport = max(dimension, 1)
        let wasPlaying = playing
        defer { if wasPlaying != playing { swapAge = 0 } }
        switch event {
        case "tick":
            tick(min(max(input, 0), 0.1), pitch: length, reduced: reduced, displayPeriod: displayPeriod, now: now)
        case "hover":
            hovered = input != 0
        case "play":
            playing.toggle()
            elapsed = 0
        case "focus":
            playing = false
        case "next", "previous", "page", "tap":
            let target: Int
            switch event {
            case "tap":
                let p = position + input / length
                target = nearest(p)
                guard abs(p - Double(target)) * length <= (length - 16) / 2, target != page else { return }
            case "next": target = page + 1
            case "previous": target = page - 1
            default: target = nearest(input)
            }
            guard (0..<count).contains(target) else { return }
            if event != "tap" { playing = false }
            if target != page || mode == .held {
                // A tapped neighbour already has a live pointer clock. An
                // interrupted glide also keeps the prior frame and velocity.
                let atRest = mode == .rest && event != "tap"
                select(target, motion: .glide, reduced: reduced)
                primeGlide = atRest && mode == .glide
                // Retarget the moving slide at the event. Its old velocity
                // remains, but time before the input belongs to the old aim.
                glideTimestamp = mode == .glide ? now : 0
            }
        case "down":
            glideTimestamp = 0
            primeGlide = false
            mode = .held
            anchor = position
            speed = 0
            slop = 0
            trail = [.init(time: now, position: 0)]
        case "drag":
            guard mode == .held || mode == .dragging else { return }
            if now > (trail.last?.time ?? 0) {
                trail.append(.init(time: now, position: input))
                if trail.count > 20 { trail.removeFirst() }
            }
            if mode == .held {
                guard abs(input) > 4 else { return }
                mode = .dragging
                slop = input < 0 ? -4 : 4
            }
            let finger = anchor - (input - slop) / length
            let excess = finger - bounded(finger)
            position = bounded(finger) + excess * 0.55 / (1 + abs(excess) * length * 0.55 / viewport)
        case "up", "release", "cancel":
            if mode == .held {
                trail = []
                select(page, motion: .glide, reduced: reduced)
            } else if mode == .dragging && event != "up" {
                finishDrag(now: now, pitch: length, dimension: viewport, cancelled: event == "cancel", reduced: reduced)
            }
        case "scroll":
            guard mode != .dragging && mode != .held else { return }
            position = bounded(position + input / length)
            playing = false
            speed = 0
            scrollDelay = 0.12
            select(nearest(position), motion: .scrolling, reduced: false)
        default: break
        }
    }
}
