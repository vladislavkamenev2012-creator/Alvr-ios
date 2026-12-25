
#include <metal_stdlib>
using namespace metal;

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex VertexOut fullscreenVertex(uint vid [[vertex_id]]) {
    float2 positions[4] = {
        float2(-1.0, -1.0), float2( 1.0, -1.0),
        float2(-1.0,  1.0), float2( 1.0,  1.0)
    };
    float2 uvs[4] = {
        float2(0.0, 1.0), float2(1.0, 1.0),
        float2(0.0, 0.0), float2(1.0, 0.0)
    };
    VertexOut out;
    out.position = float4(positions[vid], 0.0, 1.0);
    out.uv = uvs[vid];
    return out;
}

float2 barrelDistort(float2 uv, float k1, float k2) {
    float2 p = uv * 2.0 - 1.0;
    float r2 = dot(p, p);
    p *= (1.0 + k1 * r2 + k2 * r2 * r2);
    return p * 0.5 + 0.5;
}

fragment float4 stereoFragment(
    VertexOut in [[stage_in]],
    texture2d<float> yTex [[texture(0)]],
    texture2d<float> uvTex [[texture(1)]],
    sampler texSampler [[sampler(0)]],
    constant float3 &params [[buffer(0)]] // x: k1, y: k2, z: eyeOffset
) {
    bool isRight = in.uv.x >= 0.5;
    float2 localUV = float2(isRight ? (in.uv.x - 0.5) * 2.0 : in.uv.x * 2.0, in.uv.y);

    float2 distorted = barrelDistort(localUV, params.x, params.y);
    if (distorted.x < 0.0 || distorted.x > 1.0 || distorted.y < 0.0 || distorted.y > 1.0) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }

    float shift = isRight ? params.z : -params.z;
    float2 finalUV = float2(
        clamp((isRight ? distorted.x * 0.5 + 0.5 : distorted.x * 0.5) + shift, 0.0, 1.0),
        distorted.y
    );

    float y = yTex.sample(texSampler, finalUV).r;
    float2 cbcr = uvTex.sample(texSampler, finalUV).rg - 0.5;

    float r = y + 1.402 * cbcr.y;
    float g = y - 0.344136 * cbcr.x - 0.714136 * cbcr.y;
    float b = y + 1.772 * cbcr.x;
    return float4(r, g, b, 1.0);
}
