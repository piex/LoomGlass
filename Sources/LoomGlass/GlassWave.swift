import Foundation
import LoomCore

/// One clock drives the Metal lens, the light left on the rim and Loom's sparks.
/// Adapted from glass-wave-model.ts (MIT, see Liquid-Glass-UI-LICENSE.txt).
/// Geometry in the profile is measured in reference points. Conversion to the
/// host window happens once here, and at the boundary of the layer shader.
struct GlassWave {
    enum Direction: Int { case center, top, bottom, left, right }

    struct Profile {
        let anticipation, travel, rimFade, hairDelay, life: Double
        let strength, pull, inhale, swell, softness, gatherGlow: Double
        var duration: Double {
            anticipation + max(travel * 0.6, rimFade - 0.35, hairDelay + 3, life)
        }

        static let ring = Profile(anticipation: 0.25, travel: 3.43, rimFade: 2.51, hairDelay: 0.61, life: 3.93,
                                  strength: 0.6, pull: 14.4, inhale: 33.6, swell: 13.2, softness: 205.8, gatherGlow: 0)
        static let side = Profile(anticipation: 0.5, travel: 2.28, rimFade: 3.03, hairDelay: 0.12, life: 2.19,
                                  strength: 0.82, pull: 24, inhale: 56, swell: 22, softness: 343, gatherGlow: 0.33)
    }

    let direction: Direction
    let scale, time, moved, flying, start, span, radius: Double
    let energy, gravity, glow, rim, clearRadius, hairClearRadius: Double
    var profile: Profile { direction == .center ? .ring : .side }

    static func scale(width: Double, height: Double) -> Double {
        min(2.2, max(0.6, sqrt(max(0, width * height) / (393 * 852))))
    }

    private static func smooth(_ a: Double, _ b: Double, _ value: Double) -> Double {
        let x = max(0, min(1, (value - a) / (b - a)))
        return x * x * (3 - 2 * x)
    }

    init(direction: Direction, progress: Double, width: Double, height: Double,
         x: Double, y: Double, sourceRadius: Double, dark: Bool) {
        self.direction = direction
        let ring = direction == .center
        let horizontal = direction == .left || direction == .right
        let style: Profile = ring ? .ring : .side
        scale = Self.scale(width: width, height: height)
        let dx = max(abs(x), abs(width - x)) / scale
        let dy = max(abs(y), abs(height - y)) / scale
        let squash = ring ? 1.0 : 1.4
        let reach = hypot(horizontal ? dx : dx * squash, horizontal ? dy * squash : dy)
        span = max(0, (horizontal ? height : width) / scale - 48)
        start = ring ? max(0, sourceRadius) / scale : 20
        let progress = max(0, min(1, progress))
        time = progress * style.duration
        let sinceLaunch = time - style.anticipation
        flying = max(0, sinceLaunch)
        let gathered = Self.smooth(0, style.anticipation, time)
        let travel = min(1, flying / style.travel)
        moved = LiquidGlassPhysics.bezierEase(travel, 0.22, 1, 0.36, 1, steps: 24)
        let end = reach + (style.swell + 60) * squash + 100
        radius = sinceLaunch < 0 ? start + style.inhale * (1 - gathered) : start + (end - start) * moved
        let settling = 1 - Self.smooth(0.2, 0.55, travel)
        let tint = dark ? 1.0 : 0.6
        let gatheredGlow = 0.5 * style.gatherGlow * tint
        energy = Self.smooth(0, 0.05, travel) * settling
        gravity = style.pull * gathered * (1 - Self.smooth(0, 0.22, sinceLaunch))
        glow = sinceLaunch < 0 ? gatheredGlow * gathered :
            (gatheredGlow + (1 - gatheredGlow) * Self.smooth(0, 0.07, travel)) * settling
        rim = style.strength * tint * Self.smooth(0, 0.1, travel) * (1 - Self.smooth(0.9, 1, progress))
        let near = start - style.softness
        let far = reach + (style.softness + style.swell) * squash
        func cleared(_ t: Double) -> Double {
            near + (far - near) * LiquidGlassPhysics.bezierEase(t, 0.42, 0, 0.58, 1, steps: 24)
        }
        clearRadius = cleared((sinceLaunch + 0.35) / style.rimFade)
        hairClearRadius = cleared((sinceLaunch - style.hairDelay) / 3)
    }

    private struct Particle {
        let index, column, dx, dy, pace, drift, sway, swayRate: Double
        let twinkle, phase, life, size, brightness, hop, offset: Double

        init(_ i: Int) {
            func scatter(_ step: Double) -> Double {
                let v = Double(i) * step
                return v - floor(v)
            }
            index = Double(i)
            let angle = scatter(0.7548776662) * 2 * .pi
            column = (scatter(0.7548776662) * 2 - 1) * 0.92
            dx = cos(angle)
            dy = sin(angle)
            pace = 0.35 + 0.72 * sqrt(scatter(0.8191725134))
            drift = 15 + 50 * scatter(0.6710436067)
            sway = 3 + 11 * scatter(0.4142135624)
            swayRate = 2.5 + 3.5 * scatter(0.7320508076)
            twinkle = 8 + 12 * scatter(0.2360679775)
            phase = scatter(0.6180339887) * 2 * .pi
            life = 0.4 + 0.6 * scatter(0.6457513111)
            let small = scatter(0.5497004779)
            size = 1.8 * (0.55 + 0.45 * small * small)
            brightness = 0.3 + 0.7 * scatter(0.6055512755)
            hop = 0.16 + 0.14 * scatter(0.1231056256)
            offset = scatter(0.472135955)
        }

        func sample(_ count: Double, _ salt: Double) -> Double {
            let v = sin(index * 12.9898 + count * 78.233 + salt * 37.719) * 43758.5453
            return v - floor(v)
        }
    }

    struct Dot: Equatable {
        let x, y, size, opacity: Double
    }

    private static let particles = (1...89).map(Particle.init)

    @inline(__always)
    func forEachDot(skipInvisible: Bool = false, _ body: (Double, Double, Double, Double) -> Void) {
        let ring = direction == .center
        guard !ring || flying > 0 else { return }
        let horizontal = direction == .left || direction == .right
        let sign = direction == .bottom || direction == .right ? -1.0 : 1.0
        let style = profile
        let gather = Self.smooth(0, style.anticipation * 0.35, time) *
            (1 - Self.smooth(style.anticipation * 0.75, style.anticipation, time))
        let invSqrtScale = 10.0 / sqrt(scale)
        let scaleTenths = scale * 0.1
        let count = ring ? 89 : 64
        let particles = Self.particles
        let swayRamp = flying > 0 ? min(flying / 0.25, 1.0) : 0.0
        let radiusDelta = radius - start
        let halfSpan = span * 0.5
        for idx in 0..<count {
            let p = particles[idx]
            // WebGL packs the diameter in tenths of a reference point.
            let size = floor(p.size * invSqrtScale) * scaleTenths
            if flying <= 0 {
                let hops = time / p.hop + p.offset
                let stepCount = floor(hops)
                let t = hops - stepCount
                let hopping = Self.smooth(0, 0.25, t) * (1 - Self.smooth(0.55, 1, t))
                let rawOpacity = gather * hopping
                if skipInvisible && rawOpacity <= 0 {
                    body(0, 0, size, 0)
                    continue
                }
                let twinkle = 0.5 + 0.5 * sin(time * p.twinkle + p.phase)
                let opacity = rawOpacity * p.brightness * (0.7 + 0.3 * twinkle)
                let origin = (p.sample(stepCount, 1) * 2 - 1) * (halfSpan + 24)
                let away = 54 + 96 * p.sample(stepCount, 2)
                let landing = min(max(origin, -halfSpan + start), halfSpan - start)
                let fraction = 30 * t * t / max(1, hypot(landing - origin, away))
                let along = origin + (landing - origin) * fraction
                let depth = start + away * (1 - fraction)
                body((horizontal ? sign * depth : along) * scale,
                     (horizontal ? along : sign * depth) * scale, size, opacity)
            } else {
                let life = p.life * style.life
                if skipInvisible && flying >= life {
                    body(0, 0, size, 0)
                    continue
                }
                let fade = 1 - Self.smooth(life * 0.55, life, flying)
                let twinkle = 0.5 + 0.5 * sin(time * p.twinkle + p.phase)
                let opacity = fade * p.brightness * (0.7 + 0.3 * twinkle)
                let sway = p.sway * sin(p.swayRate * flying + p.phase) * swayRamp
                if ring {
                    let distance = start + (radiusDelta * p.pace + p.drift * flying) * 0.64
                    body((p.dx * distance - p.dy * sway) * scale,
                         (p.dy * distance + p.dx * sway) * scale, size, opacity)
                } else {
                    let along = p.column * halfSpan * (1 + 0.22 * moved * p.pace) + sway
                    let flight = (start + radiusDelta * p.pace) * (1 - 0.3 * p.column * p.column)
                    let depth = flight + p.drift * flying
                    body((horizontal ? sign * depth : along) * scale,
                         (horizontal ? along : sign * depth) * scale, size, opacity)
                }
            }
        }
    }

    var dots: [Dot] {
        let ring = direction == .center
        guard !ring || flying > 0 else { return [] }
        var result: [Dot] = []
        result.reserveCapacity(ring ? 89 : 64)
        forEachDot { x, y, size, opacity in
            result.append(Dot(x: x, y: y, size: size, opacity: opacity))
        }
        return result
    }

    var value: Value {
        .record([
            "radius": .double(radius), "energy": .double(energy), "hair": .double(hairClearRadius),
            "gravity": .double(gravity), "glow": .double(glow), "rim": .double(rim),
            "time": .double(time), "moved": .double(moved), "clear": .double(clearRadius),
            "dots": .list(dots.map { .list([.double($0.x), .double($0.y), .double($0.size), .double($0.opacity)]) })
        ])
    }
}
