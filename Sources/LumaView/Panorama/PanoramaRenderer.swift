import AppKit
import CoreVideo
import MetalKit

struct PanoramaFrame: @unchecked Sendable {
    // Keep the IOSurface and Core Video wrappers alive until Metal finishes sampling them.
    let buffer: CVPixelBuffer
    let planes: [CVMetalTexture]
    let lumaOrRGB: MTLTexture
    let chroma: MTLTexture?
}

final class PanoramaRenderer: @unchecked Sendable {
    static let device = MTLCreateSystemDefaultDevice()
    private static let compilation = Task.detached(priority: .userInitiated) { () -> PanoramaRenderer? in
        guard let device else { return nil }
        return try? PanoramaRenderer(device: device)
    }
    static func shared() async -> PanoramaRenderer? { await compilation.value }

    let device: MTLDevice
    private let pipeline: MTLRenderPipelineState
    private let queue: MTLCommandQueue
    private let textures: CVMetalTextureCache
    private let slots = DispatchSemaphore(value: 2)

    private init(device: MTLDevice) throws {
        self.device = device
        let library = try device.makeLibrary(source: PanoramaCamera.shader, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "LumaView Panorama"
        descriptor.vertexFunction = library.makeFunction(name: "panoramaVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "panoramaFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        guard let cache, let queue = device.makeCommandQueue() else { throw CocoaError(.featureUnsupported) }
        textures = cache
        queue.label = "LumaView Panorama"
        self.queue = queue
    }

    @MainActor
    func frame(_ pixels: CVPixelBuffer) -> PanoramaFrame? {
        switch CVPixelBufferGetPixelFormatType(pixels) {
        case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange:
            guard let luma = texture(pixels, format: .r16Unorm, plane: 0),
                  let chroma = texture(pixels, format: .rg16Unorm, plane: 1),
                  let y = CVMetalTextureGetTexture(luma), let uv = CVMetalTextureGetTexture(chroma) else { return nil }
            return PanoramaFrame(buffer: pixels, planes: [luma, chroma], lumaOrRGB: y, chroma: uv)
        case kCVPixelFormatType_32BGRA:
            guard let wrapper = texture(pixels, format: .bgra8Unorm, plane: 0),
                  let rgb = CVMetalTextureGetTexture(wrapper) else { return nil }
            return PanoramaFrame(buffer: pixels, planes: [wrapper], lumaOrRGB: rgb, chroma: nil)
        default: return nil
        }
    }

    private func texture(_ pixels: CVPixelBuffer, format: MTLPixelFormat, plane: Int) -> CVMetalTexture? {
        let planar = CVPixelBufferIsPlanar(pixels)
        let width = planar ? CVPixelBufferGetWidthOfPlane(pixels, plane) : CVPixelBufferGetWidth(pixels)
        let height = planar ? CVPixelBufferGetHeightOfPlane(pixels, plane) : CVPixelBufferGetHeight(pixels)
        var wrapper: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(nil, textures, pixels, nil, format,
                                                       width, height, plane, &wrapper) == kCVReturnSuccess else { return nil }
        return wrapper
    }

    /// Returns false only if the in-flight budget is exhausted.
    @MainActor
    func draw(in view: MTKView, camera: PanoramaCamera, photo: MTLTexture?, frame: PanoramaFrame?) -> Bool {
        guard slots.wait(timeout: .now()) == .success else { return false }
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let command = queue.makeCommandBuffer(), let encoder = command.makeRenderCommandEncoder(descriptor: pass)
        else { slots.signal(); return true }
        if let media = photo ?? frame?.lumaOrRGB {
            var uniforms = camera.uniforms(aspect: Float(drawable.texture.width) / Float(drawable.texture.height))
            var mode: UInt32 = frame?.chroma == nil ? 0 : 1
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout.size(ofValue: uniforms), index: 0)
            encoder.setFragmentBytes(&mode, length: MemoryLayout<UInt32>.size, index: 1)
            encoder.setFragmentTexture(media, index: 0)
            encoder.setFragmentTexture(frame?.chroma ?? media, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
        command.addCompletedHandler { [self, frame] _ in
            withExtendedLifetime(frame) {}
            slots.signal()
        }
        command.present(drawable)
        command.commit()
        return true
    }

    @MainActor
    func flushTextures() { CVMetalTextureCacheFlush(textures, 0) }
}
