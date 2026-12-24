import Foundation
import Metal
import LoomCore
@_spi(LoomTools) import LoomUI

public enum LiquidGlassMetalShaders {
    private static var isRegistered = false
    private static let lock = NSLock()

    public static let shaderNames: [String] = [
        "lg_surface",
        "lg_control_lens",
        "lg_dual_cards",
        "lg_pill_row",
        "lg_accordion",
        "lg_toast_gather",
        "lg_sweep_wave",
        "lg_field_fade",
        "lg_carousel_bend",
    ]

    public static func registerIfNeeded() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !isRegistered else { return }
        // Initialize the renderer so registration compiles immediately and propagates Metal errors.
        _ = LoomShaders.isAvailable
        try LoomShaders.register(source: metalSource, transitionEffects: ["lg_sweep_wave"])
        // WebGL does its colour math in sRGB, including for P3 displays.
        try LoomShaders.registerBackdrop("lg_surface", sRGB: true, liveInput: true, drawsOnMount: true, mipmapped: { a in
            let button = a[5] == 0 && a[18] < 0
            return button || a[5] == 5 || a[5] == 6 || a[5] == 8 || a[13] > 0.15
        }, filter: GlassReflection.factory(.surface))
        try LoomShaders.registerBackdrop("lg_control_lens", sRGB: true, drawsOnMount: true, mipmapped: { a in
            a[25] == -2 || (a[25] == 0 && a[26] >= 2)
        }, filter: GlassControlBackdrop.factory)
        try LoomShaders.registerBackdrop("lg_pill_row", sRGB: true, liveInput: true, drawsOnMount: true, trailingVectors: 10,
                                         filter: GlassReflection.factory(.row))
        try LoomShaders.registerBackdrop("lg_carousel_bend")
        // Only the pending pass reproduces the previous page. A theme
        // change or an active wave needs the new page on the very first draw.
        try LoomShaders.registerTransitionFilter("lg_sweep_wave", trailingVectors: 1, startsOnPreviousPage: {
            $0[4] == 0 && $0[28] == 0
        }) { library in
            let kernels = try GlassWaveBlur.Kernels(library)
            return { GlassWaveBlur(kernels) }
        }
        LoomShaders.prewarm(["lg_sweep_wave", "lg_carousel_bend"])
        isRegistered = true
    }

    public static let metalSource: String = #"""
// ============================================================================
// Liquid Glass Metal Shader Suite for Telegram Loom
// Faithful Metal port of bilalgursen/liquid-glass (MIT):
// - engine.ts (SDF roundRect, melt, edge/radial/bezel refraction, 32-tap
//   golden-angle Poisson frost, chromatic dispersion, studio+cursor specular
//   rim, Fresnel, inner shading, warm bottom caustic, MIRROR surroundings,
//   GLOW luminance press light, LIGHT radial press light, 2-band drop shadow)
// - controls/glass/runtime.ts (RangeSlider, Switch, Checkbox, SlideToConfirm)
// - glass-card.tsx (Dual & single radial-rim frosted cards)
// - COHESION multi-body pill rows (GlassButtonGroup, Button cohesion, DateReel)
// - glass-accordion.tsx (Pills->Cards & Parting Tiles)
// - glass-gather.ts + glass-toast.tsx (Page lean, shockwave ripple, toast pile)
// - glass-wave-renderer.ts (Jakub Antalik's Distortion Waves sweepPage)
// ============================================================================

static inline float3 lg_surface_color(float isDark) {
    return isDark > 0.5 ? float3(0.0706, 0.0745, 0.0824) : float3(0.9255, 0.9255, 0.9333);
}

static inline float2 lg_clamp_pt(float2 p, float2 size) {
    return clamp(p, float2(0.5), max(size - 0.5, float2(0.5)));
}

static inline float3 lg_sample_rgb(LoomContent layer, float2 p, float2 size, float3 surface) {
    half4 c = layer.sample(lg_clamp_pt(p, size));
    return float3(c.rgb) + (1.0 - float(c.a)) * surface;
}

// Coordinates throughout the glass are in points. Mip samplers take
// normalized coordinates, including the final fractional pixel of a layer.
static inline float2 lg_texel_scale(LoomContent layer) {
    return layer.scale / float2(layer.texture.get_width(), layer.texture.get_height());
}

static inline float3 lg_backdrop(LoomContent layer, float2 p, float3 surface, float lod) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
    half4 c = layer.texture.sample(s, p * lg_texel_scale(layer), level(lod));
    return float3(c.rgb) + (1.0 - float(c.a)) * surface;
}

static inline float lg_dim(float k) {
    return pow(clamp(k, 0.0, 1.0), 1.0 / 2.2);
}

static inline float3 lg_dim3(float3 k) {
    return pow(clamp(k, float3(0.0), float3(1.0)), float3(1.0 / 2.2));
}

static inline float lg_round_rect(float2 p, float2 halfSize, float r) {
    float rad = min(max(r, 0.0), min(halfSize.x, halfSize.y));
    float2 q = abs(p) - halfSize + rad;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - rad;
}

static inline float lg_corners_rect(float2 p, float2 halfSize, float4 corners) {
    float r = p.x < 0.0 ? (p.y < 0.0 ? corners.x : corners.w) : (p.y < 0.0 ? corners.y : corners.z);
    return lg_round_rect(p, halfSize, r);
}

static inline float lg_melt(float a, float b, float k) {
    float kk = max(k, 1e-3);
    float h = clamp(0.5 + 0.5 * (a - b) / kk, 0.0, 1.0);
    return mix(a, b, h) - kk * h * (1.0 - h);
}

// Radial glass refraction: displacement is a per-axis share of the viewport.
static inline float2 lg_radial_bend(float2 local, float d, float depth, float2 viewport) {
    float ratio = saturate(1.0 - abs(d) / depth);
    float strength = pow(ratio, 12.0) * (1.0 - smoothstep(-0.5, 1.5, d));
    return -local / max(length(local), 1e-4) * strength * (0.065 * viewport);
}

static inline float3 lg_radial_frost(LoomContent layer, float2 p, float2 center, float2 halfSize,
                                    float4 corners, float d, float blur, float2 move, float2 size, float2 viewport, float3 surface,
                                    float edgeBlurScale = 1.15, float frostMix = 0.89, int taps = 32) {
    float depth = max(0.7 * min(halfSize.x, halfSize.y), 1e-4);
    float2 local = p - center;
    float3 sharp = lg_sample_rgb(layer, p + move + lg_radial_bend(local, d, depth, viewport), size, surface);
    float ratio = saturate(1.0 - abs(d) / depth);
    float sigma = blur * mix(1.0, edgeBlurScale, pow(ratio, 1.3));
    float3 sum = float3(0.0);
    float total = 0.0;
    for (int i = 0; i < taps; i++) {
        float f = float(i) + 0.5;
        float angle = f * 2.39996323;
        float2 tap = local + 2.5 * sigma * sqrt(f / float(taps)) * float2(cos(angle), sin(angle));
        float distance = lg_corners_rect(tap, halfSize, corners);
        if (distance <= 0.0) {
            float w = exp(-3.125 * f / float(taps));
            sum += w * lg_sample_rgb(layer, center + tap + move + lg_radial_bend(tap, distance, depth, viewport), size, surface);
            total += w;
        }
    }
    return mix(sharp, total > 1e-4 ? sum / total : sharp, frostMix);
}

// 32-tap golden-angle Poisson spiral frosted backdrop blur
static inline float3 lg_frosted(LoomContent layer, float2 p, float sigma, float2 size, float3 surface) {
    if (sigma <= 0.15) return lg_sample_rgb(layer, p, size, surface);
    float lod = max(log2(sigma * 0.8 * layer.scale) - 0.5, 0.0);
    float3 sum = float3(0.0);
    float total = 0.0;
    for (int i = 0; i < 32; i++) {
        float f = float(i) + 0.5;
        float r = sqrt(f / 32.0) * 2.5 * sigma;
        float a = f * 2.39996323;
        float w = exp(-0.5 * r * r / max(sigma * sigma, 1e-4));
        sum += lg_backdrop(layer, p + r * float2(cos(a), sin(a)), surface, lod) * w;
        total += w;
    }
    return sum / max(total, 1e-4);
}

// Sharp refraction with chromatic RGB dispersion
static inline float3 lg_bent(LoomContent layer, float2 p, float2 bend, float split, float3 surface, float lod) {
    float3 center = lg_backdrop(layer, p + bend, surface, lod);
    if (abs(split) < 1e-4 || dot(bend, bend) < 1e-4) return center;
    return float3(
        lg_backdrop(layer, p + bend * (1.0 + split), surface, lod).r,
        center.g,
        lg_backdrop(layer, p + bend * (1.0 - split), surface, lod).b
    );
}

// GlassReflection supplies one small, independently anchored picture per
// clear body. WebGL paints at 0.5 px/pt then builds its own mip pyramid.
kernel void lg_capture_around(texture2d<half> src [[texture(0)]],
                              texture2d<half,access::write> dst [[texture(1)]],
                              constant float4 *params [[buffer(0)]], uint2 pixel [[thread_position_in_grid]]) {
    if (pixel.x >= dst.get_width() || pixel.y >= dst.get_height()) return;
    float4 args = params[0];
    constexpr sampler s(coord::normalized, address::clamp_to_zero, filter::linear, mip_filter::linear);
    float2 p = args.xy + (float2(pixel) + 0.5) * 2.0;
    if (params[1].w > 0.0) {
        // A badge's source includes its text and paint. Only the page and
        // rounded parent behind the badge belong in the reflected picture.
        float k = saturate((p.x - params[1].w) * 0.5 + 0.5);
        float3 field = mix(params[1].rgb, params[2].rgb, k);
        float r = params[3].z;
        float2 edge = params[3].xy + r - p;
        float sd = length(max(edge, 0.0)) + min(0.0, max(edge.x, edge.y)) - r;
        float coverage = r > 0.0 ? saturate(0.5 - sd * 0.5) : 1.0;
        dst.write(half4(half3(mix(lg_surface_color(args.w), field, coverage)), 1.0h), pixel);
        return;
    }
    float2 uv = p * args.z / float2(src.get_width(), src.get_height());
    half4 c = src.sample(s, uv, level(log2(max(1.0, 2.0 * args.z))));
    c.rgb += half3(lg_surface_color(args.w)) * (1.0h - c.a);
    dst.write(half4(c.rgb, 1.0h), pixel);
}

static inline float2 lg_button_origin(float4 rect, float restHeight, float reach) {
    return rect.xy - float2(ceil(2.0 * rect.z) * 0.5 + 8.0, restHeight * 0.5 + 10.0) - reach;
}

static inline float3 lg_around(texture2d<half> tex, float2 at, float lod) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
    float2 uv = at * 0.5 / float2(tex.get_width(), tex.get_height());
    return float3(tex.sample(s, clamp(uv, 0.002, 0.998), level(lod)).rgb);
}

static inline float3 lg_mirror_patch(texture2d<half> tex, float2 at, float2 dir, float reach) {
    float2 across = float2(-dir.y, dir.x) * reach * 0.7;
    float lod = log2(max(reach * 0.5, 1.0));
    return lg_around(tex, at, lod) * 0.4
         + lg_around(tex, at + across, lod) * 0.3
         + lg_around(tex, at - across, lod) * 0.3;
}

static inline float3 lg_rim_color(float3 seen, float down, float back, float clear) {
    float peak = max(max(seen.r,seen.g),seen.b);
    float3 bounce = mix(float3(1.0), seen / max(peak, 1e-3), smoothstep(0.08, 0.5, peak) * clear);
    float3 color = mix(float3(1.0), bounce, down * 0.6);
    return mix(color, bounce * 0.6, back * 0.85);
}

struct LGMirror {
    float3 seen;
    float3 under;
    float into;
};

static inline LGMirror lg_reflected_page(texture2d<half> page, float2 frameOrigin, float2 position,
                                         float2 dir, float dist, float reach, float inside) {
    LGMirror m = {float3(0), float3(0), saturate(-dist / (0.58 * min(inside, reach)))};
    float2 rim = position - dir * dist - frameOrigin;
    for (int i = 0; i < 3; i++) {
        float w = i == 0 ? 0.25 : (i == 1 ? 0.35 : 0.4);
        float ahead = reach * (1.0 - m.into) * (0.4 + 0.3 * i);
        m.seen += lg_mirror_patch(page, rim + dir * ahead, dir, reach) * w;
        m.under += lg_mirror_patch(page, rim - dir * min(ahead, inside), dir, reach) * w;
    }
    return m;
}

// Compare the far side of the rim with the picture visible through the lens.
// Surface-colored spill near a neighbour should not become a second reflection.
static inline float3 lg_mirror_light(float3 glass, float3 seen, float3 under, float3 surface,
                                     float into, float dist, float rimW, float rimLine,
                                     float strength, float share) {
    float3 lies = abs(under - surface);
    under = mix(surface, under, smoothstep(0.08, 0.24, max(max(lies.r, lies.g), lies.b)));
    float3 difference = (seen - under) * 1.8;
    float amount = max(max(abs(difference.r),abs(difference.g)),abs(difference.b));
    float3 hue = difference / max(amount, 1e-4);
    float band = 0.7 * (1.0-into) * smoothstep(0.0,1.8*rimW,-dist);
    float reflected = saturate(amount) * saturate(max(rimLine,band)*strength) * share;
    glass *= 1.0 - max(-hue, 0.0) * reflected * 0.65;
    return glass + max(saturate(under+hue)-glass,0.0) * reflected;
}

// Shared composite of shadow + glass over live stage backdrop
static inline half4 lg_composite_over_stage(half4 baseSample, float3 glass, float mask, float shadowAlpha, float3 haloRgb, float haloAlpha) {
    float outA = clamp(haloAlpha + shadowAlpha * (1.0 - haloAlpha), 0.0, 1.0);
    float3 outPremul = haloRgb * haloAlpha;
    float4 under = float4(
        float3(baseSample.rgb) * (1.0 - outA) + outPremul,
        float(baseSample.a) + (1.0 - float(baseSample.a)) * outA
    );
    float m = clamp(mask, 0.0, 1.0);
    float4 res = mix(under, float4(clamp(glass, float3(0.0), float3(1.0)), 1.0), m);
    return half4(res);
}

// ============================================================================
// 1. lg_surface — Primary Liquid Glass Engine Shader (engine.ts port)
// args[0]: (cx, cy, hx, hy) — Body center & half-size in points
// args[1]: (radius, mode, refractScale, tintCover)
//          mode: 0=clear edge, 1=frosted edge, 2=radial card, 3=bezel(Glisse),
//                4=tinted solid-glass, 5=clear badge, 6=popup-gooey, 7=search-bud
// args[2]: tintColor (RGBA from Loom token/hex)
// args[3]: (isDark, blurSigma, dispersion, borderAlpha)
// args[4]: (auxX, auxY, auxW, auxH)
//          mode 6 (popup): popup center (x,y) & half-size (hx,hy) in points
//          droplet modes:  drop1 center (x,y) in points, drop1 radius, drop1 bridge k
// args[5]: (aux2X, aux2Y, aux2Z, aux2W)
//          mode 6 (popup): (popupRadius, bridgeSoftK, neckWidth, popupOwnFrost)
//          mode 7 (bud):   (dropCount, dropStartX, dropStepX, budOutProgress)
//          otherwise:      (bodyShiftX, magnify, bezelShine, rimScale)
// args[6]: (glowX, glowY, glowRadius, glowAmount) — Press GLOW & LIGHT relative to body center
// args[7]: (lightDirX, lightDirY, shadowScale or badge aim mix, mirrorStrength or action press for mode 4)
// ============================================================================

// engine.ts LIGHT is a white radial contribution, independent of GLOW.
static inline float3 lg_press_light(float3 glass, float2 delta, float radius, float power, float dark) {
    float strength = (dark > 0.5 ? 0.16 : 0.30) * saturate(power);
    return mix(glass, float3(1.0), strength * saturate(1.0 - length(delta) / max(radius, 1.0)));
}

struct LGSurfaceEval {
    float bodyDist;
    float blobDist;
    float totalDist;
    float casterDist;
    float blobOwn;
};

static inline LGSurfaceEval lg_eval_surface_sdf(
    float2 p,
    float2 bodyCenter,
    float2 bodyHalf,
    float radius,
    int mode,
    float4 aux1,
    float4 aux2,
    float4 budProgress
) {
    LGSurfaceEval ev;
    // In badge and popup modes the auxiliary vectors describe the page
    // behind a lens. They never translate the body or add a droplet.
    bool freeShape = mode != 5 && mode != 6 && mode != 7 && mode != 8;
    float bodyShiftX = freeShape ? aux2.x : 0.0;
    float2 local = p - (bodyCenter + float2(bodyShiftX, 0.0));
    float dBody = lg_round_rect(local, bodyHalf, radius);

    // Single droplet (GlassActionButton arrow droplet / GlassInput clear droplet)
    if (freeShape && aux1.z > 0.5) {
        float dDrop = length(p - aux1.xy) - aux1.z;
        dBody = lg_melt(dDrop, dBody, max(aux1.w, 0.5));
    }

    // Chained budding droplets (GlassSearch 4 layers: Apps, Files, People, Actions)
    if (mode == 7) {
        int cnt = int(clamp(aux2.x, 0.0, 4.0));
        float prog = clamp(aux2.w, 0.0, 1.2);
        if (cnt > 0 && prog > 0.01) {
            float baseR = aux1.z > 0.5 ? aux1.z : 18.0;
            float maxK = baseR * 2.0 * 0.26 * (1.0 - 0.6 * aux1.x);
            for (int i = 0; i < 4; i++) {
                if (i >= cnt) break;
                float fi = float(i);
                float ip = clamp(budProgress[i], 0.0, 1.06);
                if (ip < 0.001) continue;
                float targetX = aux2.y + fi * aux2.z;
                float firstX = aux2.y;
                float startX = mix(firstX, targetX, 0.5);
                float dx = mix(startX, targetX, ip);
                float dr = baseR * mix(0.35, 1.0, smoothstep(0.0, min(1.0, 0.55 + fi * 0.05), ip));
                float bridgeFade = smoothstep(0.0, 0.15, ip) * (1.0 - smoothstep(0.8, 1.0, ip));
                float dk = max(maxK * bridgeFade, 0.35);
                float dd = length(p - float2(dx, bodyCenter.y)) - dr;
                if (bridgeFade > 0.02) {
                    dBody = lg_melt(dd, dBody, dk);
                } else {
                    dBody = min(dBody, dd);
                }
            }
        }
    }

    ev.bodyDist = dBody;
    ev.blobDist = 1e5;
    ev.totalDist = dBody;
    ev.casterDist = dBody;
    ev.blobOwn = 0.0;

    // Gooey / Morphing / Growing Popup Blob (GlassSelect, DropdownMenu, Popover, Menu)
    if (mode == 6 && aux1.z > 1.0 && aux1.w > 1.0) {
        float2 blobLocal = p - aux1.xy;
        float dBlob = lg_round_rect(blobLocal, aux1.zw, aux2.x);
        ev.blobDist = dBlob;
        float k = aux2.y;
        if (k > 0.1) {
            if (aux2.z > 0.5) {
                float n = (p.x - bodyCenter.x) / aux2.z;
                k *= exp(0.2 - sqrt(n * n + 0.04));
            }
            ev.totalDist = lg_melt(dBlob, dBody, max(k, 0.25));
        } else {
            ev.totalDist = min(dBody, dBlob);
        }
        ev.casterDist = ev.totalDist;
        // The list brings its card material from the first visible frame.
        // Only the area still inside the control retains the button's rim.
        float unit = 48.0 / 120.0;
        ev.blobOwn = smoothstep(-2.0 * unit, 8.0 * unit, dBody);
    }

    return ev;
}

static inline float lg_surface_height(
    float2 p,
    float bevel,
    float2 bodyCenter,
    float2 bodyHalf,
    float radius,
    int mode,
    float4 aux1,
    float4 aux2,
    float4 budProgress
) {
    float d = lg_eval_surface_sdf(p, bodyCenter, bodyHalf, radius, mode, aux1, aux2, budProgress).totalDist;
    float t = pow(clamp(-d / max(bevel, 1.0), 0.0, 1.0), 1.0 / 1.4);
    return sqrt(max(0.0, 1.0 - (1.0 - t) * (1.0 - t)));
}

// engine.aimOf quantizes direction to half a degree. The glass is
// illuminated from above at its centre. The cursor tilts the studio
// lighting on the front and the reflected colour on the opposite rim.
static inline float3 lg_aimed_rim(float2 dir, float studio, float2 delta, float amount) {
    float halfDegree = M_PI_F / 360.0;
    float angle = length(delta) > 0.5 ? round(atan2(delta.y, delta.x) / halfDegree) * halfDegree : -M_PI_F / 2.0;
    float lightCos = dot(dir, float2(cos(angle), sin(angle)));
    float facing = saturate(lightCos), away = saturate(-lightCos);
    float aimed = facing * facing * 0.9 + away * away * 0.55;
    return mix(float3(studio, saturate(dir.x), saturate(-dir.x)), float3(aimed, facing, away), 0.4 * saturate(amount));
}

// The same pressure curve casts the button shadow and removes it from
// samples of the page beneath a sweep. All lengths here are in points.
struct LGButtonShadow {
    float offset, softness, amount;
};

static inline LGButtonShadow lg_button_shadow(float pressure, float unit) {
    float t = saturate(pressure);
    return {22.0 * mix(0.5,1.0,t) * unit, 34.0 * mix(0.6,1.0,t) * unit, 0.12 * mix(0.55,1.0,t)};
}

static inline float lg_shadow_bands(float nearDist, float farDist, float softness, float unit) {
    float close = 1.0 - smoothstep(-6.0 * unit,softness,nearDist);
    float far = 1.0 - smoothstep(-10.0 * unit,softness * 1.5,farDist);
    return close + far;
}

fragment half4 lg_surface(float4 pixel [[position]], constant LoomUniforms &u [[buffer(0)]],
                             constant float4 &cursor [[buffer(1)]],
                             texture2d<half> current [[texture(0)]],
                             texture2d<half> around [[texture(1)]]) {
    float2 position = pixel.xy / u.scale;
    LoomContent layer = { current, u.scale };
    half4 baseSample = layer.sample(position);
    float2 bodyCenter = u.args[0].xy;
    float2 bodyHalf = u.args[0].zw;
    if (bodyHalf.x <= 0.5 || bodyHalf.y <= 0.5) return baseSample;

    float radius = u.args[1].x;
    int mode = int(round(u.args[1].y));
    float refractScale = u.args[1].z;
    float tintCover = clamp(u.args[1].w, 0.0, 1.0);
    float4 tintRgba = u.args[2];
    float isDark = u.args[3].x;
    float blurSigma = max(u.args[3].y, 0.0);
    float dispersion = max(u.args[3].z, 0.0);
    float borderAlpha = clamp(u.args[3].w, 0.0, 1.0);
    float4 aux1 = u.args[4];
    float4 aux2 = u.args[5];
    float4 budProgress = u.args[6];
    float4 glowArg = mode == 7 ? float4(0.0) : u.args[6];
    // Popup hosts transport the two independent lights from GlassPopup.
    // args[6] is the moving glow, args[7] the press point, power and spill.
    bool popup = mode == 6 || mode == 8;
    // Most pixels of a page-size capture are beyond both card shadow
    // tails. Keep the original surface there and skip the bevel, neck
    // and shadow distance fields. At 160 pt the largest tail is < 1/255.
    if (popup && any(abs(position - bodyCenter) > bodyHalf + 160.0) &&
        (mode != 6 || any(abs(position - aux1.xy) > aux1.zw + 160.0))) return baseSample;
    float2 rawLightDir = popup ? float2(0) : u.args[7].xy;
    float shadowScale = popup ? 1.0 : max(u.args[7].z, 0.0);
    float mirrorStrength = clamp(u.args[7].w, 0.0, 2.0);

    float3 surface = lg_surface_color(isDark);
    // The badge's entire backing canvas is input to the lens. Its unbent
    // marquee and tint must never show through outside the antialiased rim.
    if (mode == 5) baseSample = half4(0.0);
    if (mode == 9) {
        float opacity = saturate(refractScale);
        float2 local = position - bodyCenter;
        float dist = lg_round_rect(local, bodyHalf, radius);
        float caster = lg_round_rect(local - float2(0.0, 28.0), bodyHalf, radius);
        float shade = caster > 264.0 ? 0.0 : 0.08 * (1.0 - tanh(caster / 44.0));
        // Combine the pane's CSS shadow with the closer shadow from the
        // glass itself. The latter is strongest under the bottom lip.
        float nearCaster = lg_round_rect(local - float2(0.0, 14.0), bodyHalf, radius);
        float vertical = smoothstep(-0.9, 0.9, local.y / max(bodyHalf.y, 1.0));
        float contact = 0.071 * (1.0 - tanh(nearCaster / 25.0)) * mix(0.18, 1.0, vertical);
        shade += contact * (1.0 - shade);
        float3 page = float3(baseSample.rgb);
        float3 scrim = page * (1.0 - 0.30 * saturate(aux1.x)) * (1.0 - shade * opacity);
        float aa = max(0.6 / max(u.scale, 1.0), 0.35);
        if (dist >= aa) return half4(half3(scrim), baseSample.a);
        // GlassDialog shares Card's radial edge optics. Sample the undimmed
        // scene so an inline panel still picks up the album colours.
        float3 frost = lg_radial_frost(layer, position, bodyCenter, bodyHalf, float4(radius),
                                     dist, blurSigma, float2(0.0), u.size, u.size, surface,
                                     1.15, 0.89, 96);
        float luma = dot(frost, float3(0.2126, 0.7152, 0.0722));
        frost = saturate(mix(float3(luma), frost, 1.5));
        float3 pane = mix(frost, tintRgba.rgb, tintCover);
        // A dialog choice lights the pane behind the buttons. Preserve the
        // backdrop hue by raising its luminance, as in the other glass hosts.
        if (aux2.w > 0.001) {
            float2 d = (local - aux2.xy) / max(aux2.z, 1.0);
            float light = aux2.w * exp(-dot(d, d));
            float intensity = max(dot(pane, float3(0.2126, 0.7152, 0.0722)), 1e-4);
            pane = saturate(pane * (pow(intensity, 1.0 / (1.0 + light)) / intensity));
        }
        if (aux1.y > 0.001) {
            float span = clamp(1.8 * max(bodyHalf.x, bodyHalf.y), 36.0, 180.0);
            pane = lg_press_light(pane, local - aux2.xy, span, aux1.y, isDark);
        }
        float border = smoothstep(-0.3 - aa, -0.3 + aa, dist);
        pane = mix(pane, float3(isDark > 0.5 ? 1.0 : 0.0), borderAlpha * border);
        return half4(half3(mix(scrim, pane, opacity * (1.0 - smoothstep(-aa, aa, dist)))), baseSample.a);
    }
    float designUnit = (mode == 4 || mode == 7 || popup) ? 48.0 / 120.0 : max(min(bodyHalf.y * 2.0, 64.0) / 120.0, 0.18);
    if (mode == 5) designUnit = bodyHalf.y * 2.0 / 80.0;
    // A standalone button without a droplet uses a negative droplet radius
    // to pass its rest height, pressure and independent pointer light.
    bool button = (mode == 0 || mode == 4) && aux1.z < 0.0;
    if (button) designUnit = aux1.x / 120.0;
    float bevelPts = (mode == 2) ? min(min(bodyHalf.x, bodyHalf.y) * 0.42, 28.0) : ((mode == 5 ? 33.6 : 50.0) * designUnit);

    LGSurfaceEval sdf = lg_eval_surface_sdf(position, bodyCenter, bodyHalf, radius, mode, aux1, aux2, budProgress);
    float dist = sdf.totalDist;
    float2 local = position - bodyCenter;

    // Two-band drop shadow (near + far) matching engine.ts
    float ny = clamp(local.y / max(bodyHalf.y, 1.0), -1.5, 1.5);
    float nx = clamp(local.x / max(bodyHalf.x, 1.0), -1.5, 1.5);
    float vFade = smoothstep(-0.1, 0.9, ny) * 0.92 + 0.08;
    float shadowOff = (mode == 2) ? 14.0 : (14.0 * designUnit);
    float shadowSoft = (mode == 2) ? 28.0 : (28.0 * designUnit);
    float baseShadowAmt = (mode == 2) ? (isDark > 0.5 ? 0.22 : 0.10) : (isDark > 0.5 ? 0.24 : 0.115);
    float shadowAmt = baseShadowAmt * shadowScale;
    if (mode == 4 || button) {
        // GlassLayer computes these in design units using the resting button height.
        float press = saturate(button ? aux1.y : u.args[7].w);
        LGButtonShadow shadow = lg_button_shadow(press,designUnit);
        shadowOff = shadow.offset;
        shadowSoft = shadow.softness;
        shadowAmt = shadow.amount * shadowScale;
        bevelPts = mix(50.4, 62.0, press) * designUnit;
        if (button) bevelPts = min(bevelPts, 1.2 * radius);
    }
    if (mode == 5) {
        shadowOff = 10.8 * designUnit;
        shadowSoft = 27.0 * designUnit;
        shadowAmt = 0.1;
    }
    if (mode == 8) {
        float opened = saturate(aux2.w);
        shadowOff = 22.0 * mix(0.5, 1.0, opened) * designUnit;
        shadowSoft = 34.0 * mix(0.6, 1.0, opened) * designUnit;
        shadowAmt = 0.12 * mix(0.55, 1.0, opened) * (1.0 - opened);
    }
    if (mode == 7) {
        // Search casts the button engine's resting, flush shadow at its fixed field height.
        shadowOff = 22.0 * 0.5 * 1.82 * designUnit;
        shadowSoft = 34.0 * 0.6 * 4.17 * designUnit;
        shadowAmt = 0.12 * 0.55 * 1.74;
    }

    float dNear = lg_eval_surface_sdf(position - float2(0.0, shadowOff), bodyCenter, bodyHalf, radius, mode, aux1, aux2, budProgress).casterDist;
    float dFar = lg_eval_surface_sdf(position - float2(0.0, shadowOff * 1.6), bodyCenter, bodyHalf, radius, mode, aux1, aux2, budProgress).casterDist;
    if (mode == 6) {
        // The stretched list casts its own card shadow below. The two
        // short bevel shadows belong to the pill alone.
        dNear = lg_round_rect(local - float2(0.0, shadowOff), bodyHalf, radius);
        dFar = lg_round_rect(local - float2(0.0, shadowOff * 1.6), bodyHalf, radius);
        shadowAmt = 0.12 * 0.55;
    }
    float bands = lg_shadow_bands(dNear,dFar,shadowSoft,designUnit);
    float outsideBand = (mode == 2 || mode == 7) ? 1.0 : smoothstep(-4.0 * designUnit, 14.0 * designUnit, dist);
    float canvasBorder = min(min(position.x, position.y), min(u.size.x - position.x, u.size.y - position.y));
    float sh = clamp(bands * shadowAmt * vFade * outsideBand, 0.0, 0.85) * smoothstep(0.0, mode == 5 ? 14.0 * designUnit : 14.0, canvasBorder);
    float shadowAlpha = 1.0 - lg_dim(1.0 - sh);

    // Popup cards cast their shadow outside the material, independently of its bevel.
    bool stretched = mode == 6 && aux1.z > 1.0 && aux1.w > 1.0;
    float popupFrost = mode == 8 || stretched ? clamp(aux2.w, 0.0, 1.0) : 0.0;
    if (popupFrost > 0.0) {
        float2 panelLocal = stretched ? position - aux1.xy : local;
        float2 panelHalf = stretched ? aux1.zw : bodyHalf;
        float panelRadius = stretched ? aux2.x : radius;
        float2 farOffset = float2(0.0, isDark > 0.5 ? 22.0 : 20.0);
        float farDistance = lg_round_rect(panelLocal - farOffset, panelHalf, panelRadius);
        float nearDistance = lg_round_rect(panelLocal - float2(0.0, 3.0), panelHalf, panelRadius);
        // Bound the tails before evaluating Metal's fast tanh on a full-window layer.
        float farZ = farDistance / (isDark > 0.5 ? 34.4 : 30.0);
        float farAlpha = farZ > 6.0 ? 0.0 : (isDark > 0.5 ? 0.34 : 0.105) * 0.5 * (1.0 - tanh(farZ));
        float nearAlpha = isDark > 0.5 || nearDistance > 37.5 ? 0.0 : 0.045 * 0.5 * (1.0 - tanh(nearDistance / 6.25));
        float panelShadow = farAlpha + nearAlpha * (1.0 - farAlpha);
        shadowAlpha = mix(shadowAlpha, stretched ? max(shadowAlpha, panelShadow) : panelShadow, popupFrost);
    }

    // Press GLOW & optional page halo
    float glowAt = 0.0;
    float haloAlpha = 0.0;
    float3 haloRgb = surface;
    if (glowArg.w > 0.001) {
        float gR = max(abs(glowArg.z), 8.0);
        float2 gd = (local - glowArg.xy) / gR;
        glowAt = glowArg.w * exp(-dot(gd, gd));
        if (glowArg.z < 0.0 && dist > 0.0) {
            float rimDist = stretched ? sdf.blobDist : dist;
            float spill = popup ? saturate(u.args[7].w) : 1.0;
            float halo = glowAt * 0.35 * spill * exp(-max(rimDist, 0.0) / (popup ? 28.0 * designUnit : 26.0)) * smoothstep(0.0, 14.0, canvasBorder);
            float pageL = max(dot(surface, float3(0.2126, 0.7152, 0.0722)), 1e-4);
            float pageMax = max(max(surface.r, surface.g), max(surface.b, 1e-3));
            haloAlpha = clamp((pow(pageL, 1.0 / (1.0 + halo)) / pageL - 1.0) * pageMax / max(1.0 - pageMax, 1e-3), 0.0, 0.65);
            haloRgb = surface / pageMax;
        }
    }

    // The reference uses the screen-space derivative of the signed
    // distance. The footprint widens on diagonal parts of a curved rim.
    float aa = max(fwidth(dist), 1e-4);
    float mask = 1.0 - smoothstep(-aa, aa, dist);
    if (mask <= 0.0005) {
        return lg_composite_over_stage(baseSample, surface, 0.0, shadowAlpha, haloRgb, haloAlpha);
    }

    // Surface normal from bevel height field
    float eps = (button || mode == 5) ? 1.25 * designUnit : max(1.0 * designUnit, 0.6);
    float h = lg_surface_height(position, bevelPts, bodyCenter, bodyHalf, radius, mode, aux1, aux2, budProgress);
    float hx = lg_surface_height(position + float2(eps, 0.0), bevelPts, bodyCenter, bodyHalf, radius, mode, aux1, aux2, budProgress);
    float hy = lg_surface_height(position + float2(0.0, eps), bevelPts, bodyCenter, bodyHalf, radius, mode, aux1, aux2, budProgress);
    float2 grad = float2(hx - h, hy - h) / eps;
    float3 normal = normalize(float3(-grad * (42.0 * designUnit), 1.0));
    float depth = clamp(1.0 - h, 0.0, 1.0);

    float dxSdf = lg_eval_surface_sdf(position + float2(eps, 0.0), bodyCenter, bodyHalf, radius, mode, aux1, aux2, budProgress).totalDist - dist;
    float dySdf = lg_eval_surface_sdf(position + float2(0.0, eps), bodyCenter, bodyHalf, radius, mode, aux1, aux2, budProgress).totalDist - dist;
    float2 dir = normalize(float2(dxSdf, dySdf) + float2(1e-6));

    float own = sdf.blobOwn;
    float lit = mode == 7 ? 0.25 : mode == 8 ? (1.0 - popupFrost) : (mode == 6) ? (1.0 - own) : (mode == 2 ? 0.0 : 1.0);
    float edgeBand = (mode == 2) ? 0.7 : 0.35;
    float band = button ? mix(50.4, 62.0, saturate(aux1.y)) * designUnit * edgeBand : bevelPts * edgeBand;
    float edge = 1.0 - smoothstep(0.0, max(band, 1.5), -dist);

    float3 tintColor = tintRgba.w > 0.001 ? tintRgba.rgb : (isDark > 0.5 ? float3(0.157, 0.157, 0.165) : float3(1.0));
    float3 glass = surface;

    if (mode == 4) {
        // Tinted solid liquid glass: rich body color thinning slightly at rim
        float edgeClear = 0.18;
        glass = mix(surface, tintColor, 1.0 - edge * edgeClear);
    } else if (mode == 2) {
        // Radial bend + 32-tap frosted blur (GlassCard CARD_OPTICS)
        float minHalf = min(bodyHalf.x, bodyHalf.y);
        float radialRatio = clamp(1.0 - abs(dist) / max(minHalf * 0.7, 1.0), 0.0, 1.0);
        float k = pow(radialRatio, 12.0);
        float2 cVec = local / max(length(local), 1e-4);
        float2 rBend = -cVec * k * (min(u.size.x, u.size.y) * 0.065 * max(refractScale, 0.5));
        float3 refracted = blurSigma > 0.1
            ? lg_frosted(layer, position + rBend, blurSigma, u.size, surface)
            : lg_sample_rgb(layer, position + rBend, u.size, surface);
        // 1.5x vibrancy boost matching CARD_OPTICS.saturation = 1.5
        float luma = dot(refracted, float3(0.2126, 0.7152, 0.0722));
        refracted = clamp(mix(float3(luma), refracted, 1.5), float3(0.0), float3(1.0));
        float cardCover = tintCover > 0.001 ? tintCover : (isDark > 0.5 ? 0.62 : 0.85);
        float3 cardTint = tintRgba.w > 0.001 ? tintRgba.rgb : (isDark > 0.5 ? float3(0.1569, 0.1569, 0.1569) : float3(1.0));
        glass = mix(refracted, cardTint, cardCover);
    } else if (mode == 3) {
        // Glisse Bezel Optics: rounded bezel pull + 7-tap RGB dispersion
        float bezelDepth = max(min(bodyHalf.x, bodyHalf.y) * 0.55, 6.0);
        float x = clamp(-dist / bezelDepth, 0.0, 1.0);
        float pull = (bezelDepth * max(refractScale, 0.8)) * (1.0 - sqrt(max(0.0, (2.0 - x) * x)));
        float zoom = (aux2.y > 0.1) ? aux2.y : 1.04;
        float2 basePt = bodyCenter + local / zoom - dir * pull;
        float2 spread = dir * pull * max(dispersion, 0.22);
        if (blurSigma > 0.15) {
            glass = lg_frosted(layer, basePt, blurSigma, u.size, surface);
        } else if (dot(spread, spread) > 0.08) {
            float3 a = lg_sample_rgb(layer, basePt + spread, u.size, surface);
            float3 b = lg_sample_rgb(layer, basePt + spread * 0.6667, u.size, surface);
            float3 c = lg_sample_rgb(layer, basePt + spread * 0.3333, u.size, surface);
            float3 d = lg_sample_rgb(layer, basePt, u.size, surface);
            float3 f = lg_sample_rgb(layer, basePt - spread * 0.3333, u.size, surface);
            float3 g = lg_sample_rgb(layer, basePt - spread * 0.6667, u.size, surface);
            float3 k = lg_sample_rgb(layer, basePt - spread, u.size, surface);
            glass = float3(
                (a.r + b.r * 0.6667 + c.r * 0.3333) * 0.5,
                (b.g * 0.3333 + c.g * 0.6667 + d.g + f.g * 0.6667 + g.g * 0.3333) / 3.0,
                (f.b * 0.3333 + g.b * 0.6667 + k.b) * 0.5
            );
        } else {
            glass = lg_sample_rgb(layer, basePt, u.size, surface);
        }
        glass = mix(glass, tintColor, tintCover);
    } else {
        // Default Edge Refraction (modes 0, 1, 5, 6, 7):
        // Magnifies center, bends inward along bevel normal, optional 32-tap frost
        float mag = (button || popup) ? 0.0 : (mode == 5) ? 0.1 : ((mode != 6 && mode != 7 && aux2.y > 0.001) ? aux2.y : 0.03);
        float pullPts = (mode == 5)
            ? 19.8 * designUnit
            : (((popup ? 44.0 : 26.0) * designUnit) * max(refractScale, 0.15) * mix(1.0, 0.55, own));
        if (button) pullPts = mix(44.0, 37.0, saturate(aux1.y)) * designUnit;
        float2 centerRef = (mode == 6 && own > 0.5) ? aux1.xy : bodyCenter;
        float2 rel = position - centerRef;
        float2 magnified = centerRef + rel / (mag * h + 1.0);
        float2 bend = -dir * pullPts * pow(edge, popup ? mix(1.6, 12.0, stretched ? own : popupFrost) : 1.6);
        float effBlur = mix(blurSigma, 10.25, own);
        if (effBlur > 0.15) {
            glass = lg_frosted(layer, magnified + bend, effBlur, u.size, surface);
            if (popup) {
                float frost = saturate(0.89 * mix(1.0, 1.15, edge));
                glass = mix(lg_sample_rgb(layer, magnified + bend, u.size, surface), glass, frost);
            }
        } else {
            float split = dispersion * 0.35 * (1.0 - own);
            float lod = (mode == 5 || button)
                ? max(0.0, mix(button ? 0.35 : 0.0, 2.2, pow(edge, 1.3)) + log2(designUnit * u.scale / 2.27))
                : 0.0;
            glass = lg_bent(layer, magnified, bend, split, surface, lod);
        }
        float luma = dot(glass, float3(0.2126, 0.7152, 0.0722));
        glass = clamp(mix(float3(luma), glass, (mode == 8 ? mix(1.0, 1.5, popupFrost) : mix((button || mode == 5) ? 1.0 : 1.08, 1.5, own))), float3(0.0), float3(1.0));
        float3 popupTint = isDark > 0.5 ? float3(0.0) : float3(1.0);
        float popupCover = 0.6;
        float effCover = mix(tintCover, popupCover, own);
        float3 effTint = mix(tintColor, popupTint, own);
        if (!button && mode != 7 && mode != 8 && mode != 6) glass = mix(glass, effTint, effCover);
    }

    // Top reflection dimming
    if (lit > 0.001) {
        float top = ((1.0 - smoothstep(-0.05, 0.75, ny)) * (1.0 - nx * 0.12) * 0.30 * 0.6 + 0.02) * lit;
        glass *= lg_dim3(1.0 - float3(1.0, 1.0, 0.72) * top);
    }

    if ((button && mode == 0) || mode == 7 || mode == 8) glass = mix(glass, tintColor, tintCover);
    if (mode == 6) {
        // The control retains its clear-glass tint while the list separates.
        float3 panelTint = isDark > 0.5 ? float3(0.0) : float3(1.0);
        glass = mix(glass, mix(tintColor, panelTint, own), mix(tintCover, 0.6, own));
    }

    // Three-band inner bevel shading (engine.ts lines 1481-1493)
    float up = clamp(-dir.y, 0.0, 1.0);
    float right = clamp(dir.x, 0.0, 1.0);
    float left = clamp(-dir.x, 0.0, 1.0);
    float down = clamp(dir.y, 0.0, 1.0);
    if (lit > 0.001) {
        float inner = (button ? 0.1 : mode == 4 ? 0.085 : (mode == 5 || mode == 7 || mode == 8 ? 0.1 : 0.095)) * lit;
        float innerBand = smoothstep(bevelPts * -0.19, bevelPts * -0.024, dist);
        glass *= lg_dim(1.0 - innerBand * (up + left * 0.6 + right * 0.3 + down * 0.15) * inner * 2.2);
        float deepBand = smoothstep(bevelPts * -0.73, bevelPts * -0.13, dist);
        glass *= lg_dim(1.0 - deepBand * left * inner * 2.0);
        float hxRing = (dist + bevelPts * 0.45) / max(bevelPts * 0.26, 0.5);
        float ring = exp(-hxRing * hxRing);
        glass *= lg_dim(1.0 - ring * (right * 0.9 + up * 0.5 + left * 0.4 + down * 0.3) * inner * 1.5);
    }

    // Studio + Cursor-Aimed Specular Rim Light + Fresnel + Real Surroundings Mirror
    float fresnel = pow(clamp(1.0 - normal.z, 0.0, 1.0), 6.0);
    float rimW = max(1.1 / max(u.scale, 1.0), button || mode == 5 || mode == 7 || mode == 8 ? designUnit : 0.75);
    float rimLine = 1.0 - smoothstep(0.0, rimW * 1.6, abs(dist + rimW * (button || mode == 5 || mode == 7 || mode == 8 ? 1.8 : 1.5)));
    float fall = exp(-pow(local.y / max(30.0 * designUnit, 8.0), 2.0));
    float studio = right * right * fall * 0.9 + down * down * 0.2 + left * left * 0.55;

    float2 aimAt = cursor.xy - bodyCenter;
    float aimMix = cursor.z;
    if (mode == 5 && cursor.w == 0.0) {
        aimAt = rawLightDir;
        aimMix = u.args[7].z;
    } else if (!button && !popup && mode != 4 && mode != 5 && mode != 7) {
        aimAt = rawLightDir;
        aimMix = saturate(length(rawLightDir));
    }
    if (mode == 8 && popupFrost >= 0.5) aimMix = 0.0;
    float3 aimed = lg_aimed_rim(dir, studio, aimAt, aimMix);
    float rimDir = aimed.x, front = aimed.y, back = aimed.z;

    bool trigger = mode == 8 && popupFrost == 0.0 && aux1.z > 1.0 && aux1.w > 1.0;
    float clearMirror = mode == 5 ? mirrorStrength :
        (button && mode == 0 || trigger) ? (trigger ? 1.0 : mirrorStrength) * saturate((1.0 - tintCover) / 0.4) : 0.0;
    LGMirror reflection = {surface, surface, 1.0};
    float inside = min(bodyHalf.x, bodyHalf.y);
    if (clearMirror > 0.001 && -dist < inside * 0.58) {
        float rest = mode == 5 ? bodyHalf.y * 2.0 : trigger ? 48.0 : aux1.x;
        float reach = clamp(rest * 0.55, 24.0, 96.0);
        float2 origin = mode == 5 ? float2(-reach) : trigger ? aux1.xy - reach : lg_button_origin(u.args[0], rest, reach);
        reflection = lg_reflected_page(around, origin, position, dir, dist, reach, inside);
    }
    if (lit > 0.001) {
        float3 rimCol = lg_rim_color(reflection.seen, down, back, clearMirror);
        float rimStrength = button || mode == 5 || mode == 7 || mode == 8 ? 0.55 : (mode == 4 ? 0.48 : 0.62);
        float rimLight = mode == 7 ? (isDark > 0.5 ? 0.09 : 0.75) : lit;
        glass += rimCol * (rimLine * rimDir * rimStrength + fresnel * front * (button || mode == 5 ? 0.02 : 0.04)) * rimLight;
        if (reflection.into < 1.0) {
            glass = lg_mirror_light(glass, reflection.seen, reflection.under, surface, reflection.into,
                                    dist, rimW, rimLine, clearMirror, lit);
        }
    }

    // Press GLOW (luminance-preserving lift) + LIGHT (white radial press light)
    if (glowAt > 0.001 || (button && aux1.w > 0.001) || (popup && u.args[7].z > 0.001)) {
        float glassL = max(dot(glass, float3(0.2126, 0.7152, 0.0722)), 1e-4);
        glass *= pow(glassL, 1.0 / (1.0 + glowAt)) / glassL;
        float whiteR = max(bodyHalf.x, bodyHalf.y) * 1.8;
        if (button || popup) whiteR = clamp(whiteR, 36.0, 180.0);
        float power = popup ? u.args[7].z : button ? aux1.w : (mode == 4 ? aux2.w : glowArg.w / 3.55);
        glass = lg_press_light(glass, local - (popup ? u.args[7].xy : glowArg.xy), whiteR, power, isDark);
    }

    // Warm bottom caustic
    if (lit > 0.001) {
        glass += float3(1.0, 0.92, 0.86) * smoothstep(0.72, 0.98, depth) * down * (button || mode == 5 ? 0.08 : 0.085) * lit;
    }

    // Bezel rim shine (iOS 1.22pt upper-left & lower-right directional shine)
    float bezelShine = (mode == 3) ? 0.75 : ((mode != 6 && mode != 7) ? clamp(aux2.z, 0.0, 1.0) : 0.0);
    if (bezelShine > 0.001) {
        float toLight = abs(dir.x + dir.y);
        float along = max(-dist, 0.0) / (1.22 * sqrt(max(1.0, toLight)));
        if (along < 1.0) {
            glass = mix(glass, float3(1.0), bezelShine * pow(min(1.0, toLight), 1.5) * (1.0 - pow(along, 1.5)));
        }
    }

    // Crisp rim border line (dark cards, frosted popups, dialogs, clear glass rim)
    float effBorderA = borderAlpha;
    if (mode == 2 && isDark > 0.5 && effBorderA < 0.01) effBorderA = 0.45;
    if (effBorderA > 0.001) {
        float3 bCol = isDark > 0.5 ? float3(1.0) : (mode == 6 || mode == 1 ? float3(1.0) : float3(0.0));
        float bw = 0.95;
        if (mode == 6) {
            // uBlobLine is independent of the control, which has no border.
            bw = 0.3;
            effBorderA *= own;
            bCol = float3(isDark > 0.5 ? 1.0 : 0.0);
        }
        if (mode == 7) { bw = 0.85; bCol = float3(0.0); }
        if (mode == 8) { effBorderA *= popupFrost; bw = 0.3; bCol = isDark > 0.5 ? float3(1.0) : float3(0.0); }
        float bMask = smoothstep(-bw - aa, -bw + aa, dist);
        glass = mix(glass, bCol, bMask * effBorderA);
    }

    half4 resolved = lg_composite_over_stage(baseSample, glass, mask, shadowAlpha, haloRgb, haloAlpha);
    // The submenu uses a zero-radius fade. A real press light can be above the moving glass.
    bool fading = mode == 1 ? glowArg.y < 0.0 : mode == 8 && glowArg.y == -1.0 && glowArg.z == 0.0;
    return fading ? mix(baseSample, resolved, half(clamp(glowArg.x, 0.0, 1.0))) : resolved;
}

// ============================================================================
// 2. lg_control_lens — Exact Metal port of controls/glass/runtime.ts FRAGMENT
// Used by RangeSlider, Switch, Checkbox, and GlassSlideToConfirm!
// args[0]: (centerX, centerY, halfW, halfH) in points
// args[1]: (radius, bevel, refract, frost) — from pressedLens()
// args[2]: (stretchX, stretchY, shiftX, dispersion)
// args[3]: (isDark, rimIntensity, shadowOpacity, causticStrength)
// args[4]: (lightDirX, lightDirY, lightMix, pointerLightW)
// args[5]: (pointerLightX, pointerLightY, pointerLightR, mirrorStrength)
// ============================================================================

// Canvas2D draws the accent and the dashed, round-ended mark underneath the lens.
static inline float lg_check_segment(float2 point, float2 start, float2 end) {
    float2 span = end - start;
    float t = saturate(dot(point - start, span) / max(dot(span, span), 1e-6));
    return length(point - (start + t * span));
}

static inline float3 lg_check_backdrop(float2 point, float radius, float progress,
                                       float3 accent, float3 surface, float dark, float aa) {
    float well = 1.0 - smoothstep(-aa, aa, lg_round_rect(point, float2(11.0), radius));
    float3 recessed = mix(surface, float3(dark), well * (dark > 0.5 ? 0.06 : 0.055));
    float3 base = mix(recessed, accent, well * progress);
    if (progress <= 0.02) return base;
    float2 a = float2(-0.27, 0.02) * 22.0, b = float2(-0.08, 0.2) * 22.0, c = float2(0.29, -0.2) * 22.0;
    float first = distance(a, b), second = distance(b, c), drawn = (first + second) * progress;
    float stroke = lg_check_segment(point, a, mix(a, b, saturate(drawn / first)));
    if (drawn > first) stroke = min(stroke, lg_check_segment(point, b, mix(b, c, saturate((drawn - first) / second))));
    return mix(base, float3(1.0), progress * (1.0 - smoothstep(1.43 - aa, 1.43 + aa, stroke)));
}

// Switch.tsx uses a 137 × 60 track behind the lens. The source layer carries
// its accent, so the glass and the unwarped track share the same fill value.
static inline float4 lg_switch_track(float2 p, float3 accent, float fill, float dark, float aa) {
    float2 local = p - float2(60.0, 80.0 * 28.0 / 60.0);
    float dist = lg_round_rect(local, float2(137.0 * 14.0 / 60.0, 14.0), 14.0);
    float coverage = 1.0 - smoothstep(-aa, aa, dist);
    float3 track = (dark > 0.5 ? float3(52,53,59) : float3(198,197,201)) / 255.0;
    return float4(mix(track, accent, fill) * coverage, coverage);
}

kernel void lg_control_page(texture2d<half> colors [[texture(0)]],
                            texture2d<half,access::write> page [[texture(1)]],
                            constant LoomUniforms &u [[buffer(0)]], uint2 pixel [[thread_position_in_grid]]) {
    if (pixel.x >= page.get_width() || pixel.y >= page.get_height()) return;
    float2 p = (float2(pixel) + 0.5) / u.scale;
    float3 accent = float3(colors.read(uint2(colors.get_width(), colors.get_height()) / 2).rgb);
    float dark = u.args[3].x;
    float aa = 0.65 / u.scale;
    float fill = u.args[7].w;
    if (u.args[6].y == -3.0) {
        page.write(half4(lg_switch_track(p, accent, fill, dark, aa)), pixel);
    } else {
        float radius = u.args[1].x * 11.0 / max(u.args[0].w, 1.0);
        float3 bg = lg_check_backdrop(p - u.args[0].xy, radius, fill, accent, lg_surface_color(dark), dark, aa);
        page.write(half4(half3(bg), 1.0h), pixel);
    }
}

// Both XL marks are foregrounds, in CSS points. Keeping them in this pass
// ties their pose to the exact drawable being presented, even if a new
// backdrop capture had to wait for a drawable. The lens never samples them.
static inline float lg_mark_coverage(float d, float aa, float blur) {
    float width = sqrt(aa*aa + 4.0*blur*blur);
    return 1.0 - smoothstep(-width, width, d);
}

static inline float lg_confirmation_stroke(float2 p, float t) {
    // glass-slide-to-confirm.tsx interpolates the SVG vertices, not the image.
    float2 a = mix(float2(-2.5,-6.5),float2(-7.5,0.75),t) * (32.0/24.0);
    float2 b = mix(float2(4.0,0.0),float2(-1.5,6.75),t) * (32.0/24.0);
    float2 c = mix(float2(-2.5,6.5),float2(7.5,-6.75),t) * (32.0/24.0);
    return min(lg_check_segment(p,a,b),lg_check_segment(p,b,c));
}

static inline float3 lg_confirmation_mark(float3 glass, float2 p, float4 mark,
                                         float done, bool send, bool dark, float scale) {
    if (max(abs(p.x), abs(p.y)) > 26.0) return glass;
    float aa = 0.65 / max(scale,1.0);
    float ink = mix(23.0/255.0,1.0,saturate(mark.x));
    float morph = saturate(mark.y);
    float light = saturate(mark.z);
    glass = saturate(glass);
    if (send) {
        float width = 1.5; // round 2.25 px stroke in a 24 unit viewBox
        float path = lg_confirmation_stroke(p,morph);
        float coverage = lg_mark_coverage(path-width,aa,0.0);
        glass = mix(glass,float3(ink),coverage * (1.0-light) * (1.0-done));
        glass = mix(glass,float3(1.0),coverage * (1.0-light) * done);
        if (light > 0.0) {
            // Circle with a 72 degree opening, including rounded ends.
            float theta = mark.w * 0.01745329252;
            float2 axis = float2(cos(theta),sin(theta));
            float2 q = float2(dot(p,axis),dot(p,float2(-axis.y,axis.x)));
            float2 end = 12.0*float2(0.309017,-0.951057);
            float d = (q.y < 0.0 && q.x*end.y < q.y*end.x)
                ? min(distance(q,float2(12.0,0.0)),distance(q,end)) : abs(length(q)-12.0);
            glass = mix(glass,float3(ink),light*lg_mark_coverage(d-5.0/3.0,aa,0.0));
        }
        return glass;
    }
    float outScale = 1.0 - 0.75*morph;
    float square = lg_round_rect(p,float2(14.0*outScale),6.0*outScale);
    float glow = 0.35 * light * lg_mark_coverage(square,aa,5.0);
    glass = mix(glass,float3(1.0),glow*(1.0-morph));
    glass = mix(glass,float3(ink),(1.0-morph)*lg_mark_coverage(square,aa,4.0*morph*outScale));
    if (morph > 0.0) {
        float inScale = 0.25 + 0.75*morph;
        float d = lg_confirmation_stroke(p/inScale,1.0)*inScale;
        float radius = (5.0/3.0)*inScale;
        float blur = 4.0*(1.0-morph)*inScale;
        float coverage = lg_mark_coverage(d-radius,aa,blur)-lg_mark_coverage(d+radius,aa,blur);
        glass = mix(glass,float3(dark ? 23.0/255.0 : 1.0),morph*coverage);
    }
    return glass;
}

fragment half4 lg_control_lens(float4 pixel [[position]], constant LoomUniforms &u [[buffer(0)]],
                             texture2d<half> current [[texture(0)]],
                             texture2d<half> around [[texture(1)]]) {
    float2 position = pixel.xy / u.scale;
    LoomContent layer = { current, u.scale };
    half4 baseSample = layer.sample(position);
    float2 uCenter = u.args[0].xy;
    float2 uHalf = u.args[0].zw;
    // The confirmation label has a moving triangular highlight over dim ink.
    // Sample this plane through the thumb, so the lit letters refract too.
    if (u.args[6].y == 3.0) {
        // The band travels 150% of the shaped line, excluding side padding.
        float d = abs(position.x - u.size.x * 0.5 - u.args[0].w * (1.5 * u.args[0].x - 0.75));
        float band = saturate(1.0 - d / max(u.args[0].y, 1.0));
        float ink = u.args[0].z > 0.5 ? mix(115.0/255.0, 1.0, band) : mix(163.0/255.0, 0.0, band);
        return half4(half3(half(ink)*baseSample.a),baseSample.a);
    }
    // A separate label layer gives the moving frosted pill its original, crisp foreground.
    if (u.args[6].y > 1.5) {
        float r = min(u.args[1].x, min(uHalf.x, uHalf.y));
        float2 d = abs(position - uCenter) - uHalf + r;
        float distance = length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - r;
        float aa = max(fwidth(distance), 0.001);
        return baseSample * half((1.0 - smoothstep(-aa, aa, distance)) * saturate(u.args[1].w));
    }
    if (uHalf.x <= 0.5 || uHalf.y <= 0.5) return baseSample;

    // The slide rail rises around the moving lens. Warp only the rail's own
    // sample, leaving the neighbouring alarm control available to the mirror.
    float4 rail = u.args[7];
    if (rail.w > 0.01 && u.args[6].y == 0.0) {
        float radius = rail.y;
        float endX = max(abs(position.x - rail.x) - (rail.z - radius), 0.0);
        float edge = sqrt(max(radius * radius - endX * endX, 0.0));
        float dx = (clamp(position.x, rail.x - rail.z + radius, rail.x + rail.z - radius) - uCenter.x) / (radius * 1.2375);
        float rise = rail.w * exp(-dx * dx) * (edge / radius);
        float dy = position.y - uCenter.y;
        // Fade the displacement continuously on both sides of the swollen
        // edge. A hard sample switch splits the coloured fill into two bands.
        float outside = abs(dy) - (edge + rise);
        if (edge > 0.0 && outside < 10.0) {
            // The fill sits 4pt inside the 48pt rail and rises about 80% as far.
            float t = saturate(abs(dy) / (edge + rise));
            float weight = t * t * (1.0 - smoothstep(0.0, 10.0, outside));
            baseSample = layer.sample(position - float2(0.0, sign(dy) * rise * weight));
        }
    }

    float uRadius = u.args[1].x;
    float uBevel = max(u.args[1].y, 1.5);
    float uRefract = u.args[1].z;
    float uFrost = clamp(u.args[1].w, 0.0, 1.0);

    bool confirmation = u.args[6].z > 1.5 && u.args[6].y == 0.0;
    float2 uStretch = confirmation ? float2(1.0) : max(u.args[2].xy, float2(0.4));
    float2 uShift = float2(confirmation ? 0.0 : u.args[2].z, 0.0);
    float uDisp = u.args[2].w;

    float isDark = u.args[3].x;
    float uRim = u.args[3].y;
    float uShOp = u.args[3].z;
    float uCaustic = u.args[3].w;

    float2 uLightDir = length(u.args[4].xy) > 0.01 ? normalize(u.args[4].xy) : float2(0.0, -1.0);
    float uLightMix = clamp(u.args[4].z, 0.0, 1.0);
    float beamRadius = confirmation ? 1.8 * max(uHalf.x,uHalf.y) : u.args[5].z;
    float4 uLight = float4(u.args[5].xy, beamRadius, u.args[4].w);
    float mirrorStrength = confirmation && u.args[6].z > 2.5 ? 1.0 : 0.0;

    float3 uSurface = isDark > 0.5 ? float3(0.0902, 0.0941, 0.1098) : float3(0.9255, 0.9255, 0.9333);
    float3 uFrostCenter = isDark > 0.5 ? float3(0.94, 0.95, 0.97) : float3(0.985, 0.988, 0.996);
    float3 uFrostEdge = isDark > 0.5 ? float3(0.82, 0.84, 0.88) : float3(0.895, 0.902, 0.922);
    if (u.args[6].z > 0.5) {
        uFrostCenter = float3(1.0);
        uFrostEdge = float3(233.0, 235.0, 239.0) / 255.0;
    }
    bool scaledControl = u.args[6].y < -0.5;
    bool switchKnob = u.args[6].y < -2.5;
    bool checkCap = scaledControl && u.args[6].y > -1.5;
    // Tab lenses grow from a point. Their optical unit scales with that growth.
    bool tabLens = u.args[6].y == 1.0;
    if (tabLens && rail.x < 0.02) return baseSample;
    bool usesUnits = scaledControl || tabLens || confirmation;
    float designUnit = confirmation ? 1.1 : tabLens ? 0.5 * rail.x : (scaledControl ? rail.x : 1.0);
    bool sendThumb = confirmation && u.args[6].z < 2.5;
    float clearAmt = 1.0 - uFrost;
    float uInner = 0.10 * (confirmation ? 1.0 : clearAmt);
    float uTopRefl = 0.30 * (confirmation ? 1.0 : clearAmt);

    float2 local = (position - uCenter) / uStretch;
    float rad = min(uRadius, min(uHalf.x, uHalf.y));
    float2 q = abs(local) - uHalf + float2(rad);
    float dist = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - rad;

    // Two-band shadow (controls/glass/runtime.ts lines 338-340)
    float shOff = confirmation ? 21.78 * mix(0.5, 1.0, clearAmt) : mix(4.0, 8.5, clearAmt);
    float shSoft = confirmation ? 33.66 * mix(0.6, 1.0, clearAmt) : mix(8.0, 14.0, clearAmt);
    if (scaledControl) { shOff = u.args[7].y; shSoft = u.args[7].z; }
    float2 qNear = abs(local - float2(0.0, shOff)) - uHalf + float2(rad);
    float2 qFar = abs(local - float2(0.0, shOff * 1.6)) - uHalf + float2(rad);
    float dNear = length(max(qNear, 0.0)) + min(max(qNear.x, qNear.y), 0.0) - rad;
    float dFar = length(max(qFar, 0.0)) + min(max(qFar.x, qFar.y), 0.0) - rad;
    if (tabLens) {
        shOff = 9.9 * rail.x * mix(0.5, 1.0, clearAmt);
        shSoft = 15.3 * rail.x * mix(0.6, 1.0, clearAmt);
    }
    float border = min(min(position.x, position.y), min(u.size.x - position.x, u.size.y - position.y));
    float rawSh = clamp(
        ((1.0 - smoothstep(usesUnits ? -6.0 * designUnit : -2.5, shSoft, dNear)) * uShOp + (1.0 - smoothstep(usesUnits ? -10.0 * designUnit : -4.0, shSoft * 1.5, dFar)) * uShOp)
        * (smoothstep(-0.1, 0.9, local.y / max(uHalf.y, 1.0)) * 0.92 + 0.08)
        * smoothstep(usesUnits ? -4.0 * designUnit : -1.5, usesUnits ? 14.0 * designUnit : 6.0, dist),
        0.0, 0.85
    ) * smoothstep(0.0, usesUnits ? 14.0 / max(u.scale, 1.0) : 12.0, border);
    float shadowAlpha = 1.0 - pow(clamp(1.0 - rawSh, 0.0, 1.0), 0.45454545);

    float flash = confirmation ? u.args[2].z * 3.55 : 0.0;
    float glow = flash * exp(-dot(local,local)/(145.2*145.2));
    float halo = 0.0;
    if (flash > 0.0) {
        float radiance = glow * 0.35 * exp(-max(dist,0.0)/30.8) * smoothstep(0.0,14.0,border);
        float lum = max(dot(uSurface,float3(0.2126,0.7152,0.0722)),0.0001);
        halo = saturate((pow(lum,1.0/(1.0+radiance))-lum)/max(0.001,1.0-lum));
    }
    if (usesUnits) uSurface = lg_surface_color(isDark);
    if (checkCap) baseSample = half4(0.0);
    if (switchKnob) {
        LoomContent track = { around, u.scale };
        baseSample = track.sample(position);
    }

    float aa = usesUnits ? max(fwidth(dist), 0.001) : max(0.6 / max(u.scale, 1.0), 0.35);
    float mask = smoothstep(aa, -aa, dist);
    if (mask <= 0.0005) {
        return lg_composite_over_stage(baseSample, uSurface, 0.0, shadowAlpha, float3(1.0), halo);
    }

    float stepE = usesUnits ? 1.25 * designUnit : 0.65;
    float h = sqrt(max(0.0, 1.0 - pow(1.0 - pow(clamp(-dist / uBevel, 0.0, 1.0), 0.7142857), 2.0)));
    float2 qHx = abs(local + float2(stepE, 0.0)) - uHalf + float2(rad);
    float2 qHy = abs(local + float2(0.0, stepE)) - uHalf + float2(rad);
    float dHx = length(max(qHx, 0.0)) + min(max(qHx.x, qHx.y), 0.0) - rad;
    float dHy = length(max(qHy, 0.0)) + min(max(qHy.x, qHy.y), 0.0) - rad;
    float hx = sqrt(max(0.0, 1.0 - pow(1.0 - pow(clamp(-dHx / uBevel, 0.0, 1.0), 0.7142857), 2.0)));
    float hy = sqrt(max(0.0, 1.0 - pow(1.0 - pow(clamp(-dHy / uBevel, 0.0, 1.0), 0.7142857), 2.0)));
    float3 normal = normalize(float3(-((float2(hx - h, hy - h) / stepE) * (usesUnits ? 42.0 * designUnit : 18.0)), 1.0));
    float depth = clamp(1.0 - h, 0.0, 1.0);
    float edge = smoothstep(uBevel * (usesUnits ? 0.35 : 0.38), 0.0, -dist);
    float2 slope = float2(dHx - dist, dHy - dist);
    float2 sdfDir = dot(slope, slope) > 0.0 ? normalize(slope) : float2(0.0);

    // Refraction + chromatic dispersion
    float2 refr = -(sdfDir * uRefract * pow(edge, 1.6));
    float2 origin = uCenter + uShift;
    float2 magnified = local / (1.0 + u.args[6].x * h);
    float disp = uDisp * 0.35;
    float lod = 0.0;
    if ((scaledControl || confirmation) && uFrost < 1.0) {
        float blur = mix(mix(0.35, 2.2, pow(edge, 1.3)), 4.0, uFrost);
        lod = max(0.0, blur + log2(designUnit * u.scale / 2.27));
    }
    LoomContent backing = { around, u.scale };
    float3 glass = (switchKnob || checkCap)
        ? lg_bent(backing, origin + magnified, refr, disp, uSurface, lod)
        : lg_bent(layer, origin + magnified, refr, disp, uSurface, lod);

    if (tabLens) {
        // The Tabs reference draws a separate backdrop with the selected ink
        // colour inside the lens. Recover the per-channel ink coverage of
        // each refracted sample so the original antialiasing survives.
        float3 track = (isDark > 0.5 ? float3(37, 38, 40) : float3(224, 224, 226)) / 255.0;
        float ink = (isDark > 0.5 ? 161.0 : 115.0) / 255.0;
        float selected = isDark > 0.5 ? 1.0 : 23.0 / 255.0;
        float3 coverage = saturate((glass - track) / (ink - track));
        // Hovered glyphs may already be at full contrast.
        glass = isDark > 0.5 ? min(glass + coverage * (selected - ink), float3(selected))
                             : max(glass + coverage * (selected - ink), float3(selected));
    }

    // Top reflection
    float nx = local.x / max(uHalf.x, 1.0);
    glass *= pow(
        clamp(float3(1.0) - float3(1.0, 1.0, 0.72) * (((smoothstep(0.75, -0.05, local.y / max(uHalf.y, 1.0)) * (nx * -0.12 + 1.0)) * uTopRefl * 0.6) + 0.02), float3(0.0), float3(1.0)),
        float3(0.45454545)
    );

    // Tabs settle onto the same flat highlight as the web control after the lens has traveled.
    float3 frostColor = u.args[6].y > 0.5
        ? (isDark > 0.5 ? float3(0.251) : float3(1.0))
        : mix(uFrostCenter, uFrostEdge, pow(depth, 1.6));
    if (confirmation) frostColor = float3(1.0);
    float success = saturate(u.args[6].w);
    float3 successTint = isDark > 0.5 ? float3(0.97) : float3(0.091);
    if (sendThumb) successTint = float3(50.0, 145.0, 255.0) / 255.0; // #3291ff
    frostColor = mix(frostColor, successTint, success);
    glass = mix(glass, frostColor, uFrost);

    // Inner shading bands
    float up = clamp(-sdfDir.y, 0.0, 1.0);
    float left = clamp(-sdfDir.x, 0.0, 1.0);
    float right = clamp(sdfDir.x, 0.0, 1.0);
    float down = clamp(sdfDir.y, 0.0, 1.0);
    glass *= pow(clamp(1.0 - smoothstep(uBevel * -0.19, uBevel * -0.024, dist) * (up + left * 0.6 + right * 0.3 + down * 0.15) * uInner * 2.2, 0.0, 1.0), 0.45454545);
    glass *= pow(clamp(1.0 - smoothstep(uBevel * -0.73, uBevel * -0.13, dist) * left * uInner * 2.0, 0.0, 1.0), 0.45454545);
    glass *= pow(clamp(1.0 - exp(-pow((dist + uBevel * 0.45) / max(uBevel * 0.26, 0.5), 2.0)) * (right * 0.9 + up * 0.5 + left * 0.4 + down * 0.3) * uInner * 1.5, 0.0, 1.0), 0.45454545);

    // Cool-blue / warm-amber studio rim light + Fresnel (runtime.ts lines 311-318)
    float lightCos = dot(sdfDir, uLightDir);
    float facing = clamp(lightCos, 0.0, 1.0);
    float away = clamp(-lightCos, 0.0, 1.0);
    float lean = uLightMix * 0.4;
    float3 rimCol = mix(float3(1.0), mix(float3(0.82, 0.90, 1.08), float3(1.20, 0.95, 0.78), smoothstep(0.1, -0.5, nx)), down * 0.6);
    rimCol = mix(rimCol, float3(0.12, 0.60, 1.20), mix(left, away, lean) * 0.85);
    if (confirmation) rimCol = float3(1.0 - mix(left,away,lean)*0.34);
    float rimW = max(1.1 / max(u.scale, 1.0), usesUnits ? designUnit : 0.75);
    float studio = pow(right, 2.0) * exp(-pow(local.y / (usesUnits ? 30.0 * designUnit : 14.0), 2.0)) * 0.9 + pow(down, 2.0) * 0.2 + pow(left, 2.0) * 0.55;
    float aimed = pow(facing, 2.0) * 0.9 + pow(away, 2.0) * 0.55;
    float rimLine = 1.0 - smoothstep(0.0, rimW * 1.6, abs(dist + rimW * (usesUnits ? 1.8 : 1.5)));
    float clearMirror = mirrorStrength * saturate(clearAmt / 0.4);
    LGMirror reflection = {uSurface, uSurface, 1.0};
    if (clearMirror > 0.001 && -dist < min(uHalf.x, uHalf.y) * 0.58) {
        // The surrounding page stays anchored to the rail during a drag.
        float reach = 88.0 * 0.55;
        float2 start = float2(rail.x - rail.z - 94.0, uCenter.y - rail.y - 32.0) - reach;
        reflection = lg_reflected_page(around, start, position, sdfDir, dist, reach, min(uHalf.x, uHalf.y));
        rimCol = lg_rim_color(reflection.seen, down, mix(left, away, lean), clearMirror);
    }
    glass += rimCol * (
        rimLine * mix(studio, aimed, lean) * uRim
        + pow(clamp(1.0 - normal.z, 0.0, 1.0), 6.0) * mix(right, facing, lean) * 0.02
    );
    if (reflection.into < 1.0) {
        glass = lg_mirror_light(glass, reflection.seen, reflection.under, uSurface, reflection.into,
                                dist, rimW, rimLine, clearMirror, 1.0);
    }

    // Warm bottom caustic
    glass += float3(1.0, 0.92, 0.86) * (smoothstep(0.72, 0.98, depth) * down * uCaustic);

    // Pointer light
    if (uLight.w > 0.001) {
        float w = uLight.w * max(1.0 - length((position - uCenter) - uLight.xy) / max(uLight.z, 1.0), 0.0);
        glass = mix(glass, float3(1.0), clamp(w, 0.0, 1.0));
    }

    if (tabLens && u.args[7].w > 0.0) {
        float2 gd = local / max(u.args[7].z, 1.0);
        glow = u.args[7].w * exp(-dot(gd, gd));
    }
    if (glow > 0.0) {
        float luminance = max(dot(glass, float3(0.2126, 0.7152, 0.0722)), 1e-4);
        glass *= pow(luminance, 1.0 / (1.0 + glow)) / luminance;
    }

    if (confirmation) {
        glass = lg_confirmation_mark(glass, local, float4(u.args[2].xy,u.args[5].zw),
                                     success, sendThumb, isDark > 0.5, u.scale);
    }
    return lg_composite_over_stage(baseSample, glass, mask, shadowAlpha, float3(1.0), halo);
}

// ============================================================================
// 3. lg_dual_cards — Dual Radial-Rim Frosted GlassCard Showcase Shader
// args[0]: (card1Cx, card1Cy, card1Hx, card1Hy) — Weather card (176x176)
// args[1]: (card2Cx, card2Cy, card2Hx, card2Hy) — Calendar card (256x176)
// args[2]: (radius, blurSigma, tintCover, isDark)
// args[3]: (refractPull, bendCurve, saturation, pressCardIdx)
// ============================================================================

static inline float4 lg_eval_one_card(
    LoomContent layer,
    float2 p,
    float2 center,
    float2 halfSize,
    float radius,
    float blurSigma,
    float tintCover,
    float isDark,
    float refractScale,
    float2 stageSize,
    float2 viewport,
    float3 surface,
    float scale,
    bool pressed
) {
    if (halfSize.x <= 0.5 || halfSize.y <= 0.5) return float4(0.0);
    float2 local = p - center;
    float dist = lg_round_rect(local, halfSize, radius);
    float aa = max(0.6 / max(scale, 1.0), 0.35);
    float mask = 1.0 - smoothstep(-aa, aa, dist);
    if (mask <= 0.0005) return float4(0.0);

    float3 frost = lg_radial_frost(layer, p, center, halfSize, float4(radius), dist, blurSigma,
                                   float2(0.0), stageSize, viewport * refractScale, surface, 1.0, 1.0);
    float luma = dot(frost, float3(0.2126, 0.7152, 0.0722));
    frost = clamp(mix(float3(luma), frost, 1.5), float3(0.0), float3(1.0));

    float3 cardTint = isDark > 0.5 ? float3(0.1569, 0.1569, 0.1569) : float3(1.0);
    float cover = tintCover > 0.001 ? tintCover : (isDark > 0.5 ? 0.62 : 0.85);
    float3 glass = mix(frost, cardTint, cover);

    if (pressed) {
        glass = mix(glass, float3(1.0), isDark > 0.5 ? 0.10 : 0.18);
    }

    if (isDark > 0.5) {
        float line = smoothstep(-1.05 - aa, -1.05 + aa, dist);
        float outline = smoothstep(-0.1 - aa, -0.1 + aa, dist);
        glass = mix(glass, float3(1.0), 0.45 * line);
        glass *= 1.0 - 0.17 * outline;
    }

    return float4(clamp(glass, float3(0.0), float3(1.0)), mask);
}

static inline float lg_gaussian_span(float x, float span, float sigma) {
    float2 z = clamp((float2(span, -span) - x) / sigma, -5.0, 5.0);
    float2 cdf = 0.5 + 0.5 * tanh(0.797885 * (z + 0.044715 * z*z*z));
    return cdf.x - cdf.y;
}

// Integrate the horizontal span of a rounded rectangle against a Gaussian.
// The eight vertical samples are the midpoints of equal-probability intervals.
static inline float lg_shadow_coverage(float2 p, float2 halfSize, float radius, float sigma) {
    const float offsets[8] = {-1.53412, -0.88715, -0.48878, -0.15731, 0.15731, 0.48878, 0.88715, 1.53412};
    // Integrate along the edge normal analytically to avoid visible sampling bands on flat edges.
    if (abs(p.y) - halfSize.y > abs(p.x) - halfSize.x) {
        p = p.yx;
        halfSize = halfSize.yx;
    }
    if (abs(p.x) > halfSize.x + 5.0 * sigma) return 0.0;
    float coverage = 0.0;
    float r = min(radius, min(halfSize.x, halfSize.y));
    if (abs(p.y) + 1.53412 * sigma <= halfSize.y - r) return lg_gaussian_span(p.x, halfSize.x, sigma);
    for (int i = 0; i < 8; i++) {
        float y = abs(p.y + sigma * offsets[i]);
        if (y >= halfSize.y) continue;
        float corner = max(0.0, y - halfSize.y + r);
        float span = halfSize.x - r + sqrt(max(0.0, r*r - corner*corner));
        coverage += lg_gaussian_span(p.x, span, sigma);
    }
    return coverage * 0.125;
}

LOOM_LAYER_EFFECT(lg_dual_cards) {
    half4 baseSample = layer.sample(position);
    float2 c1 = u.args[0].xy, h1 = u.args[0].zw;
    float2 c2 = u.args[1].xy, h2 = u.args[1].zw;
    float radius = u.args[2].x > 0.0 ? u.args[2].x : 28.0;
    float blurSigma = u.args[2].y >= 0.0 ? u.args[2].y : 3.0;
    float tintCover = u.args[2].z;
    float isDark = u.args[2].w;
    float refractScale = u.args[3].x > 0.0 ? u.args[3].x : 1.0;
    int pressIdx = int(round(u.args[3].w));
    float3 surface = lg_surface_color(isDark);

    // Dual-layer soft CSS card shadows: 0 16.5px 36px rgba(0,0,0,0.08), 0 26.4px 55.9px rgba(0,0,0,0.08)
    float shadowTransmission = 1.0;
    float2 viewport = all(u.args[5].xy > 0.0) ? u.args[5].xy : u.size;
    float4 bodies[3] = {float4(c1, h1), float4(c2, h2), u.args[4]};
    float4 cards = float4(0.0);
    for (int i = 0; i < 3; i++) {
        float2 center = bodies[i].xy;
        float2 halfSize = bodies[i].zw;
        if (halfSize.x <= 0.5 || halfSize.y <= 0.5) continue;
        float nearShadow = lg_shadow_coverage(position - center - float2(0.0, 16.5), halfSize, radius, 18.0);
        float farShadow = lg_shadow_coverage(position - center - float2(0.0, 26.4), halfSize, radius, 27.95);
        shadowTransmission *= (1.0 - 0.08 * nearShadow) * (1.0 - 0.08 * farShadow);
        float4 pane = lg_eval_one_card(layer, position, center, halfSize, radius, blurSigma, tintCover, isDark, refractScale, u.size, viewport, surface, u.scale, pressIdx == i + 1);
        cards += float4(pane.rgb * pane.w, pane.w);
    }
    float shadowAlpha = 1.0 - shadowTransmission;

    float mask = saturate(cards.w);
    float3 glass = cards.rgb / max(cards.w, 1e-4);
    return lg_composite_over_stage(baseSample, glass, mask, shadowAlpha, surface, 0.0);
}

// ============================================================================
// 4. lg_pill_row — Multi-Body Row with Real COHESION (melt) + Rim Mirror
// Used by GlassButtonGroup, Button Cohesion Demo, and DateReel Preset Buttons!
// args[0..3]: (cx, cy, hx, hy) of the first four glass pills
// args[7]: optional fifth pill in the five-step tint scale. Negative cohesionReach enables per-pair fusion.
// args[4]: per-pill style code:
//          0 = clear glass, 1 = white/surface-frosted pill, 2 = dark neutral-900,
//          3 = blue #0a6cff, 4 = orange #ff6b00, 5 = purple #7c3aed, 6 = rose #e11d48
// args[5]: (pressedIndex 1..4, glowAmount, glowOffsetX, glowOffsetY)
// args[6]: (isDark, cornerRadius, cohesionReach, mirrorBoost)
// ============================================================================

static inline float3 lg_style_color(int code, float isDark) {
    if (code == 9) return float3(0,153,102) / 255.0;
    if (code == 10) return float3(254,154,0) / 255.0;
    if (code == 11) return float3(21,93,252) / 255.0;
    if (code == 12) return float3(236,0,63) / 255.0;
    if (code == 14) return float3(1.0); // White tinted glass with the black/15 border.
    if (code == 16) return isDark > 0.5 ? float3(10.0,132.0,255.0)/255.0 : float3(0.0,122.0,255.0)/255.0;
    if (code == 15) return isDark > 0.5 ? float3(1.0) : float3(23.0 / 255.0);
    if (code == 13) return float3(127,34,254) / 255.0;
    if (code == 1) return isDark > 0.5 ? float3(0.18, 0.185, 0.205) : float3(1.0, 1.0, 1.0);
    if (code == 2) return isDark > 0.5 ? float3(0.95, 0.95, 0.97) : float3(0.09, 0.09, 0.105);
    if (code == 3) return float3(0.039, 0.424, 1.0);
    if (code == 4) return float3(255,105,0) / 255.0;
    if (code == 5) return float3(152,16,250) / 255.0;
    if (code == 7) return float3(0.09); // Explicit neutral-900 fill in either theme.
    if (code == 8) return float3(1.0); // White message toolbar body.
    if (code == 6) return float3(0.882, 0.114, 0.282);
    return isDark > 0.5 ? float3(0.16, 0.16, 0.18) : float3(1.0);
}

static inline float lg_fused_pills_at(float2 pt, thread const float4 *rects, float radius, thread const float *join) {
    float f = 1e5;
    int c = 0;
    for (int i = 0; i < 5; i++) {
        if (rects[i].z > 0.5 && rects[i].w > 0.5) {
            float di = lg_round_rect(pt - rects[i].xy, rects[i].zw, radius);
            f = (c == 0) ? di : (join[i] > 0.1 ? lg_melt(di, f, join[i]) : min(f, di));
            c++;
        }
    }
    return f;
}

// All lights in a row share the same captured scene, including when the
// pointer transfers to a different host before a previous flash fades.
struct LGRowParameters {
    LoomUniforms base;
    float4 flashes[5]; // local x, local y, radius, glow
    float4 tails[5];   // shine, pressure, resting height, enabled
};
fragment half4 lg_pill_row(float4 pixel [[position]], constant LGRowParameters &row [[buffer(0)]],
                             constant float4 &cursor [[buffer(1)]],
                             texture2d<half> current [[texture(0)]],
                             array<texture2d<half>,5> around [[texture(1)]]) {
    constant LoomUniforms &u = row.base;
    float2 position = pixel.xy / u.scale;
    LoomContent layer = { current, u.scale };
    half4 baseSample = layer.sample(position);
    float4 rects[5] = { u.args[0], u.args[1], u.args[2], u.args[3], u.args[7] };
    float styles[5] = { u.args[4].x, u.args[4].y, u.args[4].z, u.args[4].w, 24.0 };
    int pressedIdx = int(round(u.args[5].x)) - 1;
    float glowAmt = u.args[5].y;
    float2 glowOff = u.args[5].zw;
    float isDark = u.args[6].x;
    // With dynamic cohesion these two slots carry the flash radius and pointer light.
    bool dynamicJoin = u.args[6].z < 0.0;
    float radius = !dynamicJoin && u.args[6].y > 0.0 ? u.args[6].y : 999.0;
    float cohesionK = max(u.args[6].z, 0.0);
    float join[5] = { 0, cohesionK, cohesionK, cohesionK, cohesionK };
    if (u.args[6].z < 0.0) {
        for (int i = 1; i < 5; ++i) {
            float4 a = rects[i-1], b = rects[i];
            if (min(a.z, b.z) <= 0.5) continue;
            float2 separation = abs(a.xy - b.xy) - a.zw - b.zw;
            float gap = max(separation.x, separation.y);
            join[i] = 6.0 * (1.0 - smoothstep(3.0, 6.0, gap));
            cohesionK = max(cohesionK, join[i]);
        }
    }
    // A budding control pair has a single timed neck and a fixed optical
    // height. On a column the long axis of the pill is its height.
    bool buddingPair = u.args[7].z == -2.0;
    if (buddingPair) {
        // This layer contains only the neighbouring strips for rim sampling.
        // The actual slide pixels are already drawn by the track below.
        baseSample = half4(0.0);
        join[1] = u.args[7].x;
        cohesionK = join[1];
    }
    float mirrorBoost = dynamicJoin ? 1.0 : max(u.args[6].w, 0.0);

    bool scene = u.args[7].z <= -3.0;
    float3 surface = scene ? float3(u.args[7].xy, -3.0-u.args[7].z) : lg_surface_color(isDark);
    float d[5] = { 1e5, 1e5, 1e5, 1e5, 1e5 };
    float fused = 1e5;
    float minH = u.args[6].z < 0.0 ? 1e5 : 24.0;
    int activeCount = 0;

    for (int i = 0; i < 5; i++) {
        if (rects[i].z > 0.5 && rects[i].w > 0.5) {
            d[i] = lg_round_rect(position - rects[i].xy, rects[i].zw, radius);
            minH = min(minH, rects[i].w * 2.0);
            if (activeCount == 0) fused = d[i];
            else if (join[i] > 0.1) fused = lg_melt(d[i], fused, join[i]);
            else fused = min(fused, d[i]);
            activeCount++;
        }
    }
    // A negative fifth half-width reserves that unused slot for the three accordion controls.
    bool steps = u.args[7].z == -1.0;
    if (activeCount == 0 || (steps && u.args[7].x <= 0.0)) return baseSample;

    int nearestIdx = 0;
    float nearestD = 1e5;
    for (int i = 0; i < 5; i++) {
        if (d[i] < nearestD) { nearestD = d[i]; nearestIdx = i; }
    }
    float unit = max(minH / 120.0, 0.18);
    float bevel = 50.0 * (dynamicJoin ? max(rects[nearestIdx].w / 60.0, 0.18) : unit);

    // Button demos pack the resting height and pressure into the negative
    // cohesion slot. Keep the optical unit independent of hover and gel pull.
    float optics = -u.args[6].z;
    bool buttonRow = optics >= 16.0;
    float4 tail = row.tails[nearestIdx];
    bool fading = tail.w > 0.0 && pressedIdx != nearestIdx;
    float pressure = buttonRow && pressedIdx == nearestIdx ? 2.0 * fract(optics) : 0.0;
    if (fading) pressure = saturate(tail.y);
    if (buttonRow) {
        float restHeight = pressedIdx == nearestIdx && optics >= 16.0 ? floor(optics) : 2.0 * rects[nearestIdx].w;
        if (fading) restHeight = tail.z;
        if (buddingPair) restHeight = u.args[7].w;
        unit = max(restHeight / 120.0, 0.18);
        bevel = mix(50.4, 62.0, pressure) * unit;
    }

    // Fused shadow
    float shNear = 1e5, shFar = 1e5;
    LGButtonShadow buttonShadow = lg_button_shadow(pressure,unit);
    float shOff = buttonRow ? buttonShadow.offset : 13.0 * unit;
    for (int i = 0; i < 5; i++) {
        if (rects[i].z > 0.5 && rects[i].w > 0.5) {
            float dn = lg_round_rect(position - float2(0.0, shOff) - rects[i].xy, rects[i].zw, radius);
            float df = lg_round_rect(position - float2(0.0, shOff * 1.6) - rects[i].xy, rects[i].zw, radius);
            shNear = join[i] > 0.1 ? lg_melt(dn, shNear, join[i]) : min(shNear, dn);
            shFar = join[i] > 0.1 ? lg_melt(df, shFar, join[i]) : min(shFar, df);
        }
    }
    float sh = clamp(
        ((1.0 - smoothstep(-5.0 * unit, 26.0 * unit, shNear)) + (1.0 - smoothstep(-8.0 * unit, 39.0 * unit, shFar)))
        * (isDark > 0.5 ? 0.22 : 0.105) * smoothstep(-3.0 * unit, 12.0 * unit, fused),
        0.0, 0.80
    );
    if (buttonRow) {
        float bands = lg_shadow_bands(shNear,shFar,buttonShadow.softness,unit);
        float v = (position.y - rects[nearestIdx].y) / rects[nearestIdx].w;
        float fade = 0.08 + 0.92 * smoothstep(-0.1,0.9,v);
        sh = bands * buttonShadow.amount * fade * smoothstep(-4.0*unit,14.0*unit,fused);
    }
    float shadowAlpha = 1.0 - lg_dim(1.0 - sh);

    float aa = max(fwidth(fused), 1e-4);
    float mask = 1.0 - smoothstep(-aa, aa, fused);
    float show = steps ? u.args[7].x * (nearestIdx == int(u.args[7].y) ? 0.4 : 1.0) : 1.0;
    if (buddingPair && nearestIdx + 1 == int(u.args[7].y)) show = 0.4;
    shadowAlpha *= show;
    mask *= show;
    if (mask <= 0.0005) {
        return lg_composite_over_stage(baseSample, surface, 0.0, shadowAlpha, surface, 0.0);
    }

    // Fused height & normal
    float eps = buttonRow ? 1.25 * unit : 0.8;
    float fHere = fused;
    float fX = lg_fused_pills_at(position + float2(eps, 0.0), rects, radius, join);
    float fY = lg_fused_pills_at(position + float2(0.0, eps), rects, radius, join);
    float2 dir = normalize(float2(fX - fHere, fY - fHere) + float2(1e-6));
    float tH = pow(clamp(-fHere / max(bevel, 1.0), 0.0, 1.0), 1.0 / 1.4);
    float h = sqrt(max(0.0, 1.0 - (1.0 - tH) * (1.0 - tH)));
    float tHx = pow(clamp(-fX / max(bevel, 1.0), 0.0, 1.0), 1.0 / 1.4);
    float tHy = pow(clamp(-fY / max(bevel, 1.0), 0.0, 1.0), 1.0 / 1.4);
    float hx = sqrt(max(0.0, 1.0 - (1.0 - tHx) * (1.0 - tHx)));
    float hy = sqrt(max(0.0, 1.0 - (1.0 - tHy) * (1.0 - tHy)));
    float3 normal = normalize(float3(-((float2(hx - h, hy - h) / eps) * (42.0 * unit)), 1.0));
    float depth = clamp(1.0 - h, 0.0, 1.0);
    float edge = 1.0 - smoothstep(0.0, max(bevel * 0.35, 1.5), -fHere);

    // Blend material across COHESION bridge
    float3 sumLook = float3(0.0);
    float sumW = 0.0;
    int ownerStyle = int(round(styles[nearestIdx]));
    bool ownerClear = ownerStyle == 0 || ownerStyle >= 20;
    float mirrorShare = 1.0;
    for (int i = 0; i < 5; i++) {
        if (rects[i].z <= 0.5) continue;
        int sc = int(round(styles[i]));
        float w = 1.0;
        if (dynamicJoin && i != nearestIdx) {
            if (abs(i - nearestIdx) != 1) continue;
            float k = join[max(i, nearestIdx)];
            if (k <= 0.05) continue;
            float t = saturate(0.5 + (nearestD - d[i]) / k);
            mirrorShare *= 1.0 - 4.0 * t * (1.0 - t);
            bool clearNeighbor = sc == 0 || sc >= 20;
            if (clearNeighbor != ownerClear) t = clearNeighbor ? 0.0 : min(1.0, 2.0 * t);
            if (t <= 0.0) continue;
            w = t / max(1.0 - t, 1e-4);
        } else if (!dynamicJoin) {
            w = exp(-max(d[i], -4.0) / max(cohesionK * 0.65, 1.5));
        }
        float3 look;
        if (sc == 0 || sc >= 20) {
            float2 bend = -dir * ((buttonRow ? mix(44.0,37.0,pressure) : 24.0) * unit) * pow(edge, 1.6);
            float lod = buttonRow ? max(0.0, mix(0.35, 2.2, pow(edge, 1.3)) + log2(unit * u.scale / 2.27)) : 0.0;
            look = lg_bent(layer, position, bend, 0.042, surface, lod);
            if (dynamicJoin) {
                float3 tint = isDark > 0.5 ? float3(0.0) : float3(1.0);
                if (buttonRow) {
                    float2 p = (position-rects[i].xy) / rects[i].zw;
                    float top = (1.0-smoothstep(-0.05,0.75,p.y)) * (1.0-0.12*p.x) * 0.18 + 0.02;
                    look *= lg_dim3(1.0 - float3(1.0,1.0,0.72)*top);
                }
                look = mix(look, tint, sc >= 20 ? saturate((styles[i] - 20.0) * 0.25) : 0.6);
            } else {
                look = mix(look, isDark > 0.5 ? float3(0.18) : float3(1.0), isDark > 0.5 ? 0.14 : 0.20);
            }
        } else if (sc == 8) {
            // The shared white body picks up cool studio light above and a white caustic below.
            float vertical = saturate(0.5 + (position.y - rects[i].y) / (2.0 * rects[i].w));
            float shade = 0.13 * (1.0 - smoothstep(0.12, 1.0, vertical));
            look = float3(1.0) - shade * float3(1.0, 1.0, 0.8);
            float shoulder = exp(-pow((vertical - 0.2) / 0.13, 2.0));
            look -= float3(0.011) * shoulder;
        } else if (sc == 1) {
            float2 bend = -dir * (16.0 * unit) * pow(edge, 1.6);
            float3 refr = lg_sample_rgb(layer, position + bend, u.size, surface);
            look = mix(refr, lg_style_color(1, isDark), isDark > 0.5 ? 0.72 : 0.88);
        } else {
            look = mix(surface, lg_style_color(sc, isDark), 1.0 - edge * 0.16);
        }
        if (dynamicJoin && sc != 8 && !(buttonRow && (sc == 0 || sc >= 20))) {
            // Broad top reflection across the curved face, with a brighter lower edge.
            float v = saturate(0.5 + (position.y - rects[i].y) / (2.0 * rects[i].w));
            float shade = (sc == 0 || sc >= 20) ? 0.045 : 0.17;
            look *= 1.0 - shade * (1.0 - smoothstep(0.05, 1.0, v));
        }
        sumLook += look * w;
        sumW += w;
    }
    float3 glass = sumLook / max(sumW, 1e-4);

    // Clear pill mirrors neighboring tinted/white pills in the row!
    if (!dynamicJoin && int(round(styles[nearestIdx])) == 0 && mirrorBoost > 0.01) {
        for (int j = 0; j < 5; j++) {
            if (j == nearestIdx || rects[j].z <= 0.5 || int(round(styles[j])) == 0) continue;
            float2 toNeighbor = normalize(rects[j].xy - position);
            float facingN = clamp(dot(dir, toNeighbor), 0.0, 1.0);
            float gap = max(d[j], 0.0);
            float reach = clamp(1.0 - gap / 42.0, 0.0, 1.0);
            float3 nCol = lg_style_color(int(round(styles[j])), isDark);
            float rimCrescent = pow(edge, 1.4) * pow(facingN, 1.8) * reach * mirrorBoost * mirrorShare * 0.55;
            glass = mix(glass, nCol, clamp(rimCrescent, 0.0, 0.65));
        }
    }

    // Inner shading + Specular Rim + Fresnel + Caustic
    float up = clamp(-dir.y, 0.0, 1.0), right = clamp(dir.x, 0.0, 1.0), left = clamp(-dir.x, 0.0, 1.0), down = clamp(dir.y, 0.0, 1.0);
    float inner = buttonRow ? 0.10 : 0.088;
    glass *= lg_dim(1.0 - smoothstep(bevel * -0.19, bevel * -0.024, fHere) * (up + left * 0.6 + right * 0.3 + down * 0.15) * inner * 2.2);
    if (buttonRow || (dynamicJoin && ownerStyle > 0 && ownerStyle < 20)) {
        float deepBand = smoothstep(bevel * -0.73, bevel * -0.13, fHere);
        glass *= lg_dim(1.0 - deepBand * left * inner * 2.0);
        float ringDistance = (fHere + bevel * 0.45) / max(bevel * 0.26, 0.5);
        float ring = exp(-ringDistance * ringDistance);
        glass *= lg_dim(1.0 - ring * (right * 0.9 + up * 0.5 + left * 0.4 + down * 0.3) * inner * 1.5);
    }
    float rimW = max(1.1 / max(u.scale, 1.0), buttonRow ? unit : 0.75);
    float rimLine = 1.0 - smoothstep(0.0, rimW * 1.6, abs(fHere + rimW * (buttonRow ? 1.8 : 1.5)));
    float fall = exp(-pow((position.y - rects[nearestIdx].y) / (30.0 * unit), 2.0));
    float studio = right * right * (buttonRow ? fall * 0.9 : 0.85) + down * down * 0.2 + left * left * 0.55;
    if (!buttonRow) studio += up * up * 0.35;
    float3 aimed = lg_aimed_rim(dir, studio, cursor.xy - rects[nearestIdx].xy, cursor.z);
    float fresnel = pow(clamp(1.0 - normal.z, 0.0, 1.0), 6.0);
    float3 rimCol = float3(1.0);
    float opticalRadius = min(rects[nearestIdx].z, rects[nearestIdx].w);
    float cover = ownerStyle == 0 ? 0.6 : saturate((styles[nearestIdx] - 20.0) * 0.25);
    float clearMirror = ownerClear ? saturate((1.0 - cover) / 0.4) : 0.0;
    LGMirror reflection = {surface, surface, 1.0};
    if (dynamicJoin && clearMirror > 0.001 && -fHere < 0.58 * opticalRadius) {
        float rest = buttonRow ? unit * 120.0 : 2.0 * rects[nearestIdx].w;
        float reach = clamp(0.55 * rest, 24.0, 96.0);
        float2 origin = lg_button_origin(rects[nearestIdx], rest, reach);
        reflection = lg_reflected_page(around[nearestIdx], origin, position, dir, fHere, reach, opticalRadius);
        // The layer contains the page behind these controls. Add neighbouring
        // solid faces that are drawn by this same fragment pass.
        float2 rim = position - dir * fHere;
        for (int tap = 0; tap < 3; ++tap) {
            float weight = tap == 0 ? 0.25 : (tap == 1 ? 0.35 : 0.4);
            float ahead = reach * (1.0 - reflection.into) * (0.4 + 0.3 * tap);
            float2 sampleAt = rim + dir * ahead;
            float3 base = lg_mirror_patch(around[nearestIdx], sampleAt - origin, dir, reach);
            float3 color = base;
            if (rects[4].z == 0.0 && rects[4].w == 0.0 && rects[4].y > 0.0 && dir.y > 0.0) {
                float2 delta = sampleAt - rects[4].xy;
                delta.x -= clamp(round(delta.x / 90.0), 0.0, 4.0) * 90.0;
                float coverage = 1.0 - smoothstep(32.0 - reach, 32.0 + reach, length(delta));
                color = mix(color, float3(1.0, 0.42, 0.208), coverage * 0.4);
            }
            for (int j = 0; j < 5; ++j) {
                int style = int(round(styles[j]));
                if (j == nearestIdx || rects[j].z < 0.5 || style == 0 || style >= 20) continue;
                float dist = lg_round_rect(sampleAt - rects[j].xy, rects[j].zw, radius);
                color = mix(color, lg_style_color(style, isDark), 1.0 - smoothstep(-reach, reach, dist));
            }
            reflection.seen += (color - base) * weight;
        }
        rimCol = lg_rim_color(reflection.seen, down, aimed.z, clearMirror);
    } else if (buttonRow) {
        rimCol = lg_rim_color(surface, down, aimed.z, 0.0);
    }
    float rimPower = dynamicJoin && !buttonRow ? 0.30 : 0.55;
    glass += rimCol * (rimLine * aimed.x * rimPower + fresnel * aimed.y * (buttonRow ? 0.02 : 0.04));
    if (reflection.into < 1.0) {
        glass = lg_mirror_light(glass, reflection.seen, reflection.under, surface, reflection.into,
                                fHere, rimW, rimLine, clearMirror, mirrorShare);
    }
    glass += float3(1.0, 0.92, 0.86) * smoothstep(0.72, 0.98, depth) * down * 0.08;

    // Press GLOW (crosses cohesion bridge when pills are melted!)
    // Four-body rows can use the unused fifth rectangle for independent press lighting.
    bool groupLight = u.args[7].w < 0.0;
    bool pointerLight = dynamicJoin || groupLight;
    float lightLevel = groupLight ? u.args[7].y : u.args[6].w;
    float flashRadius = u.args[6].y;
    if (fading) {
        float4 flash = row.flashes[nearestIdx];
        pressedIdx = nearestIdx;
        glowOff = flash.xy;
        flashRadius = flash.z;
        glowAmt = flash.w;
        lightLevel = tail.x;
    }
    if (pressedIdx >= 0 && pressedIdx < 5 && (glowAmt > 0.01 || (pointerLight && lightLevel > 0.001)) && rects[pressedIdx].z > 0.5) {
        float2 gCenter = rects[pressedIdx].xy + glowOff;
        float gR = groupLight ? max(1.0, u.args[7].x) : dynamicJoin ? max(1.0,flashRadius) : max(rects[pressedIdx].w * 2.4, 28.0);
        float2 gd = (position - gCenter) / gR;
        float g = glowAmt * exp(-dot(gd, gd));
        float sameOrMelted = (nearestIdx == pressedIdx) ? 1.0 : (cohesionK > 1.0 ? 0.45 : 0.0);
        if (u.args[6].z < 0.0 && nearestIdx != pressedIdx) {
            float2 sep = abs(rects[nearestIdx].xy - rects[pressedIdx].xy) - rects[nearestIdx].zw - rects[pressedIdx].zw;
            sameOrMelted = 0.07 * (1.0 - smoothstep(1.5, 3.0, max(sep.x, sep.y)));
        }
        g *= sameOrMelted;
        if (g > 0.001) {
            float glassL = max(dot(glass, float3(0.2126, 0.7152, 0.0722)), 1e-4);
            glass *= pow(glassL, 1.0 / (1.0 + g)) / glassL;
            if (!pointerLight) glass = mix(glass, float3(1.0), clamp(0.18 * (g / 3.55), 0.0, 0.25));
        }
        if (pointerLight) {
            float span = clamp(1.8 * max(rects[pressedIdx].z, rects[pressedIdx].w), 36.0, 180.0);
            float white = saturate(lightLevel) * (isDark > 0.5 ? 0.16 : 0.30);
            glass = mix(glass, float3(1.0), white * saturate(1.0 - length(position - gCenter) / span) * sameOrMelted);
        }
    }

    if (ownerStyle == 14) {
        glass *= 1.0 - 0.15 * smoothstep(-1.0 - aa, -1.0 + aa, fHere);
    }
    return lg_composite_over_stage(baseSample, glass, mask, shadowAlpha, surface, 0.0);
}

// ============================================================================
// 5. lg_accordion — Multi-Item Frosted Glass Stack (Pills->Cards & Parting Tiles)
// args[0]: (variant, openIndex, itemCount, isDark)
//          variant 0 = 5 Pillars (pills + left Up/Down + top-right Close)
//          variant 1 = 4 FAQ Parting Tiles
// args[1]: list origin, viewport width and expanded width (tiles use center and width)
// args[2..4]: row geometry and independent press lights
// args[5..7]: per-item progress, text heights and positions
// ============================================================================

LOOM_LAYER_EFFECT(lg_accordion) {
    half4 baseSample = layer.sample(position);
    int variant = int(round(u.args[0].x));
    int count = int(clamp(u.args[0].z, 1.0, variant == 0 ? 5.0 : 4.0));
    float isDark = u.args[0].w;

    float listCx = u.args[1].x;
    float curY = u.args[1].y;
    float openW = u.args[1].w;

    float closedH = u.args[2].x;
    float baseGap = u.args[2].z;

    float2 viewport = variant == 0 ? float2(u.args[1].z,u.args[2].y) : u.args[4].xy;
    float blurSigma = variant == 0 ? 10.25 : u.args[4].w;

    float3 surface = lg_surface_color(isDark);
    float bestD = 1e5;
    float2 bestCenter = float2(0.0);
    float2 bestHalf = float2(1.0);
    float4 bestCorners = float4(0.0);
    int bestRow = 0;
    const float pillWidths[5] = {151.65625,128.3515625,127.5390625,132.2421875,115.1953125};

    for (int i = 0; i < 5; i++) {
        if (i >= count) break;

        float p = i < 4 ? u.args[5][i] : u.args[6].x;
        if (variant == 1) curY = u.args[6][i];
        else if (i > 0) curY += baseGap;
        float w = variant == 0 ? mix(pillWidths[i],openW,saturate(p)) : openW;
        float targetH = i < 4 ? u.args[7][i] : u.args[6].y;
        float h = variant == 1 ? targetH : mix(closedH, targetH, p);
        float2 c = float2(variant == 0 ? listCx + w * 0.5 : listCx, curY + h * 0.5);
        float2 hs = float2(w * 0.5, max(h * 0.5, 4.0));
        float di;
        float4 corners = float4(0.0);
        if (variant == 0) {
            float rad = 28.0;
            corners = float4(rad);
            di = lg_round_rect(position - c, hs, rad);
        } else {
            float rTop = i == 0 ? 18.0 : 18.0 * max(0.0,p + u.args[5][i - 1]);
            float rBot = i == count - 1 ? 18.0 : 18.0 * max(0.0,p + u.args[5][i + 1]);
            corners = float4(rTop, rTop, rBot, rBot);
            di = lg_corners_rect(position - c, hs, corners);
        }
        if (di < bestD) {
            bestD = di;
            bestCenter = c;
            bestHalf = hs;
            bestRow = i;
            bestCorners = corners;

        }
        curY += h;
    }

    float shadowAlpha = variant == 1 ? 0.05 * (1.0 - smoothstep(0.0,3.0,bestD)) : 0.0;
    float aa = max(fwidth(bestD), 0.001);
    float mask = 1.0 - smoothstep(-aa,aa,bestD);
    if (mask <= 0.0005) return lg_composite_over_stage(baseSample,surface,0.0,shadowAlpha,surface,0.0);

    float3 refr = lg_radial_frost(layer,position,bestCenter,bestHalf,bestCorners,bestD,
                                  blurSigma,float2(0.0),u.size,viewport,surface);
    float luma = dot(refr,float3(0.2126,0.7152,0.0722));
    refr = saturate(mix(float3(luma),refr,1.5));
    float3 glass = mix(refr,float3(isDark > 0.5 ? 0.0 : 1.0),0.6);
    float strength = variant == 1 ? u.args[2][bestRow] : (bestRow == 4 ? u.args[6].z : u.args[3][bestRow]);
    float reach = variant == 1 ? u.args[3][bestRow] : (bestRow == 4 ? u.args[6].w : u.args[4][bestRow]);
    if (strength > 0.004) {
        float2 gd = (position - bestCenter) / max(1.0,reach);
        float g = 3.55 * strength * exp(-dot(gd,gd));
        float lum = max(dot(glass,float3(0.2126,0.7152,0.0722)),1e-4);
        glass *= pow(lum,1.0/(1.0+g))/lum;
    }
    float border = smoothstep(-0.3-aa,-0.3+aa,bestD);
    glass = mix(glass,float3(isDark > 0.5 ? 1.0 : 0.0),border * (isDark > 0.5 ? 0.79 : 0.08));
    return lg_composite_over_stage(baseSample,glass,mask,shadowAlpha,surface,0.0);
}

// ============================================================================
// 6. lg_toast_gather — Page Gather + Shockwave Ripple + Frosted Toast Pile
// Port of glass-gather.ts + glass-toast.tsx!
// args[0]: (originX, originY, gatherPull 0..1.5, ringStrength 0..1)
// args[1]: (crestRadiusPts, crestHalfWidthPts, toastCount 0..3, expanded 0/1)
// args[2]: (topToastCx, topToastCy, toastHalfW, toastHalfH)
// args[3]: (isDark, blurSigma, swipeOffsetX, headerVisible 0/1)
// args[4]: (arrival, remaining0, remaining1, remaining2)
// args[5]: (opacity, swipeOffsetY, swipeIndex, reducedMotion)
// args[6]: (region, typeHeight0, typeHeight1, typeHeight2)
// args[7]: (pressX, pressY, pressGlow, litIndex) in card-local points
// ============================================================================

LOOM_LAYER_EFFECT(lg_toast_gather) {
    float2 origin = u.args[0].xy;
    float uGather = clamp(u.args[0].z, 0.0, 2.0);
    float uRing = clamp(u.args[0].w, 0.0, 1.0);
    float uFront = u.args[1].x;
    float width = u.args[1].y;
    int toastCount = int(clamp(u.args[1].z, 0.0, 4.0));
    float expanded = clamp(u.args[1].w, 0.0, 1.0);
    float2 toastC = u.args[2].xy;
    float2 toastH = u.args[2].zw;
    float isDark = u.args[3].x;
    float blurSigma = u.args[3].y > 0.0 ? u.args[3].y : 7.0;
    float swipeX = u.args[3].z;
    if (toastCount == 0 && uGather < 0.001 && uRing < 0.001) return layer.sample(position);
    float3 surface = lg_surface_color(isDark);

    // Step A: Page Gather & Shockwave Ripple (glass-gather.ts lines 135-186)
    float span = 420.0;
    float strength = span / 600.0;
    float reach = span * 1.15;
    float2 dVec = position - origin;
    float distO = length(dVec);
    float2 dirO = distO > 1e-3 ? (dVec / distO) : float2(0.0);
    float within = 1.0 - smoothstep(0.6 * reach, reach, distO);

    float near = exp(-distO / (0.45 * span));
    float2 move = dVec * (uGather * 0.16 * near);
    float gatherBlur = uGather * 40.0 * strength * near * near * smoothstep(48.0, 48.0 + 0.22 * span, distO);

    float crest = 0.0;
    if (uRing > 0.001) {
        float rw = (distO - uFront) / width;
        crest = exp(-rw * rw);
        float back = (rw + 2.6) / 1.4;
        float trough = exp(-back * back);
        move -= dirO * (crest * 22.0 - trough * 8.0) * uRing * strength;
        float wake = (rw * 0.5 + 0.2) / 0.9;
        gatherBlur += 14.0 * strength * uRing * exp(-wake * wake);
    }
    move *= within;
    gatherBlur *= within;

    half4 stagePixel = layer.sample(position);
    float shown = smoothstep(0.2, 1.2, length(move) + gatherBlur);
    if (shown > 0.0) {
        float2 sp = position + move;
        float3 col;
        if (gatherBlur > 0.4) {
            float3 acc = float3(0.0);
            for (int i = 0; i < 16; i++) {
                float fi = float(i);
                float a = fi * 2.39996323;
                acc += lg_sample_rgb(layer, sp + float2(cos(a), sin(a)) * sqrt(fi / 16.0) * gatherBlur, u.size, surface);
            }
            col = acc / 16.0;
        } else {
            col = lg_sample_rgb(layer, sp, u.size, surface);
        }
        float split = crest * uRing * 2.0 * strength * within;
        if (split > 0.3) {
            col.r = lg_sample_rgb(layer, sp + dirO * split, u.size, surface).r;
            col.b = lg_sample_rgb(layer, sp - dirO * split, u.size, surface).b;
        }
        stagePixel = mix(stagePixel, half4(half3(col), 1.0h), half(shown));
    }

    if (toastCount <= 0 || toastH.x <= 0.5) return stagePixel;

    // The header stacks four increasingly broad masked backdrop blurs. Gaussian
    // variances add, with each layer gradually masked in from the top and sides.
    const bool variableHeights = u.args[6].x == 2.0;
    float header = variableHeights ? 0.0 : u.args[3].w;
    float headerTop = 16.0 + 8.0 * (1.0 - header);
    if (header > 0.0 && position.y < headerTop + 84.0) {
        float insetX = toastH.x + 40.0 - abs(position.x - toastC.x);
        float insetY = position.y - headerTop + 50.0;
        float variance = 0.0;
        for (int j = 0; j < 4; j++) {
            float mask = saturate(insetX / 35.75 - float(j)) * saturate(insetY / 30.0 - float(j));
            variance += mask * float((j + 1) * (j + 1));
        }
        if (variance > 0.0) {
            float sigma = 2.0 * blurSigma * sqrt(variance / 30.0);
            float3 haze = lg_frosted(layer, position + move, sigma, u.size, surface);
            stagePixel = mix(stagePixel, half4(half3(haze), 1.0h), half(header));
        }
    }

    // Step B: Frosted GlassToaster Pile / Expanded List
    // Render back-to-front so newest toast sits cleanly on top with depth shadow
    float3 outRgb = float3(stagePixel.rgb) + (1.0 - float(stagePixel.a)) * surface;
    float outA = float(stagePixel.a);
    float aa = max(0.6 / max(u.scale, 1.0), 0.35);

    int maxDraw = min(toastCount, 3);
    for (int idx = maxDraw - 1; idx >= 0; idx--) {
        float fi = float(idx);
        bool dragged = idx == int(u.args[5].z);
        float2 shift = dragged ? float2(swipeX, u.args[5].y) : float2(0.0);
        float visibility = u.args[4][idx + 1];
        float scaleI;
        float2 ci, hi;
        if (variableHeights) {
            // The upload stack interpolates its cards independently. Loom and
            // Metal use the same unscaled centers, heights, scales and opacities.
            float y = idx == 0 ? toastC.y : (idx == 1 ? u.args[2].w : u.args[3].w);
            scaleI = idx == 0 ? u.args[4].x : (idx == 1 ? u.args[5].x : u.args[5].w);
            float halfH = u.args[6][idx + 1] * 0.5;
            hi = float2(toastH.x, halfH) * scaleI;
            ci = float2(toastC.x, y + halfH * (1.0 - scaleI)) + shift;
        } else {
            scaleI = mix(1.0 - fi * 0.05, 1.0, expanded) * (idx == 0 ? mix(0.8, 1.0, u.args[4].x) : 1.0);
            if (u.args[5].w < 0.5) scaleI *= 1.0 + 0.03 * (1.0 - visibility);
            if (idx == 0) visibility *= clamp(u.args[5].x, 0.0, 1.0);
            float direction = u.args[6].x > 0.5 ? -1.0 : 1.0;
            float order = direction < 0.0 ? float(maxDraw - 1 - idx) : fi;
            float yOff = direction * order * (10.0 + expanded * toastH.y * 2.0);
            hi = toastH * scaleI;
            ci = toastC + float2(0.0, yOff + toastH.y * (1.0 - scaleI)) + shift;
        }
        if (visibility <= 0.0) continue;
        float dCard = lg_round_rect(position - ci, hi, 22.0 * scaleI);

        // Card drop shadow onto underlying pile/stage
        float dSh = lg_round_rect(position - float2(ci.x, ci.y + 10.0), hi, 22.0 * scaleI);
        // Past six shadow lengths the contribution is below one display level.
        // Keep distant page pixels out of the shadow and frost calculations.
        if (dSh > 6.0 * 18.8) continue;
        float sh = visibility * 0.05 * (1.0 - tanh(dSh / 18.8));
        outRgb *= (1.0 - sh * smoothstep(-2.0, 6.0, dCard));
        outA = clamp(outA + sh * (1.0 - outA), 0.0, 1.0);

        float mCard = visibility * (1.0 - smoothstep(-aa, aa, dCard));
        if (mCard > 0.001) {
            float3 frost = lg_radial_frost(layer, position, ci, hi, float4(22.0 * scaleI), dCard, blurSigma, move, u.size, u.size, surface);
            float luma = dot(frost, float3(0.2126, 0.7152, 0.0722));
            frost = clamp(mix(float3(luma), frost, 1.5), float3(0.0), float3(1.0));
            float3 tint = isDark > 0.5 ? float3(0.0) : float3(1.0);
            float cover = 0.6;
            float3 g = mix(frost, tint, cover);
            float4 light = u.args[7];
            if (light.z > 0.0 && idx == int(light.w)) {
                g = lg_press_light(g, position - ci - light.xy * scaleI, min(180.0, hi.x), light.z, isDark);
            }
            float rimW = 0.3;
            float bMask = smoothstep(-rimW - aa, -rimW + aa, dCard);
            g = mix(g, float3(isDark > 0.5 ? 1.0 : 0.0), bMask * (isDark > 0.5 ? 0.79 : 0.08));
            outRgb = mix(outRgb, clamp(g, float3(0.0), float3(1.0)), mCard);
            outA = mix(outA, 1.0, mCard);
        }
    }

    return half4(half3(outRgb * outA), half(outA));
}

// ============================================================================
// 7. lg_sweep_wave — Jakub Antalik’s Distortion Waves (sweepPage)
// Port of glass-wave-renderer.ts MAIN_FRAG + Oklab 4-stop wave palette!
// args[0]: (originX, originY, radius, mode)
//          mode: 0=ring from center, 1=top->down, 2=bottom->up, 3=left->right, 4=right->left
// args[1]: (energy, protected host half width, half height, hair clear radius)
// args[2]: color0 (deep wake color RGBA)
// args[3]: color1 (vivid core color RGBA)
// args[4]: color2 (light crest color RGBA)
// args[5]: color3 (pale leading edge RGBA)
// args[6]: (gravity, glow, rim, dark + 2*kit)
// args[7]: (profile: 0=theme, 1=deploy, negative=pay, >1=preview, time, moved, rim clear radius)
// host: live centre XY, pressure, page state (0=none, 1=both, 2=current)
// ============================================================================

struct LGWaveParameters {
    LoomUniforms base;
    float4 host;
};

static inline float3 lg_srgb_to_oklab(float3 c) {
    float3 lin = mix(c / 12.92, pow(max((c + 0.055) / 1.055, float3(0.0)), float3(2.4)), step(float3(0.04045), c));
    float l = pow(max(0.4122214708 * lin.r + 0.5363325363 * lin.g + 0.0514459929 * lin.b, 0.0), 1.0 / 3.0);
    float m = pow(max(0.2119034982 * lin.r + 0.6806995451 * lin.g + 0.1073969566 * lin.b, 0.0), 1.0 / 3.0);
    float s = pow(max(0.0883024619 * lin.r + 0.2817188376 * lin.g + 0.6299787005 * lin.b, 0.0), 1.0 / 3.0);
    return float3(
        0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
        1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
        0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    );
}

static inline float3 lg_oklab_to_srgb(float3 c) {
    float l = c.x + 0.3963377774 * c.y + 0.2158037573 * c.z;
    float m = c.x - 0.1055613458 * c.y - 0.0638541728 * c.z;
    float s = c.x - 0.0894841775 * c.y - 1.2914855480 * c.z;
    l = l * l * l; m = m * m * m; s = s * s * s;
    float3 lin = clamp(float3(
        4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
        -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
        -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
    ), float3(0.0), float3(1.0));
    return mix(12.92 * lin, 1.055 * pow(lin, float3(1.0 / 2.4)) - 0.055, step(float3(0.0031308), lin));
}

// Seven moving Gaussian patches thicken and thin the light along the viewport perimeter.
static inline float lg_wave_rim_thickness(float along, float perimeter, float time) {
    const float3 seeds[7] = {
        float3(0.90450576, 0.38396753, 0.52184952),
        float3(0.81595351, 0.46667321, 0.11407973),
        float3(0.53022310, 0.28499110, 0.26890577),
        float3(0.55147393, 0.60233664, 0.27429804),
        float3(0.24263364, 0.61077645, 0.68468058),
        float3(0.15998246, 0.82263500, 0.69814050),
        float3(0.00094980, 0.74996844, 0.67450759)
    };
    float thickness = 0.08;
    for (int i = 0; i < 7; ++i) {
        float3 seed = seeds[i];
        float center = perimeter * (float(i) + 0.35 * seed.x) / 7.0 + time * (-22.0 + 44.0 * seed.y) * 2.2;
        float delta = along - center;
        delta -= perimeter * floor(delta / perimeter + 0.5);
        float width = perimeter * (0.2 + 0.25 * seed.z) / 7.0;
        float breath = 0.43 * sin(time * (1.1 + 1.2 * seed.x) * 1.6 + float(i) * 2.4);
        thickness += (0.2 + 2.6 * seed.y) * (1.0 + breath) * exp(-delta * delta / (width * width));
    }
    return thickness / 1.0498;
}

// drawDom omits the triggering button and native colour inputs from both
// pictures. The actual controls remain live beneath the transparent canvas.
// Only the backdrop is refracted where a displaced tap would hit a control.
struct LGWaveBackdrop {
    float2 center;
    float2 extent;
    float pressure;
    bool options;
    float linkHalfWidth;
    float gridInk;
};

static inline float3 lg_wave_grid(float2 q, float3 surface, float ink) {
    // HairlineGridBackdrop and gridFade, relative to the demo's centre.
    float2 cell = (q + float2(260.0,140.0)) / 40.0;
    float2 uv = fract(cell) * 40.0;
    float2 line = saturate(1.0 - abs(uv - 0.5));
    float2 normalized = (floor(cell) - float2(6.0,3.0)) / float2(6.5,3.5);
    float opacity = (26.0/255.0) * saturate((1.0-length(normalized))/0.45);
    return mix(surface,float3(ink),1.0 - (1.0-opacity*line.x)*(1.0-opacity*line.y));
}

// The Loom stage paints its glass into the layer, while drawDom skips
// controls. Restore the same page behind each skipped source sample, before
// either the sharp or blurred page is used by the lens.
static inline LGWaveBackdrop lg_wave_backdrop(constant LGWaveParameters &wave) {
    constant LoomUniforms &u = wave.base;
    float kind = u.args[7].x;
    bool options = kind > 1.0;
    bool side = u.args[0].w != 0.0;
    LGWaveBackdrop back;
    back.options = options;
    back.linkHalfWidth = max(-kind,0.0);
    back.center = wave.host.w > 0.0 ? wave.host.xy : (side ? u.args[1].yz : u.args[0].xy);
    back.pressure = wave.host.w > 0.0 && !side && !options ? saturate(wave.host.z) : -1.0;
    back.extent = options ? float2(kind,24.0) :
                  (kind != 0.0 && !side ? u.args[1].yz : float2(0.0));
    back.gridInk = kind == 1.0 ? -1.0 : fmod(u.args[6].w,2.0);
    return back;
}

// Use the same continuous coverage for sharp samples, blur inputs and
// shadow restoration. Fade into the real page before the reset caption.
static inline float lg_wave_host_coverage(float2 at, LGWaveBackdrop back) {
    if (back.extent.y <= 0.0 || abs(at.x) >= back.extent.x+18.0 || abs(at.y) >= 48.0) return 0.0;
    float d = lg_round_rect(at - float2(0.0,6.0),back.extent,back.extent.y);
    return (1.0 - smoothstep(7.0,18.0,d)) * (1.0 - smoothstep(37.0,48.0,abs(at.y)));
}

static inline float lg_wave_coverage(float2 at, LGWaveBackdrop back) {
    if (back.extent.y <= 0.0) return 0.0;
    // dom-snapshot.ts uses fillText, which leaves CSS decorations on the
    // live page. The payment caption sits 58 pt below the button. Its
    // 1 pt rule starts at +8 pt in the line box. Omit it from lens taps,
    // including both blur levels. The live page takes over as the wave clears.
    if (back.linkHalfWidth > 0.0 && abs(at.x) <= back.linkHalfWidth + 0.5 &&
        abs(at.y - (58.0 + 8.5)) < 1.0) return 1.0;
    if (back.options && abs(at.x) < 88.0 && abs(at.y+66.0) < 19.0) {
        float2 p = float2(abs(abs(at.x)-44.0)-22.0,at.y+66.0);
        if (length(p) < 19.0) return 1.0;
    }
    return lg_wave_host_coverage(at,back);
}

static inline float3 lg_wave_background(float2 at, float3 surface, LGWaveBackdrop back) {
    return back.gridInk < 0.0 ? surface : lg_wave_grid(at,surface,back.gridInk);
}

// The far band of a pressed 48 pt button reaches into the caption.
// Undo its attenuation in each lens tap without erasing the caption, then
// apply it once at the live position. Both actions have merged by launch.
static inline float lg_wave_transmission(float2 at, LGWaveBackdrop back) {
    if (back.pressure < 0.0 || back.extent.y <= 0.0 || any(abs(at) > back.extent + float2(21.0,35.0))) return 1.0;
    const float unit = 48.0 / 120.0;
    LGButtonShadow shadow = lg_button_shadow(back.pressure,unit);
    float r = back.extent.y;
    float d = lg_round_rect(at,back.extent,r);
    float near = lg_round_rect(at-float2(0.0,shadow.offset),back.extent,r);
    float far = lg_round_rect(at-float2(0.0,shadow.offset*1.6),back.extent,r);
    float fade = 0.08 + 0.92 * smoothstep(-0.1,0.9,at.y/r);
    float bands = lg_shadow_bands(near,far,shadow.softness,unit);
    return lg_dim(1.0 - bands * shadow.amount * fade * smoothstep(-4.0*unit,14.0*unit,d));
}

static inline float3 lg_wave_sample(LoomContent layer, LoomContent previous, float cover,
                                    float2 p, float2 size, float3 surface, LGWaveBackdrop back) {
    float2 at = p - back.center;
    float mask = lg_wave_coverage(at,back);
    if (mask >= 1.0) return lg_wave_background(at,surface,back);
    float3 page = cover >= 1.0 ? lg_sample_rgb(previous,p,size,surface) : lg_sample_rgb(layer,p,size,surface);
    if (cover > 0.0 && cover < 1.0) page = mix(page,lg_sample_rgb(previous,p,size,surface),cover);
    float transmission = lg_wave_transmission(at,back);
    if (transmission < 1.0) {
        float3 bg = lg_wave_background(at,surface,back);
        page = min(page / transmission,max(bg,page));
    }
    return mask > 0.0 ? mix(page,lg_wave_background(at,surface,back),mask) : page;
}

// Screen copies in glass-wave-renderer.ts are reduced before blurring.
// Integrate bilinear taps across each reduced texel in a single GPU pass.
// The surrounding stage, including the grid, is sampled in view points.
kernel void lg_wave_reduce(texture2d<half> src [[texture(0)]],
                           texture2d<half,access::write> dst [[texture(1)]],
                           constant LGWaveParameters &wave [[buffer(0)]], constant uint &factor [[buffer(1)]],
                           uint2 i [[thread_position_in_grid]]) {
    constant LoomUniforms &u = wave.base;
    float2 pixel = u.size / float2(dst.get_width(), dst.get_height());
    LGWaveBackdrop back = lg_wave_backdrop(wave);
    float3 surface = lg_surface_color(fmod(u.args[6].w,2.0));
    LoomContent page = {src,u.scale};
    uint taps = max(1u,(factor+1u)/2u);
    float3 c = 0;
    for (uint y=0; y<taps; ++y) {
        for (uint x=0; x<taps; ++x) {
            float2 p = (float2(i) + (float2(x,y)+0.5)/float(taps))*pixel;
            c += lg_wave_sample(page,page,0.0,p,u.size,surface,back);
        }
    }
    dst.write(half4(half3(c/float(taps*taps)),1.0h),i);
}

// Separable Gaussian truncated at three sigma. Linear filtering combines
// each pair of adjacent weights without changing their positions.
kernel void lg_wave_gaussian(texture2d<half> src [[texture(0)]],
                             texture2d<half,access::write> dst [[texture(1)]],
                             constant float2 &axis [[buffer(0)]], uint2 i [[thread_position_in_grid]]) {
    constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_edge);
    float sigma = max(length(axis),0.01);
    float2 step = axis / sigma;
    float2 p = float2(i) + 0.5;
    int radius = int(ceil(sigma*3.0));
    float3 c = float3(src.sample(s,p).rgb);
    float total = 1.0;
    for (int j=1; j<=radius; j+=2) {
        float2 d = float2(j,j+1)/sigma;
        float2 weights = exp(-0.5*d*d);
        if (j == radius) weights.y = 0.0;
        float w = weights.x + weights.y;
        float2 delta = (float(j)+weights.y/max(w,1e-8))*step;
        c += w*(float3(src.sample(s,p+delta).rgb)+float3(src.sample(s,p-delta).rgb));
        total += 2.0*w;
    }
    dst.write(half4(half3(c/total),1.0h),i);
}

struct LGWaveLevels {
    texture2d<half> nearNew;
    texture2d<half> farNew;
    texture2d<half> nearOld;
    texture2d<half> farOld;
};

static inline float3 lg_wave_level(texture2d<half> next, texture2d<half> old, float2 uv, float cover) {
    constexpr sampler s(coord::normalized,filter::linear,address::clamp_to_edge);
    if (cover >= 1.0) return float3(old.sample(s,uv).rgb);
    float3 a = float3(next.sample(s,uv).rgb);
    return cover <= 0.0 ? a : mix(a,float3(old.sample(s,uv).rgb),cover);
}

static inline float3 lg_wave_lens(LoomContent layer, LoomContent previous, LGWaveLevels levels,
                                  float2 p, float2 size, float3 surface, LGWaveBackdrop back,
                                  float cover, float nearMix, float farMix) {
    float2 uv = lg_clamp_pt(p,size)/size;
    if (farMix >= 1.0) return lg_wave_level(levels.farNew,levels.farOld,uv,cover);
    float3 c = nearMix < 1.0 ? lg_wave_sample(layer,previous,cover,p,size,surface,back) : float3(0.0);
    if (nearMix > 0.0) c = mix(c,lg_wave_level(levels.nearNew,levels.nearOld,uv,cover),nearMix);
    if (farMix > 0.0) c = mix(c,lg_wave_level(levels.farNew,levels.farOld,uv,cover),farMix);
    return c;
}

static inline float3 lg_kit_wave(float t) {
    return saturate(float3(0.3868,0.4775,0.9051) + float3(0.3987,0.2431,0.0931) *
                    cos(6.2831853 * (0.5*t + float3(0.4333,0.0268,0.7671))));
}

fragment half4 lg_sweep_wave(float4 pixel [[position]], constant LGWaveParameters &wave [[buffer(0)]],
                             texture2d<half> current [[texture(0)]], texture2d<half> prior [[texture(1)]],
                             texture2d<half> nearNew [[texture(2)]], texture2d<half> farNew [[texture(3)]],
                             texture2d<half> nearOld [[texture(4)]], texture2d<half> farOld [[texture(5)]]) {
    constant LoomUniforms &u = wave.base;
    float2 position = pixel.xy / u.scale;
    LoomContent layer = { current, u.scale };
    LoomContent previous = { prior, u.scale };
    half4 baseSample = layer.sample(position);
    float2 origin = u.args[0].xy;
    float prog = clamp(u.args[0].z, 0.0, 1.0);
    int mode = int(round(u.args[0].w));
    float energy = clamp(u.args[1].x, 0.0, 1.5);
    // GlassWave supplies a physical front to the lens and to Loom's dots.
    // The separate theme wipe retains its linear band and normalised progress.
    bool live = u.args[7].x != 0.0;
    bool centerRing = live && mode == 0;
    bool sideWave = live && mode != 0;
    if (!live && (energy <= 0.005 || prog <= 0.001)) return baseSample;

    float lensWidth = max(u.args[1].y, 28.0);
    float amplitude = u.args[1].z > 0.0 ? u.args[1].z : 42.0;
    float aberration = u.args[1].w > 0.0 ? u.args[1].w : 0.28;
    float blurMax = u.args[6].y > 0.0 ? u.args[6].y : 16.0;
    float bandWidth = max(u.args[6].z, 36.0);
    bool kit = u.args[6].w >= 2.0;
    float isDark = u.args[6].w - (kit ? 2.0 : 0.0);
    float3 surface = lg_surface_color(isDark);

    LGWaveBackdrop back = lg_wave_backdrop(wave);
    // A filled action button is the kept layer in the upstream view transition.
    // Its animated half extents occupy the lens slots for a center wave only.
    float tint = mix(0.6, 1.0, isDark);
    float trail = mix(0.5, 1.0, isDark);
    float2 atHost = position - back.center;
    float keepDistance = centerRing ? lg_round_rect(atHost, u.args[1].yz, u.args[1].z) : 1e5;
    if (keepDistance <= 0.6) return baseSample;
    float behind = smoothstep(0.6, 13.0, keepDistance);
    float held = centerRing ? smoothstep(0.9*u.args[1].z, 1.8*u.args[1].z, length(position-origin)) : 1.0;
    float wd = 0.0;
    float2 wn = float2(0.0, 1.0);
    float phaseT = prog * 7.5;
    float maxReach = length(max(abs(origin), abs(u.size - origin))) + bandWidth;

    float waveWidth = 1.0, waveAlong = 0.0, waveDepth = 0.0;
    float waveRadius = u.args[0].z;
    float waveTime = u.args[7].y;
    float sizeScale = clamp(sqrt(u.size.x * u.size.y / (393.0 * 852.0)), 0.6, 2.2);
    float glow = u.args[6].y;
    if (live) {
        amplitude = (sideWave ? 34.0 : 20.4) * sizeScale;
        lensWidth = (sideWave ? 150.0 : 90.0) * sizeScale;
        blurMax = (sideWave ? 18.0 : 10.8) * sizeScale * mix(0.35, 1.0, isDark);
        aberration = sideWave ? 0.78 : 0.0;
        phaseT = waveTime;
    }

    if (mode == 0) {
        // Expanding organic ring wave from button center
        float2 raw = position - origin;
        float r = max(length(raw), 1e-3);
        float a = atan2(raw.y, raw.x);
        float bend = (0.62 * sin(2.0 * a + phaseT * 1.1) + 0.38 * sin(3.0 * a - phaseT * 1.5 + 1.7)) * (14.0 * energy);
        float frontR = prog * maxReach;
        if (centerRing) {
            float moved = u.args[7].z;
            frontR = waveRadius * sizeScale;
            bend = (0.62 * sin(2.0 * a + waveTime * 1.1) + 0.38 * sin(3.0 * a - waveTime * 1.5 + 1.7)) * (13.2 * sizeScale * smoothstep(0.0, 0.3, moved));
        }
        wd = (r - frontR) + bend;
        wn = raw / r;
    } else if (sideWave) {
        // The front starts at a short spine on the selected edge. It rounds into
        // an expanding arc, reaching the farthest corner of this viewport.
        bool horizontal = mode >= 3;
        float2 forward = mode == 1 ? float2(0,1) : mode == 2 ? float2(0,-1) :
                         mode == 3 ? float2(1,0) : float2(-1,0);
        float2 crossAxis = horizontal ? float2(0,1) : float2(1,0);
        float2 delta = (position - origin) / sizeScale;
        float moved = u.args[7].z;
        float across = dot(delta, crossAxis);
        float along = dot(delta, forward);
        float span = (horizontal ? u.size.y : u.size.x) / sizeScale - 48.0;
        float spine = max(0.0,0.5 * span - 20.0) * (1.0 - smoothstep(0.0,0.45,moved));
        float squash = 1.0 + 0.4 * smoothstep(0.0,0.5,moved);
        float2 v = float2(max(0.0,abs(across)*squash - spine),along);
        float2 grad = v * float2(sign(across)*squash,1.0) / max(length(v),0.001);
        waveWidth = max(length(grad),0.001);
        float x = across*squash*0.0058;
        float bend = 0.62*sin(x+waveTime*1.1) + 0.38*sin(x*2.1-waveTime*1.5+1.7);
        wd = sizeScale*((length(v)-waveRadius)/waveWidth + bend*22.0*smoothstep(0.0,0.3,moved));
        wn = (grad.x*crossAxis+grad.y*forward)/waveWidth;
        waveAlong = across*0.0068;
        waveDepth = -along;
    } else {
        // Directional plane wave across screen (1=top, 2=bottom, 3=left, 4=right)
        float along = 0.0, across = 0.0, spanAxis = u.size.y;
        if (mode == 1) { along = position.y; across = position.x; spanAxis = u.size.y; wn = float2(0.0, 1.0); }
        else if (mode == 2) { along = u.size.y - position.y; across = position.x; spanAxis = u.size.y; wn = float2(0.0, -1.0); }
        else if (mode == 3) { along = position.x; across = position.y; spanAxis = u.size.x; wn = float2(1.0, 0.0); }
        else { along = u.size.x - position.x; across = position.y; spanAxis = u.size.x; wn = float2(-1.0, 0.0); }
        float s = across * 0.0085;
        float bend = (0.62 * sin(s + phaseT * 1.1) + 0.38 * sin(s * 2.1 - phaseT * 1.5 + 1.7)) * (18.0 * energy);
        float front = -bandWidth * 0.6 + prog * (spanAxis + bandWidth * 2.2);
        wd = (along - front) + bend;
    }

    // Wave lens displacement + progressive blur + 5-tap spectral chromatic aberration
    float uLens = wd / (lensWidth * (wd > 0.0 ? 0.85 : 1.5));
    float lift = exp(-uLens * uLens);
    float2 swollen = wn * (energy * amplitude * lift * held);
    float2 raw = (position - origin) / sizeScale;
    float radial = max(length(raw), 1.0);
    float2 inward = raw / radial * (live ? u.args[6].x * sizeScale * held : 0.0);
    float2 sPt = position - swollen + inward * exp(-radial / 900.0);
    float2 split = (swollen - inward * exp(-radial / 240.0)) * aberration;

    float bu = wd / (wd > 0.0 ? (lensWidth * 1.15) : (lensWidth * 1.85));
    if (centerRing) bu = wd / ((wd > 0.0 ? 54.0 : 144.0 * trail) * sizeScale);
    if (sideWave) bu = wd / ((wd > 0.0 ? 90.0 : 240.0 * trail) * sizeScale);
    float blurSigma = energy * blurMax * exp(-bu * bu) * held;

    const float3 spectrum[5] = {
        float3(0.571, 0.0, 0.0),
        float3(0.343, 0.206, 0.0),
        float3(0.086, 0.588, 0.086),
        float3(0.0, 0.206, 0.343),
        float3(0.0, 0.0, 0.571)
    };

    // Keep the old page until launch. Both textures bend in exactly the
    // same field, including the 60 pt transition region at the crest.
    bool twoPages = live && wave.host.w != 2.0;
    float cover = twoPages ? (u.args[7].z > 0.0 ? smoothstep(-60.0, 60.0, wd / sizeScale) : 1.0) : 0.0;
    float3 refracted = float3(0.0);
    if (live) {
        LGWaveLevels levels = {nearNew,farNew,nearOld,farOld};
        float nearMix = smoothstep(0.0, 7.0 * sizeScale, blurSigma);
        float farMix = smoothstep(7.0 * sizeScale, max(blurMax,7.001 * sizeScale), blurSigma);
        if (dot(split, split) < 0.0625) {
            refracted = lg_wave_lens(layer,previous,levels,sPt,u.size,surface,back,cover,nearMix,farMix);
        } else {
            for (int i=0; i<5; ++i) {
                float2 p = sPt + (float(i)*0.5 - 1.0) * split;
                refracted += spectrum[i] * lg_wave_lens(layer,previous,levels,p,u.size,surface,back,cover,nearMix,farMix);
            }
        }
        // A live action has the exact shadow profile of its surface.
        // Preview buttons retain their own backdrop and grid.
        if (back.pressure >= 0.0) {
            refracted *= lg_wave_transmission(atHost,back);
        } else if (centerRing) {
            float shadow = lg_wave_host_coverage(atHost,back);
            float3 bg = lg_wave_background(atHost,surface,back);
            float shade = saturate(dot(float3(baseSample.rgb),float3(1.0))/max(0.001,dot(bg,float3(1.0))));
            refracted *= mix(1.0,shade,shadow);
        }
    } else if (dot(split,split) < 0.0625 && blurSigma > 0.4) {
        // With no dispersion all channels use exactly the same footprint.
        // Use a single Gaussian disk to avoid colored fringes on neutral text.
        float3 acc = float3(0.0);
        float weight = 0.0;
        for (int k=0; k<32; ++k) {
            float f = (float(k)+0.5)/32.0;
            float a = float(k)*2.39996323;
            float2 q = sPt + float2(cos(a),sin(a))*sqrt(f)*blurSigma;
            float w = exp(-2.0*f);
            acc += w * lg_wave_sample(layer,previous,cover,q,u.size,surface,back);
            weight += w;
        }
        refracted = acc / weight;
    } else if (dot(split, split) < 0.0625) {
        refracted = lg_wave_sample(layer,previous,cover, sPt, u.size, surface, back);
    } else {
        for (int i = 0; i < 5; i++) {
            float alongS = float(i) / 4.0 * 2.0 - 1.0;
            float2 tapCenter = sPt + split * alongS;
            float3 sampleCol;
            if (blurSigma > 0.5) {
                float3 bAcc = float3(0.0);
                for (int k = 0; k < 8; k++) {
                    float fk = float(k) + 0.5;
                    float ang = fk * 2.39996323 + float(i);
                    bAcc += lg_wave_sample(layer,previous,cover, tapCenter + float2(cos(ang), sin(ang)) * sqrt(fk / 8.0) * blurSigma, u.size, surface, back);
                }
                sampleCol = bAcc / 8.0;
            } else {
                sampleCol = lg_wave_sample(layer,previous,cover, tapCenter, u.size, surface, back);
            }
            refracted += sampleCol * spectrum[i];
        }
    }

    // The browser canvas takes over only where the page is displaced or
    // blurred. As the front clears, give those pixels back to the live page.
    // The old page is still in front of the new one until the crest reaches it.
    if (live) {
        float move = smoothstep(0.03,0.4,max(length(sPt-position),length(split))/sizeScale);
        float own = max(move,smoothstep(0.0,0.6,blurSigma/sizeScale));
        float release = 60.0 + (sideWave ? 22.0 : 13.2) + 12.0;
        float kept = smoothstep(-release-40.0,-release,wd/sizeScale);
        if (twoPages) own = max(own,(1.0-smoothstep(0.9,1.0,cover))*kept);
        if (own < 1.0) {
            float3 under = mix(float3(baseSample.rgb),float3(previous.sample(position).rgb),cover);
            refracted = mix(under,refracted,own);
        }
    }

    // Oklab 4-stop vivid wave band (back of wake -> front crest)
    float3 pal0 = lg_srgb_to_oklab(u.args[2].rgb);
    float3 pal1 = lg_srgb_to_oklab(u.args[3].rgb);
    float3 pal2 = lg_srgb_to_oklab(u.args[4].rgb);
    float3 pal3 = lg_srgb_to_oklab(u.args[5].rgb);

    if (centerRing || sideWave) {
        float d = wd / sizeScale;
        float turn = atan2(wn.y, wn.x);
        float lobe = 0.5 + 0.5 * sin(2.0 * turn + 1.4 * waveTime) * cos(turn - 0.7 * waveTime + 1.2);
        if (sideWave) lobe = 0.5 + 0.5*sin(waveAlong*1.3+waveTime*1.4)*cos(waveAlong*0.6-waveTime*0.7+1.2);
        float lead = sideWave ? 130.0 : 78.0;
        float k = saturate(1.0 - d / lead);
        float front = k * k * k * (k * (k * 6.0 - 15.0) + 10.0);
        float tail = pow(saturate(1.0 + d / ((sideWave ? 300.0 : 180.0) * mix(0.6, 1.3, lobe))), 2.3);
        float inset = min(min(position.x, position.y), min(u.size.x - position.x, u.size.y - position.y)) / sizeScale;
        float band = (d >= 0.0 ? front : tail) * glow * tint * held * (sideWave ? 0.92 : 0.6) * mix(0.6, 1.0, exp(-inset / 140.0));
        float flow = fract(0.62 + turn / 6.2831853 + 0.13 * waveTime + d * 0.0015) * 7.0;
        if (sideWave) flow = fract(0.62 + waveAlong*0.2 + 0.13*waveTime + d*0.0015 + 0.05*sin(waveDepth*0.009 + waveTime))*7.0;
        float3 palette[7] = {pal1, pal2, pal0, pal3, pal1,
            lg_srgb_to_oklab(mix(u.args[4].rgb, u.args[5].rgb, 0.5)),
            lg_srgb_to_oklab(mix(u.args[3].rgb, u.args[2].rgb, 0.5))};
        if (kit) {
            for (int n=0; n<7; ++n) palette[n] = lg_srgb_to_oklab(lg_kit_wave(float(n)/7.0));
            pal3 = lg_srgb_to_oklab(mix(lg_kit_wave(0.2),float3(1.0),0.45));
            pal0 = lg_srgb_to_oklab(lg_kit_wave(0.7)*0.7);
        }
        int stop = min(6, int(flow));
        float3 lab = mix(palette[stop], palette[(stop + 1) % 7], smoothstep(0.0, 1.0, fract(flow)));
        lab = mix(lab, pal3, 0.5 * exp(-pow(abs((d - 30.0) / 50.0), 2.0)));
        lab = mix(lab, pal0, 0.5 * exp(-pow(abs((d + 84.0) / 72.0), 2.0)));
        lab.yz *= 1.22;
        lab = mix(lab, float3(0.99, 0.0, 0.0), 0.7 * isDark * exp(-pow(abs((d + 8.0) / 26.0), 2.0)));
        float3 page = mix(float3(baseSample.rgb), mix(refracted, lg_oklab_to_srgb(lab), band), behind);
        if (inset > 89.32 || u.args[6].z <= 0.0) return half4(half3(page), 1.0h);

        float2 halfSize = u.size / (2.0 * sizeScale);
        float2 c = position / sizeScale - halfSize;
        // Match the reference canvas reflection for right/top launches.
        if (sideWave && mode == 4) c.x = -c.x;
        if (sideWave && mode == 1) c.y = -c.y;
        float perimeter = 4.0 * (halfSize.x + halfSize.y);
        bool side = halfSize.x - abs(c.x) < halfSize.y - abs(c.y);
        float along = side ? (c.x >= 0.0 ? halfSize.x + c.y + halfSize.y : 3.0 * halfSize.x + 3.0 * halfSize.y - c.y)
                           : (c.y < 0.0 ? (c.x >= 0.0 ? c.x : perimeter + c.x) : 2.0 * (halfSize.x + halfSize.y) - c.x);
        float thickness = lg_wave_rim_thickness(along, perimeter, waveTime);
        float shimmer = 0.5 + 0.5 * sin(waveTime * 3.4 - along / perimeter * 12.566371);
        float softness = sideWave ? 343.0 : 205.8;
        float kept = smoothstep(-softness,softness,d + (waveRadius-u.args[7].w)/waveWidth);
        float hairKept = smoothstep(-softness,softness,d + (waveRadius-u.args[1].w)/waveWidth);
        float reached = 1.0 - smoothstep(-0.7*lead,0.5*lead,d);
        float edgeStrength = u.args[6].z * reached;
        float rim = exp(-pow(inset / (14.0 * thickness), 2.0)) * kept * edgeStrength * mix(1.0, 0.7 + 0.3 * shimmer, 0.6);
        float hairWidth = 0.75 / sqrt(sizeScale);
        float hair = (1.0 - smoothstep(hairWidth, hairWidth + 0.75, inset)) * hairKept * edgeStrength * 0.9 * tint
            * mix(0.5, 1.0, smoothstep(0.1, 1.5, thickness)) * mix(1.0, 0.55 + 0.45 * shimmer, 0.6);
        float rimFlow = fract(atan2(c.y / halfSize.y, c.x / halfSize.x) / 6.2831853 + waveTime * 0.27 + inset * 0.0012) * 7.0;
        int rimStop = min(int(rimFlow), 6);
        float3 rimLab = mix(palette[rimStop], palette[(rimStop + 1) % 7], smoothstep(0.0, 1.0, fract(rimFlow)));
        rimLab.yz *= 1.1;
        float3 color = lg_oklab_to_srgb(mix(lab, rimLab, rim / (rim + band + 0.0001)));
        page = mix(refracted, color, 1.0 - (1.0 - band) * (1.0 - rim));
        float3 hairColor = mix(lg_oklab_to_srgb(rimLab), float3(mix(0.05,1.0,isDark)), 0.95 * (0.5 + 0.5 * shimmer));
        return half4(half3(mix(float3(baseSample.rgb),mix(page,hairColor,hair),behind)), 1.0h);
    }

    // Band spans wd in [-bandWidth * 1.45, +bandWidth * 0.55]
    float bandT = clamp((wd + bandWidth * 1.45) / (bandWidth * 2.0), 0.0, 1.0);
    float3 okCol;
    if (bandT < 0.3333) {
        float m = smoothstep(0.0, 0.3333, bandT);
        okCol = mix(pal0, pal1, m);
    } else if (bandT < 0.6667) {
        float m = smoothstep(0.3333, 0.6667, bandT);
        okCol = mix(pal1, pal2, m);
    } else {
        float m = smoothstep(0.6667, 1.0, bandT);
        okCol = mix(pal2, pal3, m);
    }
    float3 waveRgb = lg_oklab_to_srgb(okCol);

    // Asymmetric wave envelope: sharp luminous leading crest, smooth trailing wake + edge rim glow
    float leadEnv = 1.0 - smoothstep(0.0, bandWidth * 0.52, wd);
    float tailEnv = smoothstep(-bandWidth * 1.65, -bandWidth * 0.15, wd);
    float bandAlpha = clamp(leadEnv * tailEnv * energy * 0.92, 0.0, 0.95);

    // Hairline specular crest highlight right along wd == 0
    float crestLine = exp(-pow(wd / max(2.2, bandWidth * 0.045), 2.0)) * energy * 0.55;
    float3 finalRgb = mix(refracted, waveRgb, bandAlpha) + float3(1.0) * crestLine;

    // Ambient peripheral edge color wash during peak sweep (edgeSDF / rimThickness feel)
    float edgeDist = min(min(position.x, position.y), min(u.size.x - position.x, u.size.y - position.y));
    float edgeWash = exp(-edgeDist / 44.0) * sin(prog * 3.14159265) * energy * 0.34;
    finalRgb = mix(finalRgb, waveRgb, clamp(edgeWash, 0.0, 0.45));

    return half4(half3(clamp(finalRgb, float3(0.0), float3(1.0))), 1.0h);
}
// glass-search.tsx FLOW_MASK on the clipped placeholder only. The editor
// and insertion point stay opaque. Layer samples are premultiplied.
LOOM_LAYER_EFFECT(lg_field_fade) {
    float edge = min(position.x, u.size.x - position.x);
    return layer.sample(position) * half(saturate(edge / 14.0));
}

// GlassCarouselSlides. Work along the scrolling axis, swapping coordinates
// for an upright column. The extra margin lets the lens sample past the edge.
// A single live layer replaces the DOM/canvas crossfade in the WebGL version.
static inline float lg_carousel_fall(float d, float reach, float depth) {
    float limit = exp(-depth / reach);
    return max(0.0, (exp(-d / reach) - limit) / (1.0 - limit));
}

LOOM_LAYER_EFFECT(lg_carousel_bend) {
    bool vertical = u.args[0].x > 0.5;
    float along = u.args[0].y, across = u.args[0].z, extent = u.args[0].w;
    float2 span = vertical ? u.size.yx : u.size.xy;
    float2 at = vertical ? position.yx : position;
    float left = at.x - (span.x - along) * 0.5;
    float right = along - left;
    float room = max(0.0, floor((along - extent) * 0.5));
    float depth = floor(min(room, floor(extent * 6.3 + 0.5)) * 0.6 + 0.5);
    if (room < 8.0) return min(left, right) < 0.0 ? half4(0.0) : layer.sample(position);

    float mid = span.y * 0.5;
    float yn = clamp((at.y - mid) / max(across * 0.65, 1.0), -1.0, 1.0);
    float reach = depth / 3.15;
    float bow = 1.0 + 0.31 * (1.0 - yn * yn);
    float push = reach * bow * (lg_carousel_fall(left, reach, depth) - lg_carousel_fall(right, reach, depth));
    float shorter = reach * 0.445;
    float swell = 1.0 + 0.095 * (lg_carousel_fall(left, shorter, depth) + lg_carousel_fall(right, shorter, depth));
    float2 q = float2(at.x + push, mid + (at.y - mid) / swell);
    float2 s = vertical ? q.yx : q;
    // Derive all three channels from the same central mapping before
    // branching at the visible edge, as in BEND_FRAGMENT's textureGrad.
    float2 scale = lg_texel_scale(layer);
    float2 gx = dfdx(s) * scale, gy = dfdy(s) * scale;
    if (min(left, right) < 0.0) return half4(0.0);
    if (min(left, right) >= depth) return layer.sample(position);
    constexpr sampler tex(coord::normalized, address::clamp_to_zero, filter::linear, mip_filter::linear);
    half4 c = layer.texture.sample(tex, s * scale, gradient2d(gx, gy));
    if (c.a > 0.0h) {
        // Keep the sampled face's alpha. Across a transparent gap a missing
        // channel falls back to the central sample, avoiding coloured halos.
        float2 delta = (vertical ? float2(0.0, push) : float2(push, 0.0)) * 1.255;
        half4 r = layer.texture.sample(tex, (s + delta) * scale, gradient2d(gx, gy));
        half4 b = layer.texture.sample(tex, (s - delta) * scale, gradient2d(gx, gy));
        if (r.a > 0.0h) c.r = r.r / r.a * c.a;
        if (b.a > 0.0h) c.b = b.b / b.a * c.a;
    }
    return c;
}
"""#
}
