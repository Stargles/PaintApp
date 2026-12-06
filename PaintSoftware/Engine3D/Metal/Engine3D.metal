// FIGURE_3D.md E4: the 3D engine's GPU backend (`Engine3D.MetalRenderer`). Every rule here is the CPU
// reference's (`Engine3D/Core/CPURenderer.swift`), so the two agree to a level away from edges:
// - front faces counter-clockwise, the hull's back faces only, depth 0…1 tested `less`;
// - the four shading models, shaded **per sample** (`[[sample_id]]`), lit in linear light by one ambient
//   and the suns, toon tones split on the suns' brightness-weighted N·L;
// - the outline's vertices moved on the screen by pixel offsets worked out once a frame (`Outline`);
// - the resolve averages linear premultiplied samples, then `e3dEncode` writes sRGB-encoded premultiplied
//   bytes the way `CPURenderer.Target.resolve` does.

#include <metal_stdlib>
using namespace metal;

// Keep in step with `MetalRenderer.TileUniforms`, `.MaterialUniforms` and `.LightUniforms`.
struct E3DTile {
    float4x4 viewProjection;
    float2 halfSize;      // the tile's half width and height, in pixels
};

struct E3DMaterial {
    float4 base;          // linear rgb
    float4 shadow;
    float4 line;
    uint shading;         // 0 toon, 1 flat, 2 shaded, 3 line only
    uint toonBands;
    float twoTone;
    float threeToneLight;
    float threeToneShadow;
};

struct E3DSun {
    float4 direction;     // toward the sun, unit; w unused
    float4 radiance;      // linear rgb; w = its brightness, the weight of its N·L in a toon tone
};

struct E3DLights {
    float4 ambient;
    uint sunCount;
};

struct E3DFragment {
    float4 position [[position]];
    float3 normal [[sample_perspective]];
};

vertex E3DFragment e3dFillVertex(uint id [[vertex_id]],
                                 const device packed_float3 *positions [[buffer(0)]],
                                 const device packed_float3 *normals [[buffer(1)]],
                                 constant E3DTile &tile [[buffer(2)]]) {
    E3DFragment out;
    out.position = tile.viewProjection * float4(float3(positions[id]), 1);
    out.normal = float3(normals[id]);
    return out;
}

/// The hull: the same vertex moved by its offset in pixels, `Outline.hull`'s arithmetic for this tile.
vertex E3DFragment e3dHullVertex(uint id [[vertex_id]],
                                 const device packed_float3 *positions [[buffer(0)]],
                                 const device packed_float3 *normals [[buffer(1)]],
                                 constant E3DTile &tile [[buffer(2)]],
                                 const device packed_float2 *offsets [[buffer(3)]]) {
    E3DFragment out;
    float4 c = tile.viewProjection * float4(float3(positions[id]), 1);
    if (c.w > 0) {
        float2 offset = float2(offsets[id]);
        c.x = c.x + offset.x / tile.halfSize.x * c.w;
        c.y = c.y - offset.y / tile.halfSize.y * c.w;
    }
    out.position = c;
    out.normal = float3(normals[id]);
    return out;
}

/// `CPURenderer.shade`: premultiplied linear colour at one sample. Reading `sample_id` runs it per sample,
/// with the normal interpolated at the sample, as the reference does.
fragment float4 e3dFillFragment(E3DFragment in [[stage_in]], uint sample [[sample_id]],
                                constant E3DMaterial &material [[buffer(0)]],
                                constant E3DLights &lights [[buffer(1)]],
                                const device E3DSun *suns [[buffer(2)]]) {
    (void)sample;
    float3 base = material.base.rgb;
    switch (material.shading) {
        case 3:   // line only: depth, no colour
            return float4(0);
        case 1:   // flat
            return float4(base, 1);
        case 2: { // shaded
            float3 n = normalize(in.normal);
            float3 light = lights.ambient.rgb;
            for (uint k = 0; k < lights.sunCount; k++) light += max(0.0f, dot(n, suns[k].direction.xyz)) * suns[k].radiance.rgb;
            return float4(base * light, 1);
        }
        default: { // toon
            float3 n = normalize(in.normal);
            float sum = 0, weight = 0;
            for (uint k = 0; k < lights.sunCount; k++) {
                sum += suns[k].radiance.w * dot(n, suns[k].direction.xyz);
                weight += suns[k].radiance.w;
            }
            float t = weight > 0 ? sum / weight : 1;
            float3 shadow = material.shadow.rgb;
            float3 c;
            if (material.toonBands >= 3) {
                c = t > material.threeToneLight ? base : t > material.threeToneShadow ? (base + shadow) / 2 : shadow;
            } else {
                c = t > material.twoTone ? base : shadow;
            }
            return float4(c, 1);
        }
    }
}

fragment float4 e3dLineFragment(E3DFragment in [[stage_in]], constant E3DMaterial &material [[buffer(0)]]) {
    return float4(material.line.rgb, 1);
}

static float e3dEncodeSRGB(float linear) {
    float x = clamp(linear, 0.0f, 1.0f);
    return x <= 0.0031308f ? 12.92f * x : 1.055f * precise::pow(x, 1.0f / 2.4f) - 0.055f;
}

static uchar e3dByte(float v) { return uchar(floor(clamp(v, 0.0f, 1.0f) * 255.0f + 0.5f)); }

/// `CPURenderer.Target.resolve`'s encoding of one resolved pixel: un-premultiply, sRGB-encode,
/// premultiply, 8 bits; transparent where nothing was drawn. Writes the tile's rows into `out`.
kernel void e3dEncode(texture2d<float, access::read> resolved [[texture(0)]],
                      device uchar4 *out [[buffer(0)]],
                      constant uint2 &size [[buffer(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= size.x || gid.y >= size.y) return;
    float4 c = resolved.read(gid);
    uchar4 o = uchar4(0);
    if (c.w > 0) {
        float alpha = min(c.w, 1.0f);
        o = uchar4(e3dByte(e3dEncodeSRGB(c.r / c.w) * alpha), e3dByte(e3dEncodeSRGB(c.g / c.w) * alpha),
                   e3dByte(e3dEncodeSRGB(c.b / c.w) * alpha), e3dByte(alpha));
    }
    out[gid.y * size.x + gid.x] = o;
}
