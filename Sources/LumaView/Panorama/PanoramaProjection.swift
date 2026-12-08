import Foundation
import simd

// Perspective projection adapted from 360 Player for Mac (ceb0e190).
// Copyright (c) 2026 Walter Hsu. MIT; see Docs/Licenses/360PlayerMac.txt.
struct PanoramaCamera {
    private(set) var yaw: Float = 0
    private(set) var pitch: Float = 0
    private(set) var fov: Float = 75 * .pi / 180

    mutating func pan(dx: CGFloat, dy: CGFloat, height: CGFloat, reverseDrag: Bool) {
        let direction: Float = reverseDrag ? -1 : 1
        let scale = direction * fov / Float(max(height, 1))
        yaw = (yaw - Float(dx) * scale).truncatingRemainder(dividingBy: 2 * .pi)
        pitch = min(.pi / 2 - 0.01, max(-.pi / 2 + 0.01, pitch - Float(dy) * scale))
    }

    mutating func zoom(by factor: CGFloat) {
        fov = min(115 * .pi / 180, max(20 * .pi / 180, fov * Float(factor)))
    }

    func uniforms(aspect: Float) -> (SIMD4<Float>, SIMD4<Float>) {
        let edge = tan(fov / 2)
        return (SIMD4(edge * aspect, edge, cos(pitch), sin(pitch)),
                SIMD4(cos(yaw), sin(yaw), 0, 0))
    }

    static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Vertex { float4 position [[position]]; float2 ndc; };
    struct Camera { float4 projection; float4 rotation; };

    vertex Vertex panoramaVertex(uint index [[vertex_id]]) {
        const float2 points[] = {float2(-1, -1), float2(3, -1), float2(-1, 3)};
        float2 p = points[index];
        return {float4(p, 0, 1), p};
    }

    fragment float4 panoramaFragment(Vertex in [[stage_in]], constant Camera& camera [[buffer(0)]],
                                      constant uint& mode [[buffer(1)]],
                                      texture2d<float> media [[texture(0)]],
                                      texture2d<float> chroma [[texture(1)]]) {
        float3 ray = normalize(float3(in.ndc * camera.projection.xy, -1));
        float cp = camera.projection.z, sp = camera.projection.w;
        float cy = camera.rotation.x, sy = camera.rotation.y;
        float3 d = float3(ray.x, cp * ray.y - sp * ray.z, sp * ray.y + cp * ray.z);
        float3 dir = float3(cy * d.x + sy * d.z, d.y, -sy * d.x + cy * d.z);
        const float pi = 3.14159265358979;
        float2 uv = float2(atan2(-dir.x, dir.z) / (2 * pi) + 0.5,
                           acos(clamp(dir.y, -1.0f, 1.0f)) / pi);
        constexpr sampler wrap(s_address::repeat, t_address::clamp_to_edge, filter::linear);
        float4 pixel = media.sample(wrap, uv);
        if (mode == 0) return float4(pixel.rgb, 1);

        // Ten-bit video range in the upper bits of a normalized 16-bit texture.
        float2 cbcr = chroma.sample(wrap, uv).rg;
        float y = (pixel.r * (65535.0 / 64) - 64) / 876;
        cbcr = (cbcr * (65535.0 / 64) - 512) / 896;
        return float4(y + 1.5748 * cbcr.y,
                      y - 0.1873 * cbcr.x - 0.4681 * cbcr.y,
                      y + 1.8556 * cbcr.x, 1);
    }
    """
}
