import Foundation
import Metal
@_spi(LoomTools) import LoomUI

/// The small controls in controls/glass/runtime.ts first paint the track or
/// mark into a canvas. Sample that once-rasterized plane through the lens,
/// so a pressed cap refracts the same antialiased edges as the visible well.
final class GlassControlBackdrop: LoomShaderInputFilter {
    private let pipeline: MTLComputePipelineState
    private let reflection: LoomShaderInputFilter
    private var page: MTLTexture?
    private var lastCapture = -1
    private var lastShape: SIMD4<Float>?

    private init(_ pipeline: MTLComputePipelineState, _ reflection: LoomShaderInputFilter) {
        self.pipeline = pipeline
        self.reflection = reflection
    }

    static func factory(_ library: MTLLibrary) throws -> (() -> LoomShaderInputFilter) {
        guard let kernel = library.makeFunction(name: "lg_control_page") else {
            throw NSError(domain: "GlassControlBackdrop", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Missing Metal kernel lg_control_page"])
        }
        let pipeline = try library.device.makeComputePipelineState(function: kernel)
        let mirror = try GlassReflection.factory(.confirmation)(library)
        return { GlassControlBackdrop(pipeline, mirror()) }
    }

    func prepare(buffer: MTLCommandBuffer, current: MTLTexture, previous: MTLTexture,
                 capture: Int, uniforms u: [Float]) -> [MTLTexture] {
        guard u.count == 36, u[29] == -3 || u[29] == -1 else {
            return reflection.prepare(buffer: buffer, current: current, previous: previous, capture: capture, uniforms: u)
        }
        let w = max(2, Int((u[0] * u[3]).rounded()))
        let h = max(2, Int((u[1] * u[3]).rounded()))
        let knob = u[29] == -3
        // Radius and half-height swell together. The underlying box stays fixed.
        let radius = knob ? 0 : (1100 * u[8] / max(u[7], 1)).rounded() / 100
        let shape = SIMD4(u[29], u[16], u[35], radius)
        if page?.width != w || page?.height != h {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
                width: w, height: h, mipmapped: true)
            d.usage = [.shaderRead, .shaderWrite]
            d.storageMode = .private
            page = buffer.device.makeTexture(descriptor: d)
            lastShape = nil
        }
        guard let page else { return [current] }
        if lastCapture != capture || lastShape != shape {
            guard let compute = buffer.makeComputeCommandEncoder() else { return [current] }
            compute.setComputePipelineState(pipeline)
            compute.setTexture(current, index: 0)
            compute.setTexture(page, index: 1)
            compute.setBytes(u, length: u.count * MemoryLayout<Float>.stride, index: 0)
            compute.dispatchThreads(MTLSize(width: w, height: h, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            compute.endEncoding()
            guard let blit = buffer.makeBlitCommandEncoder() else { return [current] }
            blit.generateMipmaps(for: page)
            blit.endEncoding()
            lastCapture = capture
            lastShape = shape
        }
        return [page]
    }
}
