import Foundation
import Metal
@_spi(LoomTools) import LoomUI

/// engine.ts paints the surroundings of each lens at half a texel per
/// point. A mip of the whole row would average different neighbours,
/// especially for the narrowest buttons and the moving alarm thumb.
final class GlassReflection: LoomShaderInputFilter {
    enum Effect { case surface, row, confirmation }

    struct Region: Equatable {
        let width, height: Int
        let origin: SIMD2<Float>
        let dark: Bool

        // The marquee is part of the refracted texture. Its reflection must
        // instead see the unpainted colour fields, without the scrolling ink.
        var fields = SIMD4<Float>.zero
        var adjacent = SIMD4<Float>.zero
        var corner = SIMD4<Float>.zero

        init?(rect: SIMD4<Float>, reach: Float, dark: Bool) {
            guard rect.x.isFinite, rect.y.isFinite, rect.z > 1, rect.z < 8192,
                  rect.w > 1, rect.w < 8192, (0...96).contains(reach) else { return nil }
            self.width = Int(ceil(rect.z * 0.5 + reach))
            self.height = Int(ceil(rect.w * 0.5 + reach))
            self.origin = SIMD2(rect.x - reach, rect.y - reach)
            self.dark = dark
        }

        init?(center: SIMD2<Float>, width: Float, height: Float, dark: Bool, track: Bool = false) {
            guard width > 1, height > 1, width < 8192, height < 8192,
                  center.x.isFinite, center.y.isFinite else { return nil }
            let reach = min(96, max(24, 0.55 * height))
            // Match the capture margins in glass-layer and glass-slide-to-confirm.
            // The latter paints the whole rail even while the thumb is moving.
            let padX: Float = track ? (0.75 * height + 12).rounded() + 16 : 8
            let above: Float = track ? (0.3 * height + 6).rounded() : 10
            let below: Float = track ? (1.1 * height + 8).rounded() : (0.8 * height + 4).rounded()
            let frameHeight = track ? height + 8 : height
            self.init(rect: SIMD4(center.x - width * 0.5 - padX, center.y - frameHeight * 0.5 - above,
                                  width + 2 * padX, frameHeight + above + below), reach: reach, dark: dark)
        }
    }

    private let effect: Effect
    private let pipeline: MTLComputePipelineState
    private var regions = [Region?]()
    private var textures = [MTLTexture?]()
    private var pending = [Int]()
    private var generation = -1

    init(_ effect: Effect, pipeline: MTLComputePipelineState) {
        self.effect = effect
        self.pipeline = pipeline
    }

    static func factory(_ effect: Effect) -> (MTLLibrary) throws -> (() -> LoomShaderInputFilter) {
        { library in
            guard let kernel = library.makeFunction(name: "lg_capture_around") else {
                throw NSError(domain: "GlassReflection", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Missing Metal kernel lg_capture_around"])
            }
            let pipeline = try library.device.makeComputePipelineState(function: kernel)
            return { GlassReflection(effect, pipeline: pipeline) }
        }
    }

    static func regions(_ effect: Effect, uniforms u: [Float]) -> [Region?] {
        // Four header values followed by eight float4s.
        let count = effect == .row ? 5 : 1
        var result = [Region?](repeating: nil, count: count)
        guard u.count >= 36 else { return result }
        switch effect {
        case .confirmation:
            guard u[29] == 0, u[30] == 3, u[11] < 1 else { break }
            result[0] = Region(center: SIMD2(u[32], u[5]), width: u[34] * 2, height: 88, dark: u[16] > 0.5, track: true)
        case .surface:
            guard u[6] > 0.5, u[7] > 0.5 else { break }
            let dark = u[16] > 0.5
            if u[9] == 5, u[35] > 0 {
                let reach = min(96, max(24, 1.1 * u[7]))
                var region = Region(rect: SIMD4(0, 0, u[0], u[1]), reach: reach, dark: dark)
                if u[24] > 0 {
                    region?.fields = SIMD4(u[12], u[13], u[14], u[24])
                    region?.adjacent = SIMD4(u[20], u[21], u[22], 0)
                    region?.corner = SIMD4(u[28], u[29], u[30], 0)
                }
                result[0] = region
            } else if u[9] == 8, u[27] == 0, u[11] < 1, u[23] > 1 {
                // The idle popup's paint box includes space for the upward kick.
                result[0] = Region(rect: SIMD4(u[20],u[21],u[22],u[23]), reach: 0.55 * 48, dark: dark)
            } else if u[9] == 0, u[22] < 0, u[11] < 1, u[35] > 0 {
                result[0] = Region(center: SIMD2(u[4], u[5]), width: ceil(2 * u[6]), height: u[20], dark: dark)
            }
        case .row:
            let optics = -u[30]
            let outsideDark = u[34] <= -3 ? u[35] > 0.5 : u[28] > 0.5
            guard optics > 0 else { break }
            for i in 0..<5 {
                let j = i == 4 ? 32 : 4 + 4 * i
                let style: Float = i == 4 ? 24 : u[20+i]
                guard style == 0 || (style >= 20 && style < 24) else { continue }
                let active = u[24] == Float(i + 1) && optics >= 16
                // Rows append five flash vectors and five release states.
                let tail = 36 + 5 * 4 + i * 4
                let fading = !active && u.count > tail + 3 && u[tail+3] > 0
                let restHeight = active ? floor(optics) : (fading ? u[tail+2] : 2 * u[j+3])
                let height = u[34] == -2 ? u[35] : restHeight
                result[i] = Region(center: SIMD2(u[j], u[j+1]), width: ceil(2 * u[j+2]), height: height, dark: outsideDark)
            }
        }
        return result
    }

    func prepare(buffer: MTLCommandBuffer, current: MTLTexture, previous: MTLTexture,
                 capture: Int, uniforms: [Float]) -> [MTLTexture] {
        let next = Self.regions(effect, uniforms: uniforms)
        if textures.count != next.count {
            textures = Array(repeating: nil, count: next.count)
            regions = next
        }
        // Bind every slot even when a solid lens has no reflection.
        pending.removeAll(keepingCapacity: true)
        for (i, region) in next.enumerated() {
            guard let region else { continue }
            if textures[i]?.width != region.width || textures[i]?.height != region.height {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
                    width: region.width, height: region.height, mipmapped: true)
                d.storageMode = .private
                d.usage = [.shaderRead, .shaderWrite]
                textures[i] = buffer.device.makeTexture(descriptor: d)
                guard textures[i] != nil else { return Array(repeating: current, count: next.count) }
                pending.append(i)
            } else if generation != capture || regions[i] != region {
                pending.append(i)
            }
        }
        if !pending.isEmpty {
            guard let encoder = buffer.makeComputeCommandEncoder() else {
                return Array(repeating: current, count: next.count)
            }
            encoder.setComputePipelineState(pipeline)
            encoder.setTexture(current, index: 0)
            for i in pending {
                guard let region = next[i] else { continue }
                let origin = SIMD4(region.origin.x, region.origin.y, uniforms[3], region.dark ? 1 : 0)
                withUnsafeBytes(of: (origin, region.fields, region.adjacent, region.corner)) {
                    encoder.setBytes($0.baseAddress!, length: $0.count, index: 0)
                }
                encoder.setTexture(textures[i], index: 1)
                encoder.dispatchThreads(MTLSize(width: region.width, height: region.height, depth: 1),
                    threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            }
            encoder.endEncoding()
            guard let blit = buffer.makeBlitCommandEncoder() else {
                return Array(repeating: current, count: next.count)
            }
            for i in pending {
                if let texture = textures[i] { blit.generateMipmaps(for: texture) }
            }
            blit.endEncoding()
        }
        generation = capture
        regions = next
        return next.indices.map { next[$0] != nil ? (textures[$0] ?? current) : current }
    }
}
