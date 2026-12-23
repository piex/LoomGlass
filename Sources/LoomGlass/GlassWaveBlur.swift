import Foundation
import Metal
@_spi(LoomTools) import LoomUI

/// The two blur levels used by glass-wave-renderer.ts. Their radii are
/// measured in wave coordinates, before window and display scaling.
final class GlassWaveBlur: LoomTransitionFilter {
    struct Kernels {
        let reduce, gaussian: MTLComputePipelineState
        init(_ library: MTLLibrary) throws {
            func pipeline(_ name: String) throws -> MTLComputePipelineState {
                guard let function = library.makeFunction(name: name) else {
                    throw NSError(domain: "GlassWaveBlur", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: "Missing Metal kernel \(name)"])
                }
                return try library.device.makeComputePipelineState(function: function)
            }
            reduce = try pipeline("lg_wave_reduce")
            gaussian = try pipeline("lg_wave_gaussian")
        }
    }

    struct Level: Equatable {
        let width, height, divisor: Int
        let sigma: Float

        init(width: Int, height: Int, pixelsPerUnit: Float, radius: Float) {
            let pixels = pixelsPerUnit * radius
            let step = max(1, Int((pixels / 5).rounded()))
            self.divisor = step
            self.width = max(1, Int((Float(width) / Float(step)).rounded()))
            self.height = max(1, Int((Float(height) / Float(step)).rounded()))
            self.sigma = pixels / Float(step)
        }
    }

    // Both pages use the same temporary surface. Each has its own final
    // result because the wave reads the two blurred pages simultaneously.
    private struct Surfaces {
        let level: Level
        let temp, old, new: MTLTexture
        init?(_ level: Level, device: MTLDevice) {
            self.level = level
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
                width: level.width, height: level.height, mipmapped: false)
            d.storageMode = .private
            d.usage = [.shaderRead, .shaderWrite]
            guard let temp = device.makeTexture(descriptor: d),
                  let old = device.makeTexture(descriptor: d),
                  let new = device.makeTexture(descriptor: d) else { return nil }
            self.temp = temp
            self.old = old
            self.new = new
        }
    }

    private let kernels: Kernels
    private var layers: [Surfaces] = []
    private var previousSource: MTLTexture?
    private var currentSource: MTLTexture?
    private var lastHost: SIMD4<Float>?
    private var lastPressure: Float?
    private var lastCapture = -1

    init(_ kernels: Kernels) { self.kernels = kernels }

    static func levels(width: Int, height: Int, pixelsPerUnit: Float, ring: Bool, dark: Bool) -> [Level] {
        let far: Float = (ring ? 10.8 : 18.0) * (dark ? 1 : 0.35)
        // On light backgrounds the far radius is smaller than the near
        // one. The reference clamps both to 7, so one pass serves both.
        return (far > 7 ? [7, far] : [7]).map {
            Level(width: width, height: height, pixelsPerUnit: pixelsPerUnit, radius: $0)
        }
    }

    func prepare(buffer: MTLCommandBuffer, current: MTLTexture, previous: MTLTexture,
                 capture: Int, uniforms: [Float]) -> [MTLTexture] {
        // LGWaveParameters appends the live host to LoomUniforms. The mask
        // can move independently of the captured page and the wave origin.
        guard uniforms.count == 40, uniforms[32] != 0, uniforms[8] > 0 else {
            return [current, current, previous, previous]
        }
        let host = SIMD4(uniforms[36], uniforms[37], uniforms[9], uniforms[10])
        let points = GlassWave.scale(width: Double(uniforms[0]), height: Double(uniforms[1]))
        let levels = Self.levels(width: current.width, height: current.height,
                                 pixelsPerUnit: Float(points) * uniforms[3],
                                 ring: uniforms[7] == 0, dark: uniforms[31].truncatingRemainder(dividingBy: 2) > 0.5)
        let levelsMatch = layers.count == levels.count && zip(layers, levels).allSatisfy { $0.level == $1 }
        if !levelsMatch {
            let buffers = levels.compactMap { Surfaces($0, device: buffer.device) }
            guard buffers.count == levels.count else { return [current, current, previous, previous] }
            layers = buffers
            currentSource = nil
            previousSource = nil
        }
        // The previous frame is immutable. CARenderer can update the new
        // page in place, so identity alone cannot validate its blur levels.
        let same = previous === current || uniforms[39] == 2
        let refreshOld = !same && previous !== previousSource
        let refreshNew = current !== currentSource || capture != lastCapture || host != lastHost || uniforms[38] != lastPressure
        if refreshOld || refreshNew {
            guard let encoder = buffer.makeComputeCommandEncoder() else {
                return [current, current, previous, previous]
            }
            encoder.label = "Glass wave page blur"
            for layer in layers {
                if refreshOld {
                    encode(encoder, uniforms: uniforms, source: previous, layer: layer, result: layer.old)
                }
                if refreshNew {
                    encode(encoder, uniforms: uniforms, source: current, layer: layer, result: layer.new)
                }
            }
            encoder.endEncoding()
            previousSource = same ? nil : previous
            currentSource = current
            lastHost = host
            lastPressure = uniforms[38]
            lastCapture = capture
        }
        let near = layers[0], far = layers[layers.count-1]
        return [near.new, far.new, same ? near.new : near.old, same ? far.new : far.old]
    }

    private func encode(_ encoder: MTLComputeCommandEncoder, uniforms: [Float], source: MTLTexture,
                        layer: Surfaces, result: MTLTexture) {
        let level = layer.level
        let area = MTLSize(width: level.width, height: level.height, depth: 1)
        func pass(_ kernel: MTLComputePipelineState, _ input: MTLTexture, _ output: MTLTexture) {
            encoder.setComputePipelineState(kernel)
            encoder.setTexture(input, index: 0)
            encoder.setTexture(output, index: 1)
            let w = kernel.threadExecutionWidth
            let h = min(8, kernel.maxTotalThreadsPerThreadgroup / w)
            encoder.dispatchThreads(area, threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
            encoder.memoryBarrier(scope: .textures)
        }
        uniforms.withUnsafeBytes { bytes in
            encoder.setBytes(bytes.baseAddress!, length: bytes.count, index: 0)
        }
        var divisor = UInt32(level.divisor)
        encoder.setBytes(&divisor, length: MemoryLayout<UInt32>.size, index: 1)
        pass(kernels.reduce, source, result)
        var axis = SIMD2<Float>(level.sigma, 0)
        encoder.setBytes(&axis, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        pass(kernels.gaussian, result, layer.temp)
        axis = SIMD2<Float>(0, level.sigma)
        encoder.setBytes(&axis, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        pass(kernels.gaussian, layer.temp, result)
    }
}
