import Foundation
import LoomCore

// GlassCounter, adapted from bilalgursen/liquid-glass (MIT, see Liquid-Glass-UI-LICENSE.txt).
// The caller stores the drums in Loom state, so simultaneous counters and windows never share a clock.
enum GlassCounter {
    private static let pitch = 50.0 * Double.pi / 180
    private static func wave(_ t: Double) -> Double {
        exp(-3 * t) * cos(3 * .pi * t) * (1 - t)
    }
    private static let trough = -(1..<400).map { wave(Double($0) / 400) }.min()!
    private static func wrap(_ n: Double) -> Double { n - floor(n / 10) * 10 }
    private static func smooth(_ x: Double) -> Double { LiquidGlassPhysics.smoothstep(0, 1, x) }
    private static func look(_ distance: Double, _ middle: Double) -> (scale: Double, opacity: Double) {
        let face = (cos(min(distance * pitch, .pi / 2)) - cos(pitch)) / (1 - cos(pitch))
        let opacity = distance <= 1 ? 1 - 0.83 * distance : 0.17 * (1 - (distance - 1) / 0.8)
        return (0.7 + (middle - 0.7) * face, opacity)
    }

    private struct Drum {
        let digit: Int
        var origin, position, travel, direction, age: Double
        var carried, done: Bool
        var landing = -1.0
        var landingScale = 1.0
        var landingOpacity = 1.0

        init(_ target: Int, from: Double, direction: Double, delay: Double, carried: Bool) {
            digit = target
            origin = wrap(from)
            position = origin
            self.direction = direction
            self.carried = carried
            age = carried ? 0 : -delay
            travel = wrap((Double(target) - origin) * direction)
            if carried && travel > 9.5 {
                self.direction = -direction
                travel = 10 - travel
            }
            done = !carried && travel == 0
        }

        // Only the motion state crosses frames. Glyphs are derived on each tick.
        var encoded: Value {
            .list([Double(digit), origin, position, travel, direction, age, carried ? 1 : 0,
                   done ? 1 : 0, landing, landingScale, landingOpacity].map(Value.double))
        }

        init?(_ value: Value) {
            guard let v = value.asList?.compactMap({ $0.asDouble }), v.count == 11,
                  v.allSatisfy({ $0.isFinite }), (0...9).contains(v[0]) else { return nil }
            digit = Int(v[0])
            origin = v[1]; position = v[2]; travel = v[3]; direction = v[4]; age = v[5]
            carried = v[6] != 0; done = v[7] != 0
            landing = v[8]; landingScale = v[9]; landingOpacity = v[10]
        }

        mutating func tick(dt: Double, em: Double) -> [Value] {
            age += dt
            if done || age <= 0 {
                return [glyph(Int(wrap(position).rounded()) % 10)]
            }
            let share = travel > 0 ? min(1, age / (travel * 0.13)) : 1
            let progress = carried ? share : LiquidGlassPhysics.bezierEase(share, 0.35, -0.02, 0.43, 1)
            position = origin + direction * travel * progress
            let left = travel * (1 - progress)
            let enter = carried ? 1 : min(1, age / 0.12)
            let middle = 1 - 0.1 * enter
            if landing < 0 && left < 0.6 {
                landing = age
                (landingScale, landingOpacity) = look(left, middle)
            }
            let since = landing < 0 ? -1 : age - landing
            if since >= 0.84 {
                position = Double(digit)
                done = true
                return [glyph(digit)]
            }
            let spread = since < 0.1 ? enter : 1 - min(1, (since - 0.1) / 0.2)
            let sideBlur = max(0.067 * em, 0.171 * em - 2.1)
            var visible: [(Double, Value)] = []
            for n in 0..<10 {
                var relative = wrap(Double(n) - position)
                if relative > 5 { relative -= 10 }
                let distance = abs(relative)
                guard distance < 1.8 else { continue }
                var (scale, opacity) = look(distance, middle)
                var y = (relative < 0 ? 1.0 : -1.0) * em * 0.52 * sin(min(distance * pitch, .pi / 2)) / sin(pitch)
                let blur = (0.042 * em + (sideBlur - 0.042 * em) * min(1, distance)) * spread
                opacity *= 1 - (1 - spread) * LiquidGlassPhysics.clamp((distance - 0.3) / 0.5)
                let target = since >= 0 && n == digit
                if target {
                    y *= 1 - smooth(since / (0.1 + 0.74 * 0.29))
                    if since < 0.1 {
                        let t = smooth(since / 0.1)
                        y -= em * 0.125 * t
                        scale = landingScale + (0.94 - landingScale) * t
                        opacity = landingOpacity + (1 - landingOpacity) * t
                    } else {
                        let t = (since - 0.1) / 0.74
                        let w = wave(t)
                        y -= em * 0.125 * w
                        scale = t < 1.0 / 6.0 ? 1 - 0.06 * w : 1 - 0.03 * w / trough
                        opacity = 1
                    }
                }
                if opacity > 0.001 {
                    visible.append((target ? -1 : distance, glyph(n, y, scale, opacity, blur)))
                }
            }
            return visible.sorted { $0.0 > $1.0 }.map { $0.1 }
        }

        private func glyph(_ n: Int, _ y: Double = 0, _ scale: Double = 1,
                           _ opacity: Double = 1, _ blur: Double = 0) -> Value {
            .list([.string(String(n)), .double(y), .double(scale), .double(opacity), .double(blur)])
        }
    }

    // Frame = [running, rendered columns, drums]. Punctuation is static and
    // doesn't participate in the stagger or the right-aligned carry.
    static func frame(previous: Value, old: String, text: String, dt: Double,
                      follow: Bool, em: Double, reduced: Bool) -> Value {
        let prior = previous.asList?.last?.asList?.compactMap(Drum.init) ?? []
        let oldDigits = old.compactMap { $0.wholeNumberValue }
        let count = text.filter { $0.isNumber }.count
        let direction = follow && (Double(text) ?? 0) < (Double(old) ?? 0) ? -1.0 : 1.0
        var columns: [Value] = [], drums: [Value] = []
        var moving = false
        for char in text {
            guard let digit = char.wholeNumberValue else {
                columns.append(.list([.string(String(char)), .list([])]))
                continue
            }
            let offset = count - drums.count
            let priorDrum = prior.count >= offset ? prior[prior.count - offset] : nil
            let carried = priorDrum?.done == false
            let oldDigit = oldDigits.count >= offset ? oldDigits[oldDigits.count - offset] : 0
            var drum: Drum
            if reduced {
                drum = Drum(digit, from: Double(digit), direction: 1, delay: 0, carried: false)
            } else if let was = priorDrum, was.digit == digit, old == text || (carried && was.age >= 0) {
                drum = was
            } else {
                let origin = carried ? priorDrum?.position ?? Double(oldDigit) : Double(oldDigit)
                drum = Drum(digit, from: origin, direction: direction,
                            delay: Double(drums.count) * 0.09, carried: carried)
            }
            let glyphs = drum.tick(dt: dt, em: em)
            moving = moving || !drum.done
            drums.append(drum.encoded)
            columns.append(.list([.string(String(char)), .list(glyphs)]))
        }
        return .list([.bool(moving), .list(columns), .list(drums)])
    }
}
